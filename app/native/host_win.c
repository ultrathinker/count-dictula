/* Windows implementation of host.h: Win32 for the tray, shortcut and clipboard, WASAPI for sound in. */
#define COBJMACROS
#include "host.h"

#include <windows.h>

#include <audioclient.h>
#include <mmdeviceapi.h>
#include <wincodec.h>
#include <mmsystem.h>
#include <shellapi.h>
#include <shlobj.h>
#include <stdlib.h>
#include <string.h>
#include <wchar.h>
#include <wtsapi32.h>

static const GUID DICTULA_CLSID_MMDeviceEnumerator = {0xBCDE0395, 0xE52F, 0x467C, {0x8E, 0x3D, 0xC4, 0x57, 0x92, 0x91, 0x69, 0x2E}};
static const GUID DICTULA_IID_IMMDeviceEnumerator = {0xA95664D2, 0x9614, 0x4F35, {0xA7, 0x46, 0xDE, 0x8D, 0xB6, 0x36, 0x17, 0xE6}};
static const GUID DICTULA_IID_IAudioClient = {0x1CB9AD4C, 0xDBFA, 0x4C32, {0xB1, 0x78, 0xC2, 0xF5, 0x68, 0xA7, 0x03, 0xB2}};
static const GUID DICTULA_IID_IAudioCaptureClient = {0xC8ADBD64, 0xE71E, 0x48A0, {0xA4, 0xDE, 0x18, 0x5C, 0x39, 0x5C, 0xD3, 0x17}};
static const GUID DICTULA_FOLDERID_LocalAppData = {0xF1B32785, 0x6FBA, 0x4FCF, {0x9D, 0x55, 0x7B, 0x8E, 0x7F, 0x15, 0x70, 0x91}};
static const GUID DICTULA_FOLDERID_RoamingAppData = {0x3EB685DB, 0x65F9, 0x4CF6, {0xA0, 0x3A, 0xE3, 0xEF, 0x65, 0x72, 0x9F, 0x3D}};
static const GUID DICTULA_CLSID_WICImagingFactory = {0xCACAF262, 0x9370, 0x4615, {0xA1, 0x3B, 0x9F, 0x55, 0x39, 0xDA, 0x4C, 0x0A}};
static const GUID DICTULA_IID_IWICImagingFactory = {0xEC5EC8A9, 0xC395, 0x4314, {0x9C, 0x77, 0x54, 0xD7, 0xA9, 0x35, 0xFF, 0x70}};
static const GUID DICTULA_WIC_PRGBA = {0x3CC4A650, 0xA527, 0x4D37, {0xA9, 0x16, 0x31, 0x42, 0xC7, 0xEB, 0xED, 0xBA}};
static const GUID DICTULA_WIC_RGBA = {0xF5C7AD2D, 0x6A8D, 0x43DD, {0xA7, 0xA8, 0xA2, 0x99, 0x35, 0x26, 0x1A, 0xE9}};
static const PROPERTYKEY DICTULA_PKEY_FriendlyName = {{0xA45C254E, 0xDF1C, 0x4EFD, {0x80, 0x20, 0x67, 0xD1, 0x46, 0xA8, 0x50, 0xE0}}, 14};

#define APP_NAME L"Count Dictula"
#define HOST_CLASS L"CountDictulaHost"
#define RUN_KEY L"Software\\Microsoft\\Windows\\CurrentVersion\\Run"

enum { WM_TRAY = WM_APP + 1, WM_TRAY_STATE = WM_APP + 2, WM_SHOW_SETTINGS = WM_APP + 3, WM_MOUSE_HOOK = WM_APP + 4, WM_LET_GO = WM_APP + 5, WM_HOOKS = WM_APP + 6 };
enum { MENU_TOGGLE = 1, MENU_SETTINGS = 2, MENU_QUIT = 3 };

/* Marks the keys we send ourselves, so the keyboard hook leaves them alone. */
#define OWN_INPUT ((ULONG_PTR)0xD1C701A)

/* ---- small queues ------------------------------------------------------------------------- */

#define QUEUE 64u
typedef struct {
    CRITICAL_SECTION lock;
    uint32_t items[QUEUE];
    uint32_t head, count;
} Queue;

static Queue g_events, g_ui_events;
static HANDLE g_event_ready;
static DWORD g_ui_thread, g_keys_thread;
static HANDLE g_host_handle, g_keys_handle, g_single;
static HWND g_host_window;
static volatile LONG g_tray_state;

static void queue_push(Queue *q, uint32_t item) {
    EnterCriticalSection(&q->lock);
    if (q->count < QUEUE) q->items[(q->head + q->count++) % QUEUE] = item;
    LeaveCriticalSection(&q->lock);
}

static uint32_t queue_pop(Queue *q) {
    uint32_t item = 0;
    EnterCriticalSection(&q->lock);
    if (q->count > 0) {
        item = q->items[q->head];
        q->head = (q->head + 1u) % QUEUE;
        q->count--;
    }
    LeaveCriticalSection(&q->lock);
    return item;
}

static void send_event(uint32_t event) {
    queue_push(&g_events, event);
    SetEvent(g_event_ready);
}

void dictula_ui_wake(void) {
    if (g_ui_thread) PostThreadMessageW(g_ui_thread, WM_NULL, 0, 0);
}

void dictula_smooth(int32_t on) {
    if (on) timeBeginPeriod(1);
    else timeEndPeriod(1);
}

static void send_ui_event(uint32_t event) {
    queue_push(&g_ui_events, event);
    dictula_ui_wake();
}

void dictula_event_wake(void) { send_event(DICTULA_EV_WAKE); }
void dictula_cancel(void) { send_event(DICTULA_EV_CANCEL); }
void dictula_write(void) { send_event(DICTULA_EV_WRITE); }
uint32_t dictula_ui_event(void) { return queue_pop(&g_ui_events); }

uint32_t dictula_event_wait(uint32_t timeout_ms) {
    uint32_t event = queue_pop(&g_events);
    if (event != DICTULA_EV_NONE || timeout_ms == 0) return event;
    WaitForSingleObject(g_event_ready, timeout_ms);
    return queue_pop(&g_events);
}

/* ---- text --------------------------------------------------------------------------------- */

static size_t to_utf8(const wchar_t *text, uint8_t *out, size_t cap) {
    int need = WideCharToMultiByte(CP_UTF8, 0, text, -1, NULL, 0, NULL, NULL);
    if (need <= 1 || cap > INT32_MAX) return 0;
    char *copy = malloc((size_t)need);
    if (!copy) return 0;
    WideCharToMultiByte(CP_UTF8, 0, text, -1, copy, need, NULL, NULL);
    size_t len = (size_t)need - 1u;
    if (len > cap) {
        len = cap;
        while (len > 0 && ((uint8_t)copy[len] & 0xC0u) == 0x80u) len--; /* never split a character */
    }
    memcpy(out, copy, len);
    free(copy);
    return len;
}

/* NUL-terminated copy; the caller frees it. */
static wchar_t *to_wide(const uint8_t *text, size_t len) {
    if (len > INT32_MAX - 1) return NULL;
    int need = len ? MultiByteToWideChar(CP_UTF8, 0, (const char *)text, (int)len, NULL, 0) : 0;
    wchar_t *out = calloc((size_t)need + 1u, sizeof *out);
    if (out && need) MultiByteToWideChar(CP_UTF8, 0, (const char *)text, (int)len, out, need);
    return out;
}

/* ---- shortcut ----------------------------------------------------------------------------- */

static volatile LONG g_shortcut, g_hold_key, g_recording, g_recorded, g_cancel_on;
static bool g_shortcut_down, g_escape_down, g_return_down, g_hold_down, g_hold_sent;
static DWORD g_recorded_key; /* ended the recording of a shortcut, and is still down */
static HHOOK g_hook, g_mouse_hook;
static volatile LONG g_mouse_button, g_enter_button;
static LONG g_enter_held; /* the button that went down for it, whatever is chosen when it comes up */
static bool g_mouse_down;

static bool key_down(int vk) { return (GetAsyncKeyState(vk) & 0x8000) != 0; }

static uint32_t modifiers_now(void) {
    uint32_t mods = 0;
    if (key_down(VK_CONTROL)) mods |= DICTULA_MOD_CTRL;
    if (key_down(VK_SHIFT)) mods |= DICTULA_MOD_SHIFT;
    if (key_down(VK_MENU)) mods |= DICTULA_MOD_ALT;
    if (key_down(VK_LWIN) || key_down(VK_RWIN)) mods |= DICTULA_MOD_WIN;
    return mods;
}

static bool is_modifier(DWORD vk) {
    switch (vk) {
        case VK_CONTROL: case VK_LCONTROL: case VK_RCONTROL:
        case VK_SHIFT: case VK_LSHIFT: case VK_RSHIFT:
        case VK_MENU: case VK_LMENU: case VK_RMENU:
        case VK_LWIN: case VK_RWIN:
            return true;
        default:
            return false;
    }
}

/* The modifiers that are down because this key is. Many layouts press Ctrl together with the right Alt. */
static uint32_t modifiers_of(DWORD vk) {
    return vk == VK_RCONTROL ? DICTULA_MOD_CTRL : vk == VK_RMENU ? DICTULA_MOD_ALT | DICTULA_MOD_CTRL : 0;
}

/* Keys that type something need a modifier, or the shortcut would eat ordinary typing. */
static bool works_alone(DWORD vk) {
    return (vk >= VK_F1 && vk <= VK_F24) || vk == VK_PAUSE || vk == VK_SCROLL || vk == VK_INSERT ||
           vk == VK_APPS || (vk >= VK_BROWSER_BACK && vk <= VK_LAUNCH_APP2);
}

static void send_key(INPUT *input, WORD vk, bool up);
enum { UNASSIGNED = 0xE8 }; /* a key that no keyboard has */

/* A window opens its menu when Alt is pressed and released alone; an unused key in between stops that. */
static void tap_nothing(void) {
    INPUT keys[2];
    send_key(&keys[0], UNASSIGNED, false);
    send_key(&keys[1], UNASSIGNED, true);
    SendInput(2, keys, sizeof *keys);
}

static LRESULT CALLBACK on_key(int code, WPARAM wp, LPARAM lp) {
    if (code != HC_ACTION) return CallNextHookEx(g_hook, code, wp, lp);
    const KBDLLHOOKSTRUCT *key = (const KBDLLHOOKSTRUCT *)lp;
    if (key->dwExtraInfo == OWN_INPUT) return CallNextHookEx(g_hook, code, wp, lp);
    bool down = wp == WM_KEYDOWN || wp == WM_SYSKEYDOWN;
    DWORD vk = key->vkCode;

    if (g_recording) {
        if (is_modifier(vk)) return CallNextHookEx(g_hook, code, wp, lp);
        if (down) {
            uint32_t mods = modifiers_now();
            if (vk == VK_ESCAPE && mods == 0) {
                InterlockedExchange(&g_recorded, 0);
            } else if (mods == 0 && !works_alone(vk)) {
                return 1;
            } else {
                InterlockedExchange(&g_recorded, (LONG)(mods << 16 | (vk & 0xFFFFu)));
            }
            InterlockedExchange(&g_recording, 0);
            g_recorded_key = vk;
            send_ui_event(DICTULA_UI_SHORTCUT);
        }
        return 1;
    }

    if (vk == g_recorded_key) { /* its release belongs to the recording, not to dictation */
        if (!down) g_recorded_key = 0;
        return 1;
    }

    /* Enter while listening. With other modifiers than those of the hold key it means something else. */
    if (vk == VK_RETURN && ((g_cancel_on && !(modifiers_now() & ~modifiers_of((DWORD)g_hold_key))) || g_return_down)) {
        if (down && !g_return_down) send_event(DICTULA_EV_WRITE);
        g_return_down = down;
        return 1;
    }

    DWORD hold = (DWORD)g_hold_key;
    if (hold != 0 && vk == hold) {
        if (down && !g_hold_down) {
            g_hold_down = true;
            g_hold_sent = (modifiers_now() & ~modifiers_of(vk)) == 0;
            if (g_hold_sent) send_event(DICTULA_EV_HOLD_DOWN);
        } else if (!down && g_hold_down) {
            g_hold_down = false;
            if (g_hold_sent) send_event(DICTULA_EV_HOLD_UP);
            if (g_hold_sent && vk == VK_RMENU) tap_nothing();
            g_hold_sent = false;
        }
        return is_modifier(vk) ? CallNextHookEx(g_hook, code, wp, lp) : 1;
    }
    if (down && g_hold_sent && !is_modifier(vk) && vk != VK_ESCAPE) send_event(DICTULA_EV_HOLD_COMBO);

    uint32_t shortcut = (uint32_t)g_shortcut;
    if (shortcut != 0 && vk == (shortcut & 0xFFFFu)) {
        if (!down && g_shortcut_down) {
            g_shortcut_down = false;
            return 1;
        }
        if (down && g_shortcut_down) return 1; /* auto-repeat */
        if (down && modifiers_now() == shortcut >> 16) {
            g_shortcut_down = true;
            send_event(DICTULA_EV_TOGGLE);
            return 1;
        }
    }
    if (vk == VK_ESCAPE && (g_cancel_on || g_escape_down)) {
        if (down && !g_escape_down) send_event(DICTULA_EV_CANCEL);
        g_escape_down = down;
        return 1;
    }
    return CallNextHookEx(g_hook, code, wp, lp);
}

static LRESULT CALLBACK on_mouse(int code, WPARAM wp, LPARAM lp) {
    if (code != HC_ACTION || wp == WM_MOUSEMOVE) return CallNextHookEx(g_mouse_hook, code, wp, lp);
    bool down = wp == WM_XBUTTONDOWN || wp == WM_MBUTTONDOWN;
    bool up = wp == WM_XBUTTONUP || wp == WM_MBUTTONUP;
    if (down || up) {
        LONG button = VK_MBUTTON;
        if (wp == WM_XBUTTONDOWN || wp == WM_XBUTTONUP) {
            button = HIWORD(((const MSLLHOOKSTRUCT *)lp)->mouseData) == XBUTTON1 ? VK_XBUTTON1 : VK_XBUTTON2;
        }
        if ((down && button == g_enter_button) || (up && button == g_enter_held)) {
            /* The listening thread presses the key: after a text that is still being written. */
            if (down) send_event(DICTULA_EV_SEND);
            g_enter_held = down ? button : 0;
            return 1;
        }
        if (button == g_mouse_button && (down || g_mouse_down)) {
            g_mouse_down = down;
            send_event(down ? DICTULA_EV_MOUSE_DOWN : DICTULA_EV_MOUSE_UP);
            return 1;
        }
    }
    return CallNextHookEx(g_mouse_hook, code, wp, lp);
}

/* Watching the mouse costs a little on every movement, so only when needed. */
static void mouse_hook_update(void) {
    bool wanted = g_mouse_button || g_enter_button;
    if (wanted && !g_mouse_hook) {
        g_mouse_hook = SetWindowsHookExW(WH_MOUSE_LL, on_mouse, GetModuleHandleW(NULL), 0);
    } else if (!wanted && g_mouse_hook) {
        UnhookWindowsHookEx(g_mouse_hook);
        g_mouse_hook = NULL;
    }
}

/* Releases that nobody will report: the screen is being locked, or the computer goes to sleep. The
 * microphone must not stay open there, so what was said so far is written. */
static void let_go(void) {
    if (g_hold_sent) send_event(DICTULA_EV_HOLD_UP);
    if (g_cancel_on) send_event(DICTULA_EV_WRITE);
    g_shortcut_down = g_escape_down = g_return_down = g_hold_down = g_hold_sent = g_mouse_down = false;
    g_enter_held = 0;
    g_recorded_key = 0;
}

/* The hooks have a thread to themselves: Windows takes them away from one that is late to answer,
 * and says nothing. For the same reason they are set again after sleep and a locked screen. */
static DWORD WINAPI keys_thread(void *ready) {
    MSG msg;
    SetThreadPriority(GetCurrentThread(), THREAD_PRIORITY_HIGHEST);
    PeekMessageW(&msg, NULL, WM_USER, WM_USER, PM_NOREMOVE); /* from now on it can be sent messages */
    g_hook = SetWindowsHookExW(WH_KEYBOARD_LL, on_key, GetModuleHandleW(NULL), 0);
    SetEvent((HANDLE)ready);
    while (GetMessageW(&msg, NULL, 0, 0) > 0) {
        if (msg.message == WM_MOUSE_HOOK) mouse_hook_update();
        if (msg.message == WM_LET_GO) let_go();
        if (msg.message == WM_HOOKS) {
            if (g_hook) UnhookWindowsHookEx(g_hook);
            if (g_mouse_hook) UnhookWindowsHookEx(g_mouse_hook);
            g_mouse_hook = NULL;
            g_hook = SetWindowsHookExW(WH_KEYBOARD_LL, on_key, GetModuleHandleW(NULL), 0);
            mouse_hook_update();
        }
    }
    if (g_hook) UnhookWindowsHookEx(g_hook);
    if (g_mouse_hook) UnhookWindowsHookEx(g_mouse_hook);
    return 0;
}

void dictula_keys_set(uint32_t shortcut, uint32_t hold_key, uint32_t mouse_button, uint32_t enter_button) {
    InterlockedExchange(&g_shortcut, (LONG)shortcut);
    InterlockedExchange(&g_hold_key, (LONG)hold_key);
    InterlockedExchange(&g_mouse_button, (LONG)mouse_button);
    InterlockedExchange(&g_enter_button, (LONG)enter_button);
    PostThreadMessageW(g_keys_thread, WM_MOUSE_HOOK, 0, 0);
}
void dictula_shortcut_record(int32_t on) { InterlockedExchange(&g_recording, on ? 1 : 0); }
uint32_t dictula_shortcut_recorded(void) { return (uint32_t)InterlockedExchange(&g_recorded, 0); }
void dictula_cancel_key(int32_t on) { InterlockedExchange(&g_cancel_on, on ? 1 : 0); }

size_t dictula_shortcut_name(uint32_t packed, uint8_t *out, size_t cap) {
    wchar_t name[160] = L"";
    uint32_t mods = packed >> 16, vk = packed & 0xFFFFu;
    if (vk == 0) return 0;
    if (mods & DICTULA_MOD_CTRL) wcscat_s(name, 160, L"Ctrl + ");
    if (mods & DICTULA_MOD_SHIFT) wcscat_s(name, 160, L"Shift + ");
    if (mods & DICTULA_MOD_ALT) wcscat_s(name, 160, L"Alt + ");
    if (mods & DICTULA_MOD_WIN) wcscat_s(name, 160, L"Win + ");
    wchar_t key[64] = L"";
    /* Named on the US layout, so the name does not change with the language being typed. */
    HKL us = LoadKeyboardLayoutW(L"00000409", KLF_NOTELLSHELL);
    UINT ch = MapVirtualKeyExW(vk, MAPVK_VK_TO_CHAR, us) & 0xFFFFu;
    if (ch > 32u && ch < 127u) {
        key[0] = (wchar_t)ch;
        key[1] = 0;
    } else {
        UINT scan = MapVirtualKeyExW(vk, MAPVK_VK_TO_VSC_EX, us);
        LONG code = (LONG)((scan & 0xFFu) << 16) | ((scan & 0xFF00u) || vk == VK_INSERT ? 1L << 24 : 0);
        if (!GetKeyNameTextW(code, key, 64)) swprintf_s(key, 64, L"Key %u", vk);
    }
    wcscat_s(name, 160, key);
    return to_utf8(name, out, cap);
}

/* ---- tray --------------------------------------------------------------------------------- */

static UINT g_taskbar_created;

static HICON tray_icon(void) {
    /* Resource 1 is the program's icon; the listening and busy pictures sit next to the program. */
    static const wchar_t *const files[] = {NULL, L"tray-listening.ico", L"tray-busy.ico"};
    int w = GetSystemMetrics(SM_CXSMICON), h = GetSystemMetrics(SM_CYSMICON);
    LONG state = g_tray_state;
    if (state > 0 && state < 3) {
        wchar_t path[MAX_PATH + 32];
        DWORD n = GetModuleFileNameW(NULL, path, MAX_PATH);
        while (n > 0 && path[n - 1] != L'\\') n--;
        path[n] = 0;
        wcscat_s(path, MAX_PATH + 32, files[state]);
        HICON icon = LoadImageW(NULL, path, IMAGE_ICON, w, h, LR_LOADFROMFILE);
        if (icon) return icon;
    }
    HICON icon = LoadImageW(GetModuleHandleW(NULL), MAKEINTRESOURCEW(1), IMAGE_ICON, w, h, 0);
    return icon ? icon : CopyIcon(LoadIconW(NULL, IDI_APPLICATION));
}

static void tray_show(DWORD action) {
    NOTIFYICONDATAW data = {.cbSize = sizeof data, .hWnd = g_host_window, .uID = 1};
    static const wchar_t *const tips[] = {APP_NAME, APP_NAME L" - listening", APP_NAME L" - writing"};
    LONG state = g_tray_state;
    if (action != NIM_DELETE) {
        data.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP | NIF_SHOWTIP;
        data.uCallbackMessage = WM_TRAY;
        data.hIcon = tray_icon();
        wcscpy_s(data.szTip, 128, tips[state >= 0 && state < 3 ? state : 0]);
    }
    Shell_NotifyIconW(action, &data);
    if (action == NIM_ADD) {
        data.uVersion = NOTIFYICON_VERSION_4;
        Shell_NotifyIconW(NIM_SETVERSION, &data);
    }
    if (data.hIcon) DestroyIcon(data.hIcon);
}

static void tray_menu(int x, int y) {
    HMENU menu = CreatePopupMenu();
    if (!menu) return;
    AppendMenuW(menu, MF_STRING, MENU_TOGGLE, g_tray_state == DICTULA_TRAY_LISTENING ? L"Stop and write" : L"Start listening");
    AppendMenuW(menu, MF_SEPARATOR, 0, NULL);
    AppendMenuW(menu, MF_STRING, MENU_SETTINGS, L"Settings");
    AppendMenuW(menu, MF_STRING, MENU_QUIT, L"Quit");
    SetMenuDefaultItem(menu, MENU_SETTINGS, FALSE);
    SetForegroundWindow(g_host_window); /* otherwise the menu stays open when clicking elsewhere */
    UINT align = GetSystemMetrics(SM_MENUDROPALIGNMENT) ? TPM_RIGHTALIGN : TPM_LEFTALIGN;
    int choice = TrackPopupMenuEx(menu, align | TPM_BOTTOMALIGN | TPM_RETURNCMD | TPM_NONOTIFY, x, y, g_host_window, NULL);
    PostMessageW(g_host_window, WM_NULL, 0, 0);
    DestroyMenu(menu);
    if (choice == MENU_TOGGLE) send_event(DICTULA_EV_TOGGLE);
    if (choice == MENU_SETTINGS) send_ui_event(DICTULA_UI_SETTINGS);
    if (choice == MENU_QUIT) send_ui_event(DICTULA_UI_QUIT);
}

static LRESULT CALLBACK host_proc(HWND window, UINT msg, WPARAM wp, LPARAM lp) {
    if (msg == g_taskbar_created && msg != 0) { /* Explorer restarted and forgot the icon */
        tray_show(NIM_ADD);
        return 0;
    }
    switch (msg) {
        case WM_TRAY:
            switch (LOWORD(lp)) {
                case NIN_SELECT: case NIN_KEYSELECT: send_ui_event(DICTULA_UI_SETTINGS); break;
                case WM_CONTEXTMENU: tray_menu((short)LOWORD(wp), (short)HIWORD(wp)); break;
                default: break;
            }
            return 0;
        case WM_TRAY_STATE: tray_show(NIM_MODIFY); return 0;
        case WM_WTSSESSION_CHANGE:
            if (wp == WTS_SESSION_LOCK || wp == WTS_CONSOLE_DISCONNECT || wp == WTS_REMOTE_DISCONNECT) PostThreadMessageW(g_keys_thread, WM_LET_GO, 0, 0);
            if (wp == WTS_SESSION_UNLOCK || wp == WTS_CONSOLE_CONNECT || wp == WTS_REMOTE_CONNECT) PostThreadMessageW(g_keys_thread, WM_HOOKS, 0, 0);
            return 0;
        case WM_POWERBROADCAST:
            if (wp == PBT_APMSUSPEND) PostThreadMessageW(g_keys_thread, WM_LET_GO, 0, 0);
            if (wp == PBT_APMRESUMEAUTOMATIC) PostThreadMessageW(g_keys_thread, WM_HOOKS, 0, 0);
            return TRUE;
        case WM_DISPLAYCHANGE: dictula_ui_wake(); return 0; /* the settings may have to fit another screen */
        case WM_SHOW_SETTINGS: send_ui_event(DICTULA_UI_SETTINGS); return 0;
        case WM_CLOSE: DestroyWindow(window); return 0;
        case WM_QUERYENDSESSION: return TRUE;
        case WM_ENDSESSION:
            if (wp) send_ui_event(DICTULA_UI_QUIT);
            return 0;
        case WM_DESTROY:
            tray_show(NIM_DELETE);
            PostQuitMessage(0);
            return 0;
        default: return DefWindowProcW(window, msg, wp, lp);
    }
}

static DWORD WINAPI host_thread(void *ready) {
    WNDCLASSEXW cls = {.cbSize = sizeof cls, .lpfnWndProc = host_proc, .hInstance = GetModuleHandleW(NULL), .lpszClassName = HOST_CLASS};
    RegisterClassExW(&cls);
    g_taskbar_created = RegisterWindowMessageW(L"TaskbarCreated");
    /* Others look for this window by its name, and must not find a copy on trial. */
    g_host_window = CreateWindowExW(WS_EX_TOOLWINDOW, HOST_CLASS, g_single ? APP_NAME : APP_NAME L" on trial", WS_POPUP, 0, 0, 0, 0, NULL, NULL, cls.hInstance, NULL);
    if (g_host_window) {
        /* A copy started without administrator rights must still be able to ask for the settings. */
        ChangeWindowMessageFilterEx(g_host_window, WM_SHOW_SETTINGS, MSGFLT_ALLOW, NULL);
        WTSRegisterSessionNotification(g_host_window, NOTIFY_FOR_THIS_SESSION);
        tray_show(NIM_ADD);
    }
    SetEvent((HANDLE)ready);
    if (!g_host_window) return 1;
    MSG msg;
    while (GetMessageW(&msg, NULL, 0, 0) > 0) {
        TranslateMessage(&msg);
        DispatchMessageW(&msg);
    }
    return 0;
}

int32_t dictula_host_quit_other(void) {
    HWND other = NULL;
    /* A copy that has only just started has no window yet. */
    for (int tries = 0; !other && tries < 50; tries++) {
        HANDLE running = OpenMutexW(SYNCHRONIZE, FALSE, L"Local\\CountDictula.Running");
        /* One that runs as administrator may not be touched, but it is there. */
        if (!running && GetLastError() != ERROR_ACCESS_DENIED) return 0;
        if (running) CloseHandle(running);
        other = FindWindowW(HOST_CLASS, APP_NAME);
        if (!other) Sleep(100);
    }
    DWORD pid = 0;
    if (!other || !GetWindowThreadProcessId(other, &pid)) return 1;
    /* The process itself must end: until then Windows keeps its file from being replaced. */
    HANDLE process = OpenProcess(SYNCHRONIZE, FALSE, pid);
    if (!process) return GetLastError() == ERROR_INVALID_PARAMETER ? 0 : 1;
    PostMessageW(other, WM_ENDSESSION, TRUE, 0);
    DWORD ended = WaitForSingleObject(process, 30000);
    CloseHandle(process);
    return ended == WAIT_OBJECT_0 ? 0 : 1;
}

int32_t dictula_host_start(int32_t separate) {
    if (!separate) g_single = CreateMutexW(NULL, FALSE, L"Local\\CountDictula.Running");
    if (!separate && (GetLastError() == ERROR_ALREADY_EXISTS || (!g_single && GetLastError() == ERROR_ACCESS_DENIED))) {
        HWND other = FindWindowW(HOST_CLASS, APP_NAME);
        if (other) {
            AllowSetForegroundWindow(ASFW_ANY);
            PostMessageW(other, WM_SHOW_SETTINGS, 0, 0);
        }
        return 1;
    }
    InitializeCriticalSection(&g_events.lock);
    InitializeCriticalSection(&g_ui_events.lock);
    g_event_ready = CreateEventW(NULL, FALSE, FALSE, NULL);
    HANDLE ready = CreateEventW(NULL, FALSE, FALSE, NULL);
    if (!g_event_ready || !ready) return 2;
    g_ui_thread = GetCurrentThreadId();
    g_keys_handle = CreateThread(NULL, 0, keys_thread, ready, 0, &g_keys_thread);
    if (g_keys_handle) WaitForSingleObject(ready, 5000);
    g_host_handle = CreateThread(NULL, 0, host_thread, ready, 0, NULL);
    if (g_host_handle) WaitForSingleObject(ready, 5000);
    CloseHandle(ready);
    return g_host_window ? 0 : 2;
}

int32_t dictula_host_at_login(void) { return 0; }
int32_t dictula_is_mac(void) { return 0; }
uint32_t dictula_permissions_missing(void) { return 0; }
void dictula_permissions_ask(void) {}

void dictula_host_stop(void) {
    if (g_host_window) PostMessageW(g_host_window, WM_CLOSE, 0, 0);
    if (g_host_handle) {
        WaitForSingleObject(g_host_handle, 2000);
        CloseHandle(g_host_handle);
        g_host_handle = NULL;
    }
    g_host_window = NULL;
    if (g_keys_handle) {
        PostThreadMessageW(g_keys_thread, WM_QUIT, 0, 0);
        WaitForSingleObject(g_keys_handle, 2000);
        CloseHandle(g_keys_handle);
        g_keys_handle = NULL;
    }
}

void dictula_tray_state(uint32_t state) {
    if (InterlockedExchange(&g_tray_state, (LONG)state) != (LONG)state && g_host_window) {
        PostMessageW(g_host_window, WM_TRAY_STATE, 0, 0);
    }
}

/* ---- microphone --------------------------------------------------------------------------- */

#define MAX_MICS 32u
static struct {
    wchar_t *id, *name;
} g_mics[MAX_MICS];
static uint32_t g_mic_count;

static IMMDeviceEnumerator *g_mic_devices;
static IAudioClient *g_mic_client;
static IAudioCaptureClient *g_mic_capture;
static HANDLE g_mic_ready, g_mic_thread, g_mic_filled;

/* A thread of its own moves sound from Windows into this ring, so nothing is lost while the
 * recognizer is busy, however slow the computer is. It holds three minutes. */
#define RING (16000u * 180u)
static CRITICAL_SECTION g_ring_lock;
static float *g_ring;
static size_t g_ring_head, g_ring_count;
static volatile LONG g_mic_stop, g_mic_lost;

/* Each thread that touches COM joins the shared apartment once and stays in it. */
static void com_ready(void) {
    static _Thread_local bool done;
    if (!done) {
        (void)CoInitializeEx(NULL, COINIT_MULTITHREADED);
        done = true;
    }
}

static wchar_t *copy_wide(const wchar_t *text) {
    size_t n = wcslen(text) + 1u;
    wchar_t *out = malloc(n * sizeof *out);
    if (out) memcpy(out, text, n * sizeof *out);
    return out;
}

uint32_t dictula_mic_refresh(void) {
    com_ready();
    for (uint32_t i = 0; i < g_mic_count; i++) {
        free(g_mics[i].id);
        free(g_mics[i].name);
    }
    g_mic_count = 0;
    IMMDeviceEnumerator *devices = NULL;
    IMMDeviceCollection *list = NULL;
    if (FAILED(CoCreateInstance(&DICTULA_CLSID_MMDeviceEnumerator, NULL, CLSCTX_ALL, &DICTULA_IID_IMMDeviceEnumerator, (void **)&devices))) return 0;
    if (SUCCEEDED(IMMDeviceEnumerator_EnumAudioEndpoints(devices, eCapture, DEVICE_STATE_ACTIVE, &list))) {
        UINT count = 0;
        IMMDeviceCollection_GetCount(list, &count);
        for (UINT i = 0; i < count && g_mic_count < MAX_MICS; i++) {
            IMMDevice *device = NULL;
            IPropertyStore *props = NULL;
            LPWSTR id = NULL;
            PROPVARIANT name;
            PropVariantInit(&name);
            if (SUCCEEDED(IMMDeviceCollection_Item(list, i, &device)) && SUCCEEDED(IMMDevice_GetId(device, &id)) &&
                SUCCEEDED(IMMDevice_OpenPropertyStore(device, STGM_READ, &props)) &&
                SUCCEEDED(IPropertyStore_GetValue(props, &DICTULA_PKEY_FriendlyName, &name)) && name.vt == VT_LPWSTR) {
                g_mics[g_mic_count].id = copy_wide(id);
                g_mics[g_mic_count].name = copy_wide(name.pwszVal);
                if (g_mics[g_mic_count].id && g_mics[g_mic_count].name) g_mic_count++;
            }
            PropVariantClear(&name);
            if (id) CoTaskMemFree(id);
            if (props) IPropertyStore_Release(props);
            if (device) IMMDevice_Release(device);
        }
        IMMDeviceCollection_Release(list);
    }
    IMMDeviceEnumerator_Release(devices);
    return g_mic_count;
}

size_t dictula_mic_name(uint32_t index, uint8_t *out, size_t cap) {
    return index < g_mic_count ? to_utf8(g_mics[index].name, out, cap) : 0;
}

size_t dictula_mic_id(uint32_t index, uint8_t *out, size_t cap) {
    return index < g_mic_count ? to_utf8(g_mics[index].id, out, cap) : 0;
}

static float g_levels[128], g_level_sum;
static size_t g_level_head, g_level_count, g_level_fill;

static void ring_write(const float *samples, size_t n) { /* NULL: silence */
    EnterCriticalSection(&g_ring_lock);
    for (size_t i = 0; i < n; i++) {
        float x = samples ? samples[i] : 0.0f;
        if (g_ring_count < RING) g_ring[(g_ring_head + g_ring_count++) % RING] = x;
        g_level_sum += x * x;
        if (++g_level_fill < DICTULA_LEVEL_SAMPLES) continue;
        if (g_level_count < 128) g_levels[(g_level_head + g_level_count++) % 128] = g_level_sum / DICTULA_LEVEL_SAMPLES;
        g_level_sum = 0.0f;
        g_level_fill = 0;
    }
    LeaveCriticalSection(&g_ring_lock);
    SetEvent(g_mic_filled);
}

size_t dictula_mic_levels(float *out, size_t cap) {
    if (!g_ring) return 0; /* the microphone was never opened */
    size_t n = 0;
    EnterCriticalSection(&g_ring_lock);
    for (; n < cap && g_level_count > 0; g_level_count--) {
        out[n++] = g_levels[g_level_head];
        g_level_head = (g_level_head + 1) % 128;
    }
    LeaveCriticalSection(&g_ring_lock);
    return n;
}

static DWORD WINAPI mic_thread(void *unused) {
    (void)unused;
    com_ready();
    SetThreadPriority(GetCurrentThread(), THREAD_PRIORITY_TIME_CRITICAL);
    while (!g_mic_stop) {
        WaitForSingleObject(g_mic_ready, 100);
        for (;;) {
            UINT32 frames = 0;
            BYTE *data = NULL;
            DWORD flags = 0;
            HRESULT hr = IAudioCaptureClient_GetNextPacketSize(g_mic_capture, &frames);
            if (SUCCEEDED(hr) && frames == 0) break;
            if (SUCCEEDED(hr)) hr = IAudioCaptureClient_GetBuffer(g_mic_capture, &data, &frames, &flags, NULL, NULL);
            if (FAILED(hr)) { /* unplugged, or taken away by another program */
                InterlockedExchange(&g_mic_lost, 1);
                SetEvent(g_mic_filled);
                return 0;
            }
            if (hr == AUDCLNT_S_BUFFER_EMPTY) break;
            ring_write(flags & AUDCLNT_BUFFERFLAGS_SILENT ? NULL : (const float *)data, frames);
            IAudioCaptureClient_ReleaseBuffer(g_mic_capture, frames);
        }
    }
    return 0;
}

void dictula_mic_close(void) {
    if (g_mic_thread) {
        InterlockedExchange(&g_mic_stop, 1);
        if (g_mic_ready) SetEvent(g_mic_ready);
        WaitForSingleObject(g_mic_thread, INFINITE);
        CloseHandle(g_mic_thread);
    }
    if (g_mic_client) IAudioClient_Stop(g_mic_client);
    if (g_mic_capture) IAudioCaptureClient_Release(g_mic_capture);
    if (g_mic_client) IAudioClient_Release(g_mic_client);
    if (g_mic_devices) IMMDeviceEnumerator_Release(g_mic_devices);
    if (g_mic_ready) CloseHandle(g_mic_ready);
    g_mic_thread = NULL;
    g_mic_capture = NULL;
    g_mic_client = NULL;
    g_mic_devices = NULL;
    g_mic_ready = NULL;
}

static float *g_pretend;
static size_t g_pretend_count;

void dictula_mic_pretend(const float *samples, size_t count) {
    g_pretend = malloc(count * sizeof *samples);
    if (g_pretend) memcpy(g_pretend, samples, count * sizeof *samples);
    g_pretend_count = g_pretend ? count : 0;
}

static DWORD WINAPI pretend_thread(void *unused) {
    (void)unused;
    ULONGLONG start = GetTickCount64();
    size_t sent = 0;
    while (!g_mic_stop) {
        Sleep(20);
        size_t due = (size_t)(GetTickCount64() - start) * 16u;
        size_t end = due < g_pretend_count ? due : g_pretend_count;
        if (sent < end) ring_write(g_pretend + sent, end - sent);
        if (due > end && due > sent) ring_write(NULL, due - (sent > end ? sent : end));
        sent = due;
    }
    return 0;
}

int32_t dictula_mic_open(const uint8_t *id, size_t id_len) {
    com_ready();
    dictula_mic_close();
    if (!g_ring) {
        InitializeCriticalSection(&g_ring_lock);
        g_mic_filled = CreateEventW(NULL, FALSE, FALSE, NULL);
        g_ring = malloc(RING * sizeof *g_ring);
        if (!g_ring || !g_mic_filled) return (int32_t)E_OUTOFMEMORY;
    }
    EnterCriticalSection(&g_ring_lock);
    g_ring_head = g_ring_count = 0;
    g_level_head = g_level_count = g_level_fill = 0;
    g_level_sum = 0.0f;
    LeaveCriticalSection(&g_ring_lock);
    g_mic_stop = g_mic_lost = 0;
    if (g_pretend) {
        g_mic_thread = CreateThread(NULL, 0, pretend_thread, NULL, 0, NULL);
        return g_mic_thread ? 0 : (int32_t)E_OUTOFMEMORY;
    }
    IMMDevice *device = NULL;
    HRESULT hr = CoCreateInstance(&DICTULA_CLSID_MMDeviceEnumerator, NULL, CLSCTX_ALL, &DICTULA_IID_IMMDeviceEnumerator, (void **)&g_mic_devices);
    if (SUCCEEDED(hr)) {
        wchar_t *wide = id_len ? to_wide(id, id_len) : NULL;
        hr = wide ? IMMDeviceEnumerator_GetDevice(g_mic_devices, wide, &device)
                  : IMMDeviceEnumerator_GetDefaultAudioEndpoint(g_mic_devices, eCapture, eConsole, &device);
        free(wide);
    }
    if (SUCCEEDED(hr)) hr = IMMDevice_Activate(device, &DICTULA_IID_IAudioClient, CLSCTX_ALL, NULL, (void **)&g_mic_client);
    if (device) IMMDevice_Release(device);
    if (SUCCEEDED(hr)) {
        /* Windows converts whatever the device delivers to what the recognizer needs. */
        WAVEFORMATEX format = {
            .wFormatTag = WAVE_FORMAT_IEEE_FLOAT, .nChannels = 1, .nSamplesPerSec = 16000,
            .nAvgBytesPerSec = 16000 * 4, .nBlockAlign = 4, .wBitsPerSample = 32,
        };
        DWORD flags = AUDCLNT_STREAMFLAGS_EVENTCALLBACK | AUDCLNT_STREAMFLAGS_AUTOCONVERTPCM | AUDCLNT_STREAMFLAGS_SRC_DEFAULT_QUALITY;
        hr = IAudioClient_Initialize(g_mic_client, AUDCLNT_SHAREMODE_SHARED, flags, 10000000, 0, &format, NULL);
    }
    if (SUCCEEDED(hr)) {
        g_mic_ready = CreateEventW(NULL, FALSE, FALSE, NULL);
        hr = g_mic_ready ? IAudioClient_SetEventHandle(g_mic_client, g_mic_ready) : E_OUTOFMEMORY;
    }
    if (SUCCEEDED(hr)) hr = IAudioClient_GetService(g_mic_client, &DICTULA_IID_IAudioCaptureClient, (void **)&g_mic_capture);
    if (SUCCEEDED(hr)) hr = IAudioClient_Start(g_mic_client);
    if (SUCCEEDED(hr)) {
        g_mic_thread = CreateThread(NULL, 0, mic_thread, NULL, 0, NULL);
        if (!g_mic_thread) hr = E_OUTOFMEMORY;
    }
    if (FAILED(hr)) dictula_mic_close();
    return FAILED(hr) ? (int32_t)hr : 0;
}

int64_t dictula_mic_read(float *out, size_t cap, uint32_t timeout_ms) {
    if (!g_mic_thread) return -1;
    for (int pass = 0;; pass++) {
        size_t n = 0;
        EnterCriticalSection(&g_ring_lock);
        while (n < cap && g_ring_count > 0) {
            out[n++] = g_ring[g_ring_head];
            g_ring_head = (g_ring_head + 1u) % RING;
            g_ring_count--;
        }
        LeaveCriticalSection(&g_ring_lock);
        if (n > 0) return (int64_t)n;
        if (g_mic_lost) return -1;
        if (pass > 0 || timeout_ms == 0) return 0;
        WaitForSingleObject(g_mic_filled, timeout_ms);
    }
}

/* ---- sounds ------------------------------------------------------------------------------- */

/* A WAV file in memory, or NULL. */
static uint8_t *wav_of(const int16_t *samples, size_t count, uint32_t rate) {
    if (count == 0 || count > 480000u) return NULL;
    uint32_t bytes = (uint32_t)(count * sizeof *samples);
    uint8_t *wav = malloc(44u + bytes);
    if (!wav) return NULL;
    uint32_t riff = 36u + bytes, sixteen = 16u, byte_rate = rate * 2u;
    uint16_t pcm = 1, mono = 1, align = 2, bits = 16;
    memcpy(wav, "RIFF", 4); memcpy(wav + 4, &riff, 4); memcpy(wav + 8, "WAVEfmt ", 8);
    memcpy(wav + 16, &sixteen, 4); memcpy(wav + 20, &pcm, 2); memcpy(wav + 22, &mono, 2);
    memcpy(wav + 24, &rate, 4); memcpy(wav + 28, &byte_rate, 4); memcpy(wav + 32, &align, 2);
    memcpy(wav + 34, &bits, 2); memcpy(wav + 36, "data", 4); memcpy(wav + 40, &bytes, 4);
    memcpy(wav + 44, samples, bytes);
    return wav;
}

void dictula_play(const int16_t *samples, size_t count, uint32_t rate) {
    /* PlaySound reads the memory while it plays, so the previous sound is stopped before it goes. Both
     * the windows and the listening thread play sounds. */
    static SRWLOCK lock = SRWLOCK_INIT;
    static uint8_t *playing;
    uint8_t *wav = wav_of(samples, count, rate);
    AcquireSRWLockExclusive(&lock);
    PlaySoundW(NULL, NULL, 0);
    free(playing);
    playing = wav;
    if (wav) PlaySoundW((LPCWSTR)wav, NULL, SND_MEMORY | SND_ASYNC | SND_NODEFAULT);
    ReleaseSRWLockExclusive(&lock);
}

/* ---- clipboard and pasting ---------------------------------------------------------------- */

static bool clipboard_open(void) {
    for (int i = 0; i < 20; i++) { /* another program may hold it for a moment */
        if (OpenClipboard(g_host_window)) return true;
        Sleep(10);
    }
    return false;
}

/* What was on the clipboard: a few formats, each a block of memory. Windows makes the related ones
 * (plain text from Unicode, a bitmap from a DIB) by itself. */
enum { SAVED_FORMATS = 64, SAVED_BYTES = 256 << 20 };
typedef struct {
    UINT format[SAVED_FORMATS];
    HGLOBAL data[SAVED_FORMATS];
    int count;
} Saved;

/* The clipboard is open. */
static void clipboard_save(Saved *saved) {
    size_t total = 0;
    saved->count = 0;
    for (UINT format = EnumClipboardFormats(0); format && saved->count < SAVED_FORMATS; format = EnumClipboardFormats(format)) {
        if (format == CF_BITMAP || format == CF_PALETTE || format == CF_METAFILEPICT || format == CF_ENHMETAFILE || format == CF_OWNERDISPLAY) continue;
        if (format >= CF_PRIVATEFIRST && format <= CF_GDIOBJLAST) continue;
        HANDLE from = GetClipboardData(format);
        size_t bytes = from ? GlobalSize(from) : 0;
        if (bytes == 0 || bytes > SAVED_BYTES - total) continue;
        total += bytes;
        const void *source = GlobalLock(from);
        HGLOBAL copy = source ? GlobalAlloc(GMEM_MOVEABLE, bytes) : NULL;
        void *target = copy ? GlobalLock(copy) : NULL;
        if (target) {
            memcpy(target, source, bytes);
            GlobalUnlock(copy);
            saved->format[saved->count] = format;
            saved->data[saved->count++] = copy;
        } else if (copy) {
            GlobalFree(copy);
        }
        if (source) GlobalUnlock(from);
    }
}

/* Puts it back if the clipboard is open, and forgets it either way. */
static void clipboard_restore(Saved *saved, bool open) {
    if (open) EmptyClipboard();
    for (int i = 0; i < saved->count; i++) {
        if (!open || !SetClipboardData(saved->format[i], saved->data[i])) GlobalFree(saved->data[i]);
    }
    saved->count = 0;
}

/* private_text: ask clipboard history and cloud sync not to store it. */
static bool clipboard_put(const wchar_t *text, bool private_text) {
    size_t bytes = (wcslen(text) + 1u) * sizeof *text;
    HGLOBAL memory = GlobalAlloc(GMEM_MOVEABLE, bytes);
    if (!memory) return false;
    void *to = GlobalLock(memory);
    if (!to) {
        GlobalFree(memory);
        return false;
    }
    memcpy(to, text, bytes);
    GlobalUnlock(memory);
    EmptyClipboard();
    if (!SetClipboardData(CF_UNICODETEXT, memory)) {
        GlobalFree(memory);
        return false;
    }
    if (private_text) {
        HGLOBAL mark = GlobalAlloc(GMEM_MOVEABLE | GMEM_ZEROINIT, sizeof(DWORD));
        UINT format = RegisterClipboardFormatW(L"ExcludeClipboardContentFromMonitorProcessing");
        if (mark && !SetClipboardData(format, mark)) GlobalFree(mark);
    }
    return true;
}

static void send_key(INPUT *input, WORD vk, bool up) {
    *input = (INPUT){.type = INPUT_KEYBOARD};
    input->ki.wVk = vk;
    input->ki.wScan = (WORD)MapVirtualKeyW(vk, MAPVK_VK_TO_VSC);
    /* Without this mark Windows takes the right Ctrl and Alt for the left ones. */
    bool extended = vk == VK_RCONTROL || vk == VK_RMENU || vk == VK_LWIN || vk == VK_RWIN;
    input->ki.dwFlags = (up ? KEYEVENTF_KEYUP : 0u) | (extended ? KEYEVENTF_EXTENDEDKEY : 0u);
    input->ki.dwExtraInfo = OWN_INPUT;
}

/* The shortcut's own modifiers may still be held; released first, or Ctrl+V becomes Ctrl+Shift+V. */
static UINT release_modifiers(INPUT keys[10]) {
    static const WORD held[] = {VK_LSHIFT, VK_RSHIFT, VK_LMENU, VK_RMENU, VK_LWIN, VK_RWIN, VK_LCONTROL, VK_RCONTROL};
    UINT n = 0;
    /* A window opens its menu when Alt comes up alone, and then the menu gets the keys. */
    if (key_down(VK_MENU) || key_down(VK_LWIN) || key_down(VK_RWIN)) {
        send_key(&keys[n++], UNASSIGNED, false);
        send_key(&keys[n++], UNASSIGNED, true);
    }
    for (size_t i = 0; i < sizeof held / sizeof *held; i++) {
        if (key_down(held[i])) send_key(&keys[n++], held[i], true);
    }
    return n;
}

static bool paste(void) {
    INPUT keys[14];
    UINT n = release_modifiers(keys);
    send_key(&keys[n++], VK_CONTROL, false);
    send_key(&keys[n++], 'V', false);
    send_key(&keys[n++], 'V', true);
    send_key(&keys[n++], VK_CONTROL, true);
    return SendInput(n, keys, sizeof *keys) == n;
}

int32_t dictula_deliver(const uint8_t *text, size_t len, int32_t do_paste, int32_t keep) {
    wchar_t *wide = to_wide(text, len);
    if (!wide) return 1;
    Saved before = {.count = 0};
    if (!clipboard_open()) {
        free(wide);
        return 2;
    }
    if (!keep) clipboard_save(&before);
    bool there = clipboard_put(wide, !keep), typed = true;
    CloseClipboard();
    DWORD ours = GetClipboardSequenceNumber();
    if (there && do_paste) {
        Sleep(30);
        typed = paste();
        /* The target reads the clipboard after it handles the keys, so the old text waits a little. */
        if (!keep) Sleep(350);
    }
    if (!keep) {
        /* Not if somebody has copied something else meanwhile, or if the text would be lost. */
        bool open = typed && GetClipboardSequenceNumber() == ours && clipboard_open();
        clipboard_restore(&before, open);
        if (open) CloseClipboard();
    }
    free(wide);
    return !there ? 2 : typed ? 0 : 3;
}

void dictula_press_enter(uint32_t after_ms) {
    INPUT keys[12];
    if (after_ms) Sleep(after_ms);
    UINT n = release_modifiers(keys);
    send_key(&keys[n++], VK_RETURN, false);
    send_key(&keys[n++], VK_RETURN, true);
    SendInput(n, keys, sizeof *keys);
}

/* ---- the rest ----------------------------------------------------------------------------- */

static void autostart_command(wchar_t *out, size_t cap) {
    wchar_t path[MAX_PATH];
    GetModuleFileNameW(NULL, path, MAX_PATH);
    swprintf_s(out, cap, L"\"%ls\" --tray", path);
}

int32_t dictula_autostart_get(void) {
    wchar_t value[MAX_PATH + 32] = L"", want[MAX_PATH + 32];
    DWORD bytes = sizeof value - sizeof *value;
    autostart_command(want, MAX_PATH + 32);
    if (RegGetValueW(HKEY_CURRENT_USER, RUN_KEY, APP_NAME, RRF_RT_REG_SZ, NULL, value, &bytes) != ERROR_SUCCESS) return 0;
    return _wcsicmp(value, want) == 0;
}

int32_t dictula_autostart_set(int32_t on) {
    if (!on) {
        LSTATUS st = RegDeleteKeyValueW(HKEY_CURRENT_USER, RUN_KEY, APP_NAME);
        return st == ERROR_SUCCESS || st == ERROR_FILE_NOT_FOUND ? 0 : 1;
    }
    wchar_t command[MAX_PATH + 32];
    autostart_command(command, MAX_PATH + 32);
    DWORD bytes = (DWORD)((wcslen(command) + 1u) * sizeof *command);
    return RegSetKeyValueW(HKEY_CURRENT_USER, RUN_KEY, APP_NAME, REG_SZ, command, bytes) == ERROR_SUCCESS ? 0 : 1;
}

size_t dictula_dir_app(uint8_t *out, size_t cap) {
    wchar_t path[MAX_PATH];
    DWORD n = GetModuleFileNameW(NULL, path, MAX_PATH);
    while (n > 0 && path[n - 1] != L'\\') n--;
    path[n] = 0;
    return to_utf8(path, out, cap);
}

size_t dictula_dir_settings(uint8_t *out, size_t cap) {
    PWSTR roaming = NULL;
    wchar_t path[MAX_PATH + 32];
    if (FAILED(SHGetKnownFolderPath(&DICTULA_FOLDERID_RoamingAppData, 0, NULL, &roaming))) return 0;
    swprintf_s(path, MAX_PATH + 32, L"%ls\\Count Dictula", roaming);
    CoTaskMemFree(roaming);
    CreateDirectoryW(path, NULL);
    wcscat_s(path, MAX_PATH + 32, L"\\");
    return to_utf8(path, out, cap);
}

size_t dictula_dir_models(uint8_t *out, size_t cap) {
    PWSTR local = NULL;
    wchar_t path[MAX_PATH + 32];
    if (FAILED(SHGetKnownFolderPath(&DICTULA_FOLDERID_LocalAppData, 0, NULL, &local))) return 0;
    swprintf_s(path, MAX_PATH + 32, L"%ls\\Count Dictula\\models\\", local);
    CoTaskMemFree(local);
    return to_utf8(path, out, cap);
}

size_t dictula_ui_language(uint8_t *out, size_t cap) {
    wchar_t name[LOCALE_NAME_MAX_LENGTH];
    if (!LCIDToLocaleName(MAKELCID(GetUserDefaultUILanguage(), SORT_DEFAULT), name, LOCALE_NAME_MAX_LENGTH, 0)) return 0;
    return to_utf8(name, out, cap);
}

void dictula_open_page(const uint8_t *url, size_t len) {
    wchar_t *wide = to_wide(url, len);
    if (wide && wcsncmp(wide, L"https://", 8) == 0) ShellExecuteW(NULL, L"open", wide, NULL, NULL, SW_SHOWNORMAL);
    free(wide);
}

static double monitor_scale(HMONITOR monitor) {
    typedef HRESULT(WINAPI * GetDpi)(HMONITOR, int, UINT *, UINT *);
    HMODULE shcore = LoadLibraryExW(L"shcore.dll", NULL, LOAD_LIBRARY_SEARCH_SYSTEM32);
    GetDpi get_dpi = shcore ? (GetDpi)(void *)GetProcAddress(shcore, "GetDpiForMonitor") : NULL;
    UINT dx = 96, dy = 96;
    if (get_dpi) get_dpi(monitor, 0, &dx, &dy);
    return dx >= 48 ? dx / 96.0 : 1.0;
}

uint32_t dictula_screen_height(void) {
    POINT origin = {0, 0};
    HMONITOR monitor = MonitorFromPoint(origin, MONITOR_DEFAULTTOPRIMARY);
    MONITORINFO info = {.cbSize = sizeof info};
    if (!GetMonitorInfoW(monitor, &info)) return 720;
    return (uint32_t)((info.rcWork.bottom - info.rcWork.top) / monitor_scale(monitor));
}

/* The settings window, if it has a size of its own now. */
static HWND settings_window(void) {
    HWND window = NULL;
    while ((window = FindWindowExW(NULL, window, L"BloodUiWindowClass", APP_NAME)) != NULL) {
        if (GetWindowThreadProcessId(window, NULL) == g_ui_thread) break;
    }
    if (!window || !IsWindowVisible(window) || IsIconic(window) || IsZoomed(window)) return NULL;
    return GetWindowLongPtrW(window, GWL_STYLE) & WS_THICKFRAME ? window : NULL;
}

uint64_t dictula_window_size(void) {
    HWND window = settings_window();
    RECT inside;
    UINT dpi = window ? GetDpiForWindow(window) : 0;
    if (!dpi || !GetClientRect(window, &inside)) return 0;
    return (uint64_t)MulDiv(inside.right, 96, (int)dpi) << 32 | (uint32_t)MulDiv(inside.bottom, 96, (int)dpi);
}

void dictula_window_resize(uint32_t width, uint32_t height) {
    HWND window = settings_window();
    RECT inside, frame;
    MONITORINFO info = {.cbSize = sizeof info};
    UINT dpi = window ? GetDpiForWindow(window) : 0;
    if (!dpi || !GetClientRect(window, &inside) || !GetWindowRect(window, &frame)) return;
    if (!GetMonitorInfoW(MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST), &info)) return;
    LONG w = MulDiv((int)width, (int)dpi, 96) + frame.right - frame.left - inside.right;
    LONG h = MulDiv((int)height, (int)dpi, 96) + frame.bottom - frame.top - inside.bottom;
    LONG x = max(min(frame.left, info.rcWork.right - w), info.rcWork.left);
    LONG y = max(min(frame.top, info.rcWork.bottom - h), info.rcWork.top);
    SetWindowPos(window, NULL, x, y, w, h, SWP_NOZORDER | SWP_NOACTIVATE);
}

uint64_t dictula_overlay_anchor(void) {
    POINT cursor = {0, 0};
    HWND front = GetForegroundWindow();
    GetCursorPos(&cursor);
    HMONITOR monitor = front ? MonitorFromWindow(front, MONITOR_DEFAULTTONEAREST) : MonitorFromPoint(cursor, MONITOR_DEFAULTTONEAREST);
    MONITORINFO info = {.cbSize = sizeof info};
    GetMonitorInfoW(monitor, &info);
    double scale = monitor_scale(monitor);
    double cx = info.rcMonitor.left + ((info.rcWork.left + info.rcWork.right) / 2.0 - info.rcMonitor.left) / scale;
    double cy = info.rcMonitor.top + (info.rcWork.bottom - info.rcMonitor.top) / scale;
    return (uint64_t)(uint32_t)(int32_t)cx << 32 | (uint32_t)(int32_t)cy;
}

/* Drawn from branding/crest-window.svg. */
static const uint8_t g_crest_png[] = {
#embed "crest.png"
};
/* A wallpaper tile that repeats without seams, and the ornament of a top left corner: white on black. */
static const uint8_t g_damask_png[] = {
#embed "damask.png"
};
static const uint8_t g_corner_png[] = {
#embed "corner.png"
};

/* Decodes a PNG and scales it, 4 bytes to a pixel. */
static bool png_scaled(const uint8_t *png, size_t png_len, uint8_t *rgba, uint32_t width, uint32_t height) {
    com_ready();
    IWICImagingFactory *wic = NULL;
    IWICStream *stream = NULL;
    IWICBitmapDecoder *decoder = NULL;
    IWICBitmapFrameDecode *frame = NULL;
    IWICFormatConverter *premultiplied = NULL, *straight = NULL;
    IWICBitmapScaler *scaler = NULL;
    HRESULT hr = CoCreateInstance(&DICTULA_CLSID_WICImagingFactory, NULL, CLSCTX_INPROC_SERVER, &DICTULA_IID_IWICImagingFactory, (void **)&wic);
    if (SUCCEEDED(hr)) hr = IWICImagingFactory_CreateStream(wic, &stream);
    if (SUCCEEDED(hr)) hr = IWICStream_InitializeFromMemory(stream, (BYTE *)png, (DWORD)png_len);
    if (SUCCEEDED(hr)) hr = IWICImagingFactory_CreateDecoderFromStream(wic, (IStream *)stream, NULL, WICDecodeMetadataCacheOnDemand, &decoder);
    if (SUCCEEDED(hr)) hr = IWICBitmapDecoder_GetFrame(decoder, 0, &frame);
    /* Scaling premultiplied colours keeps the edges clean. */
    if (SUCCEEDED(hr)) hr = IWICImagingFactory_CreateFormatConverter(wic, &premultiplied);
    if (SUCCEEDED(hr)) hr = IWICFormatConverter_Initialize(premultiplied, (IWICBitmapSource *)frame, &DICTULA_WIC_PRGBA, WICBitmapDitherTypeNone, NULL, 0.0, WICBitmapPaletteTypeCustom);
    if (SUCCEEDED(hr)) hr = IWICImagingFactory_CreateBitmapScaler(wic, &scaler);
    if (SUCCEEDED(hr)) hr = IWICBitmapScaler_Initialize(scaler, (IWICBitmapSource *)premultiplied, width, height, WICBitmapInterpolationModeFant);
    if (SUCCEEDED(hr)) hr = IWICImagingFactory_CreateFormatConverter(wic, &straight);
    if (SUCCEEDED(hr)) hr = IWICFormatConverter_Initialize(straight, (IWICBitmapSource *)scaler, &DICTULA_WIC_RGBA, WICBitmapDitherTypeNone, NULL, 0.0, WICBitmapPaletteTypeCustom);
    if (SUCCEEDED(hr)) hr = IWICFormatConverter_CopyPixels(straight, NULL, width * 4u, width * height * 4u, rgba);
    if (straight) IWICFormatConverter_Release(straight);
    if (scaler) IWICBitmapScaler_Release(scaler);
    if (premultiplied) IWICFormatConverter_Release(premultiplied);
    if (frame) IWICBitmapFrameDecode_Release(frame);
    if (decoder) IWICBitmapDecoder_Release(decoder);
    if (stream) IWICStream_Release(stream);
    if (wic) IWICImagingFactory_Release(wic);
    return SUCCEEDED(hr);
}

static size_t picture_bytes(size_t cap, uint32_t width, uint32_t height) {
    size_t bytes = (size_t)width * height * 4u;
    return width == 0 || height == 0 || width > 2048 || height > 2048 || cap < bytes ? 0 : bytes;
}

size_t dictula_crest(uint8_t *rgba, size_t cap, uint32_t size) {
    size_t bytes = picture_bytes(cap, size, size);
    return bytes && png_scaled(g_crest_png, sizeof g_crest_png, rgba, size, size) ? bytes : 0;
}

size_t dictula_ornament(uint8_t *rgba, size_t cap, uint32_t which, uint32_t color, uint32_t flip, uint32_t width, uint32_t height) {
    size_t bytes = picture_bytes(cap, width, height);
    uint8_t *mask = bytes ? malloc(bytes) : NULL;
    if (!mask) return 0;
    bool ok = which == DICTULA_DAMASK ? png_scaled(g_damask_png, sizeof g_damask_png, mask, width, height)
                                      : png_scaled(g_corner_png, sizeof g_corner_png, mask, width, height);
    for (uint32_t y = 0; ok && y < height; y++) {
        for (uint32_t x = 0; x < width; x++) {
            uint32_t from_x = flip & 1u ? width - 1 - x : x, from_y = flip & 2u ? height - 1 - y : y;
            uint8_t *to = rgba + ((size_t)y * width + x) * 4u;
            to[0] = (uint8_t)(color >> 16);
            to[1] = (uint8_t)(color >> 8);
            to[2] = (uint8_t)color;
            to[3] = mask[((size_t)from_y * width + from_x) * 4u];
        }
    }
    free(mask);
    return ok ? bytes : 0;
}

static double clock_seconds(void) {
    static LARGE_INTEGER per_second;
    LARGE_INTEGER now;
    if (per_second.QuadPart == 0) QueryPerformanceFrequency(&per_second);
    QueryPerformanceCounter(&now);
    return (double)now.QuadPart / (double)per_second.QuadPart;
}

uint64_t dictula_clock_function(void) { return (uint64_t)(uintptr_t)clock_seconds; }

/* A change reaches the windows as WM_SETTINGCHANGE, which wakes them. */
uint32_t dictula_system_look(void) {
    DWORD light = 1, bytes = sizeof light;
    RegGetValueW(HKEY_CURRENT_USER, L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize", L"AppsUseLightTheme", RRF_RT_REG_DWORD, NULL, &light, &bytes);
    /* Eight shades of the user's colour, 4 bytes each, from light to dark. Windows itself uses the
     * second in the dark and the fifth in the light. */
    BYTE shades[32];
    DWORD size = sizeof shades;
    uint32_t accent = light ? 0x0067C0 : 0x4CC2FF;
    if (RegGetValueW(HKEY_CURRENT_USER, L"Software\\Microsoft\\Windows\\CurrentVersion\\Explorer\\Accent", L"AccentPalette", RRF_RT_REG_BINARY, NULL, shades, &size) == ERROR_SUCCESS && size == sizeof shades) {
        const BYTE *shade = shades + (light ? 4 : 1) * 4;
        accent = (uint32_t)shade[0] << 16 | (uint32_t)shade[1] << 8 | shade[2];
    }
    return (light ? 1u << 24 : 0u) | accent;
}
