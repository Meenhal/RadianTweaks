#import "StdPatch/Web.h"
#import <dlfcn.h>
typedef __CHAR16_TYPE__ char16_t;

// Radian's pages are drawn by CEF. Radian adds scripts of its own to each new tab through CEF's DevTools
// messages, then calls sessionDidCreate. This does the same thing right then.

#pragma mark CEF

// CEF's C interface, from include/capi/cef_browser_capi.h. Everything it returns or passes to a callback
// has to be released.
typedef struct {
    size_t size;
    void (*retain)(void *);
    int (*release)(void *), (*hasOneReference)(void *), (*hasReferences)(void *);
} Counted;

typedef struct { char16_t *text; size_t length; void (*free)(char16_t *); } String;

typedef struct Observer {
    Counted base;
    int (*message)(struct Observer *, Counted *browser, const void *json, size_t length);
    void (*result)(struct Observer *, Counted *browser, int message, int success, const void *json, size_t length);
    void (*event)(struct Observer *, Counted *browser, const String *name, const void *json, size_t length);
    void *attached, *detached;
} Observer;

typedef struct Host {
    Counted base;
    void *unused[26];
    int (*sendMessage)(struct Host *, const void *json, size_t length);
    void *executeMethod;
    Counted *(*addObserver)(struct Host *, Observer *);
    void *others[57];
} Host;

typedef struct Browser {
    Counted base;
    void *isValid;
    Host *(*host)(struct Browser *);
    void *unused[8];
    int (*number)(struct Browser *);
    void *others[10];
} Browser;

static Browser *(*sBrowser)(int number);

/// Radian loads and starts CEF after its own launch. Calling CEF before that crashes.
static BOOL Started(void) {
    if (sBrowser) return YES;
    NSString *path = [NSBundle.mainBundle.privateFrameworksPath stringByAppendingPathComponent:@"RadianKit.framework/RadianKit"];
    void *cef = dlopen(path.fileSystemRepresentation, RTLD_LAZY | RTLD_NOLOAD);
    int (*isOnThread)(int) = cef ? dlsym(cef, "cef_currently_on") : NULL;
    if (isOnThread && isOnThread(0)) sBrowser = dlsym(cef, "cef_browser_host_get_browser_by_identifier");
    return sBrowser != NULL;
}

static void Release(void *object) { if (object) ((Counted *)object)->release(object); }

/// Nil once the tab has closed.
static Host *FindHost(int number) {
    Browser *browser = sBrowser(number);
    if (!browser) return NULL;
    Host *host = browser->base.size == sizeof(Browser) ? browser->host(browser) : NULL;
    Release(browser);
    if (host && host->base.size == sizeof(Host)) return host;
    Release(host);
    return NULL;
}

#pragma mark Tabs

@interface RTTab : NSObject {
@public
    int number;
    Counted *registration;
    NSString *script;  // DevTools' name for ours
}
@end
@implementation RTTab
@end

@interface RTWebPage () {
@public
    int tab;
    NSNumber *context;  // DevTools' name for the page
}
@end

static NSString *const kSend = @"__radianTweaks";
static NSMutableDictionary<NSNumber *, RTTab *> *sTabs;
static NSMutableDictionary<NSNumber *, void (^)(NSDictionary *)> *sWaiting;
static NSString *sSource;
static void (^sReceived)(RTWebPage *, NSString *);
static void (^sFailed)(void);
static IMP sDidCreate;
static BOOL sOn, sBroken;
static int sLastTab;

/// done gets nil if it didn't work. If the tab closes first, it isn't called.
static void Send(int tab, NSString *method, NSDictionary *parameters, void (^done)(NSDictionary *result)) {
    static int last = 1 << 30;  // far from the numbers Radian and CEF use
    Host *host = FindHost(tab);
    if (!host) return;
    int number = ++last;
    if (done) sWaiting[@(number)] = done;
    NSData *json = [NSJSONSerialization dataWithJSONObject:@{ @"id" : @(number), @"method" : method, @"params" : parameters } options:0 error:nil];
    host->sendMessage(host, json.bytes, json.length);
    Release(host);
}

static NSDictionary *Parse(const void *json, size_t length) {
    id value = json ? [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytesNoCopy:(void *)json length:length freeWhenDone:NO] options:0 error:nil] : nil;
    return [value isKindOfClass:NSDictionary.class] ? value : nil;
}

static void Result(Observer *observer, Counted *browser, int message, int success, const void *json, size_t length) {
    void (^done)(NSDictionary *) = sWaiting[@(message)];
    if (done) {
        [sWaiting removeObjectForKey:@(message)];
        done(success ? Parse(json, length) : nil);
    }
    Release(browser);
}

static void Event(Observer *observer, Counted *browser, const String *name, const void *json, size_t length) {
    static const char16_t kCalled[] = u"Runtime.bindingCalled";
    static const size_t kLength = sizeof(kCalled) / sizeof(*kCalled) - 1;
    if (name && name->length == kLength && !memcmp(name->text, kCalled, kLength * sizeof(*kCalled))) {
        NSDictionary *call = Parse(json, length);
        NSString *text = call[@"payload"];
        if ([call[@"name"] isEqual:kSend] && [text isKindOfClass:NSString.class]) {
            RTWebPage *page = [RTWebPage new];
            page->tab = ((Browser *)browser)->number((Browser *)browser);
            page->context = call[@"executionContextId"];
            sReceived(page, text);
        }
    }
    Release(browser);
}

// One observer, which is never freed, listens to every tab.
static void Retain(void *object) {}
static int NotLast(void *object) { return 0; }
static int Yes(void *object) { return 1; }
static Observer sObserver = { .base = { sizeof(Observer), Retain, NotLast, NotLast, Yes }, .result = Result, .event = Event };

static void Update(RTTab *tab) {
    if (sOn && !tab->script) {
        tab->script = @"";
        Send(tab->number, @"Page.addScriptToEvaluateOnNewDocument", @{ @"source" : sSource, @"runImmediately" : @YES }, ^(NSDictionary *result) {
            tab->script = result[@"identifier"];
            if (!sOn) Update(tab);
        });
    } else if (!sOn && tab->script.length) {
        Send(tab->number, @"Page.removeScriptToEvaluateOnNewDocument", @{ @"identifier" : tab->script }, nil);
        tab->script = nil;
    }
}

/// CEF numbers its browsers from 1. Tabs, extension pop-ups and DevTools all count.
static void FindTabs(void) {
    if (sBroken || !Started()) return;
    for (NSNumber *number in sTabs.allKeys) {
        Browser *browser = sBrowser(number.intValue);
        if (!browser) {
            Release(sTabs[number]->registration);
            [sTabs removeObjectForKey:number];
        }
        Release(browser);
    }
    for (int number = sLastTab + 1; number <= sLastTab + 64; number++) {
        Browser *browser = sBrowser(number);
        if (!browser) continue;
        Release(browser);
        Host *host = FindHost(number);
        if (!host) {
            RTLog(@"CEF's browsers are different in this version of Radian");
            sBroken = YES;
            sFailed();
            return;
        }
        sLastTab = number;
        RTTab *tab = [RTTab new];
        tab->number = number;
        tab->registration = host->addObserver(host, &sObserver);
        Release(host);
        sTabs[@(number)] = tab;
        Send(number, @"Runtime.addBinding", @{ @"name" : kSend }, nil);
    }
}

static void DidCreate(id session, SEL selector) {
    // Before Radian's own, which can start loading the page.
    FindTabs();
    for (RTTab *tab in sTabs.allValues) Update(tab);
    ((void (*)(id, SEL))sDidCreate)(session, selector);
}

#pragma mark Pages

@implementation RTWebPage

- (void)run:(NSString *)script then:(void (^)(id value))done {
    Send(tab, @"Runtime.evaluate", @{ @"expression" : script, @"contextId" : context, @"returnByValue" : @YES },
         done ? ^(NSDictionary *result) { done(result[@"exceptionDetails"] ? nil : result[@"result"][@"value"]); } : nil);
}

- (void)findOrigin:(void (^)(NSString *))done {
    [self run:@"top === window && document.hasFocus() ? location.origin : ''" then:^(NSString *origin) {
        if (![origin isKindOfClass:NSString.class] || !origin.length) return done(nil);
        // The page's own process said that, so ask the browser too.
        Send(self->tab, @"Page.getNavigationHistory", @{}, ^(NSDictionary *history) {
            NSArray<NSDictionary *> *entries = history[@"entries"];
            NSUInteger current = [history[@"currentIndex"] unsignedIntegerValue];
            NSString *address = current < entries.count ? entries[current][@"url"] : nil;
            done([address hasPrefix:[origin stringByAppendingString:@"/"]] ? origin : nil);
        });
    }];
}

- (void)send:(NSString *)event detail:(NSDictionary *)detail {
    NSData *json = [NSJSONSerialization dataWithJSONObject:@[ event, @{ @"detail" : detail } ] options:0 error:nil];
    [self run:[NSString stringWithFormat:@"dispatchEvent(new CustomEvent(...%@))", [[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding]] then:nil];
}

@end

BOOL RTHasWebPages(void) { return dlsym(RTLD_DEFAULT, "cef_browser_host_get_browser_by_identifier") && [RTClass("CEFSession") instancesRespondToSelector:@selector(sessionDidCreate)]; }

void RTInstallPageScript(NSString *function, void (^received)(RTWebPage *, NSString *), void (^failed)(void)) {
    sTabs = [NSMutableDictionary dictionary];
    sWaiting = [NSMutableDictionary dictionary];
    // Every page has the function for a moment. The script takes it away before the page can run anything.
    sSource = [NSString stringWithFormat:@"(send => { delete window.%@; if (send) (%@)(send); })(window.%@)", kSend, function, kSend];
    sReceived = received;
    sFailed = failed;
    sDidCreate = RTHook("CEFSession", @selector(sessionDidCreate), (IMP)DidCreate);
}

void RTSetPageScriptOn(BOOL on) {
    sOn = on;
    FindTabs();
    for (RTTab *tab in sTabs.allValues) Update(tab);
}
