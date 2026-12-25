#import "StdPatch/StdPatch.h"

RT_PATCH(HideAddTabButton) {
    .key = @"hideAddTabButton",
    .order = 10,
    .title = @"Hide Add Tab Button",
    .detail = @"Hide the Add Tab button in the sidebar.",
    .section = @"Sidebar",
    .hides = RTRadianAddTabRow,
};
