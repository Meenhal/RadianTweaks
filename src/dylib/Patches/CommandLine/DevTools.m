#import "DevTools.h"
#import "Agents.h"
#import "Tabs.h"
#import "StdPatch/CEF.h"
#import "RadianTweaks-Swift.h"

// Each page has a connection that Radian and other tweaks use as well, called its root here. A program never talks on
// it. It gets sessions, which are apart from the root and each other: one per page it attaches to, and one on some page
// that stands in for the browser. One more session, the watcher, follows which pages there are, for every program.

static const int kFirstNumber = 0x60000000;  // of the messages that are ours, far from the ones programs use

@class RTSession;

@interface RTRoot : NSObject
@property (nonatomic) int number;
@property (nonatomic) RTCounted *registration;
@property (nonatomic) NSString *target, *context;  // the protocol's ids for the page, and for its profile
@property (nonatomic) BOOL inTab, closed;  // Radian keeps the page of a closed tab for a while, to reopen it
@property (nonatomic) BOOL allowed;        // programs may use it
@end
@implementation RTRoot
@end

@interface RTClient : NSObject
@property (nonatomic) RTConnection *connection;
@property (nonatomic) RTSession *browser;
@property (nonatomic) NSMutableDictionary<NSString *, RTSession *> *sessions;  // by the id the program knows
@property (nonatomic) BOOL discovers;
@end
@implementation RTClient
@end

@interface RTSession : NSObject
@property (nonatomic, weak) RTClient *client;  // nil for the watcher
@property (nonatomic) NSString *identifier;  // nil while a browser one isn't on a page
@property (nonatomic) NSString *shown;  // what the program calls it, nil for the connection itself
@property (nonatomic) RTSession *parent;
@property (nonatomic) int number;
@property (nonatomic) BOOL isBrowser, attaching;
@property (nonatomic) NSMutableArray<void (^)(void)> *waiting;
@property (nonatomic) NSDictionary *downloads;  // where the program wants them, which goes with the session
@end
@implementation RTSession
@end

@interface RTQuestion : NSObject
@property (nonatomic) int number;
@property (nonatomic) NSString *session;
@property (nonatomic, copy) void (^done)(NSDictionary *answer);
@end
@implementation RTQuestion
@end

@interface RTTarget : NSObject
@property (nonatomic) NSDictionary *info;
@property (nonatomic) int round;
@property (nonatomic) BOOL shown;
@end
@implementation RTTarget
@end

static NSMutableDictionary<NSNumber *, RTRoot *> *sPages;
static NSMutableDictionary<NSNumber *, RTQuestion *> *sQuestions;
static NSMutableDictionary<NSString *, RTSession *> *sSessions;     // by the engine's id
static NSMutableDictionary<NSString *, NSDictionary *> *sAttached;  // events that wait for their answer
static NSMutableDictionary<NSString *, RTTarget *> *sTargets;
static NSMutableDictionary<NSString *, NSNumber *> *sContexts;      // whether it's a normal one or private
static NSMutableArray<RTClient *> *sClients;
static NSMutableArray<void (^)(void)> *sUntilWatching;
static RTSession *sWatcher;
static int sRound, sTries;
static BOOL sWatching;

static void Watch(void);
static void FindPages(void);
static void OnBrowser(RTSession *session, void (^then)(void));

static NSDictionary *Parse(NSData *json) {
    id value = [NSJSONSerialization JSONObjectWithData:json options:0 error:nil];
    return [value isKindOfClass:NSDictionary.class] ? value : nil;
}
static NSData *JSON(NSDictionary *value) { return [NSJSONSerialization dataWithJSONObject:value options:NSJSONWritingWithoutEscapingSlashes error:nil]; }
static NSString *String(id value) { return [value isKindOfClass:NSString.class] ? value : nil; }
static NSDictionary *Dictionary(id value) { return [value isKindOfClass:NSDictionary.class] ? value : nil; }

static void After(double seconds, void (^then)(void)) { dispatch_after(dispatch_time(DISPATCH_TIME_NOW, seconds * NSEC_PER_SEC), dispatch_get_main_queue(), then); }

#pragma mark Asking pages

static NSDictionary *Problem(NSInteger code, NSString *message) { return @{ @"error" : @{ @"code" : @(code), @"message" : message } }; }

/// `done` gets the whole answer. If the page closes first, that's an error too.
static void Ask(int number, NSString *session, NSString *method, NSDictionary *parameters, void (^done)(NSDictionary *answer)) {
    static int last = kFirstNumber;
    last = last == INT32_MAX ? kFirstNumber : last + 1;
    NSNumber *message = @(last);
    RTQuestion *question = [RTQuestion new];
    question.number = number;
    question.session = session;
    question.done = done;
    sQuestions[message] = question;
    NSMutableDictionary *json = [@{ @"id" : message, @"method" : method, @"params" : parameters } mutableCopy];
    json[@"sessionId"] = session;
    if (RTBrowserSend(number, JSON(json))) return;
    [sQuestions removeObjectForKey:message];
    if (done) done(Problem(-32001, @"The page closed"));
}

static void Abandon(BOOL (^which)(RTQuestion *question)) {
    for (NSNumber *message in sQuestions.allKeys) {
        RTQuestion *question = sQuestions[message];
        if (!question || !which(question)) continue;
        [sQuestions removeObjectForKey:message];
        if (question.done) question.done(Problem(-32001, @"The page closed"));
    }
}

/// `done` gets nil for the event if it didn't work.
static void Attach(RTRoot *page, void (^done)(NSDictionary *event, NSDictionary *answer)) {
    Ask(page.number, nil, @"Target.attachToTarget", @{ @"targetId" : page.target ?: @"", @"flatten" : @YES }, ^(NSDictionary *answer) {
        NSString *session = String(answer[@"result"][@"sessionId"]);
        NSDictionary *event = session ? sAttached[session] : nil;
        if (session) [sAttached removeObjectForKey:session];
        done(event, answer);
    });
}

#pragma mark Telling programs

static void Say(RTClient *client, NSDictionary *message, NSString *session) {
    NSMutableDictionary *whole = [message mutableCopy];
    whole[@"sessionId"] = session;
    [client.connection send:JSON(whole)];
}

static void Announce(NSString *method, NSDictionary *parameters) {
    for (RTClient *client in sClients) if (client.discovers) Say(client, @{ @"method" : method, @"params" : parameters }, nil);
}

#pragma mark Sessions

static RTSession *AddSession(NSString *identifier, RTClient *client, RTSession *parent, int number) {
    RTSession *session = [RTSession new];
    session.identifier = session.shown = identifier;
    session.client = client;
    session.parent = parent;
    session.number = number;
    sSessions[identifier] = session;
    client.sessions[identifier] = session;
    return session;
}

static void EndSession(RTSession *session, BOOL tell) {
    if (!session.identifier || !sSessions[session.identifier]) return;
    [sSessions removeObjectForKey:session.identifier];
    for (RTSession *child in sSessions.allValues) if (child.parent == session) EndSession(child, tell);
    NSString *identifier = session.identifier;
    Abandon(^(RTQuestion *question) { return [question.session isEqual:identifier]; });
    RTClient *client = session.client;
    if (!client || !session.shown) return;
    [client.sessions removeObjectForKey:session.shown];
    if (tell) Say(client, @{ @"method" : @"Target.detachedFromTarget", @"params" : @{ @"sessionId" : session.shown } }, session.parent.shown);
}

static void Detach(RTSession *session) {
    if (!session.identifier || !sSessions[session.identifier]) return;
    Ask(session.number, session.parent.identifier, @"Target.detachFromTarget", @{ @"sessionId" : session.identifier }, nil);
    EndSession(session, NO);
}

#pragma mark Pages

/// The page closed, and with it everything that went through it.
static void Lose(RTRoot *page) {
    if (sPages[@(page.number)] != page) return;
    [sPages removeObjectForKey:@(page.number)];
    RTRelease(page.registration);
    int number = page.number;
    for (RTSession *session in sSessions.allValues) {
        if (session.number != number || session.parent) continue;
        if (!session.isBrowser) {
            EndSession(session, YES);
            continue;
        }
        [sSessions removeObjectForKey:session.identifier];
        session.identifier = nil;
        if (session == sWatcher) {
            sWatcher = nil;
            sWatching = NO;
        }
    }
    Abandon(^(RTQuestion *question) { return (BOOL)(question.number == number); });
    Watch();
    for (RTClient *client in sClients) if (client.browser.downloads) OnBrowser(client.browser, ^{});
}

static NSMapTable<NSView *, RTRoot *> *Containers(void) {
    NSMapTable *found = [NSMapTable strongToStrongObjectsMapTable];
    for (RTRoot *page in sPages.allValues) {
        NSView *container = RTBrowserView(page.number).superview;
        if (container) [found setObject:page forKey:container];
    }
    return found;
}

static RTRoot *PageWithTarget(NSString *target) {
    for (RTRoot *page in sPages.allValues) if (target && [page.target isEqual:target]) return page;
    return nil;
}

NSString *RTTargetOfTab(RTRadianTab *tab) {
    FindPages();
    NSView *container = tab.container;
    if (container) for (RTRoot *page in sPages.allValues) if (RTBrowserView(page.number).superview == container) return page.target;
    return nil;
}

void RTProcessTimeOfTab(RTRadianTab *tab, void (^done)(double seconds)) {
    NSString *target = tab.asleep ? nil : RTTargetOfTab(tab);
    __block void (^once)(double) = done;
    void (^answer)(double) = ^(double seconds) {
        void (^now)(double) = once;
        once = nil;
        if (now) now(seconds);
    };
    int number = 0;
    for (RTRoot *page in sPages.allValues) if (target && [page.target isEqual:target]) number = page.number;
    if (!number) return answer(0);
    After(1, ^{ answer(0); });  // a page with a dialog open doesn't answer
    Ask(number, nil, @"Performance.enable", @{}, ^(NSDictionary *enabled) {
        Ask(number, nil, @"Performance.getMetrics", @{}, ^(NSDictionary *metrics) {
            for (NSDictionary *metric in Dictionary(metrics[@"result"])[@"metrics"]) if ([metric[@"name"] isEqual:@"ProcessTime"]) answer([metric[@"value"] doubleValue]);
            answer(0);
        });
        Ask(number, nil, @"Performance.disable", @{}, ^(NSDictionary *disabled) {});
    });
}

static RTRadianTab *TabOfPage(RTRoot *page, RTBrowserWindow **window) {
    NSView *container = page ? RTBrowserView(page.number).superview : nil;
    if (container) for (RTBrowserWindow *each in RTNormalWindows()) for (RTRadianTab *tab in each.tabs) {
        if (tab.container != container) continue;
        if (window) *window = each;
        return tab;
    }
    return nil;
}

static RTRadianTab *TabWithTarget(NSString *target, RTBrowserWindow **window) { return TabOfPage(PageWithTarget(target), window); }

#pragma mark What there is

/// A page is only shown once it's known that its profile isn't a private window's.
static BOOL IsNormal(NSString *context) { return context && [sContexts[context] boolValue]; }

/// If programs may know about it. What isn't in a page, like a site's service worker, also belongs to people's own tabs.
static BOOL Allowed(NSDictionary *info) {
    if (!RTAgentsApart()) return YES;
    for (int depth = 0; info && depth < 20; depth++) {
        if (PageWithTarget(info[@"targetId"])) return PageWithTarget(info[@"targetId"]).allowed;
        NSString *parent = String(info[@"parentId"]);
        if (PageWithTarget(parent)) return PageWithTarget(parent).allowed;
        info = parent ? sTargets[parent].info : nil;
    }
    return NO;
}

static void Show(RTTarget *target) {
    NSString *identifier = target.info[@"targetId"];
    // A frame has its page's id.
    BOOL shown = IsNormal(target.info[@"browserContextId"]) && !PageWithTarget(identifier).closed && !PageWithTarget(target.info[@"parentId"]).closed && Allowed(target.info);
    if (shown == target.shown) return;
    target.shown = shown;
    if (shown) Announce(@"Target.targetCreated", @{ @"targetInfo" : target.info });
    else Announce(@"Target.targetDestroyed", @{ @"targetId" : identifier });
}

static NSMutableDictionary<NSString *, NSString *> *sShowing;  // the tab each window showed the last time

/// What an agent's page opens is the agent's too. Each is only looked at once, so people can take it.
static void Claim(void) {
    static NSMutableSet<NSString *> *looked;
    if (!looked) looked = [NSMutableSet set];
    for (RTTarget *target in sTargets.allValues) {
        NSString *identifier = target.info[@"targetId"], *opener = String(target.info[@"openerId"]);
        if (!opener || [looked containsObject:identifier]) continue;
        RTBrowserWindow *window = nil;
        RTRadianTab *tab = TabWithTarget(identifier, &window);
        if (!tab) continue;
        [looked addObject:identifier];
        RTRadianTab *from = TabWithTarget(opener, NULL);
        if (!from || !PageWithTarget(opener).allowed) continue;
        RTAgentOpened(tab.identifier);
        // Radian shows it. That's only right for someone who was looking at the page that opened it.
        NSString *before = sShowing[window.identifier];
        if (tab.active && before && ![before isEqual:from.identifier] && ![before isEqual:tab.identifier]) RTShowTab(RTTabWithIdentifier(before, NULL));
    }
}

static void Sort(void) {
    FindPages();
    BOOL apart = RTAgentsApart();
    if (apart) Claim();
    NSMapTable<NSView *, RTRoot *> *containers = Containers();
    NSMutableSet<RTRoot *> *inTabs = [NSMutableSet set];
    NSMutableSet<RTRoot *> *allowed = [NSMutableSet set];
    NSMutableDictionary *showing = [NSMutableDictionary dictionary];
    for (RTBrowserWindow *window in RTBrowserWindow.all) {
        NSSet *mine = apart && !window.isPrivate ? [NSSet setWithArray:[RTTabsForAgents(window) valueForKey:@"identifier"]] : nil;
        for (RTRadianTab *tab in window.tabs) {
            NSView *container = tab.container;
            RTRoot *page = container ? [containers objectForKey:container] : nil;
            if (page) [inTabs addObject:page];
            if (page && [mine containsObject:tab.identifier]) [allowed addObject:page];
            if (page.context && (window.isPrivate || !sContexts[page.context])) sContexts[page.context] = @(!window.isPrivate);
            if (tab.active) showing[window.identifier] = tab.identifier;
        }
    }
    sShowing = showing;
    for (RTRoot *page in sPages.allValues) {
        page.allowed = !apart || [allowed containsObject:page];
        page.inTab = page.inTab || [inTabs containsObject:page];
        BOOL closed = page.inTab && ![inTabs containsObject:page];
        if ((closed && !page.closed) || !page.allowed) for (RTSession *session in sSessions.allValues) if (session.number == page.number && !session.parent && !session.isBrowser) {
            Ask(page.number, nil, @"Target.detachFromTarget", @{ @"sessionId" : session.identifier }, nil);
            EndSession(session, YES);
        }
        page.closed = closed;
    }
    for (RTTarget *target in sTargets.allValues) Show(target);
}

/// People close and reopen tabs too. It takes about a millisecond.
static void KeepSorting(void) {
    static BOOL running;
    if (running) return;
    running = YES;
    After(1, ^{
        running = NO;
        if (!sClients.count) return;
        Sort();
        KeepSorting();
    });
}

/// A new window's page can be there before Radian lists it.
static void SortLater(void) {
    if (sTries) return (void)(sTries = 40);
    sTries = 40;
    static void (^again)(void);
    again = ^{
        Sort();
        BOOL unknown = NO;
        for (RTTarget *target in sTargets.allValues) if (!sContexts[target.info[@"browserContextId"] ?: @""]) unknown = YES;
        sTries = unknown && sClients.count ? sTries - 1 : 0;
        if (sTries) After(0.25, again);
    };
    After(0.05, again);
}

static void Watched(NSDictionary *event) {
    NSString *method = event[@"method"];
    NSDictionary *parameters = Dictionary(event[@"params"]), *info = Dictionary(parameters[@"targetInfo"]);
    NSString *identifier = String(info[@"targetId"] ?: parameters[@"targetId"]);
    if (!identifier) return;
    RTTarget *target = sTargets[identifier];
    if ([method isEqual:@"Target.targetDestroyed"]) {
        [sTargets removeObjectForKey:identifier];
        if (target.shown) Announce(method, parameters);
    } else if (info) {
        BOOL same = [target.info isEqual:info], had = target != nil;
        if (!had) target = sTargets[identifier] = [RTTarget new];
        target.info = info;
        target.round = sRound;
        if (had && target.shown && !same) Announce(@"Target.targetInfoChanged", @{ @"targetInfo" : info });
        if (!sContexts[info[@"browserContextId"] ?: @""]) {
            Sort();
            if (!sContexts[info[@"browserContextId"] ?: @""]) SortLater();
        }
        if (!had && info[@"openerId"] && RTAgentsApart()) for (NSNumber *wait in @[ @0.02, @0.1, @0.3 ]) After(wait.doubleValue, ^{ if (sClients.count) Sort(); });
        Show(target);
    } else if (target.shown) Announce(method, parameters);
}

static void NowWatching(void) {
    sWatching = YES;
    NSArray<void (^)(void)> *waiting = sUntilWatching.copy;
    [sUntilWatching removeAllObjects];
    for (void (^then)(void) in waiting) then();
}

static RTRoot *AnyPage(void) {
    Sort();
    for (RTRoot *page in sPages.allValues) if (page.target && !page.closed && IsNormal(page.context)) return page;
    return nil;
}

static void Watch(void) {
    if (sWatcher || !sClients.count) return;
    RTRoot *page = AnyPage();
    if (!page) {
        for (NSString *identifier in sTargets.allKeys) Watched(@{ @"method" : @"Target.targetDestroyed", @"params" : @{ @"targetId" : identifier } });
        NowWatching();
        return After(0.5, ^{ Watch(); });
    }
    RTSession *watcher = sWatcher = [RTSession new];
    watcher.isBrowser = YES;
    watcher.number = page.number;
    Attach(page, ^(NSDictionary *event, NSDictionary *answer) {
        if (sWatcher != watcher) return;
        watcher.identifier = String(answer[@"result"][@"sessionId"]);
        if (!watcher.identifier) {
            sWatcher = nil;
            return After(0.5, ^{ Watch(); });
        }
        sSessions[watcher.identifier] = watcher;
        int round = ++sRound;
        Ask(watcher.number, watcher.identifier, @"Target.setDiscoverTargets", @{ @"discover" : @YES }, ^(NSDictionary *done) {
            if (sWatcher != watcher) return;
            // It lists what's there first, so anything it left out closed in the meantime.
            for (NSString *identifier in sTargets.allKeys) if (sTargets[identifier].round != round) Watched(@{ @"method" : @"Target.targetDestroyed", @"params" : @{ @"targetId" : identifier } });
            NowWatching();
        });
    });
}

static void WhenWatching(void (^then)(void)) {
    if (sWatching) return then();
    [sUntilWatching addObject:then];
    Watch();
}

#pragma mark Messages from pages

static BOOL StartsWith(const char *json, size_t length, const char *start) { return length > strlen(start) && !memcmp(json, start, strlen(start)); }

/// The engine puts it last. Some messages are tens of megabytes, so they aren't parsed to find it.
static NSString *SessionOf(const char *json, size_t length, size_t *before) {
    static const char kKey[] = ",\"sessionId\":\"";
    if (length < sizeof(kKey) + 3 || json[length - 1] != '}' || json[length - 2] != '"') return nil;
    size_t start = length - 2;
    while (start && length - start < 80 && json[start - 1] != '"') start--;
    size_t key = sizeof(kKey) - 1;
    if (start < key || memcmp(json + start - key, kKey, key)) return nil;
    *before = start - key;
    return [[NSString alloc] initWithBytes:json + start length:length - 2 - start encoding:NSASCIIStringEncoding];
}

/// Whether the message was for a program, or an answer to us.
static BOOL Received(int number, const char *json, size_t length) {
    static const char kID[] = "{\"id\":";
    NSData *(^whole)(void) = ^{ return [NSData dataWithBytesNoCopy:(void *)json length:length freeWhenDone:NO]; };
    if (StartsWith(json, length, kID)) {
        long long message = 0;
        for (size_t i = sizeof(kID) - 1; i < length && isdigit(json[i]) && message < INT32_MAX; i++) message = message * 10 + json[i] - '0';
        RTQuestion *question = message >= kFirstNumber ? sQuestions[@(message)] : nil;
        if (question) {
            NSDictionary *answer = Parse(whole());
            [sQuestions removeObjectForKey:@(message)];
            if (question.done) question.done(answer);
            return YES;
        }
    }
    size_t before = 0;
    NSString *identifier = SessionOf(json, length, &before);
    RTSession *session = identifier ? sSessions[identifier] : nil;
    if (identifier && !session) return NO;
    BOOL attached = StartsWith(json, length, "{\"method\":\"Target.attachedToTarget\"");
    NSDictionary *event = attached || StartsWith(json, length, "{\"method\":\"Target.detachedFromTarget\"") ? Parse(whole()) : nil;
    NSString *child = String(event[@"params"][@"sessionId"]);
    if (!session) {
        // Only the ones we asked for. The rest are Radian's or another tweak's.
        if (attached && child) {
            for (RTQuestion *question in sQuestions.allValues) if (question.number == number && !question.session) {
                sAttached[child] = event;
                return YES;
            }
        } else if (child && sSessions[child]) {
            EndSession(sSessions[child], YES);
            return YES;
        }
        return NO;
    }
    if (session == sWatcher) {
        Watched(Parse(whole()));
        return YES;
    }
    RTClient *client = session.client;
    if (!client) return YES;
    if (attached && child) AddSession(child, client, session, number);
    else if (child && sSessions[child]) {
        EndSession(sSessions[child], YES);
        return YES;
    }
    if (!session.isBrowser) {
        [client.connection send:[NSData dataWithBytes:json length:length]];
        return YES;
    }
    NSMutableData *message = [NSMutableData dataWithBytes:json length:before];
    if (session.shown) [message appendData:[[NSString stringWithFormat:@",\"sessionId\":\"%@\"", session.shown] dataUsingEncoding:NSUTF8StringEncoding]];
    [message appendBytes:"}" length:1];
    [client.connection send:message];
    return YES;
}

static int Message(RTObserver *observer, RTCounted *browser, const void *json, size_t length) {
    int number = RTBrowserNumber(browser);
    RTRelease(browser);
    @autoreleasepool { return Received(number, json, length); }
}

static void Closed(RTObserver *observer, RTCounted *browser) {
    int number = RTBrowserNumber(browser);
    RTRelease(browser);
    dispatch_async(dispatch_get_main_queue(), ^{ if (sPages[@(number)]) Lose(sPages[@(number)]); });
}

static RTObserver sObserver = { .message = Message, .detached = Closed };

static void Prepare(void) {
    if (sPages) return;
    sPages = [NSMutableDictionary dictionary];
    sQuestions = [NSMutableDictionary dictionary];
    sSessions = [NSMutableDictionary dictionary];
    sAttached = [NSMutableDictionary dictionary];
    sTargets = [NSMutableDictionary dictionary];
    sContexts = [NSMutableDictionary dictionary];
    sClients = [NSMutableArray array];
    sUntilWatching = [NSMutableArray array];
}

static void FindPages(void) {
    Prepare();
    NSIndexSet *open = RTBrowsers();
    for (RTRoot *page in sPages.allValues) if (![open containsIndex:page.number]) Lose(page);
    [open enumerateIndexesUsingBlock:^(NSUInteger number, BOOL *stop) {
        if (sPages[@(number)]) return;
        RTRoot *page = [RTRoot new];
        page.number = (int)number;
        sObserver.base = RTObserverBase;
        page.registration = RTBrowserObserve(page.number, &sObserver);
        if (!page.registration) return;
        sPages[@(number)] = page;
        // It answers this straight away.
        Ask(page.number, nil, @"Target.getTargetInfo", @{}, ^(NSDictionary *answer) {
            NSDictionary *info = Dictionary(answer[@"result"][@"targetInfo"]);
            page.target = String(info[@"targetId"]);
            page.context = String(info[@"browserContextId"]);
        });
    }];
}

#pragma mark Messages from programs

@interface RTCall : NSObject
@property (nonatomic) RTClient *client;
@property (nonatomic) RTSession *session;  // the browser's if the message named none
@property (nonatomic) NSNumber *message;
@property (nonatomic) NSString *method;
@property (nonatomic) NSDictionary *parameters;
@property (nonatomic) NSData *raw;
@end
@implementation RTCall
- (void)answer:(NSDictionary *)answer {
    NSMutableDictionary *whole = [NSMutableDictionary dictionaryWithDictionary:@{ @"id" : self.message }];
    whole[@"error"] = answer[@"error"];
    if (!answer[@"error"]) whole[@"result"] = answer[@"result"] ?: @{};
    Say(self.client, whole, self.session.shown);
}
- (void)give:(NSDictionary *)result { [self answer:@{ @"result" : result }]; }
- (void)fail:(NSString *)problem { [self answer:Problem(-32000, problem)]; }
@end

/// Runs `then` once the session is on a page, or if there's no page.
static void OnBrowser(RTSession *session, void (^then)(void)) {
    if (session.identifier && !session.attaching) return then();
    if (!session.waiting) session.waiting = [NSMutableArray array];
    [session.waiting addObject:then];
    if (session.attaching) return;
    void (^flush)(void) = ^{
        session.attaching = NO;
        NSArray<void (^)(void)> *waiting = session.waiting;
        session.waiting = nil;
        for (void (^each)(void) in waiting) each();
    };
    RTRoot *page = AnyPage();
    if (!page) return flush();
    session.attaching = YES;
    Attach(page, ^(NSDictionary *event, NSDictionary *answer) {
        NSString *identifier = String(answer[@"result"][@"sessionId"]);
        if (identifier) {
            session.identifier = identifier;
            session.number = page.number;
            sSessions[identifier] = session;
            if (!session.client) return Detach(session);
            for (NSString *context in session.downloads) Ask(session.number, identifier, @"Browser.setDownloadBehavior", session.downloads[context], nil);
        }
        flush();
    });
}

static RTSession *NewBrowserSession(RTClient *client) {
    RTSession *session = [RTSession new];
    session.client = client;
    session.isBrowser = YES;
    return session;
}

static void Pass(RTCall *call);

// A page Radian has shown is partly behind the toolbar. Input is aimed from the top of the view, and the engine measures
// boxes and takes pictures from there too, but a program only knows about the page. Frames with a session of their own count from their top.
static double Inset(RTSession *session) { return session.isBrowser || session.parent ? 0 : TabOfPage(sPages[@(session.number)], NULL).topInset; }

static NSDictionary *Lower(NSDictionary *point, double inset) {
    if (![point[@"y"] isKindOfClass:NSNumber.class]) return point;
    NSMutableDictionary *moved = [point mutableCopy];
    moved[@"y"] = @([point[@"y"] doubleValue] + inset);
    return moved;
}

/// Sends it to the page with these parameters instead.
static void PassWith(RTCall *call, NSDictionary *parameters) {
    call.parameters = parameters;
    call.raw = JSON(@{ @"id" : call.message, @"method" : call.method, @"params" : parameters, @"sessionId" : call.session.identifier });
    Pass(call);
}

static void Aim(RTCall *call) {
    double inset = Inset(call.session);
    if (!inset) return Pass(call);
    NSMutableDictionary *parameters = [Lower(call.parameters, inset) mutableCopy];
    if ([parameters[@"touchPoints"] isKindOfClass:NSArray.class]) {
        NSMutableArray *points = [NSMutableArray array];
        for (NSDictionary *point in parameters[@"touchPoints"]) [points addObject:Dictionary(point) ? Lower(point, inset) : point];
        parameters[@"touchPoints"] = points;
    }
    PassWith(call, parameters);
}

static void Capture(RTCall *call) {
    double inset = Inset(call.session);
    if (!inset) return Pass(call);
    NSMutableDictionary *parameters = [call.parameters mutableCopy];
    if (Dictionary(parameters[@"clip"])) {
        parameters[@"clip"] = Lower(parameters[@"clip"], inset);
        return PassWith(call, parameters);
    }
    Ask(call.session.number, call.session.identifier, @"Page.getLayoutMetrics", @{}, ^(NSDictionary *answer) {
        NSDictionary *seen = Dictionary(answer[@"result"][@"cssVisualViewport"]);
        if (seen) parameters[@"clip"] = @{ @"x" : seen[@"pageX"], @"y" : @([seen[@"pageY"] doubleValue] + inset), @"width" : seen[@"clientWidth"], @"height" : seen[@"clientHeight"], @"scale" : @1 };
        PassWith(call, parameters);
    });
}

/// Every list of x and y pairs in it.
static id Raise(id value, double inset) {
    if ([value isKindOfClass:NSDictionary.class]) {
        NSMutableDictionary *raised = [value mutableCopy];
        for (NSString *key in value) raised[key] = Raise(value[key], inset);
        return raised;
    }
    if (![value isKindOfClass:NSArray.class]) return value;
    NSMutableArray *raised = [NSMutableArray array];
    for (id each in value) [raised addObject:[each isKindOfClass:NSNumber.class] && raised.count % 2 ? @([each doubleValue] - inset) : Raise(each, inset)];
    return raised;
}

static void Measure(RTCall *call) {
    double inset = Inset(call.session);
    if (!inset) return Pass(call);
    Ask(call.session.number, call.session.identifier, call.method, call.parameters, ^(NSDictionary *answer) { [call answer:Raise(answer, inset)]; });
}

/// Sends it on as it is.
static void Pass(RTCall *call) {
    RTSession *session = call.session;
    if (!session.isBrowser) {
        if (!RTBrowserSend(session.number, call.raw)) [call answer:Problem(-32001, @"Session with given id not found.")];
        return;
    }
    OnBrowser(session, ^{
        if (!session.identifier) return [call fail:@"Radian has no page open to do this with"];
        Ask(session.number, session.identifier, call.method, call.parameters, ^(NSDictionary *answer) { [call answer:answer]; });
    });
}

/// The engine only changes one profile if it isn't told which, so this does every normal window's.
static void PassToEveryProfile(RTCall *call) {
    RTSession *session = call.session.isBrowser ? call.session : call.client.browser;
    BOOL downloads = [call.method isEqual:@"Browser.setDownloadBehavior"];
    OnBrowser(session, ^{
        NSString *only = call.parameters[@"browserContextId"];
        NSArray<NSString *> *contexts = only ? @[ only ] : [sContexts keysOfEntriesPassingTest:^BOOL(id key, NSNumber *normal, BOOL *stop) { return normal.boolValue; }].allObjects;
        if (!session.identifier || !contexts.count) return [call fail:@"Radian has no page open to do this with"];
        __block NSUInteger left = contexts.count;
        __block NSDictionary *worked, *last;
        NSMutableDictionary *remembered = [session.downloads mutableCopy] ?: [NSMutableDictionary dictionary];
        for (NSString *context in contexts) {
            NSMutableDictionary *parameters = [call.parameters mutableCopy];
            parameters[@"browserContextId"] = context;
            remembered[context] = parameters;
            Ask(session.number, session.identifier, call.method, parameters, ^(NSDictionary *answer) {
                last = answer;
                if (!answer[@"error"]) worked = answer;
                if (!--left) [call answer:worked ?: last];
            });
        }
        if (downloads) session.downloads = remembered;
    });
}

static RTTarget *Shown(id identifier) {
    RTTarget *target = String(identifier) ? sTargets[identifier] : nil;
    return target && target.shown ? target : nil;
}

static BOOL Matches(NSDictionary *info, NSArray<NSDictionary *> *filter) {
    if (![filter isKindOfClass:NSArray.class]) return YES;
    for (NSDictionary *entry in filter) if (Dictionary(entry) && (!entry[@"type"] || [entry[@"type"] isEqual:info[@"type"]])) return ![entry[@"exclude"] boolValue];
    return NO;
}

static NSDictionary *Bounds(NSWindow *window) {
    NSRect frame = window.frame;
    NSString *state = window.miniaturized ? @"minimized" : window.styleMask & NSWindowStyleMaskFullScreen ? @"fullscreen" : @"normal";
    return @{ @"left" : @(frame.origin.x), @"top" : @(NSMaxY(NSScreen.screens.firstObject.frame) - NSMaxY(frame)), @"width" : @(frame.size.width), @"height" : @(frame.size.height), @"windowState" : state };
}

static void AttachTo(RTCall *call) {
    NSString *target = String(call.parameters[@"targetId"]);
    if (!Shown(target)) return [call answer:Problem(-32602, @"No target with given id found")];
    if (![call.parameters[@"flatten"] boolValue]) return [call answer:Problem(-32602, @"Only flatten: true works in Radian")];
    RTRoot *page = call.session.isBrowser ? PageWithTarget(target) : nil;
    if (!page) return Pass(call);
    Attach(page, ^(NSDictionary *event, NSDictionary *answer) {
        NSString *identifier = String(answer[@"result"][@"sessionId"]);
        if (!identifier) return [call answer:answer];
        RTSession *session = AddSession(identifier, call.client, nil, page.number);
        if (![sClients containsObject:call.client]) return Detach(session);
        if (event) Say(call.client, event, call.session.shown);
        [call answer:answer];
        // So a page in the background behaves as if someone's looking at it.
        Ask(page.number, identifier, @"Emulation.setFocusEmulationEnabled", @{ @"enabled" : @YES }, nil);
    });
}

static void AttachToBrowser(RTCall *call) {
    RTSession *session = NewBrowserSession(call.client);
    OnBrowser(session, ^{
        if (!session.identifier) return [call fail:@"Radian has no page open to do this with"];
        session.shown = session.identifier;
        call.client.sessions[session.shown] = session;
        [call give:@{ @"sessionId" : session.shown }];
    });
}

static void DetachFrom(RTCall *call) {
    NSString *shown = String(call.parameters[@"sessionId"]);
    RTSession *session = shown ? call.client.sessions[shown] : nil;
    if (!session) return [call answer:Problem(-32602, @"No session with given id")];
    Detach(session);
    Say(call.client, @{ @"method" : @"Target.detachedFromTarget", @"params" : @{ @"sessionId" : shown } }, call.session.shown);
    [call give:@{}];
}

static void Create(RTCall *call) {
    NSDictionary *given = call.parameters;
    BOOL show = ![given[@"background"] boolValue];
    RTOpenTab(String(given[@"url"]) ?: @"about:blank", show, nil, -1, ^(NSString *identifier) {
        if (!identifier) return [call fail:@"Radian didn't open the tab"];
        __block int tries = 200;
        __block void (^look)(void) = ^{
            NSString *target = RTTargetOfTab(RTTabWithIdentifier(identifier, NULL));
            Sort();
            if (Shown(target)) [call give:@{ @"targetId" : target }];
            else if (--tries) return After(0.02, look);
            else [call fail:@"Radian opened the tab, but its page didn't start"];
            look = nil;
        };
        look();
    });
}

static void CloseTarget(RTCall *call, NSString *target) {
    if (!Shown(target)) return [call answer:Problem(-32602, @"No target with given id found")];
    RTRadianTab *tab = TabWithTarget(target, NULL);
    if (tab && RTCloseTab(tab)) {
        [call give:@{ @"success" : @YES }];
        return Sort();
    }
    RTRoot *page = PageWithTarget(target);
    if (!page) return Pass(call);
    Ask(page.number, nil, @"Target.closeTarget", @{ @"targetId" : target }, ^(NSDictionary *answer) { [call answer:answer]; });
}

static NSString *OwnTarget(RTCall *call) {
    NSString *given = String(call.parameters[@"targetId"]);
    return given || call.session.isBrowser ? given : sPages[@(call.session.number)].target;
}

static void WindowFor(RTCall *call) {
    RTBrowserWindow *window = nil;
    NSString *target = OwnTarget(call);
    if (!TabWithTarget(Shown(target) ? target : nil, &window)) return [call fail:@"Browser window not found"];
    [call give:@{ @"windowId" : @(window.window.windowNumber), @"bounds" : Bounds(window.window) }];
}

static void WindowBounds(RTCall *call) {
    NSDictionary *wanted = Dictionary(call.parameters[@"bounds"]);
    for (RTBrowserWindow *each in RTNormalWindows()) {
        NSWindow *window = each.window;
        if (![call.parameters[@"windowId"] isEqual:@(window.windowNumber)]) continue;
        if (!wanted) return [call give:@{ @"bounds" : Bounds(window) }];
        NSDictionary *now = Bounds(window);
        double (^value)(NSString *) = ^(NSString *key) { return [wanted[key] ?: now[key] doubleValue]; };
        [window setFrame:NSMakeRect(value(@"left"), NSMaxY(NSScreen.screens.firstObject.frame) - value(@"top") - value(@"height"), value(@"width"), value(@"height")) display:YES];
        return [call give:@{}];
    }
    [call fail:@"Browser window not found"];
}

static void Discover(RTCall *call) {
    call.client.discovers = NO;
    BOOL on = [call.parameters[@"discover"] boolValue];
    WhenWatching(^{
        call.client.discovers = on;
        if (on) for (RTTarget *target in sTargets.allValues) if (target.shown) Say(call.client, @{ @"method" : @"Target.targetCreated", @"params" : @{ @"targetInfo" : target.info } }, nil);
        [call give:@{}];
    });
}

/// What the engine can't do from a page, does differently, or shouldn't.
static NSDictionary<NSString *, void (^)(RTCall *)> *Own(void) {
    static NSDictionary *own;
    if (own) return own;
    void (^refuse)(RTCall *) = ^(RTCall *call) { [call fail:[NSString stringWithFormat:@"radian: %@ isn't allowed for the radian command", call.method]]; };
    void (^everywhere)(RTCall *) = ^(RTCall *call) { PassToEveryProfile(call); };
    void (^aim)(RTCall *) = ^(RTCall *call) { Aim(call); };
    return own = @{
        @"Target.setDiscoverTargets" : ^(RTCall *call) { Discover(call); },
        @"Target.getTargets" : ^(RTCall *call) {
            WhenWatching(^{
                NSMutableArray *found = [NSMutableArray array];
                for (RTTarget *target in sTargets.allValues) if (target.shown && Matches(target.info, call.parameters[@"filter"])) [found addObject:target.info];
                [call give:@{ @"targetInfos" : found }];
            });
        },
        @"Target.getTargetInfo" : ^(RTCall *call) {
            NSString *target = String(call.parameters[@"targetId"]);
            if (!target && !call.session.isBrowser) return Pass(call);
            if (!target) return [call give:@{ @"targetInfo" : @{ @"targetId" : RTDevToolsBrowser(), @"type" : @"browser", @"title" : @"", @"url" : @"", @"attached" : @YES, @"canAccessOpener" : @NO } }];
            WhenWatching(^{
                if (Shown(target)) [call give:@{ @"targetInfo" : Shown(target).info }];
                else [call answer:Problem(-32602, @"No target with given id found")];
            });
        },
        @"Target.attachToTarget" : ^(RTCall *call) { WhenWatching(^{ AttachTo(call); }); },
        @"Target.attachToBrowserTarget" : ^(RTCall *call) { AttachToBrowser(call); },
        @"Target.detachFromTarget" : ^(RTCall *call) { DetachFrom(call); },
        @"Target.createTarget" : ^(RTCall *call) { WhenWatching(^{ Create(call); }); },
        @"Target.closeTarget" : ^(RTCall *call) { WhenWatching(^{ CloseTarget(call, String(call.parameters[@"targetId"])); }); },
        @"Target.activateTarget" : ^(RTCall *call) {
            WhenWatching(^{
                NSString *target = String(call.parameters[@"targetId"]);
                RTRadianTab *tab = Shown(target) ? TabWithTarget(target, NULL) : nil;
                if (tab && RTShowTab(tab)) [call give:@{}];
                else [call answer:Problem(-32602, @"No target with given id found")];
            });
        },
        @"Page.close" : ^(RTCall *call) { CloseTarget(call, OwnTarget(call)); },
        @"Input.dispatchMouseEvent" : aim,
        @"Input.dispatchDragEvent" : aim,
        @"Input.dispatchTouchEvent" : aim,
        @"Input.emulateTouchFromMouseEvent" : aim,
        @"Input.synthesizeTapGesture" : aim,
        @"Input.synthesizeScrollGesture" : aim,
        @"Input.synthesizePinchGesture" : aim,
        @"Page.captureScreenshot" : ^(RTCall *call) { Capture(call); },
        @"DOM.getBoxModel" : ^(RTCall *call) { Measure(call); },
        @"DOM.getContentQuads" : ^(RTCall *call) { Measure(call); },
        @"Browser.getWindowForTarget" : ^(RTCall *call) { WhenWatching(^{ WindowFor(call); }); },
        @"Browser.getWindowBounds" : ^(RTCall *call) { WindowBounds(call); },
        @"Browser.setWindowBounds" : ^(RTCall *call) { WindowBounds(call); },
        @"Browser.setDownloadBehavior" : everywhere,
        @"Browser.setPermission" : everywhere,
        @"Browser.grantPermissions" : everywhere,
        @"Browser.resetPermissions" : everywhere,
        @"Browser.close" : refuse,
        @"Browser.crash" : refuse,
        @"Browser.crashGpuProcess" : refuse,
        @"Target.createBrowserContext" : refuse,
        @"Target.disposeBrowserContext" : refuse,
        @"Target.getBrowserContexts" : refuse,
        @"Target.exposeDevToolsProtocol" : refuse,
        @"Target.sendMessageToTarget" : refuse,
        @"Target.autoAttachRelated" : refuse,
        @"Target.setRemoteLocations" : refuse,
    };
}

static void Obey(RTClient *client, NSData *raw) {
    NSDictionary *json = Parse(raw);
    RTCall *call = [RTCall new];
    call.client = client;
    call.session = client.browser;
    call.message = [json[@"id"] isKindOfClass:NSNumber.class] ? json[@"id"] : nil;
    call.method = String(json[@"method"]);
    call.parameters = Dictionary(json[@"params"]) ?: @{};
    call.raw = raw;
    if (!call.message || !call.method) return Say(client, Problem(-32600, @"Message must have integer 'id' and string 'method' properties"), nil);
    if (call.message.longLongValue >= kFirstNumber || call.message.longLongValue < 0) return [call answer:Problem(-32600, @"That id is too high")];
    NSString *shown = String(json[@"sessionId"]);
    if (shown) {
        call.session = client.sessions[shown];
        if (!call.session) return Say(client, @{ @"id" : call.message, @"error" : @{ @"code" : @-32001, @"message" : @"Session with given id not found." } }, shown);
    }
    NSString *context = call.parameters[@"browserContextId"];
    if (context && !(String(context) && IsNormal(context))) return [call answer:Problem(-32602, @"Failed to find browser context with that id")];
    void (^own)(RTCall *) = Own()[call.method];
    // A page can only follow what's in it.
    if (call.session.isBrowser && [call.method isEqual:@"Target.setAutoAttach"]) own = Own()[@"Browser.close"];
    // The browser's session is on some page, which can be one of someone's own.
    if (!own && RTAgentsApart()) {
        NSString *area = [call.method componentsSeparatedByString:@"."].firstObject;
        BOOL fine = call.session.isBrowser ? [@[ @"Browser", @"IO", @"Schema", @"Storage", @"SystemInfo" ] containsObject:area] : ![area isEqual:@"Target"] || [call.method isEqual:@"Target.setAutoAttach"];
        if (!fine) own = Own()[@"Browser.close"];
    }
    if (own) own(call);
    else Pass(call);
}

#pragma mark Programs

NSString *RTDevToolsBrowser(void) {
    static NSString *identifier;
    if (!identifier) identifier = NSUUID.UUID.UUIDString.lowercaseString;
    return identifier;
}

static void Leave(RTClient *client) {
    if (![sClients containsObject:client]) return;
    [sClients removeObject:client];
    for (RTSession *session in client.sessions.allValues) if (!session.parent) Detach(session);
    Detach(client.browser);
    client.browser.client = nil;
    if (sClients.count) return;
    if (sWatcher) Detach(sWatcher);
    sWatcher = nil;
    sWatching = NO;
    [sTargets removeAllObjects];
}

void RTDevToolsAccept(RTConnection *connection) {
    Prepare();
    __weak RTConnection *weak = connection;
    RTClient *client = [RTClient new];
    client.connection = connection;
    client.sessions = [NSMutableDictionary dictionary];
    client.browser = NewBrowserSession(client);
    [sClients addObject:client];
    KeepSorting();
    connection.received = ^(NSData *message) {
        @try {
            Obey(client, message);
        } @catch (NSException *problem) {
            RTLog(@"a program's message had something unexpected in it: %@", problem);
            [weak close];
        }
    };
    connection.closed = ^{ Leave(client); };
}

void RTDevToolsClose(void) {
    for (RTClient *client in sClients.copy) {
        Leave(client);
        [client.connection close];
    }
    for (RTRoot *page in sPages.allValues) RTRelease(page.registration);
    [sPages removeAllObjects];
    [sQuestions removeAllObjects];
}
