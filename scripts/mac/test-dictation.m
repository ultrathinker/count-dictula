/* Dictates a recorded sentence into a window of its own, with real key presses. It takes the keyboard,
 * the clipboard and the screen for a minute, so it is meant for a Mac that nobody is using.
 * Arguments: the program, the folder for settings and pictures, the recording. */
#import <AppKit/AppKit.h>
#import <AudioToolbox/AudioToolbox.h>
#import <Carbon/Carbon.h>
#import <CoreAudio/CoreAudio.h>

static NSTextView *g_text;
static NSTask *g_count;
static NSString *g_folder;
static int g_enters;
static NSString *g_at_enter = @"";

@interface TrialText : NSTextView
@end
@implementation TrialText
- (void)keyDown:(NSEvent *)event {
    if (event.keyCode == kVK_Return) {
        g_enters++;
        g_at_enter = [self.string copy];
        return;
    }
    [super keyDown:event];
}
- (BOOL)performKeyEquivalent:(NSEvent *)event {
    if ((event.modifierFlags & NSEventModifierFlagCommand) && event.keyCode == kVK_ANSI_V) {
        [self pasteAsPlainText:nil];
        return YES;
    }
    return [super performKeyEquivalent:event];
}
@end

static void picture(NSString *name) {
    NSTask *task = [NSTask launchedTaskWithLaunchPath:@"/usr/sbin/screencapture" arguments:@[ @"-x", [g_folder stringByAppendingPathComponent:name] ]];
    [task waitUntilExit];
}

static void check(bool ok, NSString *what) {
    printf("%s: %s\n", ok ? "ok" : "FAILED", what.UTF8String);
    fflush(stdout);
    if (ok) return;
    picture(@"failed.png");
    /* What the program is busy with. */
    [[NSTask launchedTaskWithLaunchPath:@"/usr/bin/sample" arguments:@[ @(g_count.processIdentifier).stringValue, @"1", @"-file", [g_folder stringByAppendingPathComponent:@"failed.txt"] ]] waitUntilExit];
    [g_count terminate];
    exit(1);
}

static bool wait_for(double seconds, bool (^done)(void)) {
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:seconds];
    while (end.timeIntervalSinceNow > 0) {
        @autoreleasepool {
            NSEvent *event = [NSApp nextEventMatchingMask:NSEventMaskAny untilDate:[NSDate dateWithTimeIntervalSinceNow:0.02] inMode:NSDefaultRunLoopMode dequeue:YES];
            if (event) [NSApp sendEvent:event];
            if (done()) return true;
        }
    }
    return false;
}

static void rest(double seconds) { wait_for(seconds, ^bool { return false; }); }

static void post(CGKeyCode key, bool down, CGEventFlags flags) {
    CGEventRef event = CGEventCreateKeyboardEvent(NULL, key, down);
    CGEventSetFlags(event, flags);
    CGEventPost(kCGHIDEventTap, event);
    CFRelease(event);
    usleep(8000);
}

static void press(CGKeyCode key) {
    post(key, true, 0);
    post(key, false, 0);
}

static void press_shortcut(void) { /* Control + Option + F9 */
    const CGEventFlags control = kCGEventFlagMaskControl | 0x1, option = kCGEventFlagMaskAlternate | 0x20;
    post(kVK_Control, true, control);
    post(kVK_Option, true, control | option);
    post(kVK_F9, true, control | option);
    post(kVK_F9, false, control | option);
    post(kVK_Option, false, control);
    post(kVK_Control, false, 0);
}

static void press_first_shortcut(void) { /* Control + Shift + Space */
    const CGEventFlags control = kCGEventFlagMaskControl | 0x1, shift = kCGEventFlagMaskShift | 0x2;
    post(kVK_Control, true, control);
    post(kVK_Shift, true, control | shift);
    post(kVK_Space, true, control | shift);
    post(kVK_Space, false, control | shift);
    post(kVK_Shift, false, control);
    post(kVK_Control, false, 0);
}

/* Where the settings are, or an empty rectangle if they are not on the screen. The overlay is lower. */
static CGRect settings_frame(void) {
    NSArray *windows = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly, kCGNullWindowID));
    for (NSDictionary *window in windows) {
        CGRect bounds;
        CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)window[(__bridge id)kCGWindowBounds], &bounds);
        if ([window[(__bridge id)kCGWindowOwnerPID] intValue] == g_count.processIdentifier && bounds.size.width > 600 && bounds.size.height > 300) return bounds;
    }
    return CGRectZero;
}

/* Presses the button at the top of the settings that changes the look. */
static void click_look(void) {
    CGRect bounds = settings_frame();
    if (CGRectIsEmpty(bounds)) return;
    CGPoint at = {CGRectGetMaxX(bounds) - 110, CGRectGetMinY(bounds) + 74};
    CGEventType const steps[] = {kCGEventMouseMoved, kCGEventLeftMouseDown, kCGEventLeftMouseUp};
    for (int i = 0; i < 3; i++) {
        CGEventRef event = CGEventCreateMouseEvent(NULL, steps[i], at, kCGMouseButtonLeft);
        CGEventPost(kCGHIDEventTap, event);
        CFRelease(event);
        usleep(60000);
    }
}

/* Puts the settings into the Dock. */
static void minimize(void) {
    AXUIElementRef program = AXUIElementCreateApplication(g_count.processIdentifier);
    CFTypeRef windows = NULL;
    AXUIElementCopyAttributeValue(program, kAXWindowsAttribute, &windows);
    for (id window in (__bridge NSArray *)windows) AXUIElementSetAttributeValue((__bridge AXUIElementRef)window, kAXMinimizedAttribute, kCFBooleanTrue);
    if (windows) CFRelease(windows);
    CFRelease(program);
}

/* Opens the program again while it runs, which shows the settings. */
static void reopen(void) {
    NSAppleEventDescriptor *target = [NSAppleEventDescriptor descriptorWithProcessIdentifier:g_count.processIdentifier];
    NSAppleEventDescriptor *event = [NSAppleEventDescriptor appleEventWithEventClass:kCoreEventClass eventID:kAEReopenApplication targetDescriptor:target returnID:kAutoGenerateReturnID transactionID:kAnyTransactionID];
    [event sendEventWithOptions:NSAppleEventSendNoReply timeout:5 error:nil];
}

/* A size of the screen that is too low for the settings, if it has one. */
static CGDisplayModeRef low_mode(void) CF_RETURNS_RETAINED {
    NSArray *modes = CFBridgingRelease(CGDisplayCopyAllDisplayModes(CGMainDisplayID(), NULL));
    for (id mode in modes) {
        size_t height = CGDisplayModeGetHeight((__bridge CGDisplayModeRef)mode);
        if (height >= 600 && height <= 800 && CGDisplayModeGetWidth((__bridge CGDisplayModeRef)mode) >= 800) return CGDisplayModeRetain((__bridge CGDisplayModeRef)mode);
    }
    return NULL;
}

static bool file_says(NSString *path, NSString *what) {
    NSString *text = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
    return [[text stringByReplacingOccurrencesOfString:@" " withString:@""] containsString:what];
}

static void click_forward(void) {
    CGPoint at = {300, 300};
    for (int down = 1; down >= 0; down--) {
        CGEventRef event = CGEventCreateMouseEvent(NULL, down ? kCGEventOtherMouseDown : kCGEventOtherMouseUp, at, (CGMouseButton)4);
        CGEventPost(kCGHIDEventTap, event);
        CFRelease(event);
    }
}

/* Whether the program shows its overlay, or its settings, which are much taller. */
static bool shows(bool settings) {
    NSArray *windows = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly, kCGNullWindowID));
    for (NSDictionary *window in windows) {
        if ([window[(__bridge id)kCGWindowOwnerPID] intValue] != g_count.processIdentifier) continue;
        CGRect bounds;
        CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)window[(__bridge id)kCGWindowBounds], &bounds);
        if (bounds.size.width > 150 && (bounds.size.height > 300) == settings) return true;
    }
    return false;
}

static bool listening(void) { return shows(false); }

/* The volume of the loudspeakers in decibels, 0 at most, or 1 if they have none that can be changed. */
static float decibels(void) {
    AudioObjectPropertyAddress which = {kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
    AudioObjectPropertyAddress slider = {kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioObjectPropertyScopeOutput, kAudioObjectPropertyElementMain};
    AudioObjectID device = kAudioObjectUnknown;
    UInt32 size = sizeof device;
    Boolean settable = false;
    if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &which, 0, NULL, &size, &device) != noErr) return 1;
    if (AudioObjectIsPropertySettable(device, &slider, &settable) != noErr || !settable) return 1;
    for (UInt32 element = 0; element < 2; element++) {
        AudioObjectPropertyAddress volume = {kAudioDevicePropertyVolumeDecibels, kAudioObjectPropertyScopeOutput, element};
        Float32 value = 0;
        size = sizeof value;
        if (AudioObjectHasProperty(device, &volume) && AudioObjectGetPropertyData(device, &volume, 0, NULL, &size, &value) == noErr) return value;
    }
    return 1;
}

static bool written(void) { return [g_text.string containsString:@"write down every word"]; }

int main(int argc, const char *argv[]) {
    if (argc != 4) return 2;
    @autoreleasepool {
        NSString *program = @(argv[1]), *recording = @(argv[3]);
        g_folder = @(argv[2]);
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
        [NSApp finishLaunching];
        NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(200, 400, 620, 260) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
        window.title = @"Count Dictula trial";
        g_text = [[TrialText alloc] initWithFrame:window.contentView.bounds];
        g_text.font = [NSFont systemFontOfSize:18];
        [window.contentView addSubview:g_text];

        /* Control + Option + F9 or the right Option key, and the text does not stay on the clipboard. */
        NSString *settings = [g_folder stringByAppendingPathComponent:@"settings.json"];
        [@"{\"shortcut\": 327800, \"hold\": \"RightAlt\", \"enter\": \"Forward\", \"keep\": false, \"volume\": 0, \"language\": \"ru,en\"}" writeToFile:settings atomically:YES encoding:NSUTF8StringEncoding error:nil];
        g_count = [[NSTask alloc] init];
        g_count.launchPath = program;
        g_count.arguments = @[ @"--tray", @"--settings", settings, @"--microphone", recording ];
        [g_count launch];
        rest(5);
        check(g_count.running, @"the program runs");
        [window makeKeyAndOrderFront:nil];
        [NSApp activateIgnoringOtherApps:YES];
        [window makeFirstResponder:g_text];
        check(wait_for(5, ^{ return (bool)(NSApp.active && window.keyWindow); }), @"the trial window has the keyboard");
        [NSPasteboard.generalPasteboard clearContents];
        [NSPasteboard.generalPasteboard setString:@"something from before" forType:NSPasteboardTypeString];

        press_shortcut();
        check(wait_for(5, ^{ return listening(); }), @"the shortcut starts listening");
        rest(2.5);
        picture(@"listening.png");
        rest(2);
        check(NSApp.active && window.keyWindow, @"the overlay leaves the keyboard where it was");
        press(kVK_Return);
        check(wait_for(15, ^{ return written(); }), [NSString stringWithFormat:@"Enter writes the text, in the language that was spoken: %@", g_text.string]);
        rest(1);
        check(g_enters == 0, @"Enter itself does not reach the window");
        check([[NSPasteboard.generalPasteboard stringForType:NSPasteboardTypeString] isEqualToString:@"something from before"], @"the clipboard has its old contents");
        NSDate *since = NSDate.date;
        bool gone = wait_for(5, ^{ return (bool)!listening(); });
        printf("the overlay went %.2f seconds later\n", 1 - since.timeIntervalSinceNow);
        check(gone && since.timeIntervalSinceNow > -0.5, @"the overlay is gone");

        g_text.string = @"";
        press_shortcut();
        rest(3);
        press(kVK_Escape);
        check(!wait_for(3, ^{ return (bool)(g_text.string.length > 0); }), @"Esc forgets what was said");

        const CGEventFlags right_option = kCGEventFlagMaskAlternate | 0x40;
        post(kVK_RightOption, true, right_option);
        rest(5);
        post(kVK_RightOption, false, 0);
        check(wait_for(15, ^{ return written(); }), @"holding the right Option key listens until it comes up");

        const float loud = decibels();
        if (loud <= 0) {
            NSTask *music = [NSTask launchedTaskWithLaunchPath:@"/bin/sh" arguments:@[ @"-c", @"for i in 1 2 3 4 5; do /usr/bin/afplay -v 0.01 \"$0\"; done", recording ]];
            rest(1);
            press_shortcut();
            rest(2.5);
            const float quiet = decibels();
            check(fabsf(loud - 20 - quiet) < 2, [NSString stringWithFormat:@"music becomes quiet, a tenth is 20 decibels less: %.1f, then %.1f", loud, quiet]);
            press(kVK_Escape);
            rest(3);
            check(fabsf(decibels() - loud) < 0.5f, [NSString stringWithFormat:@"and comes back as loud as it was: %.1f", decibels()]);
            [music terminate];
        } else printf("skipped: no loudspeakers with a volume\n");

        g_text.string = @"";
        press_shortcut();
        rest(5);
        press_shortcut();
        check(wait_for(15, ^{ return written(); }), @"the shortcut stops and writes, too");
        press(kVK_Return);
        check(wait_for(3, ^{ return (bool)(g_enters == 1); }), @"afterwards Enter is an ordinary key");

        click_forward();
        check(wait_for(3, ^{ return (bool)(g_enters == 2); }), @"the mouse button presses Enter");

        g_text.string = @"";
        press_shortcut();
        rest(5);
        click_forward();
        check(wait_for(15, ^{ return (bool)(g_enters == 3); }), @"while listening the mouse button writes and presses Enter");
        check([g_at_enter containsString:@"write down every word"], @"the text is there before Enter");

        g_text.string = @"";
        press_shortcut();
        rest(5);
        press_shortcut();
        click_forward();
        check(wait_for(15, ^{ return (bool)(g_enters == 4); }), @"the mouse button right after the shortcut presses Enter");
        check([g_at_enter containsString:@"write down every word"], @"and even then the text comes first");
        rest(1);
        check(g_enters == 4, @"each click is one Enter");

        g_text.string = @"";
        post(kVK_RightOption, true, right_option);
        rest(5);
        post(kVK_ANSI_KeypadEnter, true, right_option);
        post(kVK_ANSI_KeypadEnter, false, right_option);
        bool wrote = wait_for(15, ^{ return written(); });
        post(kVK_RightOption, false, 0);
        check(wrote, @"Enter on the keypad writes the text while the hold key is still down");

        g_text.string = @"";
        press_shortcut();
        rest(5);
        [NSDistributedNotificationCenter.defaultCenter postNotificationName:@"com.apple.screenIsLocked" object:nil userInfo:nil deliverImmediately:YES];
        check(wait_for(15, ^{ return written(); }), @"locking the screen ends the recording");
        rest(1);
        check(!listening(), @"and the overlay is gone");
        check(g_count.running, @"the program still runs");
        [g_count terminate];
        [g_count waitUntilExit];

        /* Without --tray the settings open, and at the very first start there are none yet. */
        NSString *first = [g_folder stringByAppendingPathComponent:@"first/settings.json"];
        [NSFileManager.defaultManager createDirectoryAtPath:first.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
        [@"" writeToFile:first atomically:YES encoding:NSUTF8StringEncoding error:nil];
        g_count = [[NSTask alloc] init];
        g_count.launchPath = program;
        g_count.arguments = @[ @"--settings", first, @"--microphone", recording ];
        [g_count launch];
        [window orderOut:nil];
        check(wait_for(10, ^{ return shows(true); }), @"the settings window opens");
        rest(3);
        picture(@"settings.png");
        check([[NSString stringWithContentsOfFile:first encoding:NSUTF8StringEncoding error:nil] containsString:@"shortcut"], @"the first start leaves settings behind");
        click_look();
        check(wait_for(5, ^{ return file_says(first, @"\"look\":\"Plain\""); }), @"the button changes to the plain look");
        rest(1);
        picture(@"settings-plain.png");
        press_first_shortcut();
        check(wait_for(5, ^{ return listening(); }), @"it listens in the plain look, too");
        rest(2.5);
        picture(@"listening-plain.png");
        press(kVK_Escape);
        rest(1);
        click_look();
        check(wait_for(5, ^{ return file_says(first, @"\"look\":\"Dracula\""); }), @"and back again");
        rest(1);
        picture(@"settings-again.png");

        CGRect page = settings_frame();
        minimize();
        check(wait_for(5, ^{ return (bool)!shows(true); }), @"the settings can be minimized");
        reopen();
        check(wait_for(5, ^{ return shows(true); }), @"opening them again brings them back");
        rest(1);
        check(CGSizeEqualToSize(settings_frame().size, page.size), @"as large as before");
        CGDisplayModeRef usual = CGDisplayCopyDisplayMode(CGMainDisplayID()), low = low_mode();
        if (low) {
            CGDisplaySetDisplayMode(CGMainDisplayID(), low, NULL);
            rest(4);
            CGRect now = settings_frame(), screen = CGDisplayBounds(CGMainDisplayID());
            picture(@"settings-low.png");
            check(now.size.width == page.size.width && CGRectGetMaxY(now) <= CGRectGetMaxY(screen), [NSString stringWithFormat:@"they fit a screen of %.0f x %.0f: %@", screen.size.width, screen.size.height, NSStringFromRect(now)]);
            CGDisplaySetDisplayMode(CGMainDisplayID(), usual, NULL);
            rest(4);
            check(CGSizeEqualToSize(settings_frame().size, page.size), [NSString stringWithFormat:@"and have their size again on the usual screen: %@, was %@", NSStringFromRect(settings_frame()), NSStringFromRect(page)]);
        } else printf("skipped: this screen has no low mode\n");
        [[NSRunningApplication runningApplicationWithProcessIdentifier:g_count.processIdentifier] terminate];
        check(wait_for(10, ^{ return (bool)!g_count.running; }), @"it quits when macOS asks, with the settings open");
    }
    return 0;
}
