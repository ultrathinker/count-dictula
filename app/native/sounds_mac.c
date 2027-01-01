/* The volume of the loudspeakers. macOS has none for a single program, so everything becomes silent. */
#include "host.h"
#include <AudioToolbox/AudioToolbox.h>
#include <CoreAudio/CoreAudio.h>
#include <math.h>
#include <stdlib.h>
#include <unistd.h>

enum { MAX_SOUNDS = 64 };
static AudioObjectID g_sounds[MAX_SOUNDS];
static uint32_t g_sound_count;

static const AudioObjectPropertyAddress VOLUME = {kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioObjectPropertyScopeOutput, kAudioObjectPropertyElementMain};

static bool get(AudioObjectID object, AudioObjectPropertySelector what, void *out, UInt32 size) {
    AudioObjectPropertyAddress address = {what, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
    return AudioObjectGetPropertyData(object, &address, 0, NULL, &size, out) == noErr;
}

/* A list of objects, to be freed, and how many there are. */
static AudioObjectID *list_of(AudioObjectPropertySelector what, uint32_t *count) {
    AudioObjectPropertyAddress address = {what, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
    UInt32 size = 0;
    *count = 0;
    if (AudioObjectGetPropertyDataSize(kAudioObjectSystemObject, &address, 0, NULL, &size) != noErr || size == 0) return NULL;
    AudioObjectID *list = malloc(size);
    if (list && AudioObjectGetPropertyData(kAudioObjectSystemObject, &address, 0, NULL, &size, list) == noErr) *count = size / sizeof *list;
    return list;
}

/* Whether another program makes sound and none is in a call, which needs a microphone as well. */
static bool others_play(void) {
    uint32_t count;
    AudioObjectID *programs = list_of(kAudioHardwarePropertyProcessObjectList, &count);
    bool playing = false, calling = false;
    for (uint32_t i = 0; i < count; i++) {
        pid_t pid = 0;
        UInt32 in = 0, out = 0;
        if (!get(programs[i], kAudioProcessPropertyPID, &pid, sizeof pid) || pid == getpid()) continue;
        get(programs[i], kAudioProcessPropertyIsRunningInput, &in, sizeof in);
        get(programs[i], kAudioProcessPropertyIsRunningOutput, &out, sizeof out);
        playing |= out != 0;
        calling |= in && out;
    }
    free(programs);
    return playing && !calling;
}

static void add(AudioObjectID device) {
    Boolean settable = false;
    if (g_sound_count == MAX_SOUNDS || !AudioObjectHasProperty(device, &VOLUME)) return;
    if (AudioObjectIsPropertySettable(device, &VOLUME, &settable) == noErr && settable) g_sounds[g_sound_count++] = device;
}

void dictula_sounds_forget(void) { g_sound_count = 0; }

uint32_t dictula_sounds_count(void) { return g_sound_count; }

uint32_t dictula_sounds_find(int32_t all) {
    AudioObjectID device = kAudioObjectUnknown;
    dictula_sounds_forget();
    if (all) {
        uint32_t count;
        AudioObjectID *devices = list_of(kAudioHardwarePropertyDevices, &count);
        for (uint32_t i = 0; i < count; i++) add(devices[i]);
        free(devices);
    } else if (others_play() && get(kAudioObjectSystemObject, kAudioHardwarePropertyDefaultOutputDevice, &device, sizeof device)) {
        add(device);
    }
    return g_sound_count;
}

size_t dictula_sound_id(uint32_t index, uint8_t *out, size_t cap) {
    CFStringRef name = NULL;
    CFIndex n = 0;
    if (index >= g_sound_count || !get(g_sounds[index], kAudioDevicePropertyDeviceUID, &name, sizeof name) || !name) return 0;
    CFStringGetBytes(name, CFRangeMake(0, CFStringGetLength(name)), kCFStringEncodingUTF8, 0, false, out, (CFIndex)cap, &n);
    CFRelease(name);
    return (size_t)n;
}

float dictula_sound_volume(uint32_t index) {
    Float32 volume = 0;
    UInt32 size = sizeof volume;
    if (index >= g_sound_count || AudioObjectGetPropertyData(g_sounds[index], &VOLUME, 0, NULL, &size, &volume) != noErr) return 0;
    return volume;
}

/* Where the slider is at so many decibels. Devices know it for all channels together or for each. */
static bool slider_at(AudioObjectID device, Float32 decibels, Float32 *slider) {
    for (UInt32 element = 0; element < 2; element++) {
        AudioObjectPropertyAddress address = {kAudioDevicePropertyVolumeDecibelsToScalar, kAudioObjectPropertyScopeOutput, element};
        UInt32 size = sizeof *slider;
        *slider = decibels;
        if (AudioObjectHasProperty(device, &address) && AudioObjectGetPropertyData(device, &address, 0, NULL, &size, slider) == noErr) return true;
    }
    return false;
}

/* The slider of a Mac does not go by loudness: at a tenth of its way nothing can be heard. So this looks for the
 * decibels of the usual volume first. The system's own function for that gives wrong answers (macOS 27). */
void dictula_sound_turn(uint32_t index, float usual, float part) {
    if (index >= g_sound_count) return;
    Float32 value = part > 0 ? usual : 0, slider;
    if (part > 0 && part < 1) {
        Float32 less = 20.0f * log10f(part), low = -128, high = 0;
        if (slider_at(g_sounds[index], high, &slider)) {
            for (int i = 0; i < 14; i++) {
                Float32 middle = (low + high) / 2;
                if (slider_at(g_sounds[index], middle, &slider) && slider < usual) low = middle;
                else high = middle;
            }
            value = slider_at(g_sounds[index], high + less, &slider) ? slider : usual * part;
        } else {
            value = usual * part;
        }
    }
    value = value < 0 ? 0 : value > usual ? usual : value;
    AudioObjectSetPropertyData(g_sounds[index], &VOLUME, 0, NULL, sizeof value, &value);
}
