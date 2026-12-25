// Dev builds only. Opens Settings, presses controls by name, then writes the view tree to a file.
//   RT_DUMP   output file
//   RT_LIGHT  set for light mode
//   RT_STEPS  names to press in order, separated by "|". key:up and key:down press an arrow key.
//             window:close closes Settings, which then opens again. appearance switches light and dark.
#import "Core/RT.h"

static NSString *Color(CGColorRef color) {
    NSColor *c = color ? [[NSColor colorWithCGColor:color] colorUsingColorSpace:NSColorSpace.sRGBColorSpace] : nil;
    if (!c) return @"-";
    return [NSString stringWithFormat:@"rgba(%.0f,%.0f,%.0f,%.3f)", c.redComponent * 255, c.greenComponent * 255, c.blueComponent * 255, c.alphaComponent];
}

static void DumpLayer(CALayer *layer, int depth, NSMutableString *out) {
    [out appendFormat:@"%*s<%@ %@ bg=%@ radius=%.1f border=%.2f %@ opacity=%.2f%@", depth * 2, "", layer.class, NSStringFromRect(layer.frame),
        Color(layer.backgroundColor), layer.cornerRadius, layer.borderWidth, Color(layer.borderColor), layer.opacity, layer.hidden ? @" hidden" : @""];
    if ([layer isKindOfClass:CAShapeLayer.class]) {
        CAShapeLayer *shape = (CAShapeLayer *)layer;
        [out appendFormat:@" fill=%@ stroke=%@ width=%.2f", Color(shape.fillColor), Color(shape.strokeColor), shape.lineWidth];
    }
    if ([layer isKindOfClass:CAGradientLayer.class])
        for (id color in ((CAGradientLayer *)layer).colors) [out appendFormat:@" %@", Color((__bridge CGColorRef)color)];
    if (layer.compositingFilter) [out appendFormat:@" filter=%@", layer.compositingFilter];
    [out appendString:@">\n"];
    for (CALayer *sub in layer.sublayers)
        if (![sub.delegate isKindOfClass:NSView.class]) DumpLayer(sub, depth + 1, out);
}

static void DumpView(NSView *view, int depth, NSMutableString *out) {
    NSString *name = NSStringFromClass(view.class);
    if ([name containsString:@"Pocket"] || [name containsString:@"PreviewStage"] || [name containsString:@"SettingsCardView"]) return;
    [out appendFormat:@"%*s%@ %@%@", depth * 2, "", name, NSStringFromRect(view.frame), view.hidden ? @" hidden" : @""];
    if ([view isKindOfClass:NSTextField.class]) {
        NSTextField *text = (NSTextField *)view;
        __block NSString *color;
        [view.effectiveAppearance performAsCurrentDrawingAppearance:^{ color = Color(text.textColor.CGColor); }];
        [out appendFormat:@" '%@' %@ %g %@", text.stringValue, text.font.fontName, text.font.pointSize, color];
    }
    if ([view isKindOfClass:NSSwitch.class]) [out appendFormat:@" size=%ld state=%ld", (long)((NSSwitch *)view).controlSize, (long)((NSSwitch *)view).state];
    [out appendString:@"\n"];
    if (view.layer) DumpLayer(view.layer, depth + 1, out);
    for (NSView *sub in view.subviews) DumpView(sub, depth + 1, out);
}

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

static NSMutableString *problems;  // Radian swallows output, so these go in the file

static void Finish(NSString *path) {
    RTLaunchSucceeded();  // dev/run kills the app next, which would count as a failed launch
    NSMutableString *out = [problems mutableCopy];
    for (NSWindow *window in NSApp.windows)
        if (window.visible) [out appendFormat:@"WINDOW %ld %@ '%@' %@\n", window.windowNumber, window.class, window.title, NSStringFromRect(window.frame)];
    for (NSWindow *window in NSApp.windows) if (window.visible) {
        [out appendFormat:@"\nTREE %@ '%@'\n", window.class, window.title];
        DumpView(window.contentView, 0, out);
    }
    [out writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
}

__attribute__((constructor)) static void Inspect(void) {
    // Enough rows to scroll.
    for (int i = 1; getenv("RT_FILL") && i <= 16; i++)
        RTRegister(^(RTTweak *tweak) { tweak.key = tweak.title = [NSString stringWithFormat:@"Filler %d", i]; tweak.section = @"Filler"; });
    const char *file = getenv("RT_DUMP"), *steps = getenv("RT_STEPS");
    if (!file) return;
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
        wait = [names.firstObject hasPrefix:@"film:"] ? 5 : 2;
        [names removeObjectAtIndex:0];
    }];
}
