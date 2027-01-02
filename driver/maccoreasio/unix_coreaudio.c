/*
 * MacCoreASIO - macOS CoreAudio Real-Time Wine Unix Library (maccoreasio.so)
 *
 * Real-time safe: The CoreAudio HAL render callback performs ONLY lock-free
 * atomic loads/stores, float copies, a seqlock clock pair snapshot, and a
 * non-blocking dispatch_semaphore_signal. No mutexes, no heap allocations,
 * no Objective-C messaging on the RT audio thread.
 */

#ifdef __APPLE__

#include "unixlib.h"
#include <AudioToolbox/AudioToolbox.h>
#include <CoreAudio/CoreAudio.h>
#include <dispatch/dispatch.h>
#include <mach/mach_time.h>
#include <pthread/qos.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

typedef uint32_t NTSTATUS;
#define STATUS_SUCCESS ((NTSTATUS)0x00000000U)
#define STATUS_UNSUCCESSFUL ((NTSTATUS)0xC0000001U)

typedef NTSTATUS (*unixlib_entry_t)(void *args);

#define RING_CAPACITY_FRAMES 16384U /* Power of two — safely holds 4096-frame HAL callbacks + full ASIO blocks */
#define RING_MASK            (RING_CAPACITY_FRAMES - 1U)
#define I32_TO_F32_SCALE     (1.0f / 2147483648.0f)

typedef struct {
    AudioComponentInstance audio_unit;
    dispatch_semaphore_t   cycle_sem;
    double                 sample_rate;
    uint32_t               period_frames;
    uint32_t               tb_numer;
    uint32_t               tb_denom;
    int                    device_listener_installed;

    _Atomic uint32_t       actual_hw_frames;
    _Atomic uint32_t       observed_cb_frames;
    _Atomic uint32_t       smaller_cb_streak;
    _Atomic uint32_t       hw_latency_frames;
    _Atomic uint32_t       device_fixed_latency_frames; /* devLat + streamLat + safetyOffset */
    _Atomic uint32_t       latency_epoch;
    _Atomic uint32_t       write_pos;
    _Atomic uint32_t       read_pos;
    _Atomic uint64_t       total_rendered_frames;
    _Atomic uint64_t       underrun_frames;
    _Atomic int            has_written;
    _Atomic int            running;

    /* Lock-free seqlock capturing coherent (slice_start_sample_pos, continuous_host_time_ns) in the CoreAudio RT callback.
       All fields are atomic so concurrent seqlock reads/writes are 100% C11 data-race free (TSan-clean).
       `sleep_offset_ticks` maps CoreAudio's mach_absolute_time (excludes Mac sleep) onto Wine's QPC
       mach_continuous_time domain (includes Mac sleep) so hardware timestamps are never rejected as past. */
    _Atomic uint64_t       sleep_offset_ticks;
    _Atomic uint32_t       clock_seq;
    _Atomic uint64_t       clock_sample_pos;
    _Atomic uint64_t       clock_host_time_ns;
    _Atomic uint64_t       clock_underrun_frames;

    float                  ring_l[RING_CAPACITY_FRAMES];
    float                  ring_r[RING_CAPACITY_FRAMES];
} coreaudio_asio_ctx_t;

/* The launcher checks the binary, including when drivers are upgraded in place. */
__attribute__((used)) static const char managed_audio[] = "DJMAX_ASIO_DEVICE_READ_ONLY_V1";
static coreaudio_asio_ctx_t g_ctx;
static _Atomic int g_initialized;
/* Control paths only. The render callback and pump never acquire these locks. */
static pthread_mutex_t lifecycle = PTHREAD_MUTEX_INITIALIZER;
static pthread_mutex_t notifications = PTHREAD_MUTEX_INITIALIZER;
static uintptr_t generation;
static _Atomic uintptr_t active_listener;
static _Atomic int refresh_pending;
static AudioDeviceID rate_device;
static const AudioObjectPropertyAddress default_address = {
    kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain
};
static const AudioObjectPropertyAddress rate_address = {
    kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain
};


static inline uint64_t sample_sleep_offset_ticks(void) {
    /* Bracket mach_continuous_time() with two mach_absolute_time() reads for sub-microsecond alignment */
    uint64_t a1 = mach_absolute_time();
    uint64_t c  = mach_continuous_time();
    uint64_t a2 = mach_absolute_time();
    uint64_t a_mid = a1 + ((a2 - a1) >> 1);
    return (c > a_mid) ? (c - a_mid) : 0ULL;
}

static inline void refresh_sleep_offset(coreaudio_asio_ctx_t *ctx) {
    atomic_store_explicit(&ctx->sleep_offset_ticks, sample_sleep_offset_ticks(), memory_order_release);
}

static inline uint64_t host_ticks_to_ns(const coreaudio_asio_ctx_t *ctx, uint64_t ticks) {
    if (ctx->tb_denom == 0) return ticks;
    unsigned __int128 ns = ((unsigned __int128)ticks * (uint64_t)ctx->tb_numer) / (uint64_t)ctx->tb_denom;
    return (uint64_t)ns;
}

static inline void read_coherent_clock(
    const coreaudio_asio_ctx_t *ctx,
    uint64_t *out_sample_pos,
    uint64_t *out_host_time_ns,
    uint64_t *out_underrun_frames
) {
    uint64_t spos = 0;
    uint64_t hns = 0;
    uint64_t und = 0;
    for (int attempt = 0; attempt < 16; attempt++) {
        uint32_t s1 = atomic_load_explicit(&ctx->clock_seq, memory_order_acquire);
        if (s1 & 1U) continue;
        spos = atomic_load_explicit(&ctx->clock_sample_pos, memory_order_relaxed);
        hns = atomic_load_explicit(&ctx->clock_host_time_ns, memory_order_relaxed);
        und = atomic_load_explicit(&ctx->clock_underrun_frames, memory_order_relaxed);
        atomic_thread_fence(memory_order_acquire);
        uint32_t s2 = atomic_load_explicit(&ctx->clock_seq, memory_order_relaxed);
        if (s1 == s2) {
            *out_sample_pos = spos;
            *out_host_time_ns = hns;
            if (out_underrun_frames) *out_underrun_frames = und;
            return;
        }
    }
    *out_sample_pos = atomic_load_explicit(&ctx->total_rendered_frames, memory_order_relaxed);
    *out_host_time_ns = 0;
    if (out_underrun_frames) {
        *out_underrun_frames = atomic_load_explicit(&ctx->underrun_frames, memory_order_relaxed);
    }
}

static inline uint32_t compute_effective_queue_target(const coreaudio_asio_ctx_t *ctx, uint32_t requested_target) {
    uint32_t target = requested_target;
    uint32_t hw_negotiated = atomic_load_explicit(&ctx->actual_hw_frames, memory_order_relaxed);
    uint32_t hw_observed = atomic_load_explicit(&ctx->observed_cb_frames, memory_order_relaxed);
    if (hw_negotiated > target) target = hw_negotiated;
    if (hw_observed > target) target = hw_observed;
    /* Keep safe headroom below ring capacity so write never wraps over unread frames,
       while staying >= max CoreAudio callback slice (4096) so large-callback devices never underrun. */
    if (target > RING_CAPACITY_FRAMES - 1024U) target = RING_CAPACITY_FRAMES - 1024U;
    return target;
}

static OSStatus maccoreasio_render_cb(
    void *inRefCon,
    AudioUnitRenderActionFlags *ioActionFlags,
    const AudioTimeStamp *inTimeStamp,
    UInt32 inBusNumber,
    UInt32 inNumberFrames,
    AudioBufferList *ioData
) {
    (void)ioActionFlags;
    (void)inBusNumber;

    coreaudio_asio_ctx_t *ctx = (coreaudio_asio_ctx_t *)inRefCon;
    if (!ioData || ioData->mNumberBuffers < 1) {
        return noErr;
    }

    /* Observe real CoreAudio callback slice size with asymmetric hysteresis:
       - Grow IMMEDIATELY when inNumberFrames > prev_obs (e.g. sudden 64 -> 256 spike) so ring headroom expands at once.
       - Shrink ONLY after 32 consecutive smaller callbacks so intermittent larger callbacks never cause repeated underruns! */
    uint32_t prev_obs = atomic_load_explicit(&ctx->observed_cb_frames, memory_order_relaxed);
    if (inNumberFrames > 0) {
        if (inNumberFrames > prev_obs) {
            atomic_store_explicit(&ctx->smaller_cb_streak, 0U, memory_order_relaxed);
            atomic_store_explicit(&ctx->observed_cb_frames, inNumberFrames, memory_order_relaxed);
            atomic_store_explicit(&ctx->actual_hw_frames, inNumberFrames, memory_order_relaxed);
            uint32_t fixed = atomic_load_explicit(&ctx->device_fixed_latency_frames, memory_order_relaxed);
            uint32_t base_q = (ctx->period_frames < 64U) ? 64U : ctx->period_frames;
            uint32_t eff_q = compute_effective_queue_target(ctx, base_q);
            uint32_t new_lat = fixed + inNumberFrames + eff_q;
            uint32_t old_lat = atomic_load_explicit(&ctx->hw_latency_frames, memory_order_relaxed);
            if (new_lat != old_lat) {
                atomic_store_explicit(&ctx->hw_latency_frames, new_lat, memory_order_relaxed);
                atomic_fetch_add_explicit(&ctx->latency_epoch, 1U, memory_order_release);
            }
        } else if (inNumberFrames < prev_obs) {
            uint32_t streak = atomic_fetch_add_explicit(&ctx->smaller_cb_streak, 1U, memory_order_relaxed) + 1U;
            if (streak >= 32U) {
                atomic_store_explicit(&ctx->smaller_cb_streak, 0U, memory_order_relaxed);
                atomic_store_explicit(&ctx->observed_cb_frames, inNumberFrames, memory_order_relaxed);
                atomic_store_explicit(&ctx->actual_hw_frames, inNumberFrames, memory_order_relaxed);
            }
        } else {
            atomic_store_explicit(&ctx->smaller_cb_streak, 0U, memory_order_relaxed);
        }
    }

    float *outL = (float *)ioData->mBuffers[0].mData;
    float *outR = (ioData->mNumberBuffers > 1)
        ? (float *)ioData->mBuffers[1].mData
        : NULL;
    int interleaved = (ioData->mNumberBuffers == 1 && ioData->mBuffers[0].mNumberChannels == 2);

    uint32_t r = atomic_load_explicit(&ctx->read_pos, memory_order_relaxed);
    uint32_t w = atomic_load_explicit(&ctx->write_pos, memory_order_acquire);
    uint32_t avail = w - r;

    /* Sync reported output latency once the ring drains after a callback shrink (e.g. 4096 -> 64) so
       `hw_latency_frames` never under-reports while thousands of prefilled frames are still in the ring! */
    uint32_t cur_obs = atomic_load_explicit(&ctx->observed_cb_frames, memory_order_relaxed);
    uint32_t fixed_lat = atomic_load_explicit(&ctx->device_fixed_latency_frames, memory_order_relaxed);
    uint32_t base_q_lat = (ctx->period_frames < 64U) ? 64U : ctx->period_frames;
    uint32_t eff_q_lat = compute_effective_queue_target(ctx, base_q_lat);
    uint32_t post_avail = (avail > inNumberFrames) ? (avail - inNumberFrames) : 0U;
    uint32_t target_steady_lat = fixed_lat + cur_obs + eff_q_lat;
    uint32_t old_reported_lat = atomic_load_explicit(&ctx->hw_latency_frames, memory_order_relaxed);
    if (target_steady_lat < old_reported_lat && post_avail <= eff_q_lat + cur_obs) {
        atomic_store_explicit(&ctx->hw_latency_frames, target_steady_lat, memory_order_relaxed);
        atomic_fetch_add_explicit(&ctx->latency_epoch, 1U, memory_order_release);
    }

    for (UInt32 i = 0; i < inNumberFrames; i++) {
        float l = 0.0f;
        float rv = 0.0f;
        if (i < avail) {
            uint32_t idx = (r + i) & RING_MASK;
            l = ctx->ring_l[idx];
            rv = ctx->ring_r[idx];
        }
        if (interleaved) {
            outL[i * 2]     = l;
            outL[i * 2 + 1] = rv;
        } else {
            outL[i] = l;
            if (outR) outR[i] = rv;
        }
    }

    uint32_t consumed = (inNumberFrames < avail) ? inNumberFrames : avail;
    uint64_t cur_underruns = atomic_load_explicit(&ctx->underrun_frames, memory_order_relaxed);
    if (inNumberFrames > avail && atomic_load_explicit(&ctx->has_written, memory_order_relaxed)) {
        uint64_t deficit = (uint64_t)(inNumberFrames - avail);
        cur_underruns = atomic_fetch_add_explicit(&ctx->underrun_frames, deficit, memory_order_relaxed) + deficit;
    }

    atomic_store_explicit(&ctx->read_pos, r + consumed, memory_order_release);
    uint64_t slice_start_pos = atomic_fetch_add_explicit(&ctx->total_rendered_frames, inNumberFrames, memory_order_relaxed);

    /* Capture coherent (slice_start_pos, continuous_host_time_ns, underrun_frames) tuple matching
       CoreAudio's AudioTimeStamp and Wine's mach_continuous_time QPC clock domain. */
    uint64_t host_ticks = (inTimeStamp && (inTimeStamp->mFlags & kAudioTimeStampHostTimeValid))
        ? inTimeStamp->mHostTime
        : mach_absolute_time();
    uint64_t sleep_off = atomic_load_explicit(&ctx->sleep_offset_ticks, memory_order_acquire);
    uint64_t host_ns = host_ticks_to_ns(ctx, host_ticks + sleep_off);

    uint32_t seq = atomic_load_explicit(&ctx->clock_seq, memory_order_relaxed);
    atomic_store_explicit(&ctx->clock_seq, seq + 1U, memory_order_release);
    atomic_store_explicit(&ctx->clock_sample_pos, slice_start_pos, memory_order_relaxed);
    atomic_store_explicit(&ctx->clock_host_time_ns, host_ns, memory_order_relaxed);
    atomic_store_explicit(&ctx->clock_underrun_frames, cur_underruns, memory_order_relaxed);
    atomic_store_explicit(&ctx->clock_seq, seq + 2U, memory_order_release);

    /* Lock-free wakeup of the Win32 THREAD_PRIORITY_TIME_CRITICAL ASIO pump thread */
    if (ctx->cycle_sem) {
        dispatch_semaphore_signal(ctx->cycle_sem);
    }
    return noErr;
}

static uint32_t query_first_output_stream_latency(AudioDeviceID devID) {
    if (devID == kAudioObjectUnknown) return 0;
    AudioObjectPropertyAddress streamsAddr = {
        kAudioDevicePropertyStreams,
        kAudioDevicePropertyScopeOutput,
        kAudioObjectPropertyElementMain
    };
    UInt32 dataSize = 0;
    if (AudioObjectGetPropertyDataSize(devID, &streamsAddr, 0, NULL, &dataSize) != noErr ||
        dataSize < sizeof(AudioStreamID)) {
        return 0;
    }
    UInt32 count = dataSize / sizeof(AudioStreamID);
    AudioStreamID streams[16];
    if (count > 16) count = 16;
    dataSize = count * sizeof(AudioStreamID);
    if (AudioObjectGetPropertyData(devID, &streamsAddr, 0, NULL, &dataSize, streams) != noErr || count == 0) {
        return 0;
    }
    UInt32 streamLat = 0;
    UInt32 sz = sizeof(UInt32);
    AudioObjectPropertyAddress latAddr = {
        kAudioStreamPropertyLatency,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    if (AudioObjectGetPropertyData(streams[0], &latAddr, 0, NULL, &sz, &streamLat) == noErr) {
        return (uint32_t)streamLat;
    }
    return 0;
}

static uint32_t query_device_fixed_output_latency(AudioDeviceID devID) {
    if (devID == kAudioObjectUnknown) return 0;
    uint32_t total = 0;
    UInt32 devLat = 0, safety = 0;
    UInt32 sz = sizeof(UInt32);
    AudioObjectPropertyAddress addr = {
        kAudioDevicePropertyLatency,
        kAudioDevicePropertyScopeOutput,
        kAudioObjectPropertyElementMain
    };
    if (AudioObjectGetPropertyData(devID, &addr, 0, NULL, &sz, &devLat) == noErr) {
        total += (uint32_t)devLat;
    }
    addr.mSelector = kAudioDevicePropertySafetyOffset;
    sz = sizeof(UInt32);
    if (AudioObjectGetPropertyData(devID, &addr, 0, NULL, &sz, &safety) == noErr) {
        total += (uint32_t)safety;
    }
    /* Include Apple hardware/DSP stream latency (e.g. 690 frames on MacBook Pro Built-in Speakers, ~0 on wired jack) */
    total += query_first_output_stream_latency(devID);
    return total;
}

static AudioDeviceID refresh_default_device(coreaudio_asio_ctx_t *ctx) {
    AudioDeviceID devID = kAudioObjectUnknown;
    UInt32 devSize = sizeof(devID);
    AudioObjectPropertyAddress defAddr = {
        kAudioHardwarePropertyDefaultOutputDevice,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &defAddr, 0, NULL, &devSize, &devID) != noErr ||
        devID == kAudioObjectUnknown) {
        return kAudioObjectUnknown;
    }

    /* DJMAX_LAUNCHER_MANAGED_AUDIO. Only the launcher has the original
       values and a restore journal. ASIO never changes a shared device. */
    UInt32 frames = ctx->period_frames;
    AudioObjectPropertyAddress bufAddr = {
        kAudioDevicePropertyBufferFrameSize,
        kAudioDevicePropertyScopeOutput,
        kAudioObjectPropertyElementMain
    };
    /* Read back actual negotiated CoreAudio HAL buffer size instead of assuming request succeeded */
    UInt32 actual = frames;
    UInt32 actSz = sizeof(actual);
    if (AudioObjectGetPropertyData(devID, &bufAddr, 0, NULL, &actSz, &actual) != noErr || actual < 16U) {
        actual = frames;
    }

    atomic_store_explicit(&ctx->smaller_cb_streak, 0U, memory_order_relaxed);
    atomic_store_explicit(&ctx->actual_hw_frames, (uint32_t)actual, memory_order_relaxed);
    atomic_store_explicit(&ctx->observed_cb_frames, (uint32_t)actual, memory_order_relaxed);

    uint32_t fixed = query_device_fixed_output_latency(devID);
    atomic_store_explicit(&ctx->device_fixed_latency_frames, fixed, memory_order_relaxed);

    uint32_t queue_target = (ctx->period_frames < 64U) ? 64U : ctx->period_frames;
    if ((uint32_t)actual > queue_target) queue_target = (uint32_t)actual;

    uint32_t total_out_lat = fixed + (uint32_t)actual + queue_target;
    atomic_store_explicit(&ctx->hw_latency_frames, total_out_lat, memory_order_relaxed);
    atomic_fetch_add_explicit(&ctx->latency_epoch, 1U, memory_order_release);
    return devID;
}

static OSStatus default_output_device_changed_cb(AudioObjectID, UInt32,
                                                 const AudioObjectPropertyAddress *, void *);

static void watch_rate(AudioDeviceID device, void *token) {
    if (rate_device == device) return;
    if (rate_device != kAudioObjectUnknown)
        AudioObjectRemovePropertyListener(rate_device, &rate_address, default_output_device_changed_cb, token);
    rate_device = kAudioObjectUnknown;
    if (device != kAudioObjectUnknown &&
        AudioObjectAddPropertyListener(device, &rate_address, default_output_device_changed_cb, token) == noErr)
        rate_device = device;
}

static OSStatus default_output_device_changed_cb(
    AudioObjectID object, UInt32 count, const AudioObjectPropertyAddress *addresses, void *token
) {
    (void)object; (void)count; (void)addresses;
    if (!token || (uintptr_t)token != atomic_load(&active_listener)) return noErr;
    /* HAL can deliver a second notification during listener removal. A
       callback must never wait on the thread that is unregistering it. */
    atomic_store(&refresh_pending, 1);
    do {
        if (pthread_mutex_trylock(&notifications)) return noErr;
        if ((uintptr_t)token != atomic_load(&active_listener)) {
            pthread_mutex_unlock(&notifications);
            return noErr;
        }
        atomic_store(&refresh_pending, 0);
        refresh_sleep_offset(&g_ctx);
        AudioDeviceID device = refresh_default_device(&g_ctx);
        if (device != rate_device) {
            watch_rate(device, token);
            refresh_default_device(&g_ctx);
        }
        pthread_mutex_unlock(&notifications);
    } while (atomic_load(&refresh_pending));
    return noErr;
}

static void dispose_context(void) {
    if (g_ctx.audio_unit) {
        AudioComponentInstanceDispose(g_ctx.audio_unit);
        g_ctx.audio_unit = NULL;
    }
    if (g_ctx.cycle_sem) {
        dispatch_release(g_ctx.cycle_sem);
        g_ctx.cycle_sem = NULL;
    }
}

static NTSTATUS open_locked(struct maccoreasio_open_params *p) {
    if (g_initialized) {
        p->status = -5; /* another COM object owns the single output stream */
        return STATUS_UNSUCCESSFUL;
    }

    memset(&g_ctx, 0, sizeof(g_ctx));

    mach_timebase_info_data_t tb = { 1, 1 };
    mach_timebase_info(&tb);
    g_ctx.tb_numer = tb.numer ? tb.numer : 1U;
    g_ctx.tb_denom = tb.denom ? tb.denom : 1U;
    refresh_sleep_offset(&g_ctx);

    uint32_t target_frames = p->preferred_frames ? p->preferred_frames : 64;
    const char *env_frames = getenv("DJMAX_AUDIO_PERIOD_FRAMES");
    if (env_frames && atoi(env_frames) >= 16 && atoi(env_frames) <= 512) {
        /* If host requested default/0, honor DJMAX_AUDIO_PERIOD_FRAMES */
        if (p->preferred_frames == 0) {
            target_frames = (uint32_t)atoi(env_frames);
        }
    }
    if (target_frames < 16) target_frames = 32;
    if (target_frames > MACCOREASIO_MAX_FRAMES) target_frames = MACCOREASIO_MAX_FRAMES;

    g_ctx.sample_rate = (p->sample_rate > 0.0) ? p->sample_rate : MACCOREASIO_DEFAULT_SR;
    g_ctx.period_frames = target_frames;
    g_ctx.cycle_sem = dispatch_semaphore_create(0);
    if (!g_ctx.cycle_sem) { p->status = -6; return STATUS_UNSUCCESSFUL; }

    AudioComponentDescription desc = {
        .componentType = kAudioUnitType_Output,
        .componentSubType = kAudioUnitSubType_DefaultOutput,
        .componentManufacturer = kAudioUnitManufacturer_Apple,
        .componentFlags = 0,
        .componentFlagsMask = 0
    };

    AudioComponent comp = AudioComponentFindNext(NULL, &desc);
    if (!comp) { p->status = -1; goto failed; }
    if (AudioComponentInstanceNew(comp, &g_ctx.audio_unit) != noErr) {
        p->status = -2;
        goto failed;
    }

    AudioStreamBasicDescription asbd = {
        .mSampleRate = g_ctx.sample_rate,
        .mFormatID = kAudioFormatLinearPCM,
        .mFormatFlags = kAudioFormatFlagsNativeFloatPacked | kAudioFormatFlagIsNonInterleaved,
        .mBytesPerPacket = sizeof(float),
        .mFramesPerPacket = 1,
        .mBytesPerFrame = sizeof(float),
        .mChannelsPerFrame = 2,
        .mBitsPerChannel = 32,
        .mReserved = 0
    };
    if (AudioUnitSetProperty(
            g_ctx.audio_unit,
            kAudioUnitProperty_StreamFormat,
            kAudioUnitScope_Input,
            0,
            &asbd,
            sizeof(asbd)) != noErr) {
        p->status = -3;
        goto failed;
    }

    AURenderCallbackStruct cb = {
        .inputProc = maccoreasio_render_cb,
        .inputProcRefCon = &g_ctx
    };
    if (AudioUnitSetProperty(
        g_ctx.audio_unit,
        kAudioUnitProperty_SetRenderCallback,
        kAudioUnitScope_Input,
        0,
        &cb,
        sizeof(cb)) != noErr) {
        p->status = -7;
        goto failed;
    }

    UInt32 maxFrames = 4096;
    if (AudioUnitSetProperty(
        g_ctx.audio_unit,
        kAudioUnitProperty_MaximumFramesPerSlice,
        kAudioUnitScope_Global,
        0,
        &maxFrames,
        sizeof(maxFrames)) != noErr) {
        p->status = -8;
        goto failed;
    }

    if (AudioUnitInitialize(g_ctx.audio_unit) != noErr) {
        p->status = -4;
        goto failed;
    }

    void *token = (void *)++generation;
    pthread_mutex_lock(&notifications);
    if (AudioObjectAddPropertyListener(kAudioObjectSystemObject, &default_address,
                                       default_output_device_changed_cb, token) == noErr)
        g_ctx.device_listener_installed = 1;
    watch_rate(refresh_default_device(&g_ctx), token);
    atomic_store(&active_listener, generation);
    refresh_default_device(&g_ctx);
    p->actual_frames = atomic_load_explicit(&g_ctx.actual_hw_frames, memory_order_relaxed);
    p->input_latency_frames = g_ctx.period_frames;
    p->output_latency_frames = atomic_load_explicit(&g_ctx.hw_latency_frames, memory_order_relaxed);
    p->status = 0;
    g_initialized = 1;
    pthread_mutex_unlock(&notifications);
    if (atomic_load(&refresh_pending)) default_output_device_changed_cb(0, 0, NULL, token);
    return STATUS_SUCCESS;
failed:
    dispose_context();
    return STATUS_UNSUCCESSFUL;
}

static NTSTATUS unix_open(void *args) {
    if (!args) return STATUS_UNSUCCESSFUL;
    pthread_mutex_lock(&lifecycle);
    NTSTATUS result = open_locked(args);
    pthread_mutex_unlock(&lifecycle);
    return result;
}

static NTSTATUS unix_stop(void *args) {
    (void)args;
    if (!g_initialized) return STATUS_SUCCESS;
    atomic_store_explicit(&g_ctx.running, 0, memory_order_release);
    AudioOutputUnitStop(g_ctx.audio_unit);
    /* Reset ring & counters after HAL stops so the next start() can cleanly pre-fill before AudioOutputUnitStart */
    atomic_store_explicit(&g_ctx.smaller_cb_streak, 0U, memory_order_relaxed);
    atomic_store_explicit(&g_ctx.write_pos, 0, memory_order_relaxed);
    atomic_store_explicit(&g_ctx.read_pos, 0, memory_order_relaxed);
    atomic_store_explicit(&g_ctx.total_rendered_frames, 0, memory_order_relaxed);
    atomic_store_explicit(&g_ctx.underrun_frames, 0, memory_order_relaxed);
    atomic_store_explicit(&g_ctx.has_written, 0, memory_order_relaxed);
    atomic_store_explicit(&g_ctx.clock_sample_pos, 0, memory_order_relaxed);
    atomic_store_explicit(&g_ctx.clock_host_time_ns, 0, memory_order_relaxed);
    atomic_store_explicit(&g_ctx.clock_underrun_frames, 0, memory_order_relaxed);
    atomic_store_explicit(&g_ctx.clock_seq, 0, memory_order_release);
    if (g_ctx.cycle_sem) {
        dispatch_semaphore_signal(g_ctx.cycle_sem);
    }
    return STATUS_SUCCESS;
}

static NTSTATUS unix_close(void *args) {
    (void)args;
    pthread_mutex_lock(&lifecycle);
    if (g_initialized) {
        void *token = (void *)atomic_exchange(&active_listener, 0);
        /* Drain an in-flight refresh, without holding its lock during removal.
           Delayed notifications carry the old token and cannot access a reopen. */
        pthread_mutex_lock(&notifications);
        pthread_mutex_unlock(&notifications);
        if (g_ctx.device_listener_installed) {
            AudioObjectRemovePropertyListener(kAudioObjectSystemObject, &default_address,
                                              default_output_device_changed_cb, token);
            g_ctx.device_listener_installed = 0;
        }
        watch_rate(kAudioObjectUnknown, token);
        unix_stop(NULL);
        g_initialized = 0;
        AudioUnitUninitialize(g_ctx.audio_unit);
        dispose_context();
    }
    pthread_mutex_unlock(&lifecycle);
    return STATUS_SUCCESS;
}

static NTSTATUS unix_start(void *args) {
    (void)args;
    if (!g_initialized) return STATUS_UNSUCCESSFUL;
    /* Preserve any blocks already pre-filled into the ring by asio_pump_thread_proc before HAL starts
       (per Steinberg ASIO 2.3 spec: prevents startup silence frames from offsetting initial sync). */
    atomic_store_explicit(&g_ctx.read_pos, 0, memory_order_relaxed);
    atomic_store_explicit(&g_ctx.total_rendered_frames, 0, memory_order_relaxed);
    atomic_store_explicit(&g_ctx.underrun_frames, 0, memory_order_relaxed);
    atomic_store_explicit(&g_ctx.clock_sample_pos, 0, memory_order_relaxed);
    atomic_store_explicit(&g_ctx.clock_host_time_ns, 0, memory_order_relaxed);
    atomic_store_explicit(&g_ctx.clock_underrun_frames, 0, memory_order_relaxed);
    atomic_store_explicit(&g_ctx.clock_seq, 0, memory_order_release);
    refresh_sleep_offset(&g_ctx);
    atomic_store_explicit(&g_ctx.running, 1, memory_order_release);
    if (AudioOutputUnitStart(g_ctx.audio_unit) != noErr) {
        atomic_store_explicit(&g_ctx.running, 0, memory_order_release);
        atomic_store_explicit(&g_ctx.write_pos, 0, memory_order_relaxed);
        atomic_store_explicit(&g_ctx.has_written, 0, memory_order_relaxed);
        return STATUS_UNSUCCESSFUL;
    }
    return STATUS_SUCCESS;
}

static NTSTATUS unix_write_int32(void *args) {
    struct maccoreasio_write_params *p = (struct maccoreasio_write_params *)args;
    if (!g_initialized || !p) return STATUS_UNSUCCESSFUL;

    uint32_t w = atomic_load_explicit(&g_ctx.write_pos, memory_order_relaxed);
    uint32_t r = atomic_load_explicit(&g_ctx.read_pos, memory_order_acquire);
    uint32_t free_space = RING_CAPACITY_FRAMES - (w - r);
    /* Require atomic whole-block write; reject partial writes instead of silently dropping tail frames */
    if (p->frame_count > free_space) {
        p->out_sample_pos = atomic_load_explicit(&g_ctx.total_rendered_frames, memory_order_relaxed);
        return STATUS_UNSUCCESSFUL;
    }

    for (uint32_t i = 0; i < p->frame_count; i++) {
        uint32_t idx = (w + i) & RING_MASK;
        g_ctx.ring_l[idx] = p->left_i32  ? ((float)p->left_i32[i]  * I32_TO_F32_SCALE) : 0.0f;
        g_ctx.ring_r[idx] = p->right_i32 ? ((float)p->right_i32[i] * I32_TO_F32_SCALE) : 0.0f;
    }
    atomic_store_explicit(&g_ctx.write_pos, w + p->frame_count, memory_order_release);
    atomic_store_explicit(&g_ctx.has_written, 1, memory_order_relaxed);
    p->out_sample_pos = atomic_load_explicit(&g_ctx.total_rendered_frames, memory_order_relaxed);
    return STATUS_SUCCESS;
}

static NTSTATUS unix_wait_cycle(void *args) {
    struct maccoreasio_wait_params *p = (struct maccoreasio_wait_params *)args;
    if (!g_initialized || !p) return STATUS_UNSUCCESSFUL;

    static _Thread_local int pump_qos_applied = 0;
    if (!pump_qos_applied) {
        pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0);
        pump_qos_applied = 1;
    }

    uint32_t timeout_ms = p->timeout_ms ? p->timeout_ms : 25;
    while (atomic_load_explicit(&g_ctx.running, memory_order_acquire)) {
        uint32_t w = atomic_load_explicit(&g_ctx.write_pos, memory_order_relaxed);
        uint32_t r = atomic_load_explicit(&g_ctx.read_pos, memory_order_acquire);
        uint32_t effective_target = compute_effective_queue_target(&g_ctx, p->target_fill_frames);
        if ((w - r) <= effective_target) {
            break;
        }
        dispatch_time_t dl = dispatch_time(DISPATCH_TIME_NOW, (int64_t)timeout_ms * 1000000LL);
        if (dispatch_semaphore_wait(g_ctx.cycle_sem, dl) != 0) {
            /* Do NOT break and over-pump the ring buffer during transient CoreAudio pauses (e.g. earphone hot-plug);
               loop back so `running == 0` still exits cleanly within timeout_ms without desyncing FMOD's clock. */
            continue;
        }
    }

    /* Keep absolute->continuous sleep offset fresh on non-RT pump thread so sleep/wake never desyncs mHostTime */
    refresh_sleep_offset(&g_ctx);
    read_coherent_clock(&g_ctx, &p->out_sample_pos, &p->out_host_time_ns, &p->out_underrun_frames);
    p->out_output_latency_frames = atomic_load_explicit(&g_ctx.hw_latency_frames, memory_order_relaxed);
    p->out_actual_hw_frames = atomic_load_explicit(&g_ctx.observed_cb_frames, memory_order_relaxed);
    p->out_latency_epoch = atomic_load_explicit(&g_ctx.latency_epoch, memory_order_acquire);
    p->still_running = atomic_load_explicit(&g_ctx.running, memory_order_acquire);
    return STATUS_SUCCESS;
}

static NTSTATUS unix_get_position(void *args) {
    struct maccoreasio_pos_params *p = (struct maccoreasio_pos_params *)args;
    if (!p) return STATUS_UNSUCCESSFUL;
    /* Keep absolute->continuous sleep offset fresh on non-RT pump thread so sleep/wake never desyncs mHostTime */
    refresh_sleep_offset(&g_ctx);
    read_coherent_clock(&g_ctx, &p->out_sample_pos, &p->out_host_time_ns, &p->out_underrun_frames);
    p->out_output_latency_frames = atomic_load_explicit(&g_ctx.hw_latency_frames, memory_order_relaxed);
    p->out_actual_hw_frames = atomic_load_explicit(&g_ctx.observed_cb_frames, memory_order_relaxed);
    p->out_latency_epoch = atomic_load_explicit(&g_ctx.latency_epoch, memory_order_acquire);
    return STATUS_SUCCESS;
}

/* Exported Wine Unix Call Dispatch Table */
__attribute__((visibility("default")))
const unixlib_entry_t __wine_unix_call_funcs[] = {
    unix_open,         /* unix_asio_open */
    unix_close,        /* unix_asio_close */
    unix_start,        /* unix_asio_start */
    unix_stop,         /* unix_asio_stop */
    unix_write_int32,  /* unix_asio_write_int32 */
    unix_wait_cycle,   /* unix_asio_wait_cycle */
    unix_get_position, /* unix_asio_get_position */
};

#endif /* __APPLE__ */
