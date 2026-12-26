#import "Control.h"
#import "Agents.h"
#import "DevTools.h"
#import "Methods.h"
#import "Tabs.h"
#import "RadianTweaks-Swift.h"

static NSHashTable<RTConnection *> *sConnections;
static NSDictionary *sEndpoint;

NSString *RTText(id value) { return [value isKindOfClass:NSString.class] && [value length] ? value : nil; }

#pragma mark What's open

static id Folder(RTRadianTab *tab, RTBrowserWindow *window) {
    if (tab.saved) for (RTSavedItem *item in window.saved) if ([item.identifier isEqual:tab.saved]) return item.folder ? [@"group-" stringByAppendingString:item.folder] : nil;
    return nil;
}

static NSDictionary *Row(RTRadianTab *tab, RTBrowserWindow *window) {
    NSString *target = tab.asleep ? nil : RTTargetOfTab(tab);
    return @{ @"id" : tab.identifier, @"title" : tab.title, @"url" : tab.url, @"active" : RTFlag(tab.active), @"pinned" : RTFlag(tab.pinned), @"asleep" : RTFlag(tab.asleep),
              @"profile" : @(tab.space).stringValue, @"group" : Folder(tab, window) ?: NSNull.null, @"targetId" : target ?: NSNull.null, @"pageGeneration" : target ? @0 : NSNull.null };
}

static NSArray *Windows(void) {
    NSMutableArray *windows = [NSMutableArray array];
    for (RTBrowserWindow *window in RTNormalWindows()) {
        NSMutableArray *tabs = [NSMutableArray array];
        for (RTRadianTab *tab in RTTabsForAgents(window)) [tabs addObject:Row(tab, window)];
        [windows addObject:@{ @"id" : window.identifier, @"kind" : @"normal", @"focused" : RTFlag(windows.count == 0), @"tabs" : tabs }];
    }
    return windows;
}

static RTRadianTab *Active(RTBrowserWindow *window) {
    for (RTRadianTab *tab in RTTabsForAgents(window)) if (tab.active) return tab;
    return nil;
}

NSData *RTControlActive(void) {
    RTRadianTab *tab = Active(RTNormalWindows().firstObject);
    NSString *target = tab ? RTTargetOfTab(tab) : nil;
    if (!target && RTAgentsApart()) return [@"{\"targetId\":null,\"apart\":true}" dataUsingEncoding:NSUTF8StringEncoding];
    return target ? [NSJSONSerialization dataWithJSONObject:@{ @"targetId" : target } options:0 error:nil] : [@"null" dataUsingEncoding:NSUTF8StringEncoding];
}

#pragma mark Methods

static RTRadianTab *Named(NSDictionary *parameters, RTBrowserWindow **window, RTReply reply) {
    NSString *identifier = RTText(parameters[@"tab"]);
    RTBrowserWindow *in = nil;
    RTRadianTab *tab = identifier ? RTTabWithIdentifier(identifier, &in) : nil;
    if (tab && ![[RTTabsForAgents(in) valueForKey:@"identifier"] containsObject:identifier]) tab = nil;
    if (window) *window = in;
    if (!tab) reply(nil, identifier ? @"no_window" : @"bad_request", identifier ? [NSString stringWithFormat:@"Radian has no tab %@.", identifier] : @"tab must be a tab's id");
    return tab;
}

static void Focus(NSWindow *window) {
    [NSApp activate];
    [window makeKeyAndOrderFront:nil];
}

/// What's asleep has no page to show it with, so this wakes it.
static void Show(RTRadianTab *tab, RTReply reply, id result) {
    if (tab.active || RTShowTab(tab)) reply(result, nil, nil);
    else reply(nil, @"failed", @"Radian couldn't show that tab.");
}

static NSMutableDictionary<NSString *, NSString *> *sCopies;  // each copy of a tab, and the session that made it

static void Clone(NSDictionary *parameters, RTReply reply) {
    RTBrowserWindow *window = RTNormalWindows().firstObject;
    RTRadianTab *tab = parameters[@"tab"] ? Named(parameters, &window, reply) : Active(window);
    if (!tab) return parameters[@"tab"] ? (void)0 : reply(nil, @"no_window", @"Radian has no tab to copy.");
    BOOL show = [parameters[@"foreground"] boolValue] || (parameters[@"background"] && ![parameters[@"background"] boolValue]);
    NSString *source = tab.identifier, *url = tab.url;
    RTOpenTab(url, show, window, tab.space, ^(NSString *identifier) {
        if (!identifier) return reply(nil, @"failed", @"Radian didn't open the copy.");
        if (!sCopies) sCopies = [NSMutableDictionary dictionary];
        sCopies[identifier] = RTText(parameters[@"session"]) ?: @"";
        reply(@{ @"tabId" : identifier, @"sourceTabId" : source, @"url" : url, @"preserved" : @NO, @"background" : RTFlag(!show) }, nil, nil);
    });
}

NSDictionary *RTSchema(NSArray<NSString *> *required, NSDictionary *properties) { return @{ @"type" : @"object", @"required" : required, @"properties" : properties }; }

static NSMutableDictionary<NSString *, RTMethod> *sMethods;
static NSMutableArray<NSDictionary *> *sAbout;

void RTAddMethod(NSString *name, NSString *area, NSString *description, BOOL changes, NSDictionary *parameters, RTMethod method) {
    sMethods[name] = method;
    [sAbout addObject:@{ @"name" : name, @"area" : area, @"description" : description, @"mutates" : RTFlag(changes), @"params" : parameters ?: NSNull.null, @"result" : @"" }];
}

static void AddMethods(void) {
    sMethods = [NSMutableDictionary dictionary];
    sAbout = [NSMutableArray array];
    NSDictionary *text = @{ @"type" : @"string" }, *tab = RTSchema(@[ @"tab" ], @{ @"tab" : text });
    RTAddMethod(@"caller", @"control", @"Says which program is asking.", NO, nil, ^(NSDictionary *parameters, RTReply reply) { reply(@YES, nil, nil); });
    RTAddMethod(@"methods", @"control", @"Lists these methods.", NO, nil, ^(NSDictionary *parameters, RTReply reply) { reply(sAbout, nil, nil); });
    RTAddMethod(@"control.devtoolsEndpoint", @"control", @"Gives the port and token of the DevTools connection.", NO, nil, ^(NSDictionary *parameters, RTReply reply) { reply(sEndpoint, nil, nil); });
    RTAddMethod(@"windows", @"windows", @"Lists the windows and their tabs.", NO, nil, ^(NSDictionary *parameters, RTReply reply) { reply(Windows(), nil, nil); });
    RTAddMethod(@"windows.focus", @"windows", @"Brings a window to the front.", YES, RTSchema(@[ @"window" ], @{ @"window" : text }), ^(NSDictionary *parameters, RTReply reply) {
        RTBrowserWindow *window = RTWindowWithIdentifier(RTText(parameters[@"window"]));
        if (!window) return reply(nil, @"no_window", @"Radian has no such window.");
        Focus(window.window);
        reply(@YES, nil, nil);
    });
    RTAddMethod(@"tabs.list", @"tabs", @"Lists the tabs of every window.", NO, nil, ^(NSDictionary *parameters, RTReply reply) {
        NSMutableArray *tabs = [NSMutableArray array];
        for (NSDictionary *window in Windows()) for (NSDictionary *row in window[@"tabs"]) {
            NSMutableDictionary *whole = [row mutableCopy];
            whole[@"window"] = window[@"id"];
            [tabs addObject:whole];
        }
        reply(tabs, nil, nil);
    });
    RTAddMethod(@"tabs.focus", @"tabs", @"Shows a tab and brings its window to the front.", YES, tab, ^(NSDictionary *parameters, RTReply reply) {
        RTBrowserWindow *window = nil;
        RTRadianTab *tab = Named(parameters, &window, reply);
        if (!tab) return;
        Focus(window.window);
        Show(tab, reply, @{ @"focused" : @YES, @"window" : window.identifier });
    });
    RTAddMethod(@"activate_tab", @"tabs", @"Shows a tab in its window.", YES, tab, ^(NSDictionary *parameters, RTReply reply) {
        RTRadianTab *tab = Named(parameters, NULL, reply);
        if (tab) Show(tab, reply, @YES);
    });
    RTAddMethod(@"tabs.clone", @"tabs", @"Opens a copy of a tab.", YES, RTSchema(@[], @{ @"tab" : text, @"session" : text, @"foreground" : @{ @"type" : @"boolean" } }), ^(NSDictionary *parameters, RTReply reply) { Clone(parameters, reply); });
    RTAddMethod(@"tabs.closeClone", @"tabs", @"Closes a copy tabs.clone made.", YES, RTSchema(@[ @"tab" ], @{ @"tab" : text, @"session" : text }), ^(NSDictionary *parameters, RTReply reply) {
        NSString *identifier = RTText(parameters[@"tab"]);
        BOOL own = identifier && [sCopies[identifier] isEqual:RTText(parameters[@"session"]) ?: @""];
        RTRadianTab *tab = own ? RTTabWithIdentifier(identifier, NULL) : nil;
        reply(@{ @"closed" : RTFlag(tab && RTCloseTab(tab)) }, nil, nil);
    });
    // The command wants a tab out of its window before it gives the page another size. In Radian it can stay.
    RTAddMethod(@"offscreen", @"tabs", @"Gets a tab ready for another page size.", YES, tab, ^(NSDictionary *parameters, RTReply reply) { if (Named(parameters, NULL, reply)) reply(@YES, nil, nil); });
    RTAddMethod(@"subscribe", @"events", @"Sends what happens in Radian, until the connection closes.", NO, RTSchema(@[], @{ @"events" : @{ @"type" : @"array", @"items" : text }, @"fullUrls" : @{ @"type" : @"boolean" }, @"idle" : @{ @"type" : @"object" } }), nil);
    RTAddLayoutMethods();
    RTAddCommandMethods();
    RTAddFileMethods();
}

#pragma mark Requests

static NSDictionary *Greet(void) {
    return @{ @"app" : @"Radian", @"version" : [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"", @"protocol" : @4, @"minClientProtocol" : @1 };
}

static void Obey(RTConnection *connection, NSData *line) {
    NSDictionary *request = [NSJSONSerialization JSONObjectWithData:line options:0 error:nil];
    if (![request isKindOfClass:NSDictionary.class]) request = @{};
    id identifier = request[@"id"] ?: NSNull.null;
    __weak RTConnection *weak = connection;
    RTReply reply = ^(id result, NSString *problem, NSString *message) {
        NSDictionary *answer = problem ? @{ @"id" : identifier, @"error" : @{ @"code" : problem, @"message" : message } } : @{ @"id" : identifier, @"result" : result ?: NSNull.null };
        NSData *json = [NSJSONSerialization dataWithJSONObject:answer options:NSJSONWritingWithoutEscapingSlashes error:nil];
        [weak send:json];
    };
    NSString *name = RTText(request[@"method"]);
    NSDictionary *parameters = [request[@"params"] isKindOfClass:NSDictionary.class] ? request[@"params"] : @{};
    if (!name) return reply(nil, @"bad_request", @"That isn't a request.");
    if ([name isEqual:@"hello"]) return reply(Greet(), nil, nil);
    if (!sMethods) AddMethods();
    if ([name isEqual:@"subscribe"]) return RTSubscribe(connection, parameters, reply);
    RTMethod method = sMethods[name];
    if (!method) return reply(nil, @"unknown_method", [NSString stringWithFormat:@"Radian has no method %@.", name]);
    @try {
        method(parameters, reply);
    } @catch (NSException *problem) {
        reply(nil, @"bad_request", [NSString stringWithFormat:@"%@ got something it didn't expect.", name]);
    }
}

void RTControlAccept(RTConnection *connection, NSDictionary *endpoint) {
    if (!sConnections) sConnections = [NSHashTable weakObjectsHashTable];
    [sConnections addObject:connection];
    sEndpoint = endpoint;
    __weak RTConnection *weak = connection;
    connection.received = ^(NSData *line) { Obey(weak, line); };
}

void RTControlClose(void) {
    RTEndEvents();
    for (RTConnection *connection in sConnections.allObjects) [connection close];
}
