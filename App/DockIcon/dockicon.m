// Loaded by Google's emulator when MultiP-latform starts a device (DYLD_INSERT_LIBRARIES,
// which the emulator's own entitlements allow). It does one thing: the Dock shows the
// picture in MULTIP_LATFORM_ICON instead of the emulator's. No Google file is changed.
#import <AppKit/AppKit.h>
#import <objc/runtime.h>

static NSImage *icon;
static void (*setIcon)(id, SEL, NSImage *);

// Qt sets the emulator's icon more than once, so every later call gets ours too.
static void keepIcon(id app, SEL cmd, NSImage *ignored) { setIcon(app, cmd, icon); }

__attribute__((constructor)) static void start(void) {
    if (strncmp(getprogname(), "qemu-system-", 12) != 0) return;   // the launcher passes through here first
    const char *path = getenv("MULTIP_LATFORM_ICON");
    unsetenv("DYLD_INSERT_LIBRARIES");                             // the emulator's helpers do not need this
    if (!path) return;
    @autoreleasepool {
        icon = [[NSImage alloc] initWithContentsOfFile:@(path)];
        if (!icon) return;
        Method m = class_getInstanceMethod(NSApplication.class, @selector(setApplicationIconImage:));
        setIcon = (void *)method_setImplementation(m, (IMP)keepIcon);
        [NSNotificationCenter.defaultCenter addObserverForName:NSApplicationDidFinishLaunchingNotification object:nil
            queue:nil usingBlock:^(NSNotification *n) { NSApp.applicationIconImage = icon; }];
    }
}
