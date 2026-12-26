#import "Agents.h"
#import "Methods.h"
#import "Tabs.h"
#import "StdPatch/StdPatch.h"
#import "RadianTweaks-Swift.h"

// The command reads history and pinned tabs from files. These put them where it looks. The radian command asks for them
// first, so they're up to date.

static NSString *File(NSString *name) { return [RTSupport(@"cli") stringByAppendingPathComponent:name]; }

/// Gives a file another name in our folder, so that it's the same file and always up to date.
static void Link(NSString *from, NSString *to) {
    NSFileManager *files = NSFileManager.defaultManager;
    NSDictionary *one = [files attributesOfItemAtPath:from error:nil], *other = [files attributesOfItemAtPath:to error:nil];
    if (one && [one[NSFileSystemFileNumber] isEqual:other[NSFileSystemFileNumber]]) return;
    if (other) [files removeItemAtPath:to error:nil];
    if (one) [files linkItemAtPath:from toPath:to error:nil];
}

static void LinkHistory(void) {
    RTBrowserWindow *window = RTNormalWindows().firstObject;
    NSString *data = [window.folder.path stringByAppendingPathComponent:@"RadianKit"];
    NSMutableSet<NSString *> *gone = [NSMutableSet setWithArray:[NSFileManager.defaultManager contentsOfDirectoryAtPath:File(@"Chromium") error:nil] ?: @[]];
    [gone removeObject:@"RadianControl.json"];
    for (RTSpace *space in data ? window.spaces : @[]) {
        BOOL first = [space.data isEqual:@"default"];
        NSString *from = [data stringByAppendingPathComponent:first ? @"Default" : [@"Profile_" stringByAppendingString:space.data]];
        NSString *name = first ? @"Default" : [@"Profile " stringByAppendingString:space.data], *to = [File(@"Chromium") stringByAppendingPathComponent:name];
        [gone removeObject:name];
        [NSFileManager.defaultManager createDirectoryAtPath:to withIntermediateDirectories:YES attributes:@{ NSFilePosixPermissions : @0700 } error:nil];
        for (NSString *file in @[ @"History", @"History-journal" ]) Link([from stringByAppendingPathComponent:file], [to stringByAppendingPathComponent:file]);
    }
    // A deleted space takes its history with it.
    for (NSString *name in gone) [NSFileManager.defaultManager removeItemAtPath:[File(@"Chromium") stringByAppendingPathComponent:name] error:nil];
}

void RTRemoveFiles(void) {
    for (NSString *name in @[ @"Chromium", @"session.json" ]) [NSFileManager.defaultManager removeItemAtPath:File(name) error:nil];
}

/// The spaces with their pinned and saved tabs, as the radian command reads them.
static BOOL WritePinned(void) {
    RTBrowserWindow *window = RTNormalWindows().firstObject;
    if (!window) return NO;
    NSMutableDictionary *profiles = [NSMutableDictionary dictionary], *parked = [NSMutableDictionary dictionary];
    NSMutableArray *order = [NSMutableArray array], *tabs = [NSMutableArray array], *groups = [NSMutableArray array];
    for (RTSpace *space in window.spaces) {
        NSString *profile = @(space.number).stringValue;
        [order addObject:profile];
        profiles[profile] = @{ @"name" : space.name, @"dataId" : space.data };
        parked[profile] = @{ @"tabs" : [NSMutableArray array], @"groups" : [NSMutableArray array] };
    }
    NSMutableDictionary<NSString *, NSMutableArray *> *inside = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString *, RTRadianTab *> *open = [NSMutableDictionary dictionary];
    for (RTRadianTab *tab in window.tabs) {
        if (tab.saved) open[tab.saved] = tab;
        else if (tab.pinned) [tabs addObject:@{ @"id" : tab.identifier, @"profileId" : @(tab.space).stringValue, @"url" : tab.url, @"title" : tab.title, @"pin" : @{ @"as" : @"tile" } }];
    }
    for (RTSavedItem *item in window.saved) {
        NSString *profile = @(item.space).stringValue;
        if (item.isFolder) {
            NSMutableArray *held = inside[item.identifier] = inside[item.identifier] ?: [NSMutableArray array];
            [groups addObject:@{ @"id" : item.identifier, @"name" : item.title, @"pinned" : @YES, @"parentId" : item.folder ?: NSNull.null, @"tabIds" : held }];
            [parked[profile][@"groups"] addObject:@{ @"id" : item.identifier, @"name" : item.title }];
            continue;
        }
        RTRadianTab *tab = open[item.identifier];
        NSMutableDictionary *row = [@{ @"id" : tab.identifier ?: item.identifier, @"profileId" : profile, @"url" : tab.url ?: item.url, @"pinnedUrl" : item.url, @"title" : tab.title ?: item.title, @"pin" : @{ @"as" : @"row" } } mutableCopy];
        if (tab) {
            [tabs addObject:row];
            if (item.folder) [inside[item.folder] = inside[item.folder] ?: [NSMutableArray array] addObject:tab.identifier];
        } else {
            row[@"groupId"] = item.folder;
            [parked[profile][@"tabs"] addObject:row];
        }
    }
    NSDictionary *session = @{ @"version" : @2, @"profiles" : profiles, @"profileOrder" : order, @"windows" : @[ @{ @"id" : window.identifier, @"kind" : @"main", @"tabIds" : [tabs valueForKey:@"id"] } ],
        @"tabs" : tabs, @"groups" : groups, @"parkedPins" : parked };
    NSData *json = [NSJSONSerialization dataWithJSONObject:session options:0 error:nil];
    return [NSFileManager.defaultManager createFileAtPath:File(@"session.json") contents:json attributes:@{ NSFilePosixPermissions : @0600 }];
}

void RTAddFileMethods(void) {
    RTAddMethod(@"files.update", @"control", @"Brings the files that history and pinned read up to date.", NO, nil, ^(NSDictionary *parameters, RTReply reply) {
        if (RTAgentsApart()) return reply(nil, @"agents_apart", @"Agents are kept to their own tabs, so history and pinned tabs are off limits.");
        LinkHistory();
        WritePinned() ? reply(@YES, nil, nil) : reply(nil, @"no_window", @"Radian has no window open.");
    });
}
