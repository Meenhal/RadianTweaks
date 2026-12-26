#import "Agents.h"
#import "Methods.h"
#import "Tabs.h"
#import "StdPatch/StdPatch.h"
#import "RadianTweaks-Swift.h"

// Tells programs what happens in Radian. While anyone listens, this looks at what's open a few times a second and
// says what changed. Private windows are left out.

@interface RTListenerToEvents : NSObject
@property (weak) RTConnection *connection;
@property NSSet<NSString *> *names;
@property BOOL fullAddresses;
@property double tabIdle, userIdle;
@property NSMutableSet<NSString *> *idleTabs;
@property BOOL userIsIdle;
@end
@implementation RTListenerToEvents
@end

/// How a tab was the last time.
@interface RTSeen : NSObject
@property NSString *window, *url, *title, *pin;
@property NSInteger space, place;
@property BOOL active, playing, crashed;
@property double used;  // when it was last showing
@end
@implementation RTSeen
@end

static NSMutableArray<RTListenerToEvents *> *sListeners;
static NSMutableDictionary<NSString *, RTSeen *> *sSeen;
static NSMutableOrderedSet<NSString *> *sWindows;
static NSString *sFocused;
static NSMutableDictionary<NSString *, NSNumber *> *sSpaces;
static NSTimer *sTimer;
static NSArray *sObservers;

/// These are about the person, so they're only sent to programs that ask by name.
static BOOL OnlyByName(NSString *name) {
    return [@[ @"notification.shown", @"app.activated", @"app.deactivated", @"system.sleep", @"system.wake", @"user.idle", @"user.active" ] containsObject:name];
}

static NSString *Short(NSString *url) {
    NSURLComponents *parts = [NSURLComponents componentsWithString:url];
    parts.query = parts.fragment = parts.user = parts.password = nil;
    return parts.string ?: @"";
}

static void Tell(RTListenerToEvents *listener, NSString *name, NSDictionary *data) {
    if (![listener.names containsObject:name] && (![listener.names containsObject:@"*"] || OnlyByName(name))) return;
    NSMutableDictionary *said = [data mutableCopy];
    if (said[@"url"] && !listener.fullAddresses) said[@"url"] = Short(said[@"url"]);
    NSDictionary *event = @{ @"event" : name, @"time" : @((long long)(NSDate.date.timeIntervalSince1970 * 1000)), @"data" : said };
    [listener.connection send:[NSJSONSerialization dataWithJSONObject:event options:NSJSONWritingWithoutEscapingSlashes error:nil]];
}

static void Say(NSString *name, NSDictionary *data) { for (RTListenerToEvents *listener in sListeners) Tell(listener, name, data); }

static RTSeen *See(RTRadianTab *tab, RTBrowserWindow *window, NSInteger place) {
    RTSeen *seen = [RTSeen new];
    seen.window = window.identifier;
    seen.url = tab.url;
    seen.title = tab.title;
    seen.pin = tab.pinned ? @"tile" : tab.saved ? @"row" : nil;
    seen.space = tab.space;
    seen.place = place;
    seen.active = tab.active;
    seen.playing = tab.playing;
    seen.crashed = tab.crashed;
    return seen;
}

static NSDictionary *About(NSString *tab, RTSeen *seen) {
    return @{ @"tabId" : tab, @"windowId" : seen.window, @"url" : seen.url, @"title" : seen.title, @"profile" : @(seen.space).stringValue };
}

/// The seconds since someone used this Mac.
static double UserIdle(void) { return CGEventSourceSecondsSinceLastEventType(kCGEventSourceStateCombinedSessionState, kCGAnyInputEventType); }

static void Look(BOOL quietly) {
    NSMutableDictionary<NSString *, RTSeen *> *now = [NSMutableDictionary dictionary];
    NSMutableOrderedSet<NSString *> *windows = [NSMutableOrderedSet orderedSet];
    NSMutableDictionary<NSString *, NSNumber *> *spaces = [NSMutableDictionary dictionary];
    NSString *focused = nil;
    double time = NSProcessInfo.processInfo.systemUptime;
    for (RTBrowserWindow *window in RTNormalWindows()) {
        [windows addObject:window.identifier];
        spaces[window.identifier] = @(window.space);
        if (window.window.keyWindow) focused = window.identifier;
        NSInteger place = 0;
        for (RTRadianTab *tab in RTTabsForAgents(window)) {
            RTSeen *seen = now[tab.identifier] = See(tab, window, place++);
            RTSeen *before = sSeen[tab.identifier];
            seen.used = seen.active || !before ? time : before.used;
            if ([seen.title isEqual:@""] && before) seen.title = before.title;
        }
    }
    NSMutableDictionary *was = sSeen;
    NSMutableOrderedSet *wereOpen = sWindows;
    NSDictionary *hadSpaces = sSpaces;
    sSeen = now;
    sWindows = windows;
    sSpaces = spaces;
    if (quietly) {
        sFocused = focused;
        return;
    }
    for (NSString *window in windows) if (![wereOpen containsObject:window]) Say(@"window.opened", @{ @"windowId" : window });
    // The order of the tabs left, so that one opening or closing doesn't count as moving the others.
    NSMutableArray *stayed = [[was.allKeys filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSString *tab, id bindings) { return now[tab] && [now[tab].window isEqual:((RTSeen *)was[tab]).window]; }]] mutableCopy];
    NSArray *(^ordered)(NSDictionary<NSString *, RTSeen *> *) = ^(NSDictionary<NSString *, RTSeen *> *by) {
        return [stayed sortedArrayUsingComparator:^NSComparisonResult(NSString *one, NSString *other) {
            NSComparisonResult window = [by[one].window compare:by[other].window];
            return window ?: [@(by[one].place) compare:@(by[other].place)];
        }];
    };
    NSArray *before = ordered(was), *after = ordered(now);
    NSMutableSet *moved = [NSMutableSet set];
    if (![before isEqual:after]) {
        // Whatever, taken out, leaves the rest in the same order.
        NSOrderedCollectionDifference *difference = [after differenceFromArray:before];
        for (NSOrderedCollectionChange *change in difference.insertions) [moved addObject:change.object];
    }
    for (NSString *tab in [now keysSortedByValueUsingComparator:^NSComparisonResult(RTSeen *one, RTSeen *other) { return [@(one.place) compare:@(other.place)]; }]) {
        RTSeen *seen = now[tab], *old = was[tab];
        NSDictionary *about = About(tab, seen);
        if (!old) {
            Say(@"tab.opened", about);
            if (seen.active) Say(@"tab.activated", about);
            continue;
        }
        if (![old.url isEqual:seen.url]) {
            NSMutableDictionary *there = [about mutableCopy];
            there[@"sameDocument"] = RTFlag([[old.url componentsSeparatedByString:@"#"].firstObject isEqual:[seen.url componentsSeparatedByString:@"#"].firstObject]);
            Say(@"tab.navigated", there);
        }
        if (seen.active && !old.active) Say(@"tab.activated", about);
        if (![old.window isEqual:seen.window] || [moved containsObject:tab]) Say(@"tab.moved", about);
        if (seen.playing != old.playing) Say(seen.playing ? @"media.started" : @"media.stopped", about);
        if (seen.crashed && !old.crashed) Say(@"tab.crashed", about);
        if (seen.pin && ![seen.pin isEqual:old.pin]) Say(@"pin.added", about);
        if (old.pin && !seen.pin) Say(@"pin.removed", about);
    }
    for (NSString *tab in was) if (!now[tab]) Say(@"tab.closed", About(tab, was[tab]));
    for (NSString *window in wereOpen) if (![windows containsObject:window]) Say(@"window.closed", @{ @"windowId" : window });
    for (NSString *window in spaces) if (hadSpaces[window] && ![hadSpaces[window] isEqual:spaces[window]]) Say(@"profile.switched", @{ @"windowId" : window, @"profile" : spaces[window].stringValue });
    if (focused && ![focused isEqual:sFocused]) Say(@"window.focused", @{ @"windowId" : focused });
    sFocused = focused ?: sFocused;

    double idle = UserIdle();
    for (RTListenerToEvents *listener in sListeners) {
        if (listener.tabIdle) for (NSString *tab in now) {
            BOOL is = time - now[tab].used >= listener.tabIdle && !now[tab].active, wasIdle = [listener.idleTabs containsObject:tab];
            if (is == wasIdle) continue;
            is ? [listener.idleTabs addObject:tab] : [listener.idleTabs removeObject:tab];
            Tell(listener, is ? @"tab.idle" : @"tab.resumed", About(tab, now[tab]));
        }
        if (listener.userIdle && (idle >= listener.userIdle) != listener.userIsIdle) {
            listener.userIsIdle = !listener.userIsIdle;
            Tell(listener, listener.userIsIdle ? @"user.idle" : @"user.active", @{});
        }
    }
}

static void Stop(void) {
    [sTimer invalidate];
    sTimer = nil;
    for (id observer in sObservers) {
        [NSNotificationCenter.defaultCenter removeObserver:observer];
        [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:observer];
    }
    sObservers = nil;
    sSeen = nil;
    sWindows = nil;
    sSpaces = nil;
}

static void Tick(void) {
    [sListeners filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(RTListenerToEvents *listener, id bindings) { return listener.connection != nil; }]];
    sListeners.count ? Look(NO) : Stop();
}

static void Start(void) {
    if (sTimer) return;
    Look(YES);
    sTimer = [NSTimer timerWithTimeInterval:0.25 repeats:YES block:^(NSTimer *timer) { Tick(); }];
    sTimer.tolerance = 0.05;
    [NSRunLoop.mainRunLoop addTimer:sTimer forMode:NSRunLoopCommonModes];
    NSMutableArray *observers = [NSMutableArray array];
    void (^watch)(NSNotificationCenter *, NSNotificationName, NSString *) = ^(NSNotificationCenter *center, NSNotificationName note, NSString *name) {
        [observers addObject:[center addObserverForName:note object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *heard) { Say(name, @{}); }]];
    };
    watch(NSNotificationCenter.defaultCenter, NSApplicationDidBecomeActiveNotification, @"app.activated");
    watch(NSNotificationCenter.defaultCenter, NSApplicationDidResignActiveNotification, @"app.deactivated");
    watch(NSNotificationCenter.defaultCenter, NSApplicationWillTerminateNotification, @"app.quitting");
    watch(NSWorkspace.sharedWorkspace.notificationCenter, NSWorkspaceWillSleepNotification, @"system.sleep");
    watch(NSWorkspace.sharedWorkspace.notificationCenter, NSWorkspaceDidWakeNotification, @"system.wake");
    sObservers = observers;
}

static double Seconds(id value) { return [value isKindOfClass:NSArray.class] && [[value firstObject] isKindOfClass:NSNumber.class] ? [[value firstObject] doubleValue] : 0; }

void RTSubscribe(RTConnection *connection, NSDictionary *parameters, RTReply reply) {
    NSArray *names = parameters[@"events"] ?: @[ @"*" ];
    if (![names isKindOfClass:NSArray.class] || !names.count) return reply(nil, @"bad_request", @"events must be a list of events");
    NSDictionary *idle = [parameters[@"idle"] isKindOfClass:NSDictionary.class] ? parameters[@"idle"] : @{};
    RTListenerToEvents *listener = [RTListenerToEvents new];
    listener.connection = connection;
    listener.names = [NSSet setWithArray:names];
    listener.fullAddresses = [parameters[@"fullUrls"] isEqual:@YES];
    BOOL everything = [names containsObject:@"*"];
    // Half an hour, unless the program says.
    if (everything || [names containsObject:@"tab.idle"] || [names containsObject:@"tab.resumed"]) listener.tabIdle = Seconds(idle[@"tab"]) ?: 1800;
    if ([names containsObject:@"user.idle"] || [names containsObject:@"user.active"]) listener.userIdle = Seconds(idle[@"user"]) ?: 1800;
    listener.idleTabs = [NSMutableSet set];
    if (!sListeners) sListeners = [NSMutableArray array];
    for (RTListenerToEvents *each in sListeners.copy) if (each.connection == connection) [sListeners removeObject:each];
    [sListeners addObject:listener];
    Start();
    reply(@YES, nil, nil);
}

void RTEndEvents(void) {
    [sListeners removeAllObjects];
    Stop();
}
