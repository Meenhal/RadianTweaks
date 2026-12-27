// What installing for the first time takes besides patching: macOS has to allow it, and Radian has to have been opened.
#import "Support.h"

/// macOS refuses a changed app that has never been opened.
BOOL neverOpened(void);
/// Opens Radian for the first time, and waits until macOS has let it open.
BOOL waitForFirstOpen(void);
/// Waits until this may change Radian, and says what to turn on for that.
BOOL waitForPermission(void);
/// Makes the radian and radiantweaks commands work in a terminal. Other programs' commands stay.
void linkCommands(void);
/// Where those links can be.
NSArray<NSString *> *linkFolders(void);
/// Has Radian show the Tweaks page the next time it opens.
void showTweaks(void);
