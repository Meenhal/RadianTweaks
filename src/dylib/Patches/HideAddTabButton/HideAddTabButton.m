#import "StdPatch/TabList.h"

static void Apply(RTPatch *patch) { RTHideAddTab(patch->on); }
static NSString *Verify(RTPatch *patch) { return RTVerifyAddTab(); }

RT_PATCH(HideAddTabButton) {
    .key = @"hideAddTabButton",
    .order = 10,
    .title = @"Hide Add Tab Button",
    .detail = @"Hide the Add Tab button in the sidebar.",
    .section = @"Sidebar",
    .classes = RTTabListClasses,
    .hides = RTRadianAddTabRow,
    .apply = Apply,
    .verify = Verify,
};
