/* The volume of other programs, as in the volume mixer of Windows. */
#include "host.h"
#include <windows.h>
#define COBJMACROS
#define CONST_VTABLE
#include <mmdeviceapi.h>
#include <audioclient.h>
#include <audiopolicy.h>
#include <stdlib.h>
#include <string.h>
#include <wchar.h>

static const GUID CLSID_Devices = {0xBCDE0395, 0xE52F, 0x467C, {0x8E, 0x3D, 0xC4, 0x57, 0x92, 0x91, 0x69, 0x2E}};
static const GUID IID_Devices = {0xA95664D2, 0x9614, 0x4F35, {0xA7, 0x46, 0xDE, 0x8D, 0xB6, 0x36, 0x17, 0xE6}};
static const GUID IID_Sessions = {0x77AA99A0, 0x1BD6, 0x484F, {0x8B, 0xC7, 0x2C, 0x65, 0x4C, 0x9A, 0x9B, 0x6F}};
static const GUID IID_Session = {0xBFB7FF88, 0x7239, 0x4FC9, {0x8F, 0xA2, 0x07, 0xC9, 0x50, 0xBE, 0x9C, 0x6D}};
static const GUID IID_Volume = {0x87CE5498, 0x68D6, 0x44E5, {0x92, 0x15, 0x6D, 0xA4, 0x7E, 0xF8, 0x83, 0xD8}};

enum { MAX_SOUNDS = 64, MAX_CALLS = 16 };
static struct {
    ISimpleAudioVolume *volume;
    wchar_t *id;
} g_sounds[MAX_SOUNDS];
static uint32_t g_sound_count;
/* The programs that listen to a microphone now: the part of their names that says which program it is. */
static wchar_t *g_calls[MAX_CALLS];
static uint32_t g_call_count;

/* A session is called "{device}|\Device\HarddiskVolume1\...\player.exe%b{...}". */
static wchar_t *program_of(const wchar_t *id) {
    const wchar_t *from = wcschr(id, L'|');
    const wchar_t *to = from ? wcsstr(from, L"%b") : NULL;
    size_t n = to ? (size_t)(to - from) : 0;
    wchar_t *out = n ? calloc(n + 1u, sizeof *out) : NULL;
    if (out) memcpy(out, from, n * sizeof *out);
    return out;
}

static bool in_call(const wchar_t *id) {
    wchar_t *program = program_of(id);
    bool found = false;
    for (uint32_t i = 0; program && i < g_call_count; i++) found |= wcscmp(program, g_calls[i]) == 0;
    free(program);
    return found;
}

/* Hands every session of other programs on devices of one kind to `each`. */
static void sessions(EDataFlow flow, bool all, void (*each)(IAudioSessionControl2 *, wchar_t *, bool all)) {
    IMMDeviceEnumerator *devices = NULL;
    IMMDeviceCollection *list = NULL;
    UINT device_count = 0;
    if (FAILED(CoCreateInstance(&CLSID_Devices, NULL, CLSCTX_ALL, &IID_Devices, (void **)&devices))) return;
    if (SUCCEEDED(IMMDeviceEnumerator_EnumAudioEndpoints(devices, flow, DEVICE_STATE_ACTIVE, &list))) IMMDeviceCollection_GetCount(list, &device_count);
    for (UINT d = 0; d < device_count; d++) {
        IMMDevice *device = NULL;
        IAudioSessionManager2 *manager = NULL;
        IAudioSessionEnumerator *found = NULL;
        int count = 0;
        if (SUCCEEDED(IMMDeviceCollection_Item(list, d, &device)) &&
            SUCCEEDED(IMMDevice_Activate(device, &IID_Sessions, CLSCTX_ALL, NULL, (void **)&manager)) &&
            SUCCEEDED(IAudioSessionManager2_GetSessionEnumerator(manager, &found))) {
            IAudioSessionEnumerator_GetCount(found, &count);
        }
        for (int i = 0; i < count; i++) {
            IAudioSessionControl *plain = NULL;
            IAudioSessionControl2 *session = NULL;
            AudioSessionState state = AudioSessionStateExpired;
            DWORD process = 0;
            wchar_t *id = NULL;
            if (SUCCEEDED(IAudioSessionEnumerator_GetSession(found, i, &plain)) &&
                SUCCEEDED(IAudioSessionControl_QueryInterface(plain, &IID_Session, (void **)&session)) &&
                SUCCEEDED(IAudioSessionControl2_GetState(session, &state)) && (state == AudioSessionStateActive || (all && state == AudioSessionStateInactive)) &&
                SUCCEEDED(IAudioSessionControl2_GetProcessId(session, &process)) && process != GetCurrentProcessId() &&
                IAudioSessionControl2_IsSystemSoundsSession(session) != S_OK &&
                SUCCEEDED(IAudioSessionControl2_GetSessionIdentifier(session, &id)) && id) {
                each(session, id, all);
            }
            CoTaskMemFree(id);
            if (session) IAudioSessionControl2_Release(session);
            if (plain) IAudioSessionControl_Release(plain);
        }
        if (found) IAudioSessionEnumerator_Release(found);
        if (manager) IAudioSessionManager2_Release(manager);
        if (device) IMMDevice_Release(device);
    }
    if (list) IMMDeviceCollection_Release(list);
    IMMDeviceEnumerator_Release(devices);
}

static void add_call(IAudioSessionControl2 *session, wchar_t *id, bool all) {
    (void)session;
    (void)all;
    wchar_t *program = g_call_count < MAX_CALLS ? program_of(id) : NULL;
    if (program) g_calls[g_call_count++] = program;
}

static void add_sound(IAudioSessionControl2 *session, wchar_t *id, bool all) {
    ISimpleAudioVolume *volume = NULL;
    if (g_sound_count == MAX_SOUNDS || (!all && in_call(id))) return;
    if (FAILED(IAudioSessionControl2_QueryInterface(session, &IID_Volume, (void **)&volume))) return;
    wchar_t *copy = _wcsdup(id);
    if (!copy) {
        ISimpleAudioVolume_Release(volume);
        return;
    }
    g_sounds[g_sound_count].volume = volume;
    g_sounds[g_sound_count++].id = copy;
}

void dictula_sounds_forget(void) {
    for (uint32_t i = 0; i < g_sound_count; i++) {
        ISimpleAudioVolume_Release(g_sounds[i].volume);
        free(g_sounds[i].id);
    }
    for (uint32_t i = 0; i < g_call_count; i++) free(g_calls[i]);
    g_sound_count = g_call_count = 0;
}

uint32_t dictula_sounds_count(void) { return g_sound_count; }

uint32_t dictula_sounds_find(int32_t all) {
    static _Thread_local bool ready;
    if (!ready) (void)CoInitializeEx(NULL, COINIT_MULTITHREADED);
    ready = true;
    dictula_sounds_forget();
    if (!all) sessions(eCapture, false, add_call);
    sessions(eRender, all != 0, add_sound);
    return g_sound_count;
}

size_t dictula_sound_id(uint32_t index, uint8_t *out, size_t cap) {
    if (index >= g_sound_count || cap > INT32_MAX) return 0;
    const wchar_t *id = g_sounds[index].id;
    int n = WideCharToMultiByte(CP_UTF8, 0, id, (int)wcslen(id), (char *)out, (int)cap, NULL, NULL);
    return n > 0 ? (size_t)n : 0;
}

float dictula_sound_volume(uint32_t index) {
    float volume = 0;
    if (index >= g_sound_count || FAILED(ISimpleAudioVolume_GetMasterVolume(g_sounds[index].volume, &volume))) return 0;
    return volume;
}

/* The mixer of Windows counts in parts of the loudness itself. */
void dictula_sound_turn(uint32_t index, float usual, float part) {
    if (index < g_sound_count) ISimpleAudioVolume_SetMasterVolume(g_sounds[index].volume, max(0.0f, min(usual * part, 1.0f)), NULL);
}
