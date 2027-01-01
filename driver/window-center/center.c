// One-shot move in the game's Wine desktop. macOS measures the visible frame;
// Wine's GetWindowRect includes different decorations, so apply only the delta.
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <tlhelp32.h>
#include <stdlib.h>
#include <wchar.h>

static DWORD game_pid(void) {
    HANDLE snap = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
    if (snap == INVALID_HANDLE_VALUE) return 0;
    PROCESSENTRY32W entry = { .dwSize = sizeof(entry) };
    DWORD pid = 0;
    if (Process32FirstW(snap, &entry)) {
        do {
            if (lstrcmpiW(entry.szExeFile, L"DJMAX RESPECT V.exe") != 0) continue;
            if (pid) { pid = 0; break; }  // Ambiguous game instance.
            pid = entry.th32ProcessID;
        } while (Process32NextW(snap, &entry));
    }
    CloseHandle(snap);
    return pid;
}

struct search { DWORD pid; HWND window; BOOL unitySeen; };

static BOOL CALLBACK find_window(HWND window, LPARAM value) {
    struct search *s = (struct search *)value;
    DWORD pid;
    WCHAR cls[64];
    if (!GetWindowThreadProcessId(window, &pid) || pid != s->pid ||
        GetWindow(window, GW_OWNER) || !IsWindowVisible(window) ||
        !GetClassNameW(window, cls, 64) || lstrcmpW(cls, L"UnityWndClass")) return TRUE;
    WCHAR title[256];
    if (GetWindowTextW(window, title, 256) > 0 && wcsstr(_wcslwr(title), L"splash")) return TRUE;
    s->unitySeen = TRUE;
    if (IsIconic(window) || IsZoomed(window) ||
        (GetWindowLongW(window, GWL_STYLE) & WS_CAPTION) != WS_CAPTION) return TRUE;
    if (s->window) { s->window = NULL; return FALSE; }
    s->window = window;
    return TRUE;
}

int main(int argc, char **argv) {
    if (argc != 3) return 1;
    long delta[2];
    for (int i = 0; i < 2; ++i) {
        char *end;
        delta[i] = strtol(argv[i+1], &end, 10);
        if (end == argv[i+1] || *end || delta[i] < -32767 || delta[i] > 32767) return 1;
    }

    SetProcessDPIAware();
    struct search s = { .pid = game_pid() };
    if (!s.pid || !EnumWindows(find_window, (LPARAM)&s)) return 2;
    // Only status 4 permits another attempt. No Unity window has appeared yet.
    if (!s.window) return s.unitySeen ? 2 : 4;
    if (delta[0] == 0 && delta[1] == 0) return 0;
    RECT rect;
    DWORD pid;
    if (!GetWindowRect(s.window, &rect) || !GetWindowThreadProcessId(s.window, &pid) ||
        pid != s.pid || (GetAsyncKeyState(VK_LBUTTON) & 0x8000)) return 2;
    return SetWindowPos(s.window, NULL, rect.left + delta[0], rect.top + delta[1], 0, 0,
        SWP_NOSIZE | SWP_NOZORDER | SWP_NOOWNERZORDER | SWP_NOACTIVATE | SWP_ASYNCWINDOWPOS) ? 0 : 3;
}
