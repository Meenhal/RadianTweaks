#import "StdPatch/Environment.h"

// Only whether the toolbar shows the warning. Radian still knows it's modified, says so in its own
// settings, and doesn't install updates. Keep it that way.
static RTPatch *sPatch;

static BOOL Available(void) { return RTHasEnvironment(RTRadianShowsModified); }

static void Install(RTPatch *patch) {
    sPatch = patch;
    RTChangeEnvironment(RTRadianShowsModified, ^(void *modified) { if (sPatch->on) *(bool *)modified = false; });
}

static void Apply(RTPatch *patch) { RTRefreshEnvironment(); }

RT_PATCH(HideModifiedWarning) {
    .key = @"hideModifiedWarning",
    .order = 100,
    .title = @"Hide Modified Warning",
    .detail = @"Hide the warning that this Radian is modified.",
    .section = @"Toolbar",
    .onByDefault = YES,
    .available = Available,
    .install = Install,
    .apply = Apply,
};
