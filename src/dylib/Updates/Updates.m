#import "Updates/Updates.h"

static NSString *const kAutoUpdate = @"autoUpdate";
static BOOL sHandedOff;

static NSString *TagIn(NSString *file) { return [NSDictionary dictionaryWithContentsOfFile:RTSupport(file)][@"tag"]; }
NSString *RTInstalledVersion(void) { return TagIn(@"release.plist"); }
NSString *RTWaitingVersion(void) { return TagIn(@"staged/RadianTweaks/release.plist"); }

BOOL RTAutoUpdate(void) { return ![RTDefaults() objectForKey:kAutoUpdate] || [RTDefaults() boolForKey:kAutoUpdate]; }

static BOOL Run(NSArray<NSString *> *arguments, void (^ended)(void)) {
    NSTask *task = [NSTask new];
    NSError *error;
    task.executableURL = [NSURL fileURLWithPath:RTSupport(@"bin/radianpatch")];
    task.arguments = arguments;
    task.standardInput = task.standardOutput = task.standardError = NSFileHandle.fileHandleWithNullDevice;
    if (ended) task.terminationHandler = ^(NSTask *_) { dispatch_async(dispatch_get_main_queue(), ended); };
    if ([task launchAndReturnError:&error]) return YES;
    RTLog(@"couldn't run radianpatch: %@", error);
    return NO;
}

static void Download(void) {
    if (RTInstalledVersion() && RTAutoUpdate()) Run(@[ @"self-update" ], ^{ RTPostStateChanged(); });
}

void RTSetAutoUpdate(BOOL on) {
    [RTDefaults() setBool:on forKey:kAutoUpdate];
    RTPostStateChanged();
    Download();
}

/// radianpatch does the rest once Radian has quit. If the quit is cancelled, it changes nothing.
static void HandOff(NSArray<NSString *> *arguments) {
    if (sHandedOff) return;
    sHandedOff = Run([arguments arrayByAddingObjectsFromArray:@[ @"--wait", @(getpid()).stringValue, @"--relaunch" ]], ^{ sHandedOff = NO; });
    if (sHandedOff) [NSApp terminate:nil];
}

void RTRelaunchToUpdate(void) { HandOff(@[ @"apply" ]); }
void RTUpdateRadian(void) { HandOff(@[ @"update-radian" ]); }

void RTInstallUpdates(void) {
    Download();
    [NSNotificationCenter.defaultCenter addObserverForName:NSApplicationWillTerminateNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
        if (!sHandedOff && RTAutoUpdate() && RTWaitingVersion()) Run(@[ @"apply", @"--wait", @(getpid()).stringValue ], nil);
    }];
}
