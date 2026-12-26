#import "Tabs.h"
#import "Agents.h"
#import "StdPatch/StdPatch.h"
#import "RadianTweaks-Swift.h"

// Radian gives extensions these for the window they're in.
@interface NSObject (RTControls)
- (NSObject *)extensionWindowCreateTab:(NSDictionary *)options;
- (void)extensionWindowCloseTab:(NSObject *)tab;
- (void)extensionWindowActivateTab:(NSObject *)tab;
- (void)extensionWindowMoveTab:(NSObject *)tab toIndex:(NSInteger)index;
- (BOOL)extensionWindowPinTab:(NSObject *)tab pinned:(BOOL)pinned;
- (BOOL)extensionWindowDiscardTab:(NSObject *)tab;
// CEF's side of a tab has these.
- (void)setAudioMuted:(BOOL)muted;
- (void)reload;
@end

NSArray<RTBrowserWindow *> *RTNormalWindows(void) {
    return [RTBrowserWindow.all filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(RTBrowserWindow *window, id bindings) { return !window.isPrivate; }]];
}

RTRadianTab *RTTabWithIdentifier(NSString *identifier, RTBrowserWindow **window) {
    for (RTBrowserWindow *each in RTNormalWindows()) for (RTRadianTab *tab in each.tabs) {
        if (![tab.identifier isEqual:identifier]) continue;
        if (window) *window = each;
        return tab;
    }
    return nil;
}

RTBrowserWindow *RTWindowWithIdentifier(NSString *identifier) {
    for (RTBrowserWindow *window in RTNormalWindows()) if ([window.identifier isEqual:identifier]) return window;
    return nil;
}

/// What controls the tab's window, if it can do that to the tab.
static NSObject *Controls(RTRadianTab *tab, SEL action) {
    NSObject *controls = tab.bridge ? tab.controls : nil;
    return [controls respondsToSelector:action] ? controls : nil;
}

static NSSet<NSString *> *Tabs(void) {
    NSMutableSet *found = [NSMutableSet set];
    for (RTBrowserWindow *window in RTNormalWindows()) for (RTRadianTab *tab in window.tabs) [found addObject:tab.identifier];
    return found;
}

static void Wait(NSInteger tries, BOOL (^ready)(void), void (^done)(BOOL)) {
    if (ready()) return done(YES);
    if (!tries) return done(NO);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ Wait(tries - 1, ready, done); });
}

void RTWaitUntil(BOOL (^ready)(void), void (^done)(BOOL)) { Wait(250, ready, done); }

void RTOpenTab(NSString *url, BOOL active, RTBrowserWindow *window, NSInteger space, void (^done)(NSString *)) {
    void (^told)(NSString *) = done;
    done = ^(NSString *opened) {
        RTAgentOpened(opened);
        told(opened);
    };
    window = (window ? RTWindowWithIdentifier(window.identifier) : nil) ?: RTNormalWindows().firstObject;  // as it is now
    if (space < 0) space = window.space;
    __block NSString *identifier;
    // It opens in the space of the tab it's opened from, with what that space is signed in to.
    for (RTRadianTab *tab in window.tabs) {
        NSObject *controls = tab.space == space ? Controls(tab, @selector(extensionWindowCreateTab:)) : nil;
        NSObject *made = [controls extensionWindowCreateTab:@{ @"url" : url, @"active" : @(active) }];
        if (!made) continue;
        return RTWaitUntil(^{
            for (RTBrowserWindow *each in RTNormalWindows()) for (RTRadianTab *other in each.tabs) if (other.bridge == made) identifier = other.identifier;
            return (BOOL)(identifier != nil);
        }, ^(BOOL opened) { done(identifier); });
    }
    // No page is open there, so open it the way a link from another app does. That's always in the space that's showing.
    NSURL *address = [NSURL URLWithString:url];
    if (!address || (window && space != window.space) || ![NSApp.delegate respondsToSelector:@selector(application:openURLs:)]) return done(nil);
    // One at a time. It shows them, and a page that's hidden before it started never does. The next can open from this one.
    static BOOL opening;
    if (opening) return RTWaitUntil(^{ return (BOOL)!opening; }, ^(BOOL ready) { ready ? RTOpenTab(url, active, window, space, told) : told(nil); });
    opening = YES;
    NSSet<NSString *> *before = Tabs();
    [NSApp.delegate application:NSApp openURLs:@[ address ]];
    RTWaitUntil(^{
        NSMutableSet<NSString *> *now = [Tabs() mutableCopy];
        [now minusSet:before];
        identifier = now.anyObject;
        return (BOOL)(identifier && RTTabWithIdentifier(identifier, NULL).bridge);
    }, ^(BOOL opened) {
        opening = NO;
        done(identifier);
    });
}

BOOL RTCloseTab(RTRadianTab *tab) {
    NSObject *controls = Controls(tab, @selector(extensionWindowCloseTab:));
    [controls extensionWindowCloseTab:tab.bridge];
    RTTidyAgents();
    return controls != nil;
}

BOOL RTShowTab(RTRadianTab *tab) {
    NSObject *controls = Controls(tab, @selector(extensionWindowActivateTab:));
    [controls extensionWindowActivateTab:tab.bridge];
    return controls != nil;
}

BOOL RTPinTab(RTRadianTab *tab, BOOL pinned) {
    NSObject *controls = Controls(tab, @selector(extensionWindowPinTab:pinned:));
    [controls extensionWindowPinTab:tab.bridge pinned:pinned];
    return controls != nil;
}

BOOL RTMoveTab(RTRadianTab *tab, NSInteger index) {
    NSObject *controls = Controls(tab, @selector(extensionWindowMoveTab:toIndex:));
    [controls extensionWindowMoveTab:tab.bridge toIndex:index];
    return controls != nil;
}

BOOL RTMuteTab(RTRadianTab *tab, BOOL muted) {
    if (![tab.bridge respondsToSelector:@selector(setAudioMuted:)]) return NO;
    [tab.bridge setAudioMuted:muted];
    return YES;
}

BOOL RTSleepTab(RTRadianTab *tab) {
    return [Controls(tab, @selector(extensionWindowDiscardTab:)) extensionWindowDiscardTab:tab.bridge];
}

BOOL RTWakeTab(RTRadianTab *tab, RTBrowserWindow *window) {
    RTRadianTab *shown = nil;
    for (RTRadianTab *each in window.tabs) if (each.active) shown = each;
    if (tab.space != window.space || !shown || ![tab.bridge respondsToSelector:@selector(reload)] || !RTShowTab(tab)) return NO;
    // Radian wakes what's shown, and going back in the same moment means nothing of it is seen. It then misses that
    // the page finished loading, unless it loads once more.
    RTShowTab(shown);
    NSObject *bridge = tab.bridge;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 50 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ [bridge reload]; });
    return YES;
}
