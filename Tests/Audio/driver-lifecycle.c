/* Compile the actual Unix driver with deterministic HAL stubs. No audio device is opened. */
#include <AudioToolbox/AudioToolbox.h>
#include <CoreAudio/CoreAudio.h>
#include <dispatch/dispatch.h>
#include <assert.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>

static int failure, created, released, instances, disposed;
static _Atomic int reads;
static _Atomic UInt32 latency;
static dispatch_semaphore_t make_sem(void) {
    if (failure == 6) return NULL;
    created++;
    return dispatch_semaphore_create(0);
}
static void release_sem(dispatch_semaphore_t s) {
    released++;
    dispatch_release(s);
}

static int read_device(const AudioObjectPropertyAddress *a, void *output) {
    reads++;
    switch (a->mSelector) {
    case kAudioHardwarePropertyDefaultOutputDevice: *(UInt32 *)output = 51; return noErr;
    case kAudioDevicePropertyBufferFrameSize: *(UInt32 *)output = 64; return noErr;
    case kAudioDevicePropertyLatency: *(UInt32 *)output = latency; return noErr;
    default: return -1;
    }
}

static int set_unit(AudioUnitPropertyID property) {
    assert(property != kAudioDevicePropertyBufferFrameSize);
    if (property == kAudioUnitProperty_StreamFormat && failure == 3) return -1;
    if (property == kAudioUnitProperty_SetRenderCallback && failure == 7) return -1;
    if (property == kAudioUnitProperty_MaximumFramesPerSlice && failure == 8) return -1;
    return noErr;
}

#undef dispatch_release
#define dispatch_semaphore_create(n) make_sem()
#define dispatch_release(s) release_sem(s)
#define AudioObjectGetPropertyData(dev,a,b,c,d,v) read_device(a,v)
#define AudioObjectGetPropertyDataSize(...) (-1)
#define AudioObjectSetPropertyData(...) (abort(), -1)
#define AudioObjectAddPropertyListener(...) 0
#define AudioObjectRemovePropertyListener(...) ((void)0)
#define AudioComponentFindNext(...) ((AudioComponent)(uintptr_t)(failure != 1))
#define AudioComponentInstanceNew(comp,out) ((failure == 2) ? -1 : (instances++, *(out)=(AudioComponentInstance)(uintptr_t)77,0))
#define AudioUnitSetProperty(unit,id,...) set_unit(id)
#define AudioUnitInitialize(...) ((failure == 4) ? -1 : 0)
#define AudioUnitUninitialize(...) ((void)0)
#define AudioComponentInstanceDispose(...) ((void)disposed++)
#define AudioOutputUnitStop(...) ((void)0)
#define AudioOutputUnitStart(...) 0
#include "../../driver/maccoreasio/unix_coreaudio.c"

static void *notify(void *token) {
    for (int i = 0; i < 1000; i++) default_output_device_changed_cb(0, 0, NULL, token);
    return NULL;
}

int main(void) {
    struct maccoreasio_open_params a = {.sample_rate = 48000, .preferred_frames = 64};
    struct maccoreasio_open_params b = {.sample_rate = 48000, .preferred_frames = 128};
    for (failure = 1; failure <= 8; failure++) {
        if (failure == 5) continue;
        assert(unix_open(&a) && a.status == -failure);
        assert(!g_ctx.audio_unit && !g_ctx.cycle_sem && !g_initialized);
        assert(created == released && instances == disposed);
    }
    failure = 0;
    assert(!unix_open(&a) && a.actual_frames == 64);
    assert(unix_open(&b) && b.status == -5 && g_ctx.period_frames == 64);
    assert(!unix_start(NULL));
    latency = 37;
    default_output_device_changed_cb(0, 0, NULL, (void *)generation);
    assert(g_ctx.device_fixed_latency_frames == 37);
    int32_t samples[64] = {1 << 30};
    float out[128];
    AudioBufferList list = {1, {{2, sizeof(out), out}}};
    struct maccoreasio_write_params wr = {.left_i32=samples, .right_i32=samples, .frame_count=64};
    for (int i = 0; i < 10000; i++) {
        assert(!unix_write_int32(&wr));
        assert(!maccoreasio_render_cb(&g_ctx, NULL, NULL, 0, 64, &list));
        assert(out[0] == 0.5f && out[1] == 0.5f && out[127] == 0);
    }
    assert(g_ctx.total_rendered_frames == 640000 && !g_ctx.underrun_frames);
    for (int i = 0; i < 100; i++) {
        pthread_t thread;
        void *old = (void *)generation;
        assert(!pthread_create(&thread, NULL, notify, old));
        assert(!unix_close(NULL));
        assert(!unix_open(&a));
        int before = reads;
        assert(!pthread_join(thread, NULL));
        notify(old);
        assert(before == reads);
    }
    assert(!unix_close(NULL) && !unix_close(NULL));
    assert(created == released && instances == disposed);
    puts("PASS: 7 failures, exclusive open, 10000 x 64 frames, 100 close/reopen rounds, stale events, cleanup");
}
