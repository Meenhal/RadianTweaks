#import "StdPatch/StdPatch.h"

/// Radian's Add Tab button is above the tabs and has its own space there. Either of these closes that space.
/// The first leaves the button to .hides, and the second puts it below the last tab.
void RTHideAddTab(BOOL on);
void RTLowerAddTab(BOOL on);

/// What a tweak that uses these needs, for its .classes.
#define RTTabListClasses RTClasses(RTRadianAddTabRow, RTRadianTabList, RTRadianTabListContent, RTRadianTabRow, RTRadianFolderRow, RTRadianTabArtwork, RTRadianSelectedTab)
NSString *RTVerifyAddTab(void);
