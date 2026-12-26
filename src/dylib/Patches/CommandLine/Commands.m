#import "Agents.h"
#import "Methods.h"
#import "Commands.h"
#import "Tabs.h"
#import "StdPatch/Sidebar.h"
#import "StdPatch/StdPatch.h"
#import "RadianTweaks-Swift.h"

// Radian's own commands are the ones in its menus, so what's listed and run is always what this Radian has.

@interface RTCommand : NSObject
@property NSString *identifier, *variant, *scope;
@property NSMenuItem *item;
@end
@implementation RTCommand
@end

/// "Collapse All Folders" becomes collapseAllFolders. What switches something has one id for both ways.
static NSString *Identifier(NSString *title) {
    NSMutableArray<NSString *> *words = [NSMutableArray array];
    title = [title stringByReplacingOccurrencesOfString:@"’" withString:@""];
    for (NSString *word in [title componentsSeparatedByCharactersInSet:NSCharacterSet.alphanumericCharacterSet.invertedSet]) if (word.length) [words addObject:word];
    if (words.count > 1 && [@[ @"Show", @"Hide", @"Pin", @"Unpin", @"Enter", @"Exit" ] containsObject:words[0]]) {
        BOOL pin = [words[0] hasSuffix:@"in"];
        [words replaceObjectAtIndex:0 withObject:@"toggle"];
        if (pin) words = [@[ @"toggle", @"Pin" ] mutableCopy];
    }
    if ([title isEqual:@"Save Tab"] || [title hasSuffix:@"Saved Tabs"]) return @"toggleSavedTab";
    NSMutableString *identifier = [words.firstObject.lowercaseString mutableCopy];
    for (NSString *word in [words subarrayWithRange:NSMakeRange(1, MAX(1, words.count) - 1)]) [identifier appendFormat:@"%@%@", [word substringToIndex:1].uppercaseString, [word substringFromIndex:1]];
    return identifier ?: @"";
}

/// SwiftUI only fills in a menu when it's about to open.
static NSMenu *Menu(NSString *title) {
    NSMenu *menu = [NSApp.mainMenu itemWithTitle:title].submenu;
    if ([menu.delegate respondsToSelector:@selector(menuNeedsUpdate:)]) [menu.delegate menuNeedsUpdate:menu];
    return menu;
}

static NSArray<RTCommand *> *Commands(void) {
    // Editing goes to whatever has the keyboard, and the others are for people to decide about.
    NSArray *left = @[ @"Cut", @"Copy", @"Paste", @"Paste and Match Style", @"Delete", @"Select All", @"Quit Radian", @"Reset Radian…", @"Hide Radian", @"Hide Others", @"Show All" ];
    NSMutableArray<RTCommand *> *commands = [NSMutableArray array];
    NSMutableDictionary<NSString *, RTCommand *> *found = [NSMutableDictionary dictionary];
    for (NSString *title in @[ @"File", @"Edit", @"View", @"History", @"Tabs", @"Spaces", @"Extensions", @"Window", @"Radian", @"Help" ]) {
        for (NSMenuItem *item in Menu(title).itemArray) {
            // Items that are off have no action. Those from macOS have another one.
            if (item.separatorItem || item.submenu || (item.action && item.action != NSSelectorFromString(@"menuAction:")) || [left containsObject:item.title]) continue;
            RTCommand *command = [RTCommand new];
            command.item = item;
            command.scope = [@[ @"Radian", @"Help", @"Window", @"Extensions" ] containsObject:title] ? @"app" : @"window";
            command.identifier = Identifier(item.title);
            if ([title isEqual:@"Spaces"]) {
                command.identifier = @"switchSpace";
                command.variant = item.title;
            } else if ([item.title isEqual:@"Select Last Tab"] || ([item.title hasPrefix:@"Select Tab "] && [item.title substringFromIndex:11].integerValue)) {
                command.identifier = @"selectTab";
                command.variant = [item.title hasSuffix:@"Last Tab"] ? @"last" : [item.title substringFromIndex:11];
            }
            NSString *whole = [NSString stringWithFormat:@"%@:%@", command.identifier, command.variant ?: @""];
            // Some are there twice, for another shortcut.
            if (found[whole]) {
                if (!found[whole].item.enabled) found[whole].item = item;
                continue;
            }
            found[whole] = command;
            [commands addObject:command];
        }
    }
    return commands;
}

static BOOL Press(NSMenuItem *item) {
    if (!item.enabled || !item.action || !item.menu) return NO;
    [item.menu performActionForItemAtIndex:[item.menu indexOfItem:item]];
    return YES;
}

/// The menus are about the window that has the keyboard in Radian, even while another app is in front.
static void Aim(RTBrowserWindow *window, void (^then)(void)) {
    if (!window || NSApp.mainWindow == window.window) return then();
    [window.window makeMainWindow];
    [window.window makeKeyWindow];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 100 * NSEC_PER_MSEC), dispatch_get_main_queue(), then);
}

void RTRunMenuItem(NSString *menu, NSString *title, RTBrowserWindow *window, void (^done)(BOOL ran)) {
    Aim(window, ^{ done(Press([Menu(menu) itemWithTitle:title])); });
}

static NSArray *Catalog(void) {
    NSMutableArray *catalog = [NSMutableArray array];
    NSMutableDictionary<NSString *, NSMutableArray *> *variants = [NSMutableDictionary dictionary];
    for (RTCommand *command in Commands()) {
        if (variants[command.identifier]) {
            [variants[command.identifier] addObject:command.variant];
            continue;
        }
        if (command.variant) variants[command.identifier] = [NSMutableArray arrayWithObject:command.variant];
        NSString *title = [command.identifier isEqual:@"selectTab"] ? @"Select Tab" : [command.identifier isEqual:@"switchSpace"] ? @"Switch Space" : command.item.title;
        [catalog addObject:@{ @"id" : command.identifier, @"title" : title, @"scope" : command.scope, @"variants" : variants[command.identifier] ?: NSNull.null }];
    }
    return catalog;
}

static void Run(NSDictionary *parameters, RTReply reply) {
    NSString *name = RTText(parameters[@"command"]), *variant = RTText(parameters[@"arg"]);
    if (!name) return reply(nil, @"bad_request", @"command must be a command's id");
    // They're about the tab that's showing, or about Radian.
    if (RTAgentsApart()) return reply(nil, @"agents_apart", @"Agents are kept to their own tabs, so Radian's menus are off limits. radian tabs and radian groups work on those.");
    RTBrowserWindow *window = nil;
    NSString *asked = [parameters[@"tab"] description], *place = [parameters[@"window"] description];
    RTRadianTab *tab = asked ? RTTabWithIdentifier(asked, &window) : nil;
    if (asked && !tab) return reply(nil, @"no_tab", [NSString stringWithFormat:@"Radian has no tab %@.", asked]);
    if (place) window = RTWindowWithIdentifier(place);
    if (place && !window) return reply(nil, @"no_window", [NSString stringWithFormat:@"Radian has no window %@.", place]);
    if (tab && !tab.active) {
        // The sidebar can do these to a tab that isn't showing.
        NSDictionary *picks = @{ @"togglePin" : tab.pinned ? @"Unpin" : @"Pin", @"toggleSavedTab" : tab.saved ? @"Remove from Saved Tabs" : @"Save Tab", @"duplicateTab" : @"Duplicate", @"closeTab" : @"Close", @"reloadPage" : @"Reload" };
        NSView *row = picks[name] ? [window rowOf:tab.saved ?: [tab.identifier substringFromIndex:4]] : nil;
        if (row && RTPickForTab(row, picks[name])) return reply(@YES, nil, nil);
    }
    // Never a private window, even when that's the one in front.
    NSArray<RTBrowserWindow *> *windows = RTNormalWindows();
    if (!window && ![[windows valueForKey:@"window"] containsObject:NSApp.mainWindow]) window = windows.firstObject;
    Aim(window, ^{
        if (tab && !tab.active && !RTShowTab(tab)) return reply(nil, @"asleep", @"That tab isn't loaded. Wake it first.");
        void (^run)(void) = ^{
            RTCommand *found = nil;
            BOOL known = NO;
            for (RTCommand *command in Commands()) {
                if ([command.identifier caseInsensitiveCompare:name] != NSOrderedSame) continue;
                known = YES;
                if (!command.variant || (variant && [command.variant caseInsensitiveCompare:variant] == NSOrderedSame)) found = command;
            }
            if (!windows.count && [found.scope isEqual:@"window"] && ![name hasPrefix:@"new"]) return reply(nil, @"no_window", @"Radian has no window open.");
            if (!known) return reply(nil, @"unknown_command", [NSString stringWithFormat:@"Radian has no command %@.", name]);
            if (!found) return reply(nil, @"bad_request", [NSString stringWithFormat:variant ? @"%@ can't take %@." : @"%@ needs one of its variants.", name, variant]);
            if (variant && !found.variant) return reply(nil, @"bad_request", [NSString stringWithFormat:@"%@ takes nothing after it.", name]);
            if (!Press(found.item)) return reply(nil, @"unavailable", [NSString stringWithFormat:@"Radian can't do %@ right now.", name]);
            reply(@YES, nil, nil);
        };
        if (!tab || tab.active) return run();
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 100 * NSEC_PER_MSEC), dispatch_get_main_queue(), run);
    });
}

void RTAddCommandMethods(void) {
    NSDictionary *text = @{ @"type" : @"string" };
    RTAddMethod(@"commands", @"commands", @"Lists the commands in Radian's menus.", NO, nil, ^(NSDictionary *parameters, RTReply reply) { reply(Catalog(), nil, nil); });
    RTAddMethod(@"run", @"commands", @"Does one of Radian's commands.", YES, RTSchema(@[ @"command" ], @{ @"command" : text, @"arg" : text, @"window" : text, @"tab" : text }), ^(NSDictionary *parameters, RTReply reply) { Run(parameters, reply); });
}
