#import "StdPatch/StdPatch.h"
#import "RadianTweaks-Swift.h"

static IMP sLayout, sMouseDown;

static void Layout(NSView *self, SEL _cmd) {
    ((void (*)(id, SEL))sLayout)(self, _cmd);
    if (RTSearch.isOn) {
        [RTSearchField show:YES in:self animated:NO];  // a new window
        [RTSearchField layOutIn:self];
    }
}

/// The name above a card of results opens the page they're from.
static void MouseDown(NSView *self, SEL _cmd, NSEvent *event) {
    NSView *header = RTObject(self, "header");
    if (RTSearch.isOn && NSPointInRect([self convertPoint:event.locationInWindow fromView:nil], NSInsetRect(header.frame, -6, -6))
        && [RTSearch openCard:self in:self.window.windowController]) return;
    ((void (*)(id, SEL, NSEvent *))sMouseDown)(self, _cmd, event);
}

static BOOL Available(void) { return RTSearch.isSupported; }

static void Install(RTPatch *patch) {
    sLayout = RTHook(RTRadianSettingsSidebar, @selector(layout), (IMP)Layout);
    sMouseDown = RTHook(RTRadianSettingsSection, @selector(mouseDown:), (IMP)MouseDown);
}

static void Apply(RTPatch *patch) {
    RTSearch.isOn = patch->on;
    for (NSView *sidebar in RTViews(RTRadianSettingsSidebar)) [RTSearchField show:patch->on in:sidebar animated:YES];
}

static NSString *Verify(RTPatch *patch) {
    for (NSView *sidebar in RTViews(RTRadianSettingsSidebar))
        if (patch->on != ([RTSearchField fieldIn:sidebar] != nil)) return patch->on ? @"there's no search field" : @"the search field is still there";
    return nil;
}

RT_PATCH(SettingsSearch) {
    .key = @"settingsSearch",
    .order = 130,
    .title = @"Settings Search",
    .detail = @"Find any setting from a search field above the settings sidebar, or with ⌘F.",
    .section = @"Settings",
    .color = RTColorPink,
    .glyph = @"<path opacity='0.55' d='M8 11.5H36M8 21H15M8 30.5H15'/><circle cx='26' cy='24' r='6.5'/><path d='M31 29L36 34'/>",
    .classes = RTClasses(RTRadianSettingsSidebar, RTRadianSettingsScroll, RTRadianSettingsSection),
    .available = Available,
    .install = Install,
    .apply = Apply,
    .verify = Verify,
};
