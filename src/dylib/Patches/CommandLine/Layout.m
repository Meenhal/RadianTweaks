#import "Layout.h"
#import "Agents.h"
#import "Methods.h"
#import "Commands.h"
#import "DevTools.h"
#import "Tabs.h"
#import "StdPatch/Sidebar.h"
#import "StdPatch/StdPatch.h"
#import "RadianTweaks-Swift.h"
#import <libproc.h>
#import <mach/mach_time.h>

// Lists and changes tabs, saved tabs and folders. To these programs a folder is a pinned group, a pinned tab is a
// tile, a saved tab is a pinned row and a space is a profile.

#pragma mark Finding things

/// A tab, a saved tab, or both.
@interface RTThing : NSObject
@property RTBrowserWindow *window;
@property RTRadianTab *tab;  // nil while a saved tab isn't open
@property RTSavedItem *saved;
@end

@implementation RTThing
- (NSString *)identifier { return self.tab ? self.tab.identifier : [@"saved-" stringByAppendingString:self.saved.identifier]; }
- (NSString *)title { return self.tab.title.length ? self.tab.title : self.saved.title ?: @""; }
- (NSInteger)space { return self.tab ? self.tab.space : self.saved.space; }
/// What the sidebar knows it by.
- (NSString *)row { return self.saved ? self.saved.identifier : [self.tab.identifier substringFromIndex:4]; }
@end

static RTSavedItem *Saved(RTBrowserWindow *window, NSString *identifier) {
    if (identifier) for (RTSavedItem *item in window.saved) if ([item.identifier isEqual:identifier]) return item;
    return nil;
}

static RTThing *Thing(NSString *identifier) {
    RTThing *thing = [RTThing new];
    if ([identifier hasPrefix:@"saved-"]) {
        NSString *own = [identifier substringFromIndex:6];
        // It may have been opened since.
        for (RTBrowserWindow *window in RTNormalWindows()) for (RTRadianTab *tab in window.tabs) if ([tab.saved isEqual:own]) {
            thing.window = window;
            thing.tab = tab;
        }
        thing.window = thing.window ?: RTNormalWindows().firstObject;
        thing.saved = Saved(thing.window, own);
        return thing.saved && !thing.saved.isFolder ? thing : nil;
    }
    RTBrowserWindow *window = nil;
    thing.tab = RTTabWithIdentifier(identifier, &window);
    thing.window = window;
    thing.saved = Saved(window, thing.tab.saved);
    return thing.tab ? thing : nil;
}

static NSString *GroupName(RTSavedItem *folder) { return [@"group-" stringByAppendingString:folder.identifier]; }

static NSArray<RTSavedItem *> *Inside(NSArray<RTSavedItem *> *saved, NSString *folder, NSInteger space) {
    NSMutableArray *found = [NSMutableArray array];
    for (RTSavedItem *item in saved) if (item.space == space && (item.folder == folder || [item.folder isEqual:folder])) [found addObject:item];
    return found;
}

/// Every folder of a space, in the sidebar's order.
static void AddFolders(NSArray<RTSavedItem *> *saved, NSString *folder, NSInteger space, NSMutableArray<RTSavedItem *> *into) {
    for (RTSavedItem *item in Inside(saved, folder, space)) {
        if (!item.isFolder) continue;
        [into addObject:item];
        AddFolders(saved, item.identifier, space, into);
    }
}

static NSArray<RTSavedItem *> *Folders(RTBrowserWindow *window, NSInteger space) {
    NSMutableArray *folders = [NSMutableArray array];
    AddFolders(window.saved, nil, space, folders);
    return folders;
}

static RTSpace *Space(RTBrowserWindow *window, NSInteger number) {
    for (RTSpace *space in window.spaces) if (space.number == number) return space;
    return nil;
}

#pragma mark Listing

static NSString *Profile(NSInteger space) { return @(space).stringValue; }

static NSDictionary *TabRow(RTThing *thing, NSString *pin, NSDictionary *usage) {
    NSMutableDictionary *row = [@{ @"type" : @"tab", @"id" : thing.identifier, @"title" : thing.title, @"url" : thing.tab.url.length ? thing.tab.url : thing.saved.url ?: @"",
        @"active" : RTFlag(thing.tab.active), @"muted" : RTFlag(thing.tab.muted), @"asleep" : RTFlag(!thing.tab || thing.tab.asleep), @"pin" : pin ?: NSNull.null } mutableCopy];
    if (usage) [row addEntriesFromDictionary:usage[thing.identifier] ?: @{ @"pid" : NSNull.null, @"cpu" : NSNull.null, @"memory" : NSNull.null }];
    return row;
}

static NSArray *SavedRows(RTBrowserWindow *window, NSArray<RTSavedItem *> *saved, NSString *folder, NSInteger space, NSDictionary *usage) {
    NSMutableArray *rows = [NSMutableArray array];
    for (RTSavedItem *item in Inside(saved, folder, space)) {
        if (item.isFolder) {
            [rows addObject:@{ @"type" : @"group", @"id" : GroupName(item), @"label" : item.title, @"icon" : NSNull.null, @"color" : NSNull.null, @"pinned" : @YES,
                @"collapsed" : RTFlag(![window.expanded containsObject:item.identifier]), @"items" : SavedRows(window, saved, item.identifier, space, usage) }];
            continue;
        }
        RTThing *thing = [RTThing new];
        thing.window = window;
        thing.saved = item;
        for (RTRadianTab *tab in window.tabs) if ([tab.saved isEqual:item.identifier]) thing.tab = tab;
        [rows addObject:TabRow(thing, @"row", usage)];
    }
    return rows;
}

static NSDictionary *Workspace(NSDictionary *usage) {
    NSMutableArray *windows = [NSMutableArray array];
    for (RTBrowserWindow *window in RTNormalWindows()) {
        NSMutableArray *spaces = [NSMutableArray array];
        NSArray<RTSavedItem *> *saved = RTSavedForAgents(window);
        for (RTSpace *space in window.spaces) {
            NSMutableArray *tiles = [NSMutableArray array], *tabs = [NSMutableArray array];
            for (RTRadianTab *tab in RTTabsForAgents(window)) {
                if (tab.space != space.number || tab.saved) continue;
                RTThing *thing = [RTThing new];
                thing.tab = tab;
                [tab.pinned ? tiles : tabs addObject:TabRow(thing, tab.pinned ? @"tile" : nil, usage)];
            }
            [spaces addObject:@{ @"profile" : Profile(space.number), @"profileName" : space.name, @"shown" : RTFlag(space.number == window.space), @"topApps" : tiles,
                @"pinned" : SavedRows(window, saved, RTAgentsApart() ? Saved(window, RTAgentFolder(window, space.number)).folder : nil, space.number, usage), @"tabs" : tabs }];
        }
        [windows addObject:@{ @"id" : window.identifier, @"kind" : @"normal", @"focused" : RTFlag(windows.count == 0), @"spaces" : spaces }];
    }
    return @{ @"windows" : windows };
}

/// How much processor time a process has used, and its memory.
static double Used(pid_t process, uint64_t *memory) {
    struct rusage_info_v4 usage;
    if (proc_pid_rusage(process, RUSAGE_INFO_V4, (rusage_info_t *)&usage)) return 0;
    static mach_timebase_info_data_t base;
    if (!base.denom) mach_timebase_info(&base);
    if (memory) *memory = usage.ri_phys_footprint;
    return (double)(usage.ri_user_time + usage.ri_system_time) * base.numer / base.denom / NSEC_PER_SEC;
}

/// Finds which process each tab's page is in by the time it has used, then how busy that is for a moment.
static void Usage(void (^done)(NSDictionary *usage)) {
    pid_t children[2048];
    int count = proc_listchildpids(getpid(), children, sizeof children);
    NSMutableDictionary<NSNumber *, NSNumber *> *before = [NSMutableDictionary dictionary];
    for (int index = 0; index < count; index++) before[@(children[index])] = @(Used(children[index], NULL));
    double start = CACurrentMediaTime();
    NSMutableDictionary<NSString *, NSNumber *> *times = [NSMutableDictionary dictionary];
    dispatch_group_t asked = dispatch_group_create();
    for (RTBrowserWindow *window in RTNormalWindows()) for (RTRadianTab *tab in RTTabsForAgents(window)) {
        dispatch_group_enter(asked);
        RTProcessTimeOfTab(tab, ^(double seconds) {
            if (seconds) times[tab.identifier] = @(seconds);
            dispatch_group_leave(asked);
        });
    }
    dispatch_group_notify(asked, dispatch_get_main_queue(), ^{
        // Each page answered between these two readings, so its time is between them too.
        NSMutableDictionary *after = [NSMutableDictionary dictionary];
        for (NSNumber *process in before) after[process] = @(Used(process.intValue, NULL));
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 300 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            double passed = CACurrentMediaTime() - start;
            NSMutableDictionary *usage = [NSMutableDictionary dictionary];
            for (NSString *tab in times) {
                double seconds = times[tab].doubleValue;
                NSNumber *found = nil;
                BOOL sure = YES;
                for (NSNumber *process in before) {
                    if (seconds < before[process].doubleValue - 0.0005 || seconds > [after[process] doubleValue] + 0.0005) continue;
                    if (found) sure = NO;
                    found = process;
                }
                if (!found || !sure) continue;
                uint64_t memory = 0;
                double busy = MAX(0, Used(found.intValue, &memory) - before[found].doubleValue) / passed * 100;
                usage[tab] = @{ @"pid" : found, @"cpu" : @(round(busy * 10) / 10), @"memory" : @(memory) };
            }
            done(usage);
        });
    });
}

#pragma mark Doing one thing after another

typedef void (^Done)(NSString *problem, NSString *message);  // nil when it worked
typedef void (^Step)(id item, void (^next)(void));

static void Each(NSArray *items, Step step, void (^done)(void)) {
    if (!items.count) return done();
    step(items.firstObject, ^{ Each([items subarrayWithRange:NSMakeRange(1, items.count - 1)], step, done); });
}

/// The same for steps that can fail. Stops at the first that does.
static void EachUntilProblem(NSArray *items, void (^step)(id item, Done next), Done done) {
    if (!items.count) return done(nil, nil);
    step(items.firstObject, ^(NSString *problem, NSString *message) {
        if (problem) return done(problem, message);
        EachUntilProblem([items subarrayWithRange:NSMakeRange(1, items.count - 1)], step, done);
    });
}

static NSString *const kFailed = @"failed";
static NSString *CantFind(NSString *what) { return [NSString stringWithFormat:@"Radian's sidebar doesn't let %@ do that.", what]; }

/// Opens the folders a row is in, if they're closed, and closes them again after `use`.
static void WithRow(RTBrowserWindow *window, NSString *row, NSInteger space, void (^use)(NSView *view, Done done), Done done) {
    if (space != window.space) {
        NSString *name = Space(window, space).name;
        return done(@"space_not_shown", [NSString stringWithFormat:@"That's in the space %@, and Radian only changes the one a window is showing. Show it first: run switchSpace \"%@\"", name, name]);
    }
    NSMutableArray<NSString *> *closed = [NSMutableArray array];
    for (RTSavedItem *item = Saved(window, Saved(window, row).folder); item; item = Saved(window, item.folder)) {
        if (![window.expanded containsObject:item.identifier]) [closed insertObject:item.identifier atIndex:0];
    }
    Each(closed, ^(NSString *folder, void (^next)(void)) {
        RTClickRow([window rowOf:folder]);
        NSString *inside = folder == closed.lastObject ? row : closed[[closed indexOfObject:folder] + 1];
        RTWaitUntil(^{ return (BOOL)([window rowOf:inside] != nil); }, ^(BOOL there) { next(); });
    }, ^{
        Done after = ^(NSString *problem, NSString *message) {
            for (NSString *folder in closed.reverseObjectEnumerator) {
                NSView *view = [window rowOf:folder];
                if (view) RTClickRow(view);
            }
            done(problem, message);
        };
        // A row that was just made for a new tab or folder can take a moment.
        BOOL folder = Saved(window, row).isFolder;
        RTWaitUntil(^{ return (BOOL)([window rowOf:row] && !(folder && RTFolderPanelClosing())); }, ^(BOOL there) {
            if (there) use([window rowOf:row], after);
            else after(kFailed, @"Radian's sidebar isn't showing that.");
        });
    });
}

/// Does something in the sidebar and waits until Radian has done it.
static void Change(RTBrowserWindow *window, NSString *row, NSInteger space, NSString *what, BOOL (^change)(NSView *view), BOOL (^changed)(void), Done done) {
    WithRow(window, row, space, ^(NSView *view, Done after) {
        if (!change(view)) return after(kFailed, CantFind(what));
        RTWaitUntil(changed, ^(BOOL worked) { worked ? after(nil, nil) : after(kFailed, @"Radian didn't do that."); });
    }, done);
}

#pragma mark Tabs

static void Unsave(RTThing *thing, Done done) {
    NSString *item = thing.saved.identifier;
    Change(thing.window, thing.row, thing.space, @"a saved tab", ^(NSView *row) { return RTPickForTab(row, @"Remove from Saved Tabs"); }, ^{ return (BOOL)!Saved(thing.window, item); }, done);
}

static void Unpin(RTThing *thing, Done done) {
    if (thing.saved) return Unsave(thing, done);
    if (!thing.tab.pinned) return done(nil, nil);
    if (!RTPinTab(thing.tab, NO)) return Change(thing.window, thing.row, thing.space, @"a pinned tab", ^(NSView *row) { return RTPickForTab(row, @"Unpin"); }, ^{ return (BOOL)!Thing(thing.identifier).tab.pinned; }, done);
    RTWaitUntil(^{ return (BOOL)!Thing(thing.identifier).tab.pinned; }, ^(BOOL worked) { worked ? done(nil, nil) : done(kFailed, @"Radian kept that tab pinned."); });
}

static void Pin(RTThing *thing, NSString *as, Done done) {
    NSString *identifier = thing.identifier;
    if ([as isEqual:@"row"]) {
        if (thing.saved) return done(nil, nil);
        return Change(thing.window, thing.row, thing.space, @"that tab", ^(NSView *row) { return RTPickForTab(row, @"Save Tab"); }, ^{ return (BOOL)(Thing(identifier).tab.saved != nil); }, done);
    }
    if (thing.tab.pinned) return done(nil, nil);
    if (!thing.tab) return done(@"asleep", @"That saved tab isn't open. Show it first.");
    BOOL (^pinned)(void) = ^{ return Thing(identifier).tab.pinned; };
    if (!RTPinTab(thing.tab, YES)) return Change(thing.window, thing.row, thing.space, @"that tab", ^(NSView *row) { return RTPickForTab(row, @"Pin"); }, pinned, done);
    RTWaitUntil(pinned, ^(BOOL worked) { worked ? done(nil, nil) : done(kFailed, @"Radian didn't pin that tab."); });
}

static void MoveIntoFolder(RTThing *thing, NSString *folder, Done done) {
    if ([thing.saved.folder isEqual:folder]) return done(nil, nil);
    if (!Saved(thing.window, folder)) return done(@"no_group", @"Radian has no such folder.");
    if (Saved(thing.window, folder).space != thing.space) return done(@"wrong_profile", @"That folder is in another space, and a tab can't change spaces.");
    NSString *identifier = thing.identifier;
    Change(thing.window, thing.row, thing.space, @"that tab", ^BOOL(NSView *row) {
        NSArray<RTSavedItem *> *folders = Folders(thing.window, thing.space);
        NSUInteger index = [[folders valueForKey:@"identifier"] indexOfObject:folder];
        return RTPickFromListForTab(row, @"Move to", [folders valueForKey:@"title"], index);
    }, ^{ return [Thing(identifier).saved.folder isEqual:folder]; }, done);
}

/// Puts tabs next to one that isn't saved.
static void Place(NSArray<NSString *> *tabs, NSString *beside, BOOL after, Done done) {
    __block NSString *anchor = beside;
    __block BOOL behind = after;
    EachUntilProblem(tabs, ^(NSString *identifier, Done next) {
        RTThing *thing = Thing(identifier), *target = Thing(anchor);
        if ([identifier isEqual:anchor]) return next(nil, nil);
        if (!target.tab || target.saved) return next(@"unsupported", @"Radian can't put a tab at a place between saved tabs. Give its folder instead.");
        if (target.window != thing.window && ![target.window.identifier isEqual:thing.window.identifier]) return next(@"unsupported", @"Radian can't move a tab to another window from here.");
        if (target.space != thing.space) return next(@"wrong_profile", @"Those tabs are in different spaces, and a tab can't change spaces.");
        void (^move)(void) = ^{
            RTThing *now = Thing(identifier);
            NSMutableArray *order = [[now.window.tabs valueForKey:@"identifier"] mutableCopy];
            [order removeObject:identifier];
            NSInteger index = [order indexOfObject:anchor] + (behind ? 1 : 0);
            if (now.tab.asleep && !now.tab.bridge) return next(@"asleep", @"A tab that's asleep can't be moved. Wake it first.");
            if (!RTMoveTab(now.tab, index)) return next(kFailed, @"Radian couldn't move that tab.");
            anchor = identifier;
            behind = YES;
            next(nil, nil);
        };
        if (target.tab.pinned) return Pin(thing, @"tile", ^(NSString *problem, NSString *message) { problem ? next(problem, message) : move(); });
        Unpin(thing, ^(NSString *problem, NSString *message) { problem ? next(problem, message) : move(); });
    }, done);
}

/// Shows a tab, or opens a saved one.
static void Show(RTThing *thing, Done done) {
    NSString *identifier = thing.identifier;
    if (thing.tab.active) return done(nil, nil);
    BOOL (^shown)(void) = ^{ return Thing(identifier).tab.active; };
    if (!thing.tab || !RTShowTab(thing.tab)) return Change(thing.window, thing.row, thing.space, @"that tab", ^(NSView *row) { return RTClickRow(row); }, shown, done);
    RTWaitUntil(shown, ^(BOOL worked) { worked ? done(nil, nil) : done(kFailed, @"Radian didn't show that tab."); });
}

static void Close(RTThing *thing, Done done) {
    NSString *identifier = thing.tab.identifier;
    if (!thing.tab) {
        RTAgentClosed(thing.saved.identifier);
        return done(nil, nil);
    }
    BOOL (^closed)(void) = ^{ return (BOOL)(!RTTabWithIdentifier(identifier, NULL) || (thing.tab.pinned && RTTabWithIdentifier(identifier, NULL).asleep)); };
    if (!RTCloseTab(thing.tab)) return Change(thing.window, thing.row, thing.space, @"that tab", ^(NSView *row) { return RTPickForTab(row, @"Close"); }, closed, done);
    RTWaitUntil(closed, ^(BOOL worked) { worked ? done(nil, nil) : done(kFailed, @"The tab is still open. Its page may be asking whether to leave."); });
}

#pragma mark Folders

static void Toggle(RTBrowserWindow *window, NSString *folder, BOOL collapsed, Done done) {
    BOOL (^right)(void) = ^{ return (BOOL)([window.expanded containsObject:folder] != collapsed); };
    if (right()) return done(nil, nil);
    Change(window, folder, Saved(window, folder).space, @"that folder", ^(NSView *row) { return RTClickRow(row); }, right, done);
}

static void Rename(RTBrowserWindow *window, NSString *folder, NSString *name, Done done) {
    BOOL (^named)(void) = ^{ return [Saved(window, folder).title isEqual:name]; };
    if (named()) return done(nil, nil);
    Change(window, folder, Saved(window, folder).space, @"that folder", ^(NSView *row) { return RTRenameFolder(row, name); }, named, done);
}

/// Makes a folder with `make`, then names it in the panel Radian opens for it.
static void Make(RTBrowserWindow *window, NSString *name, void (^make)(Done done), void (^made)(NSString *folder, NSString *problem, NSString *message)) {
    NSMutableSet<NSString *> *before = [NSMutableSet setWithArray:[window.saved valueForKey:@"identifier"]];
    make(^(NSString *problem, NSString *message) {
        if (problem) return made(nil, problem, message);
        __block NSString *folder;
        RTWaitUntil(^{
            for (RTSavedItem *item in window.saved) if (item.isFolder && ![before containsObject:item.identifier]) folder = item.identifier;
            return (BOOL)(folder != nil);
        }, ^(BOOL there) {
            if (!there) return made(nil, kFailed, @"Radian didn't make the folder.");
            __block int tries = 25;
            RTWaitUntil(^{ return (BOOL)(RTFolderPanelOpen() || !tries--); }, ^(BOOL open) {
                RTCloseFolderPanel(name);
                RTWaitUntil(^{ return (BOOL)!RTFolderPanelOpen(); }, ^(BOOL closed) {
                    if (!name) return made(folder, nil, nil);
                    Rename(window, folder, name, ^(NSString *bad, NSString *why) { made(folder, bad, why); });
                });
            });
        });
    });
}

static void MakeFolder(RTBrowserWindow *window, NSString *parent, NSArray<NSString *> *tabs, NSString *name, void (^made)(NSString *folder, NSString *problem, NSString *message)) {
    void (^fill)(NSString *, NSArray *) = ^(NSString *folder, NSArray *rest) {
        EachUntilProblem(rest, ^(NSString *tab, Done next) { MoveIntoFolder(Thing(tab), folder, next); }, ^(NSString *problem, NSString *message) { made(folder, problem, message); });
    };
    void (^then)(NSArray *, NSString *, NSString *, NSString *) = ^(NSArray *rest, NSString *folder, NSString *problem, NSString *message) {
        problem ? made(folder, problem, message) : fill(folder, rest);
    };
    if (parent) return Make(window, name, ^(Done done) {
        WithRow(window, parent, Saved(window, parent).space, ^(NSView *row, Done after) { RTPickForFolder(row, @"New Nested Folder") ? after(nil, nil) : after(kFailed, CantFind(@"that folder")); }, done);
    }, ^(NSString *folder, NSString *problem, NSString *message) { then(tabs, folder, problem, message); });
    if (!tabs.count) return Make(window, name, ^(Done done) { RTRunMenuItem(@"Tabs", @"New Saved Tabs Folder", window, ^(BOOL ran) { ran ? done(nil, nil) : done(kFailed, @"Radian can't make an empty folder right now. Give it a tab."); }); }, ^(NSString *folder, NSString *problem, NSString *message) { then(@[], folder, problem, message); });
    RTThing *first = Thing(tabs.firstObject);
    Make(window, name, ^(Done done) {
        WithRow(window, first.row, first.space, ^(NSView *row, Done after) { RTPickForTab(row, @"New Folder with") ? after(nil, nil) : after(kFailed, CantFind(@"that tab")); }, done);
    }, ^(NSString *folder, NSString *problem, NSString *message) { then([tabs subarrayWithRange:NSMakeRange(1, tabs.count - 1)], folder, problem, message); });
}

/// Radian has no way to put a folder in another one except dragging, so this makes a new one there and moves
/// everything over.
static void Nest(RTBrowserWindow *window, NSString *folder, NSString *parent, void (^moved)(NSString *folder, NSString *problem, NSString *message)) {
    RTSavedItem *old = Saved(window, folder);
    NSArray<RTSavedItem *> *inside = Inside(window.saved, folder, old.space);
    BOOL collapsed = ![window.expanded containsObject:folder];
    NSMutableArray<NSString *> *tabs = [NSMutableArray array], *folders = [NSMutableArray array];
    for (RTSavedItem *item in inside) [item.isFolder ? folders : tabs addObject:item.isFolder ? item.identifier : [@"saved-" stringByAppendingString:item.identifier]];
    MakeFolder(window, parent, tabs, old.title, ^(NSString *made, NSString *problem, NSString *message) {
        if (problem) return moved(nil, problem, message);
        EachUntilProblem(folders, ^(NSString *child, Done next) {
            Nest(window, child, made, ^(NSString *copy, NSString *bad, NSString *why) { next(bad, why); });
        }, ^(NSString *bad, NSString *why) {
            if (bad) return moved(nil, bad, why);
            if (Inside(window.saved, folder, old.space).count) return moved(nil, kFailed, @"Something stayed in the old folder.");
            Change(window, folder, old.space, @"that folder", ^(NSView *row) { return RTPickForFolder(row, @"Delete folder and keep tabs"); }, ^{ return (BOOL)!Saved(window, folder); }, ^(NSString *worse, NSString *reason) {
                if (worse) return moved(made, worse, reason);
                Toggle(window, made, collapsed, ^(NSString *last, NSString *because) { moved(made, last, because); });
            });
        });
    });
}

/// Puts tabs in the agents' folder. The ones in it already can be in another folder there, and stay.
static void FileForAgents(NSArray<NSString *> *tabs, RTBrowserWindow *window, BOOL collapsed, Done done) {
    NSInteger space = Thing(tabs.firstObject).space;
    NSString *folder = RTAgentFolder(window, space);
    if (!folder) return MakeFolder(window, nil, tabs, @"Agents", ^(NSString *made, NSString *problem, NSString *message) {
        if (made) RTAgentFiled(problem ? @[] : tabs, made);
        if (problem || !collapsed) return done(problem, message);
        Toggle(window, made, YES, done);
    });
    BOOL closed = ![window.expanded containsObject:folder];
    EachUntilProblem(tabs, ^(NSString *tab, Done next) {
        RTThing *thing = Thing(tab);
        for (RTSavedItem *in = Saved(window, thing.saved.folder); in; in = Saved(window, in.folder)) if ([in.identifier isEqual:folder]) thing = nil;
        thing ? MoveIntoFolder(thing, folder, next) : next(nil, nil);
    }, ^(NSString *problem, NSString *message) {
        if (!problem) RTAgentFiled(tabs, folder);
        problem ? done(problem, message) : Toggle(window, folder, closed, done);
    });
}

#pragma mark Operations

/// Thrown while an operation is checked.
static NSException *Problem(NSString *code, NSString *format, ...) NS_FORMAT_FUNCTION(2, 3);
static NSException *Problem(NSString *code, NSString *format, ...) {
    va_list values;
    va_start(values, format);
    NSString *message = [[NSString alloc] initWithFormat:format arguments:values];
    va_end(values);
    return [NSException exceptionWithName:code reason:message userInfo:nil];
}

/// The number in "$2", or -1.
static NSInteger Reference(id value) {
    NSString *text = RTText(value);
    if (![text hasPrefix:@"$"] || text.length < 2) return -1;
    NSString *digits = [text substringFromIndex:1];
    return [digits rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet].length ? -1 : digits.integerValue;
}

static RTBrowserWindow *WindowIn(NSDictionary *op) {
    if (!RTText(op[@"window"])) return RTNormalWindows().firstObject;
    RTBrowserWindow *window = RTWindowWithIdentifier(op[@"window"]);
    if (!window) @throw Problem(@"no_window", @"Radian has no window %@.", op[@"window"]);
    return window;
}

static NSInteger SpaceIn(NSDictionary *op, RTBrowserWindow *window) {
    NSString *asked = RTText(op[@"profile"]);
    if (!asked) return -1;
    for (RTSpace *space in window.spaces) if ([Profile(space.number) isEqual:asked]) return space.number;
    NSArray<RTSpace *> *named = [window.spaces filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(RTSpace *space, id bindings) { return [space.name caseInsensitiveCompare:asked] == NSOrderedSame; }]];
    if (named.count == 1) return named.firstObject.number;
    @throw Problem(@"no_profile", @"Radian has no space %@.", asked);
}

/// Finds a folder by its id or name.
static NSString *Group(id value, RTBrowserWindow *window) {
    NSString *asked = RTText(value);
    if (!asked) @throw Problem(@"bad_request", @"group must be a folder's id or name");
    NSMutableArray<RTSavedItem *> *named = [NSMutableArray array], *here = [NSMutableArray array];
    for (RTSavedItem *item in RTSavedForAgents(window)) {
        if (!item.isFolder) continue;
        if ([GroupName(item) isEqual:asked]) return item.identifier;
        if ([item.title caseInsensitiveCompare:asked] != NSOrderedSame) continue;
        [named addObject:item];
        if (item.space == window.space) [here addObject:item];
    }
    if (here.count) named = here;
    if (named.count == 1) return named.firstObject.identifier;
    if (!named.count) @throw Problem(@"no_group", @"Radian has no folder %@.", asked);
    NSMutableArray *names = [NSMutableArray array];
    for (RTSavedItem *item in named) [names addObject:GroupName(item)];
    @throw Problem(@"ambiguous", @"%lu folders are called %@: %@. Give one of these ids.", (unsigned long)named.count, asked, [names componentsJoinedByString:@", "]);
}

static NSArray<NSString *> *Texts(NSDictionary *op, NSString *key) {
    id value = op[key];
    if (!value || value == NSNull.null) return @[];
    if (![value isKindOfClass:NSArray.class]) @throw Problem(@"bad_request", @"%@ must be a list", key);
    for (id each in value) if (!RTText(each)) @throw Problem(@"bad_request", @"%@ must be a list of text", key);
    return value;
}

static BOOL MayUse(RTThing *thing) {
    if (!thing || !RTAgentsApart()) return thing != nil;
    if (thing.tab) return [[RTTabsForAgents(thing.window) valueForKey:@"identifier"] containsObject:thing.tab.identifier];
    return [[RTSavedForAgents(thing.window) valueForKey:@"identifier"] containsObject:thing.saved.identifier];
}

/// The tabs an operation names. "$2" is every tab operation 2 made or changed.
static NSArray<NSString *> *TabsIn(NSDictionary *op, NSString *key, NSArray<NSDictionary *> *results, BOOL checking) {
    NSMutableOrderedSet<NSString *> *tabs = [NSMutableOrderedSet orderedSet];
    NSArray *given = [key isEqual:@"tab"] ? @[ RTText(op[@"tab"]) ?: @"" ] : Texts(op, key);
    for (NSString *each in given) {
        if (Reference(each) >= 0) {
            if (!checking) [tabs addObjectsFromArray:results[Reference(each)][@"tabs"] ?: @[]];
            continue;
        }
        RTThing *thing = Thing(each);
        if (!MayUse(thing)) @throw Problem(@"no_tab", @"Radian has no tab %@.", each);
        [tabs addObject:thing.identifier];
    }
    return tabs.array;
}

static NSSet<NSString *> *Addresses(void) { return [NSSet setWithArray:@[ @"http", @"https", @"file", @"about", @"chrome", @"chrome-extension", @"radian" ]]; }

/// What each operation takes. The first one of each is needed.
static NSDictionary<NSString *, NSArray<NSString *> *> *Known(void) {
    static NSDictionary *known;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        known = @{
            @"open" : @[ @"urls", @"window", @"profile", @"group", @"pin", @"activate", @"before", @"after" ],
            @"tab.move" : @[ @"tabs", @"group", @"window", @"profile", @"before", @"after" ],
            @"tab.pin" : @[ @"tabs", @"as" ], @"tab.unpin" : @[ @"tabs" ], @"tab.activate" : @[ @"tab" ], @"tab.close" : @[ @"tabs" ],
            @"tab.mute" : @[ @"tabs" ], @"tab.unmute" : @[ @"tabs" ], @"tab.sleep" : @[ @"tabs" ], @"tab.wake" : @[ @"tabs" ],
            @"tab.rename" : @[ @"tab", @"title" ], @"tab.icon" : @[ @"tab", @"icon" ],
            @"group.create" : @[ @"tabs", @"urls", @"name", @"icon", @"color", @"parent", @"collapsed", @"pinned", @"window", @"profile", @"before", @"after" ],
            @"group.update" : @[ @"group", @"name", @"icon", @"color", @"collapsed" ],
            @"group.move" : @[ @"group", @"parent", @"pinned", @"window", @"profile", @"before", @"after" ],
            @"group.ungroup" : @[ @"group" ], @"group.close" : @[ @"group" ], @"group.delete" : @[ @"group" ],
        };
    });
    return known;
}

/// Agents that are kept apart can only move things around in their own folder.
static void CheckApart(NSDictionary *op, NSString *name, RTBrowserWindow *window) {
    NSString *why = @"Agents are kept to their own folder, so";
    if ([name isEqual:@"tab.pin"] || [name isEqual:@"tab.unpin"] || RTText(op[@"pin"]) || RTText(op[@"before"]) || RTText(op[@"after"])) @throw Problem(@"agents_apart", @"%@ their tabs can't be pinned, or go anywhere else.", why);
    if ([name isEqual:@"tab.move"] && !RTText(op[@"group"])) @throw Problem(@"agents_apart", @"%@ their tabs can't leave it. Give a folder in it.", why);
    if (![name hasPrefix:@"group."] || !RTText(op[@"group"]) || Reference(op[@"group"]) >= 0 || [name isEqual:@"group.close"]) return;
    NSString *group = Group(op[@"group"], window);
    if ([group isEqual:RTAgentFolder(window, Saved(window, group).space)]) @throw Problem(@"agents_apart", @"%@ that folder itself can't be changed.", why);
    if ([name isEqual:@"group.update"]) return;
    if (RTText(op[@"profile"])) @throw Problem(@"agents_apart", @"%@ it can't go to another space.", why);
    NSSet *mine = [NSSet setWithArray:[RTSavedForAgents(window) valueForKey:@"identifier"]];
    NSMutableArray<NSString *> *within = [NSMutableArray arrayWithObject:group];
    for (NSUInteger index = 0; index < within.count; index++) for (RTSavedItem *item in window.saved) if ([item.folder isEqual:within[index]]) {
        if (item.isFolder) [within addObject:item.identifier];
        else if (![mine containsObject:item.identifier]) @throw Problem(@"agents_apart", @"Someone put a tab of their own in that folder, so it has to stay.");
    }
}

/// Throws if the operation can't work, before any of them is done.
static void Check(NSDictionary *op, NSUInteger index) {
    NSString *name = [op isKindOfClass:NSDictionary.class] ? RTText(op[@"op"]) : nil;
    NSArray<NSString *> *known = name ? Known()[name] : nil;
    if (!known) @throw Problem(@"bad_request", name ? @"there's no operation %@" : @"every operation needs an op", name);
    for (NSString *key in op) if (![key isEqual:@"op"] && ![known containsObject:key]) @throw Problem(@"bad_request", @"%@ has no %@", name, key);
    if (!RTNormalWindows().count) @throw Problem(@"no_window", @"Radian has no window open.");
    BOOL group = [name hasPrefix:@"group."];
    if ((op[@"icon"] && op[@"icon"] != NSNull.null) || (op[@"color"] && op[@"color"] != NSNull.null)) @throw Problem(@"unsupported", group ? @"Radian's folders have no icons or colors. Leave out icon and color." : @"Radian shows a page's own icon and can't change it.");
    for (NSString *key in @[ @"tab", @"tabs", @"group", @"parent" ]) {
        id value = op[key];
        for (id each in [value isKindOfClass:NSArray.class] ? value : value ? @[ value ] : @[]) if (Reference(each) >= (NSInteger)index) @throw Problem(@"bad_request", @"%@ is for an operation that comes later", each);
    }
    RTBrowserWindow *window = WindowIn(op);
    SpaceIn(op, window);
    if ([known.firstObject isEqual:@"tab"] || [known containsObject:@"tabs"]) TabsIn(op, [known.firstObject isEqual:@"tab"] ? @"tab" : @"tabs", nil, YES);
    if ([known.firstObject isEqual:@"tabs"] && !group && !Texts(op, @"tabs").count) @throw Problem(@"bad_request", @"%@ needs tabs", name);
    for (NSString *key in @[ @"group", @"parent" ]) if (op[key] && op[key] != NSNull.null && Reference(op[key]) < 0) Group(op[key], window);
    if (group && [known.firstObject isEqual:@"group"] && !RTText(op[@"group"])) @throw Problem(@"bad_request", @"%@ needs a group", name);
    if ([name isEqual:@"open"] && !Texts(op, @"urls").count) @throw Problem(@"bad_request", @"open needs urls");
    for (NSString *url in Texts(op, @"urls")) if (![Addresses() containsObject:[NSURL URLWithString:url].scheme.lowercaseString ?: @""]) @throw Problem(@"bad_request", @"Radian can't open %@ from here", url);
    for (NSString *key in @[ @"before", @"after" ]) {
        if (!op[key] || op[key] == NSNull.null) continue;
        if (group) @throw Problem(@"unsupported", @"Radian can't put a folder at a place from here. Leave out %@.", key);
        if (Reference(op[key]) < 0 && !MayUse(Thing(RTText(op[key])))) @throw Problem(@"no_tab", @"Radian has no tab %@.", op[key]);
    }
    if (RTAgentsApart()) CheckApart(op, name, window);
    if ([name isEqual:@"tab.move"] && RTText(op[@"window"])) for (NSString *tab in TabsIn(op, @"tabs", nil, YES)) if (![Thing(tab).window.identifier isEqual:window.identifier]) @throw Problem(@"unsupported", @"Radian can't move a tab to another window from here.");
    if ([name isEqual:@"tab.move"] && RTText(op[@"profile"])) for (NSString *tab in TabsIn(op, @"tabs", nil, YES)) if (Thing(tab).space != SpaceIn(op, window)) @throw Problem(@"wrong_profile", @"A tab can't change spaces, because each has its own sign-ins. Open its address there instead.");
}

static NSDictionary *GroupResult(NSString *op, RTSavedItem *folder, NSArray *tabs) {
    return @{ @"op" : op, @"group" : folder ? GroupName(folder) : NSNull.null, @"label" : folder.title ?: @"", @"icon" : NSNull.null, @"tabs" : tabs ?: @[] };
}

typedef void (^Finish)(NSDictionary *result, NSString *problem, NSString *message);

static void Outcomes(NSString *op, NSArray<NSString *> *tabs, void (^step)(RTThing *thing, void (^outcome)(NSString *said)), Finish finish) {
    NSMutableDictionary *outcomes = [NSMutableDictionary dictionary];
    Each(tabs, ^(NSString *tab, void (^next)(void)) {
        step(Thing(tab), ^(NSString *said) {
            outcomes[tab] = said;
            next();
        });
    }, ^{ finish(@{ @"op" : op, @"tabs" : tabs, @"outcomes" : outcomes }, nil, nil); });
}

static void Do(NSDictionary *op, NSArray<NSDictionary *> *results, Finish finish) {
    NSString *name = op[@"op"];
    RTBrowserWindow *window = WindowIn(op);
    NSArray<NSString *> *tabs = @[];
    if ([Known()[name].firstObject isEqual:@"tab"]) tabs = TabsIn(op, @"tab", results, NO);
    else if ([Known()[name] containsObject:@"tabs"]) tabs = TabsIn(op, @"tabs", results, NO);
    NSString *(^folder)(id) = ^NSString *(id value) {
        if (!value || value == NSNull.null) return nil;
        if (Reference(value) < 0) return Group(value, window);
        NSString *made = RTText(results[Reference(value)][@"group"]);
        if (!made) @throw Problem(@"bad_request", @"operation %@ made no folder", value);
        return Group(made, window);
    };
    NSString *group = folder(op[@"group"]), *parent = folder(op[@"parent"]);
    id beside = RTText(op[@"before"]) ?: RTText(op[@"after"]);
    if (Reference(beside) >= 0) beside = RTText(op[@"before"]) ? [results[Reference(beside)][@"tabs"] firstObject] : [results[Reference(beside)][@"tabs"] lastObject];
    BOOL after = !RTText(op[@"before"]);

    Done tabsDone = ^(NSString *problem, NSString *message) { finish(@{ @"op" : name, @"tabs" : tabs }, problem, message); };
    void (^everyTab)(void (^)(RTThing *, Done)) = ^(void (^step)(RTThing *, Done)) {
        EachUntilProblem(tabs, ^(NSString *tab, Done next) {
            RTThing *thing = Thing(tab);
            thing ? step(thing, next) : next(@"no_tab", [NSString stringWithFormat:@"Radian has no tab %@.", tab]);
        }, tabsDone);
    };

    if ([name isEqual:@"open"] || [name isEqual:@"group.create"]) {
        BOOL open = [name isEqual:@"open"], show = [op[@"activate"] boolValue];
        NSInteger space = SpaceIn(op, window);
        if (space < 0) space = group || parent ? Saved(window, group ?: parent).space : tabs.count ? Thing(tabs.firstObject).space : -1;
        NSArray<NSString *> *urls = Texts(op, @"urls");
        NSMutableArray<NSString *> *opened = [NSMutableArray array];
        return EachUntilProblem(urls, ^(NSString *url, Done next) {
            RTOpenTab(url, show && opened.count == 0, window, space, ^(NSString *identifier) {
                if (!identifier) return next(kFailed, [NSString stringWithFormat:@"Radian didn't open %@. A space needs an open tab before others can open in it from here.", url]);
                [opened addObject:identifier];
                next(nil, nil);
            });
        }, ^(NSString *problem, NSString *message) {
            NSArray *all = [tabs arrayByAddingObjectsFromArray:opened];
            if (problem) return finish(@{ @"op" : name, @"tabs" : all }, problem, message);
            if (open) {
                Done done = ^(NSString *bad, NSString *why) { finish(@{ @"op" : name, @"tabs" : opened }, bad, why); };
                if (group) return EachUntilProblem(opened, ^(NSString *tab, Done next) { MoveIntoFolder(Thing(tab), group, next); }, done);
                if (beside) return Place(opened, beside, after, done);
                if (RTText(op[@"pin"])) return EachUntilProblem(opened, ^(NSString *tab, Done next) { Pin(Thing(tab), op[@"pin"], next); }, done);
                return done(nil, nil);
            }
            void (^make)(NSString *, void (^)(NSString *, NSString *, NSString *)) = ^(NSString *into, void (^made)(NSString *, NSString *, NSString *)) { MakeFolder(window, into, all, RTText(op[@"name"]), made); };
            void (^made)(NSString *, NSString *, NSString *) = ^(NSString *made, NSString *bad, NSString *why) {
                Finish end = ^(NSDictionary *none, NSString *worse, NSString *reason) { finish(GroupResult(name, Saved(window, made), all), worse, reason); };
                if (bad || !op[@"collapsed"]) return end(nil, bad, why);
                Toggle(window, made, [op[@"collapsed"] boolValue], ^(NSString *worse, NSString *reason) { end(nil, worse, reason); });
            };
            if (!RTAgentsApart() || parent) return make(parent, made);
            if (!all.count) return finish(nil, @"agents_apart", @"Agents are kept to their own folder, and a folder in it needs a tab.");
            FileForAgents(all, window, NO, ^(NSString *bad, NSString *why) { bad ? finish(nil, bad, why) : make(RTAgentFolder(window, Thing(all.firstObject).space), made); });
        });
    }
    if ([name isEqual:@"tab.move"]) {
        if (group) return everyTab(^(RTThing *thing, Done next) { MoveIntoFolder(thing, group, next); });
        if (beside) return Place(tabs, beside, after, tabsDone);
        return everyTab(^(RTThing *thing, Done next) { thing.saved ? Unsave(thing, next) : next(nil, nil); });
    }
    if ([name isEqual:@"tab.pin"]) return everyTab(^(RTThing *thing, Done next) { Pin(thing, RTText(op[@"as"]) ?: @"tile", next); });
    if ([name isEqual:@"tab.unpin"]) return everyTab(^(RTThing *thing, Done next) { Unpin(thing, next); });
    if ([name isEqual:@"tab.activate"]) return everyTab(^(RTThing *thing, Done next) { Show(thing, next); });
    if ([name isEqual:@"tab.close"]) return everyTab(^(RTThing *thing, Done next) { Close(thing, next); });
    if ([name hasSuffix:@"mute"]) {
        BOOL mute = [name isEqual:@"tab.mute"];
        return everyTab(^(RTThing *thing, Done next) {
            if (!thing.tab || !RTMuteTab(thing.tab, mute)) return next(@"asleep", @"A tab that isn't loaded can't be muted.");
            RTWaitUntil(^{ return (BOOL)(Thing(thing.identifier).tab.muted == mute); }, ^(BOOL worked) { worked ? next(nil, nil) : next(kFailed, @"Radian didn't do that."); });
        });
    }
    if ([name isEqual:@"tab.rename"]) return everyTab(^(RTThing *thing, Done next) {
        NSString *title = RTText(op[@"title"]) ?: @"";
        Change(thing.window, thing.row, thing.space, @"that tab", ^(NSView *row) { return RTRenameTab(row, title); }, ^{ return (BOOL)(!title.length || [Thing(thing.identifier).title isEqual:title]); }, next);
    });
    if ([name isEqual:@"tab.icon"]) return everyTab(^(RTThing *thing, Done next) { next(nil, nil); });  // it already has the page's own
    if ([name isEqual:@"tab.sleep"]) return Outcomes(name, tabs, ^(RTThing *thing, void (^said)(NSString *)) {
        if (!thing.tab || thing.tab.asleep) return said(@"already asleep");
        if (thing.tab.active) return said(@"awake, because it's showing");
        said(RTSleepTab(thing.tab) ? @"asleep" : @"awake, because Radian keeps pages that are in use");
    }, finish);
    if ([name isEqual:@"tab.wake"]) return Outcomes(name, tabs, ^(RTThing *thing, void (^said)(NSString *)) {
        if (thing.tab && !thing.tab.asleep) return said(@"already awake");
        NSString *shown = nil;
        for (RTRadianTab *tab in thing.window.tabs) if (tab.active) shown = tab.identifier;
        void (^awake)(void) = ^{ RTWaitUntil(^{ return (BOOL)(Thing(thing.identifier).tab && !Thing(thing.identifier).tab.asleep && RTTargetOfTab(Thing(thing.identifier).tab)); }, ^(BOOL worked) { said(worked ? @"awake" : @"still asleep"); }); };
        if (thing.tab.bridge && RTWakeTab(thing.tab, thing.window)) return awake();
        // It has no page yet, so it has to be shown for a moment.
        Show(thing, ^(NSString *problem, NSString *message) {
            if (problem) return said(message);
            RTThing *before = shown ? Thing(shown) : nil;
            if (before) RTShowTab(before.tab);
            awake();
        });
    }, finish);

    RTSavedItem *item = Saved(window, group);
    void (^groupDone)(NSString *, NSString *) = ^(NSString *problem, NSString *message) { finish(GroupResult(name, Saved(window, group) ?: item, @[]), problem, message); };
    if ([name isEqual:@"group.update"]) {
        void (^toggle)(void) = ^{ op[@"collapsed"] ? Toggle(window, group, [op[@"collapsed"] boolValue], groupDone) : groupDone(nil, nil); };
        if (!RTText(op[@"name"])) return toggle();
        return Rename(window, group, op[@"name"], ^(NSString *problem, NSString *message) { problem ? groupDone(problem, message) : toggle(); });
    }
    if ([name isEqual:@"group.move"]) {
        NSInteger space = SpaceIn(op, window);
        if (space >= 0 && space != item.space) {
            NSMutableArray<RTSpace *> *others = [window.spaces mutableCopy];
            [others removeObjectAtIndex:[[others valueForKey:@"number"] indexOfObject:@(item.space)]];
            NSUInteger index = [[others valueForKey:@"number"] indexOfObject:@(space)];
            return Change(window, group, item.space, @"that folder", ^(NSView *row) { return RTPickFromListForFolder(row, @"Move to", [others valueForKey:@"name"], index); }, ^{ return (BOOL)(Saved(window, group).space == space); }, groupDone);
        }
        if (!op[@"parent"]) return groupDone(nil, nil);
        if (!parent && RTAgentsApart()) parent = RTAgentFolder(window, item.space);
        if (item.folder == parent || [item.folder isEqual:parent]) return groupDone(nil, nil);
        for (RTSavedItem *above = Saved(window, parent); above; above = Saved(window, above.folder)) if ([above.identifier isEqual:group]) return groupDone(@"bad_request", @"A folder can't go inside itself.");
        return Nest(window, group, parent, ^(NSString *made, NSString *problem, NSString *message) { finish(GroupResult(name, Saved(window, made) ?: item, @[]), problem, message); });
    }
    NSMutableArray<NSString *> *within = [NSMutableArray arrayWithObject:group];
    NSMutableArray<NSString *> *open = [NSMutableArray array];
    for (NSUInteger index = 0; index < within.count; index++) for (RTSavedItem *each in Inside(window.saved, within[index], item.space)) if (each.isFolder) [within addObject:each.identifier];
    for (RTRadianTab *tab in RTTabsForAgents(window)) if (tab.saved && [within containsObject:Saved(window, tab.saved).folder ?: @""]) [open addObject:tab.identifier];
    // Radian keeps saved tabs when they're closed, so closing a folder closes its pages.
    if ([name isEqual:@"group.close"]) return EachUntilProblem(open, ^(NSString *tab, Done next) { Close(Thing(tab), next); }, groupDone);
    NSString *pick = [name isEqual:@"group.ungroup"] ? @"Delete folder and keep tabs" : @"Delete folder and remove tabs";
    Change(window, group, item.space, @"that folder", ^(NSView *row) { return RTPickForFolder(row, pick); }, ^{ return (BOOL)!Saved(window, group); }, groupDone);
}

/// The rows of the tabs and folders these operations were about, as they are now.
static void Collect(NSArray *items, NSString *group, NSSet *wanted, NSMutableArray *tabs, NSMutableArray *groups) {
    for (NSDictionary *item in items) {
        BOOL folder = [item[@"type"] isEqual:@"group"];
        if ([wanted containsObject:item[@"id"]]) {
            NSMutableDictionary *row = [item mutableCopy];
            [row removeObjectsForKeys:@[ @"type", @"items" ]];
            row[folder ? @"parent" : @"group"] = group ?: NSNull.null;
            [folder ? groups : tabs addObject:row];
        }
        if (folder) Collect(item[@"items"], item[@"id"], wanted, tabs, groups);
    }
}

static BOOL sApplying;

static void Apply(NSArray *ops, RTReply reply) {
    if (sApplying) {
        // Two programs at once would press each other's buttons.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ Apply(ops, reply); });
        return;
    }
    NSMutableArray<NSDictionary *> *results = [NSMutableArray array];
    void (^end)(NSString *, NSString *) = ^(NSString *problem, NSString *message) {
        sApplying = NO;
        RTHideFolderPanels(NO);
        NSMutableSet *wanted = [NSMutableSet set];
        for (NSDictionary *result in results) {
            [wanted addObjectsFromArray:result[@"tabs"] ?: @[]];
            if (RTText(result[@"group"])) [wanted addObject:result[@"group"]];
        }
        NSMutableArray *tabs = [NSMutableArray array], *groups = [NSMutableArray array];
        for (NSDictionary *window in Workspace(nil)[@"windows"]) for (NSDictionary *space in window[@"spaces"]) for (NSString *section in @[ @"topApps", @"pinned", @"tabs" ]) Collect(space[section], nil, wanted, tabs, groups);
        NSMutableDictionary *answer = [@{ @"ok" : RTFlag(!problem), @"applied" : @(results.count), @"tabs" : tabs, @"groups" : groups, @"results" : results } mutableCopy];
        if (problem) answer[@"error"] = @{ @"code" : problem, @"message" : message };
        reply(answer, nil, nil);
    };
    @try {
        [ops enumerateObjectsUsingBlock:^(NSDictionary *op, NSUInteger index, BOOL *stop) { Check(op, index); }];
    } @catch (NSException *bad) {
        return end(bad.name, bad.reason);
    }
    sApplying = YES;
    RTHideFolderPanels(YES);
    EachUntilProblem(ops, ^(NSDictionary *op, Done next) {
        @try {
            Do(op, results, ^(NSDictionary *result, NSString *problem, NSString *message) {
                if (!problem) [results addObject:result];
                next(problem, message);
            });
        } @catch (NSException *bad) {
            next(bad.reason ? bad.name : kFailed, bad.reason ?: @"Radian couldn't do that.");
        }
    }, end);
}

void RTFileAgentTabs(NSArray<NSString *> *tabs, RTBrowserWindow *window, BOOL collapsed, void (^done)(BOOL worked)) {
    if (sApplying) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ RTFileAgentTabs(tabs, window, collapsed, done); });
        return;
    }
    // Some may have closed since.
    tabs = [tabs filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSString *tab, id bindings) { return Thing(tab) != nil; }]];
    window = RTWindowWithIdentifier(window.identifier);
    if (!tabs.count || !window) return done(NO);
    sApplying = YES;
    RTHideFolderPanels(YES);
    FileForAgents(tabs, window, collapsed, ^(NSString *problem, NSString *message) {
        sApplying = NO;
        RTHideFolderPanels(NO);
        done(!problem);
    });
}

BOOL RTForgetSaved(NSString *saved, RTBrowserWindow *window) {
    NSView *row = sApplying ? nil : [window rowOf:saved];
    return row && RTPickForTab(row, @"Remove from Saved Tabs");
}

void RTDeleteFolder(NSString *folder, RTBrowserWindow *window) {
    NSView *row = sApplying || RTFolderPanelClosing() ? nil : [window rowOf:folder];
    if (!row) return;
    RTHideFolderPanels(YES);
    RTPickForFolder(row, @"Delete folder and remove tabs");
    RTHideFolderPanels(NO);
}

void RTAddLayoutMethods(void) {
    NSDictionary *flag = @{ @"type" : @"boolean" };
    RTAddMethod(@"workspace", @"tabs", @"Lists every window with its spaces, pinned tabs, saved tabs, folders and other tabs.", NO, RTSchema(@[], @{ @"usage" : flag }), ^(NSDictionary *parameters, RTReply reply) {
        if (![parameters[@"usage"] isEqual:@YES]) return reply(Workspace(nil), nil, nil);
        Usage(^(NSDictionary *usage) { reply(Workspace(usage), nil, nil); });
    });
    RTAddMethod(@"profiles.list", @"windows", @"Lists Radian's spaces.", NO, nil, ^(NSDictionary *parameters, RTReply reply) {
        NSMutableArray *spaces = [NSMutableArray array];
        for (RTSpace *space in RTNormalWindows().firstObject.spaces) [spaces addObject:@{ @"id" : Profile(space.number), @"name" : space.name }];
        reply(spaces, nil, nil);
    });
    RTAddMethod(@"apply", @"tabs", @"Changes tabs and folders, with a list of operations done in order.", YES, RTSchema(@[ @"ops" ], @{ @"ops" : @{ @"type" : @"array", @"items" : @{ @"type" : @"object" } } }), ^(NSDictionary *parameters, RTReply reply) {
        NSArray *ops = parameters[@"ops"];
        if (![ops isKindOfClass:NSArray.class] || !ops.count) return reply(nil, @"bad_request", @"ops must be a list of operations");
        Apply(ops, reply);
    });
}
