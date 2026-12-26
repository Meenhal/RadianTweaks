#import "DevTools/DevTools.h"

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
    if ([name containsString:@"Pocket"] || [name containsString:@"PreviewStage"]) return;
    [out appendFormat:@"%*s%@ %@%@", depth * 2, "", name, NSStringFromRect(view.frame), view.hidden ? @" hidden" : @""];
    if (view.accessibilityLabel.length) [out appendFormat:@" label='%@'", view.accessibilityLabel];
    if (view.toolTip) [out appendFormat:@" tip='%@'", view.toolTip];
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

NSString *RTViewTree(void) {
    NSMutableString *out = [NSMutableString string];
    for (NSWindow *window in NSApp.windows) if (window.visible) {
        [out appendFormat:@"\nTREE %@ '%@'\n", window.class, window.title];
        DumpView(window.contentView, 0, out);
    }
    return out;
}

@interface RTDevTools : NSObject
@end

@implementation RTDevTools
+ (void)copyViewTree {
    [NSPasteboard.generalPasteboard clearContents];
    [NSPasteboard.generalPasteboard setString:RTViewTree() forType:NSPasteboardTypeString];
}
@end

void RTInstallDevTools(void) {
    if (![RTDefaults() boolForKey:@"devTools"]) return;
    [NSNotificationCenter.defaultCenter addObserverForName:NSApplicationDidFinishLaunchingNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
        NSMenu *menu = NSApp.helpMenu ?: NSApp.mainMenu.itemArray.lastObject.submenu;
        [menu addItemWithTitle:@"RadianTweaks: Copy View Tree" action:@selector(copyViewTree) keyEquivalent:@""].target = RTDevTools.class;
    }];
}
