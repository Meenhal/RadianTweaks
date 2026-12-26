#import "Updates/Updates.h"
#import <Security/Security.h>
#import <objc/runtime.h>

// Radian checks its own signature a few seconds after it opens, and only its updater uses the result: a changed
// copy shows a warning and stops updating. Radian's developer is fine with RadianTweaks getting past that. Whether
// someone has access to Radian is checked elsewhere. Leave that alone.

typedef OSStatus (*Check)(SecStaticCodeRef code, SecCSFlags flags, SecRequirementRef requirement, CFErrorRef *error);
static Check sCheck;
static BOOL sWorks, sUpdating, sRelaunch;

/// Radian's executable still has to be its developer's. What's around it, like RadianTweaks, isn't looked at.
static OSStatus CheckExecutable(SecStaticCodeRef code, SecCSFlags flags, SecRequirementRef requirement, CFErrorRef *error) {
    OSStatus status = sCheck(code, kSecCSDoNotValidateResources, requirement, error);
    if (status) dispatch_async(dispatch_get_main_queue(), ^{
        RTLog(@"Radian's executable was changed (%d), so it won't update", (int)status);
        sWorks = NO;
        RTPostStateChanged();
    });
    return status;
}

// Sparkle, which installs Radian's updates, asks these of the object Radian gives it.
static void WillInstall(id self, SEL selector, id updater, id update) { sUpdating = YES; }
/// The new Radian doesn't have the tweaks yet. radianpatch adds them, then opens it. Sparkle only quits apps that
/// it opens again, so this does that too. It installs the update once Radian has quit.
static BOOL ShouldRelaunch(id self, SEL selector, id updater) {
    sRelaunch = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_main_queue(), ^{ [NSApp terminate:nil]; });
    return NO;
}

BOOL RTRadianUpdatesItself(void) { return sWorks; }
BOOL RTRadianIsUpdating(void) { return sUpdating; }
BOOL RTShouldRelaunchRadian(void) { return sRelaunch; }

void RTLetRadianUpdate(void) {
    Class updates = RTClass("BrowserUpdates");
    // Radian has none of these itself. If it ever does, they're its own business.
    sWorks = updates && class_addMethod(updates, @selector(updater:didExtractUpdate:), (IMP)WillInstall, "v@:@@")
        && class_addMethod(updates, @selector(updaterShouldRelaunchApplication:), (IMP)ShouldRelaunch, "B@:@")
        && RTReplaceFunction("SecStaticCodeCheckValidityWithErrors", CheckExecutable, &sCheck);
    if (!sWorks) RTLog(@"this Radian checks itself in another way, so it can't update with tweaks in it");
}
