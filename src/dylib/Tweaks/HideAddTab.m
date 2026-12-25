#import "Core/RT.h"

RT_TWEAK {
    tweak.key = @"hideAddTab";
    tweak.title = @"Hide Add Tab Button";
    tweak.section = @"Sidebar";
    RTHidesViews(tweak, @"SidebarAddTabRow");
}
