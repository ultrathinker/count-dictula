#include "host.h"
#include <AudioToolbox/AudioToolbox.h>
#include <CoreAudio/CoreAudio.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
static bool g(AudioObjectID o, AudioObjectPropertySelector s, void *p, UInt32 n) { AudioObjectPropertyAddress a = {s, kAudioObjectPropertyScopeGlobal, 0}; return AudioObjectGetPropertyData(o, &a, 0, NULL, &n, p) == noErr; }
static void list(const char *t) {
    printf("== %s\n", t); AudioObjectPropertyAddress a = {kAudioHardwarePropertyProcessObjectList, kAudioObjectPropertyScopeGlobal, 0}; AudioObjectID l[200]; UInt32 n = sizeof l;
    OSStatus e = AudioObjectGetPropertyData(kAudioObjectSystemObject, &a, 0, NULL, &n, l); printf("list: %d, %u programs\n", (int)e, (unsigned)(n / 4));
    for (UInt32 i = 0; !e && i < n / 4; i++) { pid_t p = 0; UInt32 in = 9, out = 9; CFStringRef b = NULL; char name[200] = ""; g(l[i], kAudioProcessPropertyPID, &p, 4); g(l[i], kAudioProcessPropertyIsRunningInput, &in, 4); g(l[i], kAudioProcessPropertyIsRunningOutput, &out, 4); g(l[i], kAudioProcessPropertyBundleID, &b, sizeof b); if (b) CFStringGetCString(b, name, 200, kCFStringEncodingUTF8); printf("  %d in %u out %u %s\n", p, in, out, name); }
    AudioObjectID d = 0; UInt32 r = 9; g(kAudioObjectSystemObject, kAudioHardwarePropertyDefaultOutputDevice, &d, 4); g(d, kAudioDevicePropertyDeviceIsRunningSomewhere, &r, 4); CFStringRef u = NULL; char name[200] = ""; g(d, kAudioDevicePropertyDeviceUID, &u, sizeof u); if (u) CFStringGetCString(u, name, 200, kCFStringEncodingUTF8);
    printf("default output %u %s running %u\n", d, name, r);
    for (int all = 0; all < 2; all++) { uint32_t c = dictula_sounds_find(all); printf("find(%d): %u", all, c); for (uint32_t i = 0; i < c; i++) printf(" %.3f", dictula_sound_volume(i)); puts(""); }
}
int main(int argc, char **argv) { (void)argc;
    list("silent"); char line[600]; snprintf(line, sizeof line, "(afplay -v 0.01 '%s'; echo afplay ended $?) & sleep 1", argv[1]); system(line); list("afplay");
    uint32_t c = dictula_sounds_find(1); if (c) { float v = dictula_sound_volume(0); dictula_sound_turn(0, v, 0.1f); usleep(300000); printf("a tenth of %.3f: %.3f\n", v, dictula_sound_volume(0)); dictula_sound_turn(0, v, 1); usleep(300000); printf("back %.3f\n", dictula_sound_volume(0)); }
}
