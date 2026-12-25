// Two crashes in a row turn every tweak off, and two more leave RadianTweaks out completely.
// The count is in safe-mode.plist. A new RadianTweaks or Radian starts again from zero.
#import "SafeMode/SafeMode.h"
#import <dlfcn.h>
#import <mach-o/loader.h>

static const int64_t kSurvivesAfter = 180;  // seconds; a tweak may only crash on the first new tab or resize
static const NSInteger kCrashesPerLevel = 2;

RTSafeModeLevel RTSafeMode;
static NSMutableDictionary *sState;

NSString *RTSupport(NSString *name) {
    static NSString *folder;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        Dl_info info;
        char real[PATH_MAX];
        // Radian loads the add-on through a link inside the app.
        if (dladdr((const void *)RTSupport, &info) && realpath(info.dli_fname, real)) folder = @(real).stringByDeletingLastPathComponent;
    });
    return [folder stringByAppendingPathComponent:name];
}

/// Identifies this build of RadianTweaks together with this build of Radian.
static NSString *Build(void) {
    Dl_info info;
    NSString *uuid = @"";
    if (dladdr((const void *)Build, &info)) {
        const struct mach_header_64 *header = info.dli_fbase;
        const struct load_command *command = (const void *)(header + 1);
        for (uint32_t i = 0; i < header->ncmds; i++, command = (const void *)((const char *)command + command->cmdsize))
            if (command->cmd == LC_UUID) uuid = [[NSUUID alloc] initWithUUIDBytes:((const struct uuid_command *)command)->uuid].UUIDString;
    }
    return [NSString stringWithFormat:@"%@ %@", uuid, [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleVersion"]];
}

static NSString *StatePath(void) { return RTSupport(@"safe-mode.plist"); }

static void Save(void) {
    NSError *error;
    if (![sState writeToURL:[NSURL fileURLWithPath:StatePath()] error:&error]) RTLog(@"couldn't save safe mode: %@", error);
}

/// Whether macOS wrote a crash report for that launch. A forced quit or a restart doesn't make one.
static BOOL Crashed(NSNumber *pid, NSDate *launched) {
    const char *test = getenv("RADIANTWEAKS_CRASH_REPORTS");
    NSString *folder = test ? @(test) : [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Logs/DiagnosticReports"];
    NSRegularExpression *line = [NSRegularExpression regularExpressionWithPattern:[NSString stringWithFormat:@"\"pid\"\\s*:\\s*%@\\b", pid] options:0 error:nil];
    for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:folder error:nil]) {
        if (![name hasPrefix:@"Radian"] || ![name.pathExtension isEqual:@"ips"]) continue;
        NSString *path = [folder stringByAppendingPathComponent:name];
        NSDate *written = [NSFileManager.defaultManager attributesOfItemAtPath:path error:nil].fileModificationDate;
        if ([written compare:launched] == NSOrderedAscending) continue;
        NSString *report = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
        if (report && [line firstMatchInString:report options:0 range:NSMakeRange(0, report.length)]) return YES;
    }
    return NO;
}

void RTBeginLaunch(void) {
    NSString *build = Build();
    NSDictionary *saved = [NSDictionary dictionaryWithContentsOfFile:StatePath()];
    if (![saved[@"build"] isEqual:build]) saved = nil;
    NSInteger level = [saved[@"level"] integerValue], crashes = [saved[@"crashes"] integerValue];
    if (![saved[@"launching"] boolValue]) crashes = 0;
    else if ([saved[@"pid"] isKindOfClass:NSNumber.class] && [saved[@"launched"] isKindOfClass:NSDate.class])
        crashes += Crashed(saved[@"pid"], saved[@"launched"]);
    if (crashes >= kCrashesPerLevel && level < RTSafeModeSkipped) {
        level++;
        crashes = 0;
    }
    RTSafeMode = level;
    sState = [@{ @"build" : build, @"level" : @(level), @"crashes" : @(crashes), @"launching" : @YES, @"pid" : @(getpid()), @"launched" : NSDate.date } mutableCopy];
    Save();
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, kSurvivesAfter * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ RTLaunchSurvived(); });
    [NSNotificationCenter.defaultCenter addObserverForName:NSApplicationWillTerminateNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
        RTLaunchSurvived();
    }];
}

void RTLaunchSurvived(void) {
    if (![sState[@"launching"] boolValue]) return;
    sState[@"launching"] = @NO;
    // Without the page there's no way to leave safe mode, so a good launch brings the page back.
    if (RTSafeMode == RTSafeModeSkipped) sState[@"level"] = @(RTSafeModeTweaksOff);
    Save();
}

void RTLeaveSafeMode(void) {
    RTSafeMode = RTSafeModeOff;
    sState[@"level"] = @(RTSafeModeOff);
    sState[@"crashes"] = @0;
    Save();
    RTApplySaved();
}
