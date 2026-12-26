#import "StdPatch/TabList.h"

static void Apply(RTPatch *patch) { RTHideAddTab(patch->on); }
static NSString *Verify(RTPatch *patch) { return RTVerifyAddTab(); }

RT_PATCH(HideAddTabButton) {
    .key = @"hideAddTabButton",
    .order = 10,
    .title = @"Hide Add Tab Button",
    .detail = @"Hide the Add Tab button in the sidebar.",
    .section = @"Sidebar",
    .color = RTColorBlue,
    .glyph = @"<path clip-path='url(#slash)' opacity='0.6' d='M22 9.5V34.5M9.5 22H34.5'/><path d='M10.5 10.5L33.5 33.5'/>",
    .classes = RTTabListClasses,
    .hides = RTRadianAddTabRow,
    .apply = Apply,
    .verify = Verify,
};
