#import "StdPatch/StdPatch.h"

RT_PATCH(HideProfileButton) {
    .key = @"hideProfileButton",
    .order = 20,
    .title = @"Hide Profile Button",
    .detail = @"Hide the profile button in the sidebar.",
    .section = @"Sidebar",
    .hides = RTRadianProfileButton,
};
