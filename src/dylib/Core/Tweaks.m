#import "Core/RT.h"
#import <dlfcn.h>
#import <objc/runtime.h>

NSNotificationName const RTStateChanged = @"RTStateChanged";

static NSMutableArray<void (^)(RTTweak *)> *sDefinitions;
static NSArray<RTTweak *> *sTweaks;
static NSMutableSet<NSString *> *sInstalled;
static BOOL sRunning;

#pragma mark Saved state

// settings.plist sits next to the add-on: ~/Library/Application Support/RadianTweaks.
static NSString *StatePath(void) {
#ifdef RT_DEV
    const char *home = getenv("RT_HOME");
    if (home) return [@(home) stringByAppendingPathComponent:@"settings.plist"];
#endif
    Dl_info info;
    char real[PATH_MAX];
    if (!dladdr((void *)StatePath, &info) || !realpath(info.dli_fname, real)) return nil;
    return [@(real).stringByDeletingLastPathComponent stringByAppendingPathComponent:@"settings.plist"];
}

static NSMutableDictionary *State(void) {
    static NSMutableDictionary *state;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *path = StatePath();
        state = (path ? [NSMutableDictionary dictionaryWithContentsOfFile:path] : nil) ?: [NSMutableDictionary dictionary];
    });
    return state;
}

static void Save(NSString *key, id value) {
    State()[key] = value;
    NSString *path = StatePath();
    NSError *error;
    if (!path || ![State() writeToURL:[NSURL fileURLWithPath:path] error:&error]) RTLog(@"couldn't save settings: %@", error);
}

#pragma mark Tweaks

@implementation RTTweak

- (BOOL)available {
    for (NSString *name in self.classes) if (!RTClass(name)) return NO;
    return YES;
}

- (BOOL)enabled { return [State()[@"tweaks"][self.key] boolValue]; }

- (void)setEnabled:(BOOL)enabled {
    NSMutableDictionary *saved = [State()[@"tweaks"] mutableCopy] ?: [NSMutableDictionary dictionary];
    saved[self.key] = @(enabled);
    Save(@"tweaks", saved);
    [self apply];
    [NSNotificationCenter.defaultCenter postNotificationName:RTStateChanged object:nil];
}

- (BOOL)on { return sRunning && self.enabled && self.available; }

// A tweak that has never been on adds no hooks.
- (void)apply {
    if (self.on && ![sInstalled containsObject:self.key]) {
        [sInstalled addObject:self.key];
        if (self.install) self.install();
    }
    if ([sInstalled containsObject:self.key] && self.changed) self.changed(self.on);
}

@end

void RTRegister(void (^define)(RTTweak *)) {
    if (!sDefinitions) sDefinitions = [NSMutableArray array];
    [sDefinitions addObject:define];
}

NSArray<RTTweak *> *RTTweaks(void) {
    if (sTweaks) return sTweaks;
    NSMutableArray *tweaks = [NSMutableArray array];
    for (void (^define)(RTTweak *) in sDefinitions) {
        RTTweak *tweak = [RTTweak new];
        define(tweak);
        [tweaks addObject:tweak];
    }
    [tweaks sortUsingDescriptors:@[ [NSSortDescriptor sortDescriptorWithKey:@"section" ascending:YES],
                                    [NSSortDescriptor sortDescriptorWithKey:@"title" ascending:YES] ]];
    return sTweaks = tweaks;
}

RTTweak *RTTweakNamed(NSString *key) {
    for (RTTweak *tweak in RTTweaks()) if ([tweak.key isEqualToString:key]) return tweak;
    return nil;
}

static void Run(void) {
    sRunning = !RTPaused() && !RTSafeMode();
    for (RTTweak *tweak in RTTweaks()) [tweak apply];
    [NSNotificationCenter.defaultCenter postNotificationName:RTStateChanged object:nil];
}

void RTInstallTweaks(void) {
    sInstalled = [NSMutableSet set];
    Run();
}

BOOL RTPaused(void) { return [State()[@"paused"] boolValue]; }

void RTSetPaused(BOOL paused) {
    Save(@"paused", @(paused));
    Run();
}

#pragma mark Hiding views

void RTHidesViews(RTTweak *tweak, NSString *className) {
    __weak RTTweak *weak = tweak;
    tweak.classes = [(tweak.classes ?: @[]) arrayByAddingObject:className];
    tweak.install = ^{
        __block void (*layout)(id, SEL);
        layout = (void *)RTHook(className, @selector(layout), imp_implementationWithBlock(^(NSView *view) {
            if (layout) layout(view, @selector(layout));
            if (weak.on && view.alphaValue != 0) view.alphaValue = 0;
        }));
        __block NSView *(*hitTest)(id, SEL, NSPoint);
        hitTest = (void *)RTHook(className, @selector(hitTest:), imp_implementationWithBlock(^NSView *(NSView *view, NSPoint point) {
            return weak.on || !hitTest ? nil : hitTest(view, @selector(hitTest:), point);
        }));
    };
    tweak.changed = ^(BOOL on) {
        for (NSView *view in RTViews(className)) view.alphaValue = on ? 0 : 1;
    };
}

#pragma mark Safe mode

// Two launches in a row that end within ten seconds turn every tweak off.
// A third skips RadianTweaks completely, in case its settings page is what fails.
static const NSInteger kSafeModeAfter = 2;
static BOOL sSkipped;

BOOL RTSafeMode(void) { return [State()[@"safeMode"] boolValue]; }

void RTLeaveSafeMode(void) {
    Save(@"safeMode", @NO);
    Run();
}

void RTLaunchSucceeded(void) { Save(@"failedLaunches", @(sSkipped ? kSafeModeAfter : 0)); }

static void Start(void) {
    NSInteger failed = [State()[@"failedLaunches"] integerValue];
    Save(@"failedLaunches", @(failed + 1));
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ RTLaunchSucceeded(); });
    [NSNotificationCenter.defaultCenter addObserverForName:NSApplicationWillTerminateNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
        RTLaunchSucceeded();
    }];
    sSkipped = failed > kSafeModeAfter;
    if (sSkipped) return RTLog(@"skipped after %ld failed launches", (long)failed);
    if (failed == kSafeModeAfter) Save(@"safeMode", @YES);
    RTInstallSettings();
    RTInstallTweaks();
}

__attribute__((constructor)) static void RTInit(void) {
    if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"studio.lustral.browser"]) return;
    // Every tweak has registered by the time the app starts, and no window is open yet.
    [NSNotificationCenter.defaultCenter addObserverForName:NSApplicationWillFinishLaunchingNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
        Start();
    }];
}
