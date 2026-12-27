#import "Setup.h"
#include <sys/stat.h>
#include <sys/xattr.h>

/// The mark of a download, whose flags say whether it has been opened.
BOOL neverOpened(void) {
    char mark[256] = {0};
    if (getxattr(gApp.fileSystemRepresentation, "com.apple.quarantine", mark, sizeof mark - 1, 0, 0) <= 0) return NO;
    return !(strtoul(mark, NULL, 16) & 0x40);
}

/// Checks once a second.
static BOOL waitFor(int minutes, BOOL (^done)(void)) {
    for (int i = 0; i < minutes * 60; i++) {
        if (done()) return YES;
        sleep(1);
    }
    return NO;
}

BOOL waitForFirstOpen(void) {
    if (!neverOpened()) return YES;
    say(@"Opening Radian for the first time. If macOS asks, choose Open.");
    if (!testing() && !openRadian()) return NO;  // macOS shows a warning about a stand-in with that mark
    if (!waitFor(5, ^{ return (BOOL)!neverOpened(); })) return fail(@"Radian wasn't opened. Open it once, then try again.");
    if (!testing()) sleep(5);
    return YES;
}

/// 0, or why nothing can be added to Radian.
static int refusal(void) {
    const char *place = inApp(@"Contents/Frameworks/.radiantweaks").fileSystemRepresentation;
    if (mkdir(place, 0700) != 0 && errno != EEXIST) return errno;
    return rmdir(place) == 0 ? 0 : errno;
}

/// The app this runs in, which is the one macOS asks about.
static NSString *terminal(void) {
    NSString *identifier = env("__CFBundleIdentifier");
    NSURL *app = identifier ? [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:identifier] : nil;
    return app ? [NSFileManager.defaultManager displayNameAtPath:app.path].stringByDeletingPathExtension : @"your terminal app";
}

BOOL waitForPermission(void) {
    int reason = refusal();
    if (reason == EACCES) return fail(@"Your account can't change %@. Use the account that installed Radian.", gApp);
    if (reason != EPERM) return reason == 0 || fail(@"Can't change %@: %s.", gApp, strerror(reason));
    NSString *app = terminal();
    say(@"\nmacOS needs your OK before anything can be added to Radian:\n\n"
         "  1. In System Settings > Privacy & Security > App Management, turn on %@.\n"
         "  2. If it says %@ has to quit first, choose Quit & Reopen, then paste the same line again.\n\n"
         "Waiting...", app, app);
    if (!testing()) run(@[ @"/usr/bin/open", @"x-apple.systempreferences:com.apple.preference.security?Privacy_AppBundles" ], NULL);
    return waitFor(10, ^{ return (BOOL)(refusal() == 0); }) || fail(@"macOS still doesn't allow it, so Radian wasn't changed. Turn that on, then try again.");
}

#pragma mark Commands

NSArray<NSString *> *linkFolders(void) {
    NSString *test = env("RADIANTWEAKS_LINK_DIR");
    return test ? @[ test ] : @[ @"/opt/homebrew/bin", @"/usr/local/bin", [NSHomeDirectory() stringByAppendingPathComponent:@".local/bin"] ];
}

void linkCommands(void) {
    NSFileManager *files = NSFileManager.defaultManager;
    NSString *homebrew = linkFolders().firstObject, *folder = [files isWritableFileAtPath:homebrew] ? homebrew : linkFolders().lastObject;
    NSArray *path = env("RADIANTWEAKS_LINK_DIR") ? linkFolders() : [env("PATH") componentsSeparatedByString:@":"];
    for (NSString *name in @[ @"radian", @"radiantweaks" ]) {
        NSString *command = inHome([@"bin/" stringByAppendingString:name]), *link = [folder stringByAppendingPathComponent:name], *other = nil;
        if (!exists(command)) continue;
        for (NSString *place in path) {
            NSString *found = [place stringByAppendingPathComponent:name];
            if (!other && [files isExecutableFileAtPath:found]) other = found;
        }
        // Another program can have a radian command.
        if (other && ![other.stringByResolvingSymlinksInPath isEqual:command.stringByResolvingSymlinksInPath]) {
            say(@"Kept your own %@ command, %@. The one from RadianTweaks is %@.", name, other, command);
        } else if (!other && makeFolder(folder)) {
            if ([files destinationOfSymbolicLinkAtPath:link error:nil]) removeItem(link);  // to something that's gone
            [files createSymbolicLinkAtPath:link withDestinationPath:command error:nil];
        }
    }
}

void showTweaks(void) {
    [[[NSUserDefaults alloc] initWithSuiteName:env("RADIANTWEAKS_DOMAIN") ?: @"com.radiantweaks"] setBool:YES forKey:@"showTweaks"];
}
