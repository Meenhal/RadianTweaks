#import "StdPatch/StdPatch.h"

typedef NS_ENUM(NSInteger, RTSafeModeLevel) {
    RTSafeModeOff,
    RTSafeModeTweaksOff,  // the Tweaks page is there, and every tweak is off
    RTSafeModeSkipped,    // nothing of RadianTweaks loads, in case the page is what crashes
};

extern RTSafeModeLevel RTSafeMode;
/// Counts this launch, and sets RTSafeMode if the last ones crashed.
void RTBeginLaunch(void);
/// Marks this launch as a good one. Happens by itself after a while, and when Radian quits.
void RTLaunchSurvived(void);
/// Turns safe mode off and the tweaks back on.
void RTLeaveSafeMode(void);
