// A stand-in for Radian that updates itself with Radian's own copy of Sparkle, for tests/update.sh.
// It says what happens in the file REPORT names. With LATER set, the update waits until it quits.
// With REFUSED set, the new version doesn't open with tweaks in it, like when macOS calls it damaged.
#import <AppKit/AppKit.h>
#import <Security/Security.h>
#import <mach-o/dyld.h>

@interface SPUUpdater : NSObject
- (instancetype)initWithHostBundle:(NSBundle *)host applicationBundle:(NSBundle *)app userDriver:(id)driver delegate:(id)delegate;
- (BOOL)startUpdater:(NSError **)error;
- (void)checkForUpdates;
@end

static void Say(NSString *text) {
    FILE *file = fopen(getenv("REPORT"), "a");
    fprintf(file, "%s\n", text.UTF8String);
    fclose(file);
}

// Radian's updater, as far as the add-on knows it.
__attribute__((objc_runtime_name("Radian.BrowserUpdates"))) @interface Updates : NSObject
@end
@implementation Updates
- (NSString *)feedURLStringForUpdater:(id)updater { return @(getenv("FEED")); }
@end

/// Says yes to everything.
@interface Driver : NSObject
@end
@implementation Driver
- (BOOL)conformsToProtocol:(Protocol *)protocol { return YES; }
- (void)showUserInitiatedUpdateCheckWithCancellation:(id)cancel {}
- (void)showUpdateFoundWithAppcastItem:(id)item state:(id)state reply:(void (^)(NSInteger))reply { reply(1); }
- (void)showUpdateReleaseNotesWithDownloadData:(id)data {}
- (void)showUpdateReleaseNotesFailedToDownloadWithError:(NSError *)error {}
- (void)showUpdateNotFoundWithError:(NSError *)error acknowledgement:(void (^)(void))done { Say(error.description), done(); }
- (void)showUpdaterError:(NSError *)error acknowledgement:(void (^)(void))done { Say(error.description), done(); }
- (void)showDownloadInitiatedWithCancellation:(id)cancel {}
- (void)showDownloadDidReceiveExpectedContentLength:(uint64_t)length {}
- (void)showDownloadDidReceiveDataOfLength:(uint64_t)length {}
- (void)showDownloadDidStartExtractingUpdate {}
- (void)showExtractionReceivedProgress:(double)progress {}
- (void)showReadyToInstallAndRelaunch:(void (^)(NSInteger))reply {
    if (!getenv("LATER")) return reply(1);
    reply(2);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{ [NSApp terminate:nil]; });
}
- (void)showInstallingUpdateWithApplicationTerminated:(BOOL)terminated retryTerminatingApplication:(id)retry {}
- (void)showUpdateInstalledAndRelaunched:(BOOL)relaunched acknowledgement:(void (^)(void))done { done(); }
- (void)dismissUpdateInstallation {}
- (void)showUpdateInFocus {}
@end

/// Radian's own check.
static OSStatus CheckSelf(void) {
    SecStaticCodeRef code;
    SecRequirementRef requirement;
    SecStaticCodeCreateWithPath((__bridge CFURLRef)NSBundle.mainBundle.bundleURL, 0, &code);
    SecRequirementCreateWithString(CFSTR("identifier \"studio.lustral.browser\""), 0, &requirement);
    return SecStaticCodeCheckValidityWithErrors(code, kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate, requirement, NULL);
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        BOOL tweaked = NO;
        for (uint32_t i = 0; i < _dyld_image_count(); i++) tweaked |= strstr(_dyld_get_image_name(i), "RadianTweaks.dylib") != NULL;
        NSString *version = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
        if (getenv("REFUSED") && tweaked && [version isEqual:@"2.0"]) return 1;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_main_queue(), ^{
            Say([NSString stringWithFormat:@"%@ opened %@, %@", version, tweaked ? @"with tweaks" : @"without tweaks", CheckSelf() ? @"changed" : @"unchanged"]);
            if (![version isEqual:@"1.0"]) return;
            static SPUUpdater *updater;
            static Driver *driver;
            static Updates *updates;
            driver = [Driver new], updates = [Updates new];
            updater = [[SPUUpdater alloc] initWithHostBundle:NSBundle.mainBundle applicationBundle:NSBundle.mainBundle userDriver:driver delegate:updates];
            NSError *error;
            if (![updater startUpdater:&error]) return Say(error.description);
            [updater checkForUpdates];
        });
        [NSApp run];
    }
}
