// Runs itself as a series of launches that end in different ways.
#import "SafeMode/SafeMode.h"

void RTLog(NSString *format, ...) {}
void RTApplySaved(void) {}

/// One launch. Returns the level it had, and leaves a crash report if it's meant to crash.
static int Launch(NSString *how, NSString *reports) {
    RTBeginLaunch();
    int level = (int)RTSafeMode;
    if ([how isEqual:@"quit"]) RTLaunchSurvived();
    if ([how isEqual:@"leave"]) RTLeaveSafeMode(), RTLaunchSurvived();
    if ([how isEqual:@"crash"])
        [[NSString stringWithFormat:@"{\"pid\" : %d}", getpid()] writeToFile:[NSString stringWithFormat:@"%@/Radian-%d.ips", reports, getpid()]
                                                                   atomically:YES encoding:NSUTF8StringEncoding error:nil];
    return level;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc == 3) return Launch(@(argv[1]), @(argv[2]));
        NSString *reports = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
        [NSFileManager.defaultManager createDirectoryAtPath:reports withIntermediateDirectories:YES attributes:nil error:nil];
        setenv("RADIANTWEAKS_CRASH_REPORTS", reports.fileSystemRepresentation, 1);
        [NSFileManager.defaultManager removeItemAtPath:RTSupport(@"safe-mode.plist") error:nil];
        // How each launch ends, and the level it should have started with.
        NSArray *launches = @[
            @[ @"quit", @0 ], @[ @"crash", @0 ], @[ @"quit", @0 ], @[ @"crash", @0 ],     // one crash at a time does nothing
            @[ @"crash", @0 ], @[ @"quit", @1 ], @[ @"crash", @1 ], @[ @"crash", @1 ],    // two in a row: tweaks off
            @[ @"quit", @2 ], @[ @"leave", @1 ], @[ @"killed", @0 ], @[ @"killed", @0 ],  // two more: left out, then back
            @[ @"killed", @0 ], @[ @"quit", @0 ],                                        // a forced quit isn't a crash
        ];
        int failed = 0;
        for (NSArray *launch in launches) {
            NSTask *task = [NSTask launchedTaskWithLaunchPath:@(argv[0]) arguments:@[ launch[0], reports ]];
            [task waitUntilExit];
            if (task.terminationStatus == [launch[1] intValue]) continue;
            printf("✗ launch %lu had level %d, not %d\n", [launches indexOfObjectIdenticalTo:launch] + 1, task.terminationStatus, [launch[1] intValue]);
            failed = 1;
        }
        [NSFileManager.defaultManager removeItemAtPath:reports error:nil];
        [NSFileManager.defaultManager removeItemAtPath:RTSupport(@"safe-mode.plist") error:nil];
        if (!failed) printf("✓ safe mode, over %lu launches\n", launches.count);
        return failed;
    }
}
