#import "StdPatch/StdPatch.h"
#import "SafeMode/SafeMode.h"
#import "Settings/Settings.h"
#import "Updates/Updates.h"
#import "Test/Test.h"
#import "DevTools/DevTools.h"

static void Start(void) {
    RTBeginLaunch();
    if (RTSafeMode == RTSafeModeSkipped) return RTLog(@"left out, because Radian kept crashing");
    RTLoadPatches();
    RTInstallPatches();
    RTInstallSettings();
    RTInstallUpdates();
    RTInstallDevTools();
    RTInstallTest();
}

__attribute__((constructor)) static void Init(void) {
    const char *manifest = getenv("RADIANTWEAKS_MANIFEST");
    if (manifest) _exit(RTWriteManifest(@(manifest)) ? 0 : 1);
    if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"studio.lustral.browser"]) return;
    // No window is open yet at this point.
    [NSNotificationCenter.defaultCenter addObserverForName:NSApplicationWillFinishLaunchingNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
        Start();
    }];
}
