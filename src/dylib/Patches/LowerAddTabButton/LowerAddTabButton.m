#import "StdPatch/TabList.h"

static void Apply(RTPatch *patch) { RTLowerAddTab(patch->on); }
static NSString *Verify(RTPatch *patch) { return RTVerifyAddTab(); }

RT_PATCH(LowerAddTabButton) {
    .key = @"lowerAddTabButton",
    .order = 15,
    .title = @"Add Tab Button at the Bottom",
    .detail = @"Put the Add Tab button below your tabs.",
    .section = @"Sidebar",
    .classes = RTTabListClasses,
    .apply = Apply,
    .verify = Verify,
};
