#import "Core/RT.h"

RT_TWEAK {
    tweak.key = @"hideProfileButton";
    tweak.title = @"Hide Profile Button";
    tweak.section = @"Sidebar";
    RTHidesViews(tweak, @"SidebarProfileButtonView");
}
