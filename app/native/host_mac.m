/* macOS implementation of host.h: AppKit for the menu bar and clipboard, an event tap for the keys,
 * AudioToolbox for sound. Key codes in settings are those of Windows on every system, so that the
 * settings mean the same everywhere; the table below translates them. */
#include "host.h"

#import <AVFoundation/AVFoundation.h>
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <AudioToolbox/AudioToolbox.h>
#import <Carbon/Carbon.h>
#import <CoreAudio/CoreAudio.h>
#import <ImageIO/ImageIO.h>
#import <ServiceManagement/ServiceManagement.h>
#import <objc/runtime.h>

#include <pthread.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <time.h>
#include <unistd.h>

static NSString *const APP_NAME = @"Count Dictula";
static NSString *const SHOW_NOTE = @"io.github.ultrathinker.count-dictula.show";
static NSString *const QUIT_NOTE = @"io.github.ultrathinker.count-dictula.quit";

/* Marks the keys we send ourselves, so the event tap leaves them alone. */
#define OWN_INPUT 0xD1C701A

/* ---- small queues ------------------------------------------------------------------------- */

#define QUEUE 64u
typedef struct {
    pthread_mutex_t lock;
    pthread_cond_t filled;
    uint32_t items[QUEUE];
    uint32_t head, count;
} Queue;

static Queue g_events = {.lock = PTHREAD_MUTEX_INITIALIZER, .filled = PTHREAD_COND_INITIALIZER};
static Queue g_ui_events = {.lock = PTHREAD_MUTEX_INITIALIZER, .filled = PTHREAD_COND_INITIALIZER};

static void queue_push(Queue *q, uint32_t item) {
    pthread_mutex_lock(&q->lock);
    if (q->count < QUEUE) q->items[(q->head + q->count++) % QUEUE] = item;
    pthread_cond_signal(&q->filled);
    pthread_mutex_unlock(&q->lock);
}

static uint32_t queue_pop_locked(Queue *q) {
    if (q->count == 0) return 0;
    uint32_t item = q->items[q->head];
    q->head = (q->head + 1u) % QUEUE;
    q->count--;
    return item;
}

static struct timespec in_ms(uint32_t ms) {
    return (struct timespec){.tv_sec = ms / 1000u, .tv_nsec = (long)(ms % 1000u) * 1000000l};
}

static void send_event(uint32_t event) { queue_push(&g_events, event); }

void dictula_ui_wake(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!NSApp) return;
        NSEvent *wake = [NSEvent otherEventWithType:NSEventTypeApplicationDefined location:NSZeroPoint modifierFlags:0 timestamp:0
                                       windowNumber:0 context:nil subtype:0 data1:0 data2:0];
        if (wake) [NSApp postEvent:wake atStart:NO];
    });
}

static void send_ui_event(uint32_t event) {
    queue_push(&g_ui_events, event);
    dictula_ui_wake();
}

void dictula_event_wake(void) { send_event(DICTULA_EV_WAKE); }
void dictula_cancel(void) { send_event(DICTULA_EV_CANCEL); }
void dictula_write(void) { send_event(DICTULA_EV_WRITE); }

uint32_t dictula_event_wait(uint32_t timeout_ms) {
    pthread_mutex_lock(&g_events.lock);
    uint32_t event = queue_pop_locked(&g_events);
    if (event == DICTULA_EV_NONE && timeout_ms > 0) {
        struct timespec wait = in_ms(timeout_ms);
        pthread_cond_timedwait_relative_np(&g_events.filled, &g_events.lock, &wait);
        event = queue_pop_locked(&g_events);
    }
    pthread_mutex_unlock(&g_events.lock);
    return event;
}

/* macOS slows down programs without windows; not while somebody is talking. */
void dictula_smooth(int32_t on) {
    @autoreleasepool {
        static id activity;
        if (on && !activity) {
            activity = [NSProcessInfo.processInfo beginActivityWithOptions:NSActivityUserInitiatedAllowingIdleSystemSleep | NSActivityLatencyCritical
                                                                    reason:@"Listening"];
        } else if (!on && activity) {
            [NSProcessInfo.processInfo endActivity:activity];
            activity = nil;
        }
    }
}

/* ---- text --------------------------------------------------------------------------------- */

static size_t to_utf8(NSString *text, uint8_t *out, size_t cap) {
    const char *utf8 = text.UTF8String;
    if (!utf8) return 0;
    size_t len = strlen(utf8);
    if (len > cap) {
        len = cap;
        while (len > 0 && ((uint8_t)utf8[len] & 0xC0u) == 0x80u) len--; /* never split a character */
    }
    memcpy(out, utf8, len);
    return len;
}

static NSString *to_string(const uint8_t *text, size_t len) {
    return [[NSString alloc] initWithBytes:text length:len encoding:NSUTF8StringEncoding];
}

/* ---- keys --------------------------------------------------------------------------------- */

enum {
    VK_RETURN = 0x0D, VK_CAPITAL = 0x14, VK_ESCAPE = 0x1B, VK_LSHIFT = 0xA0, VK_RSHIFT = 0xA1, VK_LCONTROL = 0xA2,
    VK_RCONTROL = 0xA3, VK_LMENU = 0xA4, VK_RMENU = 0xA5, VK_LWIN = 0x5B, VK_APPS = 0x5D, VK_F1 = 0x70, VK_F20 = 0x83
};

typedef struct {
    uint16_t vk, mac;
    const char *name;
} Key;

static const Key KEYS[] = {
    {'A', kVK_ANSI_A, "A"}, {'B', kVK_ANSI_B, "B"}, {'C', kVK_ANSI_C, "C"}, {'D', kVK_ANSI_D, "D"}, {'E', kVK_ANSI_E, "E"},
    {'F', kVK_ANSI_F, "F"}, {'G', kVK_ANSI_G, "G"}, {'H', kVK_ANSI_H, "H"}, {'I', kVK_ANSI_I, "I"}, {'J', kVK_ANSI_J, "J"},
    {'K', kVK_ANSI_K, "K"}, {'L', kVK_ANSI_L, "L"}, {'M', kVK_ANSI_M, "M"}, {'N', kVK_ANSI_N, "N"}, {'O', kVK_ANSI_O, "O"},
    {'P', kVK_ANSI_P, "P"}, {'Q', kVK_ANSI_Q, "Q"}, {'R', kVK_ANSI_R, "R"}, {'S', kVK_ANSI_S, "S"}, {'T', kVK_ANSI_T, "T"},
    {'U', kVK_ANSI_U, "U"}, {'V', kVK_ANSI_V, "V"}, {'W', kVK_ANSI_W, "W"}, {'X', kVK_ANSI_X, "X"}, {'Y', kVK_ANSI_Y, "Y"},
    {'Z', kVK_ANSI_Z, "Z"}, {'0', kVK_ANSI_0, "0"}, {'1', kVK_ANSI_1, "1"}, {'2', kVK_ANSI_2, "2"}, {'3', kVK_ANSI_3, "3"},
    {'4', kVK_ANSI_4, "4"}, {'5', kVK_ANSI_5, "5"}, {'6', kVK_ANSI_6, "6"}, {'7', kVK_ANSI_7, "7"}, {'8', kVK_ANSI_8, "8"},
    {'9', kVK_ANSI_9, "9"}, {0x20, kVK_Space, "Space"}, {VK_RETURN, kVK_Return, "Return"}, {VK_RETURN, kVK_ANSI_KeypadEnter, "Return"}, {0x09, kVK_Tab, "Tab"},
    {0x08, kVK_Delete, "Delete"}, {VK_ESCAPE, kVK_Escape, "Esc"}, {0x2E, kVK_ForwardDelete, "Forward Delete"},
    {0x24, kVK_Home, "Home"}, {0x23, kVK_End, "End"}, {0x21, kVK_PageUp, "Page Up"}, {0x22, kVK_PageDown, "Page Down"},
    {0x25, kVK_LeftArrow, "Left"}, {0x26, kVK_UpArrow, "Up"}, {0x27, kVK_RightArrow, "Right"}, {0x28, kVK_DownArrow, "Down"},
    {0xC0, kVK_ANSI_Grave, "`"}, {0xBD, kVK_ANSI_Minus, "-"}, {0xBB, kVK_ANSI_Equal, "="}, {0xDB, kVK_ANSI_LeftBracket, "["},
    {0xDD, kVK_ANSI_RightBracket, "]"}, {0xDC, kVK_ANSI_Backslash, "\\"}, {0xBA, kVK_ANSI_Semicolon, ";"}, {0xDE, kVK_ANSI_Quote, "'"},
    {0xBC, kVK_ANSI_Comma, ","}, {0xBE, kVK_ANSI_Period, "."}, {0xBF, kVK_ANSI_Slash, "/"}, {0xE2, kVK_ISO_Section, "Section"},
    {0x60, kVK_ANSI_Keypad0, "Keypad 0"}, {0x61, kVK_ANSI_Keypad1, "Keypad 1"}, {0x62, kVK_ANSI_Keypad2, "Keypad 2"},
    {0x63, kVK_ANSI_Keypad3, "Keypad 3"}, {0x64, kVK_ANSI_Keypad4, "Keypad 4"}, {0x65, kVK_ANSI_Keypad5, "Keypad 5"},
    {0x66, kVK_ANSI_Keypad6, "Keypad 6"}, {0x67, kVK_ANSI_Keypad7, "Keypad 7"}, {0x68, kVK_ANSI_Keypad8, "Keypad 8"},
    {0x69, kVK_ANSI_Keypad9, "Keypad 9"}, {0x6A, kVK_ANSI_KeypadMultiply, "Keypad *"}, {0x6B, kVK_ANSI_KeypadPlus, "Keypad +"},
    {0x6D, kVK_ANSI_KeypadMinus, "Keypad -"}, {0x6E, kVK_ANSI_KeypadDecimal, "Keypad ."}, {0x6F, kVK_ANSI_KeypadDivide, "Keypad /"},
    {0x70, kVK_F1, "F1"}, {0x71, kVK_F2, "F2"}, {0x72, kVK_F3, "F3"}, {0x73, kVK_F4, "F4"}, {0x74, kVK_F5, "F5"}, {0x75, kVK_F6, "F6"},
    {0x76, kVK_F7, "F7"}, {0x77, kVK_F8, "F8"}, {0x78, kVK_F9, "F9"}, {0x79, kVK_F10, "F10"}, {0x7A, kVK_F11, "F11"}, {0x7B, kVK_F12, "F12"},
    {0x7C, kVK_F13, "F13"}, {0x7D, kVK_F14, "F14"}, {0x7E, kVK_F15, "F15"}, {0x7F, kVK_F16, "F16"}, {0x80, kVK_F17, "F17"},
    {0x81, kVK_F18, "F18"}, {0x82, kVK_F19, "F19"}, {VK_F20, kVK_F20, "F20"},
    {VK_LSHIFT, kVK_Shift, "Shift"}, {VK_RSHIFT, kVK_RightShift, "Right Shift"}, {VK_LCONTROL, kVK_Control, "Control"},
    {VK_RCONTROL, kVK_RightControl, "Right Control"}, {VK_LMENU, kVK_Option, "Option"}, {VK_RMENU, kVK_RightOption, "Right Option"},
    {VK_LWIN, kVK_Command, "Command"}, {VK_APPS, kVK_RightCommand, "Right Command"}, {VK_CAPITAL, kVK_CapsLock, "Caps Lock"},
};

static const Key *key_by(uint32_t code, bool mac) {
    for (size_t i = 0; i < sizeof KEYS / sizeof *KEYS; i++) {
        if ((mac ? KEYS[i].mac : KEYS[i].vk) == code) return &KEYS[i];
    }
    return NULL;
}

/* A recording to hear instead of the microphone. */
static float *g_pretend;
static size_t g_pretend_count;

static _Atomic uint32_t g_shortcut, g_hold_key, g_recorded, g_mouse_button, g_enter_button;
static atomic_bool g_recording, g_cancel_on, g_keys_allowed;
static bool g_shortcut_down, g_escape_down, g_return_down, g_hold_down, g_hold_sent, g_mouse_down;
static uint32_t g_recorded_key; /* ended the recording of a shortcut, and is still down */
static uint32_t g_enter_held; /* the button that went down for it, whatever is chosen when it comes up */
static CFMachPortRef g_tap;

static uint32_t modifiers_of(CGEventFlags flags) {
    uint32_t mods = 0;
    if (flags & kCGEventFlagMaskControl) mods |= DICTULA_MOD_CTRL;
    if (flags & kCGEventFlagMaskShift) mods |= DICTULA_MOD_SHIFT;
    if (flags & kCGEventFlagMaskAlternate) mods |= DICTULA_MOD_ALT;
    if (flags & kCGEventFlagMaskCommand) mods |= DICTULA_MOD_WIN;
    return mods;
}

/* The bit that tells whether this modifier key itself is down, or 0 for other keys. */
static uint64_t own_bit(uint32_t vk) {
    switch (vk) {
        case VK_LCONTROL: return 0x1;
        case VK_LSHIFT: return 0x2;
        case VK_RSHIFT: return 0x4;
        case VK_LWIN: return 0x8;
        case VK_APPS: return 0x10;
        case VK_LMENU: return 0x20;
        case VK_RMENU: return 0x40;
        case VK_RCONTROL: return 0x2000;
        default: return 0;
    }
}

static uint32_t modifier_of(uint32_t vk) {
    switch (vk) {
        case VK_LCONTROL: case VK_RCONTROL: return DICTULA_MOD_CTRL;
        case VK_LSHIFT: case VK_RSHIFT: return DICTULA_MOD_SHIFT;
        case VK_LMENU: case VK_RMENU: return DICTULA_MOD_ALT;
        case VK_LWIN: case VK_APPS: return DICTULA_MOD_WIN;
        default: return 0;
    }
}

/* Keys that type something need a modifier, or the shortcut would eat ordinary typing. */
static bool works_alone(uint32_t vk) { return vk >= VK_F1 && vk <= VK_F20; }

/* Returns whether the key goes on to the program in front. */
static bool on_key(uint32_t vk, bool down, uint32_t mods) {
    bool modifier = own_bit(vk) != 0;
    if (g_recording) {
        if (modifier) return true;
        if (down) {
            if (vk == VK_ESCAPE && mods == 0) g_recorded = 0;
            else if (mods == 0 && !works_alone(vk)) return false;
            else g_recorded = mods << 16 | vk;
            g_recording = false;
            g_recorded_key = vk;
            send_ui_event(DICTULA_UI_SHORTCUT);
        }
        return false;
    }

    if (vk == g_recorded_key) { /* its release belongs to the recording, not to dictation */
        if (!down) g_recorded_key = 0;
        return false;
    }

    /* Enter while listening. With other modifiers than that of the hold key it means something else. */
    if (vk == VK_RETURN && ((g_cancel_on && !(mods & ~modifier_of(g_hold_key))) || g_return_down)) {
        if (down && !g_return_down) send_event(DICTULA_EV_WRITE);
        g_return_down = down;
        return false;
    }

    uint32_t hold = g_hold_key;
    if (hold != 0 && vk == hold) {
        if (down && !g_hold_down) {
            g_hold_down = true;
            g_hold_sent = (mods & ~modifier_of(vk)) == 0;
            if (g_hold_sent) send_event(DICTULA_EV_HOLD_DOWN);
        } else if (!down && g_hold_down) {
            g_hold_down = false;
            if (g_hold_sent) send_event(DICTULA_EV_HOLD_UP);
            g_hold_sent = false;
        }
        return modifier;
    }
    if (down && g_hold_sent && !modifier && vk != VK_ESCAPE) send_event(DICTULA_EV_HOLD_COMBO);

    uint32_t shortcut = g_shortcut;
    if (shortcut != 0 && vk == (shortcut & 0xFFFFu)) {
        if (!down && g_shortcut_down) {
            g_shortcut_down = false;
            return false;
        }
        if (down && g_shortcut_down) return false; /* auto-repeat */
        if (down && mods == shortcut >> 16) {
            g_shortcut_down = true;
            send_event(DICTULA_EV_TOGGLE);
            return false;
        }
    }
    if (vk == VK_ESCAPE && (g_cancel_on || g_escape_down)) {
        if (down && !g_escape_down) send_event(DICTULA_EV_CANCEL);
        g_escape_down = down;
        return false;
    }
    return true;
}

/* The buttons are 4, 5 and 6 in the settings: middle, back and forward. */
static bool on_button(uint32_t button, bool down) {
    if ((down && button == g_enter_button) || (!down && button == g_enter_held)) {
        /* The listening thread presses the key: after a text that is still being written. */
        if (down) send_event(DICTULA_EV_SEND);
        g_enter_held = down ? button : 0;
        return false;
    }
    if (button == g_mouse_button && (down || g_mouse_down)) {
        g_mouse_down = down;
        send_event(down ? DICTULA_EV_MOUSE_DOWN : DICTULA_EV_MOUSE_UP);
        return false;
    }
    return true;
}

static CGEventRef on_input(CGEventTapProxy proxy, CGEventType type, CGEventRef event, void *unused) {
    (void)proxy;
    (void)unused;
    if (type == kCGEventTapDisabledByTimeout || type == kCGEventTapDisabledByUserInput) {
        if (g_tap) CGEventTapEnable(g_tap, true);
        return event;
    }
    if (CGEventGetIntegerValueField(event, kCGEventSourceUserData) == OWN_INPUT) return event;
    bool pass = true;
    if (type == kCGEventOtherMouseDown || type == kCGEventOtherMouseUp) {
        int64_t number = CGEventGetIntegerValueField(event, kCGMouseEventButtonNumber);
        if (number >= 2 && number <= 4) pass = on_button((uint32_t)number + 2u, type == kCGEventOtherMouseDown);
    } else {
        CGEventFlags flags = CGEventGetFlags(event);
        const Key *key = key_by((uint32_t)CGEventGetIntegerValueField(event, kCGKeyboardEventKeycode), true);
        if (!key) return event;
        bool down = type == kCGEventKeyDown;
        if (type == kCGEventFlagsChanged) down = key->vk == VK_CAPITAL ? (flags & kCGEventFlagMaskAlphaShift) != 0 : (flags & own_bit(key->vk)) != 0;
        pass = on_key(key->vk, down, modifiers_of(flags));
    }
    return pass ? event : NULL;
}

/* Releases that nobody will report: the screen is being locked, or the Mac goes to sleep. The
 * microphone must not stay open there, so what was said so far is written. */
static void let_go(void) {
    if (g_hold_sent) send_event(DICTULA_EV_HOLD_UP);
    if (g_cancel_on) send_event(DICTULA_EV_WRITE);
    g_shortcut_down = g_escape_down = g_return_down = g_hold_down = g_hold_sent = g_mouse_down = false;
    g_enter_held = 0;
    g_recorded_key = 0;
}

static CFRunLoopRef g_keys_loop; /* its thread owns all of the above */

/* The tap needs the user's permission, which may come at any time, and may be taken away again. */
static void *input_thread(void *unused) {
    (void)unused;
    pthread_setname_np("keys");
    g_keys_loop = CFRunLoopGetCurrent();
    for (;;) {
        @autoreleasepool {
            CGEventMask mask = CGEventMaskBit(kCGEventKeyDown) | CGEventMaskBit(kCGEventKeyUp) | CGEventMaskBit(kCGEventFlagsChanged) |
                               CGEventMaskBit(kCGEventOtherMouseDown) | CGEventMaskBit(kCGEventOtherMouseUp);
            CFMachPortRef tap = AXIsProcessTrusted() ? CGEventTapCreate(kCGSessionEventTap, kCGHeadInsertEventTap, kCGEventTapOptionDefault, mask, on_input, NULL) : NULL;
            if (tap) {
                CFRunLoopSourceRef source = CFMachPortCreateRunLoopSource(NULL, tap, 0);
                g_tap = tap;
                CFRunLoopAddSource(CFRunLoopGetCurrent(), source, kCFRunLoopCommonModes);
                CGEventTapEnable(tap, true);
                g_keys_allowed = true;
                dictula_ui_wake();
                while (AXIsProcessTrusted() && CFMachPortIsValid(tap)) CFRunLoopRunInMode(kCFRunLoopDefaultMode, 2.0, false);
                g_tap = NULL;
                CFRunLoopRemoveSource(CFRunLoopGetCurrent(), source, kCFRunLoopCommonModes);
                CFMachPortInvalidate(tap);
                CFRelease(source);
                CFRelease(tap);
                g_keys_allowed = false;
                dictula_ui_wake();
            }
            sleep(1);
        }
    }
    return NULL;
}

void dictula_keys_set(uint32_t shortcut, uint32_t hold_key, uint32_t mouse_button, uint32_t enter_button) {
    g_shortcut = shortcut;
    g_hold_key = hold_key;
    g_mouse_button = mouse_button;
    g_enter_button = enter_button;
}

void dictula_cancel_key(int32_t on) { g_cancel_on = on != 0; }
void dictula_shortcut_record(int32_t on) { g_recording = on != 0; }
uint32_t dictula_shortcut_recorded(void) { return g_recorded; }

size_t dictula_shortcut_name(uint32_t packed, uint8_t *out, size_t cap) {
    @autoreleasepool {
        uint32_t mods = packed >> 16;
        const Key *key = key_by(packed & 0xFFFFu, false);
        if (!key) return 0;
        NSMutableString *name = [NSMutableString string];
        if (mods & DICTULA_MOD_CTRL) [name appendString:@"Control + "];
        if (mods & DICTULA_MOD_ALT) [name appendString:@"Option + "];
        if (mods & DICTULA_MOD_SHIFT) [name appendString:@"Shift + "];
        if (mods & DICTULA_MOD_WIN) [name appendString:@"Command + "];
        [name appendString:@(key->name)];
        return to_utf8(name, out, cap);
    }
}

/* A key press of our own, with exactly these modifiers whatever is held down. */
static void press(CGKeyCode key, CGEventFlags flags) {
    CGEventSourceRef source = CGEventSourceCreate(kCGEventSourceStatePrivate);
    for (int down = 1; down >= 0; down--) {
        CGEventRef event = CGEventCreateKeyboardEvent(source, key, down != 0);
        if (!event) continue;
        CGEventSetFlags(event, flags);
        CGEventSetIntegerValueField(event, kCGEventSourceUserData, OWN_INPUT);
        CGEventPost(kCGSessionEventTap, event);
        CFRelease(event);
    }
    if (source) CFRelease(source);
}

void dictula_press_enter(uint32_t after_ms) {
    if (after_ms) usleep(after_ms * 1000u);
    press(kVK_Return, 0);
}

/* ---- permissions -------------------------------------------------------------------------- */

static bool mic_allowed(void) { return [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio] == AVAuthorizationStatusAuthorized; }

uint32_t dictula_permissions_missing(void) {
    @autoreleasepool { return (g_keys_allowed ? 0u : DICTULA_NEEDS_KEYS) | (g_pretend || mic_allowed() ? 0u : DICTULA_NEEDS_MIC); }
}

void dictula_permissions_ask(void) {
    @autoreleasepool {
        if ([AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio] == AVAuthorizationStatusNotDetermined) {
            [AVCaptureDevice requestAccessForMediaType:AVMediaTypeAudio completionHandler:^(BOOL granted) { (void)granted; dictula_ui_wake(); }];
        } else if (!mic_allowed()) {
            [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"]];
        } else if (!g_keys_allowed) {
            /* The question puts the program on the list in the settings and has a button that opens them. */
            static bool asked;
            if (asked) [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"]];
            else AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)@{(__bridge id)kAXTrustedCheckOptionPrompt : @YES});
            asked = true;
        }
    }
}

/* ---- menu bar ----------------------------------------------------------------------------- */

static const uint8_t g_menu_idle_png[] = {
#embed "menu-idle.png"
};
static const uint8_t g_menu_listening_png[] = {
#embed "menu-listening.png"
};
static const uint8_t g_menu_busy_png[] = {
#embed "menu-busy.png"
};

static _Atomic uint32_t g_tray_state;

@interface DictulaMenu : NSObject <NSMenuDelegate>
@property(strong) NSStatusItem *item;
@property(strong) NSArray<NSImage *> *pictures;
@property(strong) NSMenuItem *toggle;
@end

@implementation DictulaMenu
- (void)start {
    NSImage *(^picture)(const uint8_t *, size_t) = ^(const uint8_t *png, size_t len) {
        NSImage *image = [[NSImage alloc] initWithData:[NSData dataWithBytes:png length:len]];
        image.size = NSMakeSize(18, 18);
        return image;
    };
    self.pictures = @[
        picture(g_menu_idle_png, sizeof g_menu_idle_png), picture(g_menu_listening_png, sizeof g_menu_listening_png),
        picture(g_menu_busy_png, sizeof g_menu_busy_png)
    ];
    self.item = [NSStatusBar.systemStatusBar statusItemWithLength:NSSquareStatusItemLength];
    NSMenu *menu = [[NSMenu alloc] init];
    menu.delegate = self;
    self.toggle = [menu addItemWithTitle:@"Start listening" action:@selector(onToggle) keyEquivalent:@""];
    [menu addItem:NSMenuItem.separatorItem];
    [menu addItemWithTitle:@"Settings…" action:@selector(onSettings) keyEquivalent:@","];
    [menu addItemWithTitle:@"Quit Count Dictula" action:@selector(onQuit) keyEquivalent:@"q"];
    for (NSMenuItem *entry in menu.itemArray) entry.target = self;
    self.item.menu = menu;
    [self show];
}
- (void)show {
    uint32_t state = g_tray_state;
    NSString *const tips[] = {APP_NAME, @"Count Dictula - listening", @"Count Dictula - writing"};
    if (state > DICTULA_TRAY_BUSY) state = DICTULA_TRAY_IDLE;
    self.item.button.image = self.pictures[state];
    self.item.button.toolTip = tips[state];
}
- (void)menuWillOpen:(NSMenu *)menu {
    (void)menu;
    self.toggle.title = g_tray_state == DICTULA_TRAY_LISTENING ? @"Stop and write" : @"Start listening";
}
- (void)onToggle { send_event(DICTULA_EV_TOGGLE); }
- (void)onSettings { send_ui_event(DICTULA_UI_SETTINGS); }
- (void)onQuit { send_ui_event(DICTULA_UI_QUIT); }
- (void)onAway {
    if (!g_keys_loop) return;
    CFRunLoopPerformBlock(g_keys_loop, kCFRunLoopDefaultMode, ^{ let_go(); });
    CFRunLoopWakeUp(g_keys_loop);
}
/* The settings may have to fit another screen. */
- (void)onScreens { dictula_ui_wake(); }
- (void)onReopen:(NSAppleEventDescriptor *)event withReply:(NSAppleEventDescriptor *)reply {
    (void)event;
    (void)reply;
    send_ui_event(DICTULA_UI_SETTINGS);
}
@end

static DictulaMenu *g_menu;
static bool g_at_login;

int32_t dictula_host_at_login(void) { return g_at_login; }

/* Finishes starting, as an ordinary program would, and looks at why the system opened this one. */
static void finish_launching(void) {
    __block bool launched = false;
    id watch = [NSNotificationCenter.defaultCenter addObserverForName:NSApplicationDidFinishLaunchingNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
        (void)note;
        NSAppleEventDescriptor *event = NSAppleEventManager.sharedAppleEventManager.currentAppleEvent;
        g_at_login = event.eventID == kAEOpenApplication && [event paramDescriptorForKeyword:keyAEPropData].enumCodeValue == keyAELaunchedAsLogInItem;
        launched = true;
    }];
    [NSApp finishLaunching];
    for (int i = 0; i < 10 && !launched; i++) {
        NSEvent *event = [NSApp nextEventMatchingMask:NSEventMaskAny untilDate:[NSDate dateWithTimeIntervalSinceNow:0.05] inMode:NSDefaultRunLoopMode dequeue:YES];
        if (event) [NSApp sendEvent:event];
    }
    [NSNotificationCenter.defaultCenter removeObserver:watch];
}

/* The window library makes the program an ordinary one with a Dock icon. The Count lives in the menu bar. */
static void stay_out_of_the_dock(void) {
    Method method = class_getInstanceMethod(NSApplication.class, @selector(setActivationPolicy:));
    BOOL (*original)(id, SEL, NSApplicationActivationPolicy) = (void *)method_getImplementation(method);
    method_setImplementation(method, imp_implementationWithBlock(^BOOL(id app, NSApplicationActivationPolicy policy) {
        (void)policy;
        return original(app, @selector(setActivationPolicy:), NSApplicationActivationPolicyAccessory);
    }));
}

uint32_t dictula_ui_event(void) {
    /* Opening the program again shows its settings. The window library replaces the handler when it starts. */
    @autoreleasepool {
        static const void *seen = &seen;
        const void *delegate = (__bridge const void *)NSApp.delegate;
        if (g_menu && seen != delegate) {
            seen = delegate;
            [NSAppleEventManager.sharedAppleEventManager setEventHandler:g_menu andSelector:@selector(onReopen:withReply:)
                                                           forEventClass:kCoreEventClass andEventID:kAEReopenApplication];
        }
    }
    pthread_mutex_lock(&g_ui_events.lock);
    uint32_t event = queue_pop_locked(&g_ui_events);
    pthread_mutex_unlock(&g_ui_events.lock);
    return event;
}

void dictula_tray_state(uint32_t state) {
    if (atomic_exchange(&g_tray_state, state) == state) return;
    dispatch_async(dispatch_get_main_queue(), ^{ [g_menu show]; });
}

/* ---- start and end ------------------------------------------------------------------------ */

static NSString *support_folder(void) {
    NSString *folder = [NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject stringByAppendingPathComponent:APP_NAME];
    [NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:nil];
    return folder;
}

static int g_lock = -1;

/* The running copy holds this file locked. */
static bool take_lock(void) {
    if (g_lock < 0) g_lock = open([support_folder() stringByAppendingPathComponent:@"running"].fileSystemRepresentation, O_CREAT | O_RDWR | O_CLOEXEC, 0600);
    return g_lock < 0 || flock(g_lock, LOCK_EX | LOCK_NB) == 0;
}

static void tell_others(NSString *note) {
    [NSDistributedNotificationCenter.defaultCenter postNotificationName:note object:nil userInfo:nil deliverImmediately:YES];
}

int32_t dictula_host_quit_other(void) {
    @autoreleasepool {
        for (int tries = 0; tries < 300; tries++) {
            if (take_lock()) return 0;
            if (tries % 20 == 0) tell_others(QUIT_NOTE);
            usleep(100000);
        }
        return 1;
    }
}

int32_t dictula_host_start(int32_t separate) {
    if (!separate && !take_lock()) {
        tell_others(SHOW_NOTE);
        return 1;
    }
    @autoreleasepool {
        [NSApplication sharedApplication];
        stay_out_of_the_dock();
        [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
        finish_launching();
        g_keys_allowed = AXIsProcessTrusted();
        g_menu = [[DictulaMenu alloc] init];
        [g_menu start];
        NSDistributedNotificationCenter *notes = NSDistributedNotificationCenter.defaultCenter;
        NSNotificationCenter *system = NSWorkspace.sharedWorkspace.notificationCenter;
        [notes addObserver:g_menu selector:@selector(onAway) name:@"com.apple.screenIsLocked" object:nil suspensionBehavior:NSNotificationSuspensionBehaviorDeliverImmediately];
        [system addObserver:g_menu selector:@selector(onAway) name:NSWorkspaceWillSleepNotification object:nil];
        [system addObserver:g_menu selector:@selector(onAway) name:NSWorkspaceSessionDidResignActiveNotification object:nil];
        [NSNotificationCenter.defaultCenter addObserver:g_menu selector:@selector(onScreens) name:NSApplicationDidChangeScreenParametersNotification object:nil];
        if (!separate) {
            [notes addObserver:g_menu selector:@selector(onSettings) name:SHOW_NOTE object:nil suspensionBehavior:NSNotificationSuspensionBehaviorDeliverImmediately];
            [notes addObserver:g_menu selector:@selector(onQuit) name:QUIT_NOTE object:nil suspensionBehavior:NSNotificationSuspensionBehaviorDeliverImmediately];
        }
    }
    pthread_t thread;
    if (pthread_create(&thread, NULL, input_thread, NULL) != 0) return 2;
    pthread_detach(thread);
    return 0;
}

void dictula_host_stop(void) {
    if (g_menu.item) [NSStatusBar.systemStatusBar removeStatusItem:g_menu.item];
    g_menu = nil;
}

/* ---- microphone --------------------------------------------------------------------------- */

static NSArray<NSArray<NSString *> *> *g_mics; /* id and name */

static NSString *device_text(AudioObjectID device, AudioObjectPropertySelector what) {
    AudioObjectPropertyAddress address = {what, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
    CFStringRef text = NULL;
    UInt32 size = sizeof text;
    return AudioObjectGetPropertyData(device, &address, 0, NULL, &size, &text) == noErr && text ? CFBridgingRelease(text) : nil;
}

uint32_t dictula_mic_refresh(void) {
    @autoreleasepool {
        NSMutableArray *mics = [NSMutableArray array];
        AudioObjectPropertyAddress address = {kAudioHardwarePropertyDevices, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
        UInt32 size = 0;
        if (AudioObjectGetPropertyDataSize(kAudioObjectSystemObject, &address, 0, NULL, &size) == noErr && size > 0) {
            AudioObjectID *devices = malloc(size);
            if (devices && AudioObjectGetPropertyData(kAudioObjectSystemObject, &address, 0, NULL, &size, devices) == noErr) {
                for (UInt32 i = 0; i < size / sizeof *devices && mics.count < 32; i++) {
                    AudioObjectPropertyAddress streams = {kAudioDevicePropertyStreams, kAudioObjectPropertyScopeInput, kAudioObjectPropertyElementMain};
                    UInt32 bytes = 0;
                    if (AudioObjectGetPropertyDataSize(devices[i], &streams, 0, NULL, &bytes) != noErr || bytes == 0) continue;
                    NSString *uid = device_text(devices[i], kAudioDevicePropertyDeviceUID), *name = device_text(devices[i], kAudioObjectPropertyName);
                    if (uid.length && name.length) [mics addObject:@[ uid, name ]];
                }
            }
            free(devices);
        }
        g_mics = mics;
        return (uint32_t)mics.count;
    }
}

size_t dictula_mic_name(uint32_t index, uint8_t *out, size_t cap) { return index < g_mics.count ? to_utf8(g_mics[index][1], out, cap) : 0; }
size_t dictula_mic_id(uint32_t index, uint8_t *out, size_t cap) { return index < g_mics.count ? to_utf8(g_mics[index][0], out, cap) : 0; }

/* The system's sound thread fills this ring, so nothing is lost while the recognizer is busy. It
 * holds three minutes. */
#define RING (16000u * 180u)
static pthread_mutex_t g_ring_lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t g_ring_filled = PTHREAD_COND_INITIALIZER;
static float *g_ring;
static size_t g_ring_head, g_ring_count;
static float g_levels[128], g_level_sum;
static size_t g_level_head, g_level_count, g_level_fill;
static atomic_bool g_mic_stop, g_mic_lost;
static bool g_mic_on;
static AudioQueueRef g_mic;
static pthread_t g_pretend_thread;
static bool g_pretending;
static void ring_write(const float *samples, size_t n) { /* NULL: silence */
    pthread_mutex_lock(&g_ring_lock);
    for (size_t i = 0; i < n; i++) {
        float x = samples ? samples[i] : 0.0f;
        if (g_ring_count < RING) g_ring[(g_ring_head + g_ring_count++) % RING] = x;
        g_level_sum += x * x;
        if (++g_level_fill < DICTULA_LEVEL_SAMPLES) continue;
        if (g_level_count < 128) g_levels[(g_level_head + g_level_count++) % 128] = g_level_sum / DICTULA_LEVEL_SAMPLES;
        g_level_sum = 0.0f;
        g_level_fill = 0;
    }
    pthread_cond_signal(&g_ring_filled);
    pthread_mutex_unlock(&g_ring_lock);
}

size_t dictula_mic_levels(float *out, size_t cap) {
    size_t n = 0;
    pthread_mutex_lock(&g_ring_lock);
    for (; n < cap && g_level_count > 0; g_level_count--) {
        out[n++] = g_levels[g_level_head];
        g_level_head = (g_level_head + 1) % 128;
    }
    pthread_mutex_unlock(&g_ring_lock);
    return n;
}

static void on_sound(void *unused, AudioQueueRef queue, AudioQueueBufferRef buffer, const AudioTimeStamp *when, UInt32 packets, const AudioStreamPacketDescription *about) {
    (void)unused;
    (void)when;
    (void)packets;
    (void)about;
    if (g_mic_stop) return;
    ring_write(buffer->mAudioData, buffer->mAudioDataByteSize / sizeof(float));
    AudioQueueEnqueueBuffer(queue, buffer, 0, NULL);
}

/* The queue stops by itself when its device goes away. */
static void on_running(void *unused, AudioQueueRef queue, AudioQueuePropertyID property) {
    (void)unused;
    UInt32 running = 1, size = sizeof running;
    if (g_mic_stop || AudioQueueGetProperty(queue, property, &running, &size) != noErr || running) return;
    g_mic_lost = true;
    pthread_mutex_lock(&g_ring_lock);
    pthread_cond_signal(&g_ring_filled);
    pthread_mutex_unlock(&g_ring_lock);
}

void dictula_mic_pretend(const float *samples, size_t count) {
    g_pretend = malloc(count * sizeof *samples);
    if (g_pretend) memcpy(g_pretend, samples, count * sizeof *samples);
    g_pretend_count = g_pretend ? count : 0;
}

static double clock_seconds(void) { return (double)clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e9; }

static void *pretend_thread(void *unused) {
    (void)unused;
    double start = clock_seconds();
    size_t sent = 0;
    while (!g_mic_stop) {
        usleep(20000);
        size_t due = (size_t)((clock_seconds() - start) * 16000.0);
        size_t end = due < g_pretend_count ? due : g_pretend_count;
        if (sent < end) ring_write(g_pretend + sent, end - sent);
        if (due > end && due > sent) ring_write(NULL, due - (sent > end ? sent : end));
        sent = due;
    }
    return NULL;
}

void dictula_mic_close(void) {
    @autoreleasepool {
        g_mic_stop = true;
        if (g_pretending) pthread_join(g_pretend_thread, NULL);
        g_pretending = false;
        if (g_mic) {
            AudioQueueRemovePropertyListener(g_mic, kAudioQueueProperty_IsRunning, on_running, NULL);
            AudioQueueStop(g_mic, true);
            AudioQueueDispose(g_mic, true);
        }
        g_mic = NULL;
        g_mic_on = false;
    }
}

int32_t dictula_mic_open(const uint8_t *id, size_t id_len) {
    @autoreleasepool {
        dictula_mic_close();
        if (!g_ring) g_ring = malloc(RING * sizeof *g_ring);
        if (!g_ring) return 1;
        pthread_mutex_lock(&g_ring_lock);
        g_ring_head = g_ring_count = 0;
        g_level_head = g_level_count = g_level_fill = 0;
        g_level_sum = 0.0f;
        pthread_mutex_unlock(&g_ring_lock);
        g_mic_stop = false;
        g_mic_lost = false;
        if (g_pretend) {
            g_pretending = pthread_create(&g_pretend_thread, NULL, pretend_thread, NULL) == 0;
            g_mic_on = g_pretending;
            return g_pretending ? 0 : 1;
        }
        if (!mic_allowed()) {
            if ([AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio] == AVAuthorizationStatusNotDetermined) dictula_permissions_ask();
            return 1;
        }
        /* macOS converts whatever the device delivers to what the recognizer needs. */
        AudioStreamBasicDescription format = {
            .mSampleRate = 16000, .mFormatID = kAudioFormatLinearPCM, .mFormatFlags = kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            .mBytesPerPacket = 4, .mFramesPerPacket = 1, .mBytesPerFrame = 4, .mChannelsPerFrame = 1, .mBitsPerChannel = 32,
        };
        OSStatus status = AudioQueueNewInput(&format, on_sound, NULL, NULL, NULL, 0, &g_mic);
        if (status == noErr && id_len) {
            NSString *uid = to_string(id, id_len);
            CFStringRef device = (__bridge CFStringRef)uid;
            status = device ? AudioQueueSetProperty(g_mic, kAudioQueueProperty_CurrentDevice, &device, sizeof device) : paramErr;
        }
        for (int i = 0; i < 6 && status == noErr; i++) {
            AudioQueueBufferRef buffer = NULL;
            status = AudioQueueAllocateBuffer(g_mic, 320 * sizeof(float), &buffer);
            if (status == noErr) status = AudioQueueEnqueueBuffer(g_mic, buffer, 0, NULL);
        }
        if (status == noErr) status = AudioQueueStart(g_mic, NULL);
        if (status == noErr) AudioQueueAddPropertyListener(g_mic, kAudioQueueProperty_IsRunning, on_running, NULL);
        if (status != noErr) dictula_mic_close();
        else g_mic_on = true;
        return (int32_t)status;
    }
}

int64_t dictula_mic_read(float *out, size_t cap, uint32_t timeout_ms) {
    if (!g_mic_on) return -1;
    size_t n = 0;
    pthread_mutex_lock(&g_ring_lock);
    if (g_ring_count == 0 && timeout_ms > 0 && !g_mic_lost) {
        struct timespec wait = in_ms(timeout_ms);
        pthread_cond_timedwait_relative_np(&g_ring_filled, &g_ring_lock, &wait);
    }
    while (n < cap && g_ring_count > 0) {
        out[n++] = g_ring[g_ring_head];
        g_ring_head = (g_ring_head + 1u) % RING;
        g_ring_count--;
    }
    pthread_mutex_unlock(&g_ring_lock);
    return n == 0 && g_mic_lost ? -1 : (int64_t)n;
}

/* ---- sounds ------------------------------------------------------------------------------- */

void dictula_play(const int16_t *samples, size_t count, uint32_t rate) {
    @autoreleasepool {
        if (count == 0 || count > 480000u) return;
        uint32_t bytes = (uint32_t)(count * sizeof *samples), riff = 36u + bytes, sixteen = 16u, byte_rate = rate * 2u;
        uint16_t pcm = 1, mono = 1, align = 2, bits = 16;
        NSMutableData *wav = [NSMutableData dataWithCapacity:44u + bytes];
        [wav appendBytes:"RIFF" length:4];
        [wav appendBytes:&riff length:4];
        [wav appendBytes:"WAVEfmt " length:8];
        [wav appendBytes:&sixteen length:4];
        [wav appendBytes:&pcm length:2];
        [wav appendBytes:&mono length:2];
        [wav appendBytes:&rate length:4];
        [wav appendBytes:&byte_rate length:4];
        [wav appendBytes:&align length:2];
        [wav appendBytes:&bits length:2];
        [wav appendBytes:"data" length:4];
        [wav appendBytes:&bytes length:4];
        [wav appendBytes:samples length:bytes];
        static dispatch_queue_t queue;
        static dispatch_once_t once;
        dispatch_once(&once, ^{ queue = dispatch_queue_create("sounds", DISPATCH_QUEUE_SERIAL); });
        dispatch_async(queue, ^{
            static AVAudioPlayer *player; /* plays only as long as somebody holds it */
            [player stop];
            player = [[AVAudioPlayer alloc] initWithData:wav error:nil];
            [player play];
        });
    }
}

/* ---- clipboard and pasting ---------------------------------------------------------------- */

int32_t dictula_deliver(const uint8_t *text, size_t len, int32_t do_paste, int32_t keep) {
    @autoreleasepool {
        NSString *string = to_string(text, len);
        if (!string) return 1;
        NSPasteboard *board = NSPasteboard.generalPasteboard;
        NSMutableArray<NSPasteboardItem *> *before = [NSMutableArray array];
        if (!keep) {
            for (NSPasteboardItem *item in board.pasteboardItems) {
                NSPasteboardItem *copy = [[NSPasteboardItem alloc] init];
                for (NSPasteboardType type in item.types) {
                    NSData *data = [item dataForType:type];
                    if (data) [copy setData:data forType:type];
                }
                [before addObject:copy];
            }
        }
        [board clearContents];
        NSPasteboardItem *item = [[NSPasteboardItem alloc] init];
        [item setString:string forType:NSPasteboardTypeString];
        /* Asks clipboard managers not to keep it. */
        if (!keep) [item setString:@"" forType:@"org.nspasteboard.TransientType"];
        if (![board writeObjects:@[ item ]]) return 2;
        NSInteger ours = board.changeCount;
        if (do_paste) {
            /* Without the permission nothing is typed, and the text stays where the user can paste it. */
            if (!g_keys_allowed) return 3;
            usleep(30000);
            press(kVK_ANSI_V, kCGEventFlagMaskCommand);
            /* The target reads the clipboard after it handles the keys, so the old contents wait a little. */
            if (!keep) usleep(350000);
        }
        /* Not if somebody has copied something else meanwhile. */
        if (!keep && board.changeCount == ours) {
            [board clearContents];
            if (before.count) [board writeObjects:before];
        }
        return 0;
    }
}

/* ---- the rest of the system --------------------------------------------------------------- */

int32_t dictula_autostart_get(void) {
    @autoreleasepool { return SMAppService.mainAppService.status == SMAppServiceStatusEnabled; }
}

int32_t dictula_autostart_set(int32_t on) {
    @autoreleasepool {
        NSError *error = nil;
        BOOL done = on ? [SMAppService.mainAppService registerAndReturnError:&error] : [SMAppService.mainAppService unregisterAndReturnError:&error];
        return done || (!on && SMAppService.mainAppService.status != SMAppServiceStatusEnabled) ? 0 : 1;
    }
}

static size_t folder_text(NSString *folder, uint8_t *out, size_t cap) { return to_utf8([folder stringByAppendingString:@"/"], out, cap); }

/* Inside an application this is its folder for resources, otherwise the folder of the program. */
size_t dictula_dir_app(uint8_t *out, size_t cap) {
    @autoreleasepool { return folder_text(NSBundle.mainBundle.resourcePath, out, cap); }
}
size_t dictula_dir_settings(uint8_t *out, size_t cap) {
    @autoreleasepool { return folder_text(support_folder(), out, cap); }
}
size_t dictula_dir_models(uint8_t *out, size_t cap) { return folder_text([support_folder() stringByAppendingPathComponent:@"models"], out, cap); }
size_t dictula_ui_language(uint8_t *out, size_t cap) { return to_utf8(NSLocale.preferredLanguages.firstObject ?: @"en", out, cap); }

void dictula_open_page(const uint8_t *url, size_t len) {
    @autoreleasepool {
        NSString *text = to_string(url, len);
        if ([text hasPrefix:@"https://"]) [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:text]];
    }
}

int32_t dictula_is_mac(void) { return 1; }

uint32_t dictula_screen_height(void) {
    @autoreleasepool { return (uint32_t)NSScreen.screens.firstObject.visibleFrame.size.height; }
}

/* The settings window, if it has a size of its own now. */
static NSWindow *settings_window(void) {
    for (NSWindow *window in NSApp.windows) {
        if (![window.title isEqualToString:APP_NAME] || !window.visible || window.miniaturized) continue;
        if (!(window.styleMask & NSWindowStyleMaskFullScreen)) return window;
    }
    return nil;
}

uint64_t dictula_window_size(void) {
    @autoreleasepool {
        NSSize size = settings_window().contentView.bounds.size;
        return (uint64_t)(uint32_t)lround(size.width) << 32 | (uint32_t)lround(size.height);
    }
}

void dictula_window_resize(uint32_t width, uint32_t height) {
    @autoreleasepool {
        NSWindow *window = settings_window();
        if (!window.screen) return;
        NSRect frame = window.frame, area = window.screen.visibleFrame;
        NSSize inside = window.contentView.bounds.size;
        CGFloat w = frame.size.width + width - inside.width, h = frame.size.height + height - inside.height;
        CGFloat x = MAX(MIN(NSMinX(frame), NSMaxX(area) - w), NSMinX(area));
        CGFloat top = MIN(MAX(NSMaxY(frame), NSMinY(area) + h), NSMaxY(area));
        [window setFrame:NSMakeRect(x, top - h, w, h) display:YES];
    }
}

uint64_t dictula_overlay_anchor(void) {
    @autoreleasepool {
        NSRect area = (NSScreen.mainScreen ?: NSScreen.screens.firstObject).visibleFrame;
        return (uint64_t)(uint32_t)(int32_t)NSMidX(area) << 32 | (uint32_t)(int32_t)NSMinY(area);
    }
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
    CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)[NSData dataWithBytesNoCopy:(void *)png length:png_len freeWhenDone:NO], NULL);
    CGImageRef image = source ? CGImageSourceCreateImageAtIndex(source, 0, NULL) : NULL;
    CGColorSpaceRef colors = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    memset(rgba, 0, (size_t)width * height * 4u);
    CGContextRef context = image ? CGBitmapContextCreate(rgba, width, height, 8, width * 4u, colors, (CGBitmapInfo)kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big) : NULL;
    if (context) {
        CGContextSetInterpolationQuality(context, kCGInterpolationHigh);
        CGContextDrawImage(context, CGRectMake(0, 0, width, height), image);
        for (size_t i = 0; i < (size_t)width * height; i++) {
            uint8_t *p = rgba + i * 4u;
            if (p[3] == 0 || p[3] == 255) continue;
            for (int k = 0; k < 3; k++) p[k] = (uint8_t)MIN(255, (p[k] * 255 + p[3] / 2) / p[3]);
        }
    }
    bool ok = context != NULL;
    CGContextRelease(context);
    CGColorSpaceRelease(colors);
    CGImageRelease(image);
    if (source) CFRelease(source);
    return ok;
}

static size_t picture_bytes(size_t cap, uint32_t width, uint32_t height) {
    size_t bytes = (size_t)width * height * 4u;
    return width == 0 || height == 0 || width > 2048 || height > 2048 || cap < bytes ? 0 : bytes;
}

size_t dictula_crest(uint8_t *rgba, size_t cap, uint32_t size) {
    @autoreleasepool {
        size_t bytes = picture_bytes(cap, size, size);
        return bytes && png_scaled(g_crest_png, sizeof g_crest_png, rgba, size, size) ? bytes : 0;
    }
}

size_t dictula_ornament(uint8_t *rgba, size_t cap, uint32_t which, uint32_t color, uint32_t flip, uint32_t width, uint32_t height) {
    @autoreleasepool {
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
}

uint64_t dictula_clock_function(void) { return (uint64_t)(uintptr_t)clock_seconds; }

/* Wakes the windows when the system turns light or dark, or gets another colour. */
@interface DictulaLookWatch : NSObject
@end
@implementation DictulaLookWatch
- (void)observeValueForKeyPath:(NSString *)path ofObject:(id)object change:(NSDictionary *)change context:(void *)context { dictula_ui_wake(); }
- (void)onColours:(NSNotification *)note { dictula_ui_wake(); }
@end

uint32_t dictula_system_look(void) {
    @autoreleasepool {
        static DictulaLookWatch *watch;
        if (!watch && NSApp) {
            watch = [DictulaLookWatch new];
            [NSApp addObserver:watch forKeyPath:@"effectiveAppearance" options:0 context:NULL];
            [NSNotificationCenter.defaultCenter addObserver:watch selector:@selector(onColours:) name:NSSystemColorsDidChangeNotification object:nil];
        }
        NSAppearance *look = NSApp ? NSApp.effectiveAppearance : NSAppearance.currentDrawingAppearance;
        BOOL dark = [[look bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]] isEqualToString:NSAppearanceNameDarkAqua];
        __block uint32_t accent = dark ? 0x0A84FF : 0x007AFF;
        [look performAsCurrentDrawingAppearance:^{
            NSColor *color = [NSColor.controlAccentColor colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
            if (!color) return;
            accent = (uint32_t)lround(color.redComponent * 255) << 16 | (uint32_t)lround(color.greenComponent * 255) << 8 | (uint32_t)lround(color.blueComponent * 255);
        }];
        return (dark ? 0u : 1u << 24) | accent;
    }
}
