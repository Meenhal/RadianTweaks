// Only for scripts/inspect. Opens Settings, presses controls by name, then writes the view tree to a file.
//   RT_DUMP   output file
//   RT_LIGHT  set for light mode
//   RT_MODIFIED  shows the warning that Radian is modified, which the test copy never does by itself
//   RT_STEPS  names to press in order, separated by "|". key:up and key:down press an arrow key.
//             click:<x>,<y> clicks in the browser window. open:<url> opens a page. window:close closes Settings, which then opens again. appearance switches light and dark.
#import "DevTools/DevTools.h"
#import "SafeMode/SafeMode.h"
#import "StdPatch/Environment.h"

static NSString *TextIn(NSView *view) {
    for (NSView *sub in view.subviews)
        if ([sub isKindOfClass:NSTextField.class] && !sub.hidden && [(NSTextField *)sub stringValue].length) return [(NSTextField *)sub stringValue];
    return view.accessibilityLabel;
}

static BOOL Press(NSView *view, NSString *name) {
    if ([view isKindOfClass:NSSwitch.class]) return [view.accessibilityLabel isEqualToString:name] && ([(NSSwitch *)view performClick:nil], YES);
    for (NSView *sub in view.subviews.reverseObjectEnumerator) if (!sub.hidden && Press(sub, name)) return YES;
    if (![TextIn(view) isEqualToString:name]) return NO;
    return [view accessibilityPerformPress];
}

static NSWindow *Settings(void) {
    for (NSWindow *window in NSApp.windows)
        if (window.visible && [NSStringFromClass(window.class) containsString:@"SettingsWindow"]) return window;
    return nil;
}

// The state of every moving layer on each of the next 40 frames: "film:<name>" presses a row, then records.
static void Film(NSView *root, NSMutableString *out) {
    __block int frame = 0;
    [NSTimer scheduledTimerWithTimeInterval:1 / 60.0 repeats:YES block:^(NSTimer *timer) {
        if (frame++ == 40) return [timer invalidate];
        [out appendFormat:@"FILM %02d", frame];
        void (^__block visit)(NSView *);
        void (^__block __weak weak)(NSView *);
        weak = visit = ^(NSView *view) {
            NSString *name = NSStringFromClass(view.class);
            for (NSString *moving in @[ @"SidebarSelector", @"SettingsPageView", @"SettingsSectionView", @"SettingsCrumbView" ]) {
                CALayer *layer = view.layer.presentationLayer;
                if ([name hasSuffix:moving] && !view.hiddenOrHasHiddenAncestor)
                    [out appendFormat:@" %@(%.0f,%.0f a%.2f)", [moving substringFromIndex:[moving hasPrefix:@"Settings"] ? 8 : 0], layer.frame.origin.x, layer.frame.origin.y, layer.opacity];
            }
            for (NSView *sub in view.subviews) weak(sub);
        };
        visit(root);
        [out appendString:@"\n"];
    }];
}

static void Scroll(NSView *view, CGFloat y) {
    if ([view isKindOfClass:NSClipView.class] && view.window && NSWidth(view.frame) > 300) {
        [(NSClipView *)view scrollToPoint:NSMakePoint(0, y)];
        [(NSScrollView *)view.superview reflectScrolledClipView:(NSClipView *)view];
    }
    for (NSView *sub in view.subviews) Scroll(sub, y);
}

/// "x,y" from the top left of the browser window.
static void Click(NSString *place) {
    NSPoint point = NSPointFromString([NSString stringWithFormat:@"{%@}", place]);
    for (NSWindow *window in NSApp.windows) {
        if (!window.visible || ![NSStringFromClass(window.class) containsString:@"SwitchTrackingWindow"]) continue;
        point.y = NSHeight(window.frame) - point.y;
        for (NSNumber *type in @[ @(NSEventTypeLeftMouseDown), @(NSEventTypeLeftMouseUp) ])
            [NSApp postEvent:[NSEvent mouseEventWithType:type.unsignedIntegerValue location:point modifierFlags:0 timestamp:NSProcessInfo.processInfo.systemUptime
                windowNumber:window.windowNumber context:nil eventNumber:0 clickCount:1 pressure:1] atStart:NO];
        return;
    }
}

static NSMutableString *problems;  // Radian swallows output, so these go in the file

static void Finish(NSString *path) {
    RTLaunchSurvived();  // dev/run kills the app next, which would count as a failed launch
    NSMutableString *out = [problems mutableCopy];
    for (NSWindow *window in NSApp.windows)
        if (window.visible) [out appendFormat:@"WINDOW %ld %@ '%@' %@\n", window.windowNumber, window.class, window.title, NSStringFromRect(window.frame)];
    [out appendString:RTViewTree()];
    [out writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
}

__attribute__((constructor)) static void Inspect(void) {
    const char *file = getenv("RT_DUMP"), *steps = getenv("RT_STEPS");
    if (!file) return;
    if (getenv("RT_MODIFIED")) RTChangeEnvironment(RTRadianShowsModified, ^(void *modified) { *(bool *)modified = true; });
    NSString *path = @(file);
    problems = [NSMutableString string];
    NSMutableArray *names = [NSMutableArray array];
    if (steps && *steps) [names addObjectsFromArray:[@(steps) componentsSeparatedByString:@"|"]];
    __block int tick = 0, wait = -1;
    [NSTimer scheduledTimerWithTimeInterval:0.25 repeats:YES block:^(NSTimer *timer) {
        NSWindow *window = Settings();
        if (!window) {
            if (tick++ % 4 == 0)
                for (NSMenuItem *top in NSApp.mainMenu.itemArray)
                    for (NSMenuItem *item in top.submenu.itemArray)
                        if ([item.keyEquivalent isEqual:@","]) [NSApp sendAction:item.action to:item.target from:item];
            return;
        }
        if (wait < 0) {
            NSApp.appearance = [NSAppearance appearanceNamed:getenv("RT_LIGHT") ? NSAppearanceNameAqua : NSAppearanceNameDarkAqua];
            for (NSWindow *each in NSApp.windows) if (each.appearance) each.appearance = NSApp.appearance;
            wait = 4;
        }
        NSString *shot = [path stringByAppendingString:@".shot"];  // dev/run takes the picture, then deletes this
        if (wait-- > 0 || [NSFileManager.defaultManager fileExistsAtPath:shot]) return;
        if (!names.count) return [timer invalidate], Finish(path);
        if ([names.firstObject hasPrefix:@"shot:"])
            [[NSString stringWithFormat:@"%ld %@\n", window.windowNumber, [names.firstObject substringFromIndex:5]] writeToFile:shot atomically:YES encoding:NSUTF8StringEncoding error:nil];
        else if ([names.firstObject isEqual:@"window:close"]) [window close];
        else if ([names.firstObject hasPrefix:@"click:"]) Click([names.firstObject substringFromIndex:6]);
        else if ([names.firstObject hasPrefix:@"open:"])
            [NSApp.delegate application:NSApp openURLs:@[ [NSURL URLWithString:[names.firstObject substringFromIndex:5]] ]];
        else if ([names.firstObject hasPrefix:@"scroll:"]) Scroll(window.contentView, [[names.firstObject substringFromIndex:7] doubleValue]);
        else if ([names.firstObject hasPrefix:@"film:"]) {
            Press(window.contentView, [names.firstObject substringFromIndex:5]);
            Film(window.contentView, problems);
        } else if ([names.firstObject isEqual:@"appearance"]) {
            BOOL dark = [NSApp.appearance.name isEqual:NSAppearanceNameDarkAqua];
            NSApp.appearance = [NSAppearance appearanceNamed:dark ? NSAppearanceNameAqua : NSAppearanceNameDarkAqua];
            for (NSWindow *each in NSApp.windows) if (each.appearance) each.appearance = NSApp.appearance;
        } else if ([names.firstObject hasPrefix:@"key:"]) {
            unichar key = [names.firstObject isEqual:@"key:up"] ? NSUpArrowFunctionKey : NSDownArrowFunctionKey;
            NSString *text = [NSString stringWithCharacters:&key length:1];
            [window sendEvent:[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:NSEventModifierFlagFunction | NSEventModifierFlagNumericPad
                timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:window.windowNumber context:nil characters:text charactersIgnoringModifiers:text
                isARepeat:NO keyCode:key == NSUpArrowFunctionKey ? 126 : 125]];
        } else if (!Press(window.contentView, names.firstObject)) [problems appendFormat:@"RT: nothing called %@\n", names.firstObject];
        wait = [names.firstObject hasPrefix:@"open:"] ? 12 : [names.firstObject hasPrefix:@"film:"] ? 5 : 2;
        [names removeObjectAtIndex:0];
    }];
}
