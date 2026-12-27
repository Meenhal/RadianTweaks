#import "Patches/SwipeSpaces/SpaceDots.h"
#import <QuartzCore/QuartzCore.h>

static const CGFloat kWidth = 120, kHeight = 24, kDot = 6, kSpacing = 14, kEdge = 8;

@interface RTSpaceDot : NSView
@property (nonatomic, copy) void (^press)(void);
@property (nonatomic) CALayer *dot;
@end

@implementation RTSpaceDot
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (void)mouseDown:(NSEvent *)event { self.dot.opacity = 0.8; }
- (void)mouseUp:(NSEvent *)event {
    self.dot.opacity = 1;
    if (NSPointInRect([self convertPoint:event.locationInWindow fromView:nil], self.bounds)) self.press();
}
- (BOOL)isAccessibilityElement { return YES; }
- (NSAccessibilityRole)accessibilityRole { return NSAccessibilityRadioButtonRole; }
- (BOOL)accessibilityPerformPress {
    self.press();
    return YES;
}
@end

@implementation RTSpaceDots {
    NSGlassEffectView *_glass;
    NSView *_ink;
    NSArray<RTSpaceDot *> *_dots;
    NSArray<NSString *> *_names;
    NSUInteger _active;
}

- (instancetype)initWithFrame:(NSRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    _glass = [NSGlassEffectView new];
    _glass.cornerRadius = kHeight / 2;
    // It lights up and grows under a click, with the dots, if they're inside it.
    _glass.effectIsInteractive = YES;
    _ink = [NSView new];
    _ink.wantsLayer = YES;
    _ink.layer.cornerRadius = kHeight / 2;
    _ink.layer.masksToBounds = YES;
    _glass.contentView = _ink;
    [self addSubview:_glass];
    return self;
}

- (void)showNames:(NSArray<NSString *> *)names active:(NSUInteger)active {
    if ([names isEqual:_names] && active == _active) return;
    if (names.count != _names.count) {
        for (RTSpaceDot *dot in _dots) {
            [dot removeFromSuperview];
            [dot.dot removeFromSuperlayer];
        }
        NSMutableArray *dots = [NSMutableArray array];
        for (NSUInteger i = 0; i < names.count; i++) {
            RTSpaceDot *dot = [RTSpaceDot new];
            __weak RTSpaceDots *weak = self;
            dot.press = ^{ if (weak.pick) weak.pick(i); };
            dot.dot = [CALayer layer];
            dot.dot.cornerRadius = kDot / 2;
            [_ink.layer addSublayer:dot.dot];
            [_ink addSubview:dot];
            [dots addObject:dot];
        }
        _dots = dots;
    }
    _names = [names copy];
    _active = active;
    // With more spaces than fit, the one that's showing stays in the middle.
    CGFloat all = 2 * kEdge + kSpacing * names.count, width = MIN(kWidth, all);
    CGFloat offset = MIN(MAX(0, kEdge + kSpacing * (active + 0.5) - width / 2), all - width);
    _glass.frame = NSMakeRect((NSWidth(self.bounds) - width) / 2, (NSHeight(self.bounds) - kHeight) / 2, width, kHeight);
    [CATransaction begin];
    CATransaction.disableActions = YES;
    [_dots enumerateObjectsUsingBlock:^(RTSpaceDot *dot, NSUInteger i, BOOL *stop) {
        dot.frame = NSMakeRect(kEdge + kSpacing * i - offset, 0, kSpacing, kHeight);
        dot.dot.frame = CGRectMake(NSMidX(dot.frame) - kDot / 2, (kHeight - kDot) / 2, kDot, kDot);
        dot.accessibilityLabel = names[i];
        dot.accessibilityValue = @(i == active);
    }];
    [CATransaction commit];
    [self color];
}

- (void)color {
    BOOL dark = [[self.effectiveAppearance bestMatchFromAppearancesWithNames:@[ NSAppearanceNameAqua, NSAppearanceNameDarkAqua ]] isEqual:NSAppearanceNameDarkAqua];
    [CATransaction begin];
    CATransaction.disableActions = YES;
    [_dots enumerateObjectsUsingBlock:^(RTSpaceDot *dot, NSUInteger i, BOOL *stop) {
        dot.dot.compositingFilter = dark ? @"plusL" : @"plusD";
        dot.dot.backgroundColor = [NSColor colorWithGenericGamma22White:dark alpha:i == self->_active ? 1 : 0.3].CGColor;
    }];
    [CATransaction commit];
}

- (void)viewDidChangeEffectiveAppearance {
    [super viewDidChangeEffectiveAppearance];
    [self color];
}

// Tabs beside the glass still take clicks.
- (NSView *)hitTest:(NSPoint)point {
    NSView *hit = [super hitTest:point];
    return [hit isKindOfClass:RTSpaceDot.class] || (hit && NSPointInRect([self convertPoint:point fromView:self.superview], _glass.frame)) ? hit : nil;
}
@end
