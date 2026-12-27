#import "Patches/SwipeSpaces/SpaceIcon.h"
#import "StdPatch/StdPatch.h"
#import <objc/runtime.h>

@interface CAFilter : NSObject
+ (instancetype)filterWithType:(NSString *)type;
@end

/// What a layer shows, without following it.
static CALayer *Copy(CALayer *layer) {
    CALayer *copy = [CALayer layer];
    copy.anchorPoint = layer.anchorPoint;
    copy.bounds = layer.bounds;
    copy.position = layer.position;
    copy.transform = layer.transform;
    copy.contents = layer.contents;
    copy.contentsGravity = layer.contentsGravity;
    copy.contentsScale = layer.contentsScale;
    copy.contentsRect = layer.contentsRect;
    copy.backgroundColor = layer.backgroundColor;
    copy.cornerRadius = layer.cornerRadius;
    copy.cornerCurve = layer.cornerCurve;
    copy.masksToBounds = layer.masksToBounds;
    copy.geometryFlipped = layer.geometryFlipped;
    copy.compositingFilter = layer.compositingFilter;
    copy.opacity = layer.opacity;
    copy.hidden = layer.hidden;
    if (layer.mask) copy.mask = Copy(layer.mask);
    for (CALayer *each in layer.sublayers) [copy addSublayer:Copy(each)];
    return copy;
}

/// Radian's own numbers: gone in 0.1 seconds, and back with a spring.
static void Animate(CALayer *layer, BOOL appears) {
    CGFloat x = NSWidth(layer.bounds) * (0.5 - layer.anchorPoint.x), y = NSHeight(layer.bounds) * (0.5 - layer.anchorPoint.y);
    CATransform3D small = CATransform3DTranslate(CATransform3DScale(CATransform3DMakeTranslation(x, y, 0), 0.8, 0.8, 1), -x, -y, 0);
    CAFilter *blur = [NSClassFromString(@"CAFilter") filterWithType:@"gaussianBlur"];
    [blur setValue:@0 forKey:@"inputRadius"];
    [blur setValue:@"gaussianBlur" forKey:@"name"];
    layer.filters = blur ? @[ blur ] : nil;
    NSDictionary *there = @{ @"opacity" : @1, @"filters.gaussianBlur.inputRadius" : @0, @"transform" : [NSValue valueWithCATransform3D:CATransform3DIdentity] };
    NSDictionary *gone = @{ @"opacity" : @0, @"filters.gaussianBlur.inputRadius" : @3, @"transform" : [NSValue valueWithCATransform3D:small] };
    // Together, so that both layers start with the same frame, even when Radian is busy making the next space.
    CAAnimationGroup *all = [CAAnimationGroup animation];
    NSMutableArray *animations = [NSMutableArray array];
    for (NSString *path in there) {
        CABasicAnimation *animation;
        if (appears) {
            CASpringAnimation *spring = [CASpringAnimation animationWithKeyPath:path];
            spring.stiffness = 246.7;
            spring.damping = 18.8;
            spring.duration = spring.settlingDuration;
            spring.beginTime = 0.1;
            animation = spring;
        } else {
            animation = [CABasicAnimation animationWithKeyPath:path];
            animation.duration = 0.1;
            animation.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseIn];
        }
        animation.fromValue = appears ? gone[path] : there[path];
        animation.toValue = appears ? there[path] : gone[path];
        animation.fillMode = kCAFillModeBoth;
        all.duration = MAX(all.duration, animation.beginTime + animation.duration);
        [animations addObject:animation];
    }
    all.animations = animations;
    all.fillMode = kCAFillModeBoth;
    all.removedOnCompletion = appears;
    [layer addAnimation:all forKey:@"RTSwap"];
}

void RTAnimateSpaceIcon(NSWindow *window) {
    if (!window.visible || NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) return;
    for (NSView *button in RTViews(RTRadianToolbarButton)) {
        // Only the space's has a circle.
        CALayer *circle = RTObject(button, "avatarCircle"), *ink = RTObject(button, "ink");
        if (button.window != window || button.hiddenOrHasHiddenAncestor || ![circle isKindOfClass:CALayer.class] || circle.hidden || ![ink isKindOfClass:CALayer.class]) continue;
        // On the way to a space further along, Radian stops at each one between.
        static const void *kLatest = &kLatest;
        CALayer *leaving = objc_getAssociatedObject(ink, kLatest);
        if (leaving.superlayer) continue;
        // Radian can have changed it already, but this is what's still on the screen.
        CALayer *old = Copy(ink.presentationLayer ?: ink);
        old.opacity = 1;
        old.transform = CATransform3DIdentity;
        [CATransaction begin];
        CATransaction.disableActions = YES;
        [ink.superlayer insertSublayer:old above:ink];
        Animate(ink, YES);
        CATransaction.completionBlock = ^{ [old removeFromSuperlayer]; };
        Animate(old, NO);
        [CATransaction commit];
        objc_setAssociatedObject(ink, kLatest, old, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            if (objc_getAssociatedObject(ink, kLatest) != old) return;
            objc_setAssociatedObject(ink, kLatest, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            ink.filters = nil;
        });
    }
}
