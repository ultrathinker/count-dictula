/* What Count Dictula needs from the operating system and Blood's libraries do not offer yet:
 * a tray icon, a global shortcut, the microphone, short sounds, the clipboard and pasting.
 *
 * Decisions (when to listen, what to paste, what to show) are made in Blood. This layer only
 * reports events and carries out requests. Text is UTF-8 and never NUL-terminated: every string
 * travels with its length, and functions that fill a buffer return how many bytes they wrote. */
#ifndef COUNT_DICTULA_HOST_H
#define COUNT_DICTULA_HOST_H
#include <stddef.h>
#include <stdint.h>

/* Events for the recognition loop. */
enum {
    DICTULA_EV_NONE = 0,
    DICTULA_EV_TOGGLE = 1,     /* the shortcut was pressed, or "Start / stop" chosen in the tray */
    DICTULA_EV_HOLD_DOWN = 2,  /* the hold key went down on its own */
    DICTULA_EV_HOLD_UP = 3,    /* and came up again */
    DICTULA_EV_HOLD_COMBO = 4, /* another key was pressed meanwhile, as in Ctrl+C */
    DICTULA_EV_CANCEL = 5,     /* Escape while listening */
    DICTULA_EV_MOUSE_DOWN = 6, /* the mouse button chosen for listening */
    DICTULA_EV_MOUSE_UP = 7,
    DICTULA_EV_WRITE = 9,      /* Enter while listening, or the paper plane on the overlay */
    DICTULA_EV_SEND = 10,      /* the mouse button for Enter */
    DICTULA_EV_WAKE = 8        /* settings changed, or the app is closing */
};

/* Events for the windows. */
enum {
    DICTULA_UI_NONE = 0,
    DICTULA_UI_SETTINGS = 1,
    DICTULA_UI_QUIT = 2,
    DICTULA_UI_SHORTCUT = 3 /* a new shortcut was recorded */
};

/* Tray pictures. */
enum { DICTULA_TRAY_IDLE = 0, DICTULA_TRAY_LISTENING = 1, DICTULA_TRAY_BUSY = 2 };

/* Shortcut modifiers, in the upper half of a packed shortcut (the lower half is a virtual key). */
enum { DICTULA_MOD_CTRL = 1, DICTULA_MOD_SHIFT = 2, DICTULA_MOD_ALT = 4, DICTULA_MOD_WIN = 8 };

/* 0: started. 1: another copy is running and was asked to show its settings. 2: failed.
 * separate: run beside other copies, as a trial with settings of its own does. */
int32_t dictula_host_start(int32_t separate);
/* Whether the system opened the program because somebody logged in. Windows says so with --tray instead. */
int32_t dictula_host_at_login(void);
/* 1 on macOS. */
int32_t dictula_is_mac(void);

/* What the user still has to allow in the system's settings. Windows does not ask. */
enum { DICTULA_NEEDS_MIC = 1, DICTULA_NEEDS_KEYS = 2 };
uint32_t dictula_permissions_missing(void);
/* Has the system ask for the first missing one, or opens its settings if it has asked before. */
void dictula_permissions_ask(void);
/* Asks a copy that is already running to quit and waits until it has. 0 if none is left. */
int32_t dictula_host_quit_other(void);
void dictula_host_stop(void);

/* Next event, or NONE after timeout_ms. */
uint32_t dictula_event_wait(uint32_t timeout_ms);
void dictula_event_wake(void);
uint32_t dictula_ui_event(void);
/* Makes the window loop run now instead of at its next timer. */
void dictula_ui_wake(void);
/* Timers exact to a millisecond instead of sixteen, while something moves on screen. */
void dictula_smooth(int32_t on);

/* The shortcut starts and stops listening. The hold key, a virtual key or 0, listens while it is
 * down. Ctrl and Alt keep their usual work as a hold key; other keys do nothing else meanwhile.
 * The mouse buttons are VK_MBUTTON, VK_XBUTTON1, VK_XBUTTON2 or 0, and do nothing else either.
 * The second one reports DICTULA_EV_SEND. */
void dictula_keys_set(uint32_t shortcut, uint32_t hold_key, uint32_t mouse_button, uint32_t enter_button);
/* While on, the next key combination is recorded instead of acted on. */
void dictula_shortcut_record(int32_t on);
uint32_t dictula_shortcut_recorded(void);
size_t dictula_shortcut_name(uint32_t packed, uint8_t *out, size_t cap);
/* Escape and Enter are swallowed and reported as CANCEL and WRITE only while this is on. */
void dictula_cancel_key(int32_t on);
/* Reports DICTULA_EV_CANCEL, as if Escape had been pressed. */
void dictula_cancel(void);
/* Reports DICTULA_EV_WRITE. */
void dictula_write(void);

/* Microphones. The list is a snapshot taken by dictula_mic_refresh. */
uint32_t dictula_mic_refresh(void);
size_t dictula_mic_name(uint32_t index, uint8_t *out, size_t cap);
size_t dictula_mic_id(uint32_t index, uint8_t *out, size_t cap);
/* An empty id means the system's default. 0 on success, otherwise the system's error code. */
int32_t dictula_mic_open(const uint8_t *id, size_t id_len);
/* 16 kHz mono samples; 0 when nothing arrived within timeout_ms, -1 when the device is gone. */
int64_t dictula_mic_read(float *out, size_t cap, uint32_t timeout_ms);
void dictula_mic_close(void);
/* Loudness of the sound that came in since the last call: the mean square of every
 * DICTULA_LEVEL_SAMPLES samples, oldest first. Safe to call from another thread than the rest. */
enum { DICTULA_LEVEL_SAMPLES = 640 };
size_t dictula_mic_levels(float *out, size_t cap);
/* Plays this 16 kHz recording, at its own pace, whenever the microphone would be opened. */
void dictula_mic_pretend(const float *samples, size_t count);

/* Plays 16-bit mono samples in the background. */
void dictula_play(const int16_t *samples, size_t count, uint32_t rate);

/* Other programs that make sound now, such as a music player, but not one that also listens to a microphone:
 * that is a call. With all also those that are silent at the moment. On macOS it is the loudspeakers, for
 * there a program has no volume of its own. The list stays until the next call or dictula_sounds_forget, and
 * only one thread may use it. */
uint32_t dictula_sounds_find(int32_t all);
uint32_t dictula_sounds_count(void);
size_t dictula_sound_id(uint32_t index, uint8_t *out, size_t cap);
/* 0 to 1, as the system's own slider shows it. */
float dictula_sound_volume(uint32_t index);
/* Leaves so much of the loudness that it has at its usual volume: 0.1 is a tenth, which is 20 decibels less. */
void dictula_sound_turn(uint32_t index, float usual, float part);
void dictula_sounds_forget(void);

/* Puts text on the clipboard and, if paste is set, sends Ctrl+V, or Command+V on
 * macOS. Unless keep is set, what was on the clipboard before comes back afterwards. 0 on success, 3 if the
 * text is on the clipboard but could not be typed. */
int32_t dictula_deliver(const uint8_t *text, size_t len, int32_t paste, int32_t keep);
/* Presses Enter after so many milliseconds. */
void dictula_press_enter(uint32_t after_ms);

void dictula_tray_state(uint32_t state);
int32_t dictula_autostart_get(void);
int32_t dictula_autostart_set(int32_t on);

/* Folders, with a separator at the end: the program's own, and the user's settings (created). */
size_t dictula_dir_app(uint8_t *out, size_t cap);
size_t dictula_dir_settings(uint8_t *out, size_t cap);
/* Where downloaded models are kept, with a separator at the end. The folder may not exist yet. */
size_t dictula_dir_models(uint8_t *out, size_t cap);
/* The language the system speaks with the user, such as "de-DE". */
size_t dictula_ui_language(uint8_t *out, size_t cap);
/* Opens a web page in the browser. */
void dictula_open_page(const uint8_t *url, size_t len);

/* Which language is spoken. model is tinylid.bin and vad is silero_vad.onnx; returns 0 if both are good.
 * Used by one thread. */
int32_t dictula_ear_open(const uint8_t *model, size_t model_len, const uint8_t *vad, size_t vad_len);
/* How many of the n samples, 16 kHz mono, are speech. */
size_t dictula_ear_speech(const float *audio, size_t n);
/* Writes the likeliest of the comma-separated candidates to out and returns its length, or 0 if nobody speaks. */
size_t dictula_ear_language(const float *audio, size_t n, const uint8_t *candidates, size_t len, uint8_t *out, size_t cap);

/* Downloads one file of a known size into memory, and wakes the windows as it goes. A new download
 * replaces the one before. sha256 is written in hexadecimal; a file that differs is thrown away. */
enum {
    DICTULA_FETCH_NONE = 0,
    DICTULA_FETCH_RUNNING = 1,
    DICTULA_FETCH_READY = 2,
    DICTULA_FETCH_NO_CONNECTION = 3,
    DICTULA_FETCH_WRONG_FILE = 4
};
void dictula_fetch_start(const uint8_t *url, size_t url_len, uint64_t size, const uint8_t *sha256, size_t sha256_len);
void dictula_fetch_stop(void);
uint32_t dictula_fetch_state(void);
/* Bytes that have arrived. */
uint64_t dictula_fetch_done(void);
/* Moves a file that is ready into out and forgets it. Returns its size, or 0 if there is none or it does not fit. */
size_t dictula_fetch_take(uint8_t *out, size_t cap);
/* Centre-bottom of the monitor in use, in points: x in the upper half, y in the lower. Heights count
 * down from the top on Windows and up from the bottom on macOS. */
uint64_t dictula_overlay_anchor(void);
/* Height of the main screen without the taskbar or the Dock, in points. */
uint32_t dictula_screen_height(void);
/* The size of the settings window without its frame, in points: the width in the upper half, the height in
 * the lower. 0 if it is closed, minimized or as large as the screen. */
uint64_t dictula_window_size(void);
/* Gives it another size and keeps it on its screen. */
void dictula_window_resize(uint32_t width, uint32_t height);
/* The crest, `size` pixels square: straight-alpha RGBA. Returns the bytes written, or 0. */
size_t dictula_crest(uint8_t *rgba, size_t cap, uint32_t size);
/* An ornament in one colour (0xRRGGBB), straight-alpha RGBA. flip: 1 left to right, 2 upside down.
 * Returns the bytes written, or 0. */
enum { DICTULA_DAMASK = 0, DICTULA_CORNER = 1 };
size_t dictula_ornament(uint8_t *rgba, size_t cap, uint32_t which, uint32_t color, uint32_t flip, uint32_t width, uint32_t height);
/* Address of a function that returns monotonic seconds, for the recognizer to pace itself with. */
uint64_t dictula_clock_function(void);
/* How the system's own windows look now. The upper 8 bits are 1 if they are light and 0 if they are
 * dark, the others the colour 0xRRGGBB of their switches and buttons, which the user can choose.
 * When it changes, the windows are woken. */
uint32_t dictula_system_look(void);

#endif
