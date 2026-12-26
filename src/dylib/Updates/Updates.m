#import "Updates/Updates.h"

static NSString *const kAutoUpdate = @"autoUpdate";
static BOOL sHandedOff;
static NSString *sNewerRadian;

static NSString *TagIn(NSString *file) { return [NSDictionary dictionaryWithContentsOfFile:RTSupport(file)][@"tag"]; }
NSString *RTInstalledVersion(void) { return TagIn(@"release.plist"); }
NSString *RTWaitingVersion(void) { return TagIn(@"staged/RadianTweaks/release.plist"); }

NSString *RTNewerRadian(void) { return sNewerRadian; }

BOOL RTAutoUpdate(void) { return ![RTDefaults() objectForKey:kAutoUpdate] || [RTDefaults() boolForKey:kAutoUpdate]; }

static BOOL Run(NSArray<NSString *> *arguments, void (^ended)(NSData *output)) {
    NSTask *task = [NSTask new];
    NSError *error;
    task.executableURL = [NSURL fileURLWithPath:RTSupport(@"bin/radianpatch")];
    task.arguments = arguments;
    NSPipe *pipe = ended ? [NSPipe pipe] : nil;
    task.standardInput = task.standardError = NSFileHandle.fileHandleWithNullDevice;
    task.standardOutput = pipe ?: (id)NSFileHandle.fileHandleWithNullDevice;
    if ([task launchAndReturnError:&error]) {
        if (ended) dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            NSData *output = [pipe.fileHandleForReading readDataToEndOfFile];
            [task waitUntilExit];
            dispatch_async(dispatch_get_main_queue(), ^{ ended(output); });
        });
        return YES;
    }
    RTLog(@"couldn't run radianpatch: %@", error);
    return NO;
}

static NSString *RadianVersion(void) { return [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"]; }

NSDate *RTRadianChecked(void) {
    NSDictionary *checked = [NSDictionary dictionaryWithContentsOfFile:RTSupport(@"checked.plist")];
    return [checked[@"radian"] isEqual:RadianVersion()] ? checked[@"date"] : nil;
}

static void Check(void) {
    Run(@[ @"check" ], ^(NSData *output) {
        NSDictionary *found = [NSJSONSerialization JSONObjectWithData:output options:0 error:nil];
        if (![found isKindOfClass:NSDictionary.class]) return;
        NSString *newest = RadianVersion();
        for (NSString *key in @[ @"radianUpdate", @"testedWith" ])
            if ([found[key] isKindOfClass:NSString.class] && [found[key] compare:newest options:NSNumericSearch] == NSOrderedDescending) newest = found[key];
        sNewerRadian = [newest isEqual:RadianVersion()] ? nil : newest;
        RTPostStateChanged();
    });
}

static void Download(void) {
    if (RTInstalledVersion() && RTAutoUpdate()) Run(@[ @"self-update" ], ^(NSData *output) { RTPostStateChanged(); });
}

void RTSetAutoUpdate(BOOL on) {
    [RTDefaults() setBool:on forKey:kAutoUpdate];
    RTPostStateChanged();
    Download();
}

/// radianpatch does the rest once Radian has quit. If the quit is cancelled, it changes nothing.
static void HandOff(NSArray<NSString *> *arguments) {
    if (sHandedOff) return;
    sHandedOff = Run([arguments arrayByAddingObjectsFromArray:@[ @"--wait", @(getpid()).stringValue, @"--relaunch" ]], ^(NSData *output) { sHandedOff = NO; });
    if (sHandedOff) [NSApp terminate:nil];
}

void RTRelaunchToUpdate(void) { HandOff(@[ @"apply" ]); }
void RTUpdateRadian(void) { HandOff(@[ @"update-radian" ]); }

void RTInstallUpdates(void) {
    // Radian asks for its own updates a few seconds after it opens.
    [NSTimer scheduledTimerWithTimeInterval:20 repeats:NO block:^(NSTimer *timer) { Check(); }];
    Download();
    [NSTimer scheduledTimerWithTimeInterval:24 * 60 * 60 repeats:YES block:^(NSTimer *timer) { Check(); Download(); }];
    [NSNotificationCenter.defaultCenter addObserverForName:NSApplicationWillTerminateNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
        if (!sHandedOff && RTAutoUpdate() && RTWaitingVersion()) Run(@[ @"apply", @"--wait", @(getpid()).stringValue ], nil);
    }];
}
