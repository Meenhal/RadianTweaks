#import "StdPatch/Hide.h"
#import <objc/runtime.h>

void RTInstallHide(RTPatch *patch) {
    __block void (*layout)(id, SEL);
    layout = (void *)RTHook(patch->hides, @selector(layout), imp_implementationWithBlock(^(NSView *view) {
        if (layout) layout(view, @selector(layout));
        if (patch->on && view.alphaValue != 0) view.alphaValue = 0;
    }));
    __block NSView *(*hitTest)(id, SEL, NSPoint);
    hitTest = (void *)RTHook(patch->hides, @selector(hitTest:), imp_implementationWithBlock(^NSView *(NSView *view, NSPoint point) {
        return patch->on || !hitTest ? nil : hitTest(view, @selector(hitTest:), point);
    }));
    __block BOOL (*accessible)(id, SEL);
    accessible = (void *)RTHook(patch->hides, @selector(isAccessibilityElement), imp_implementationWithBlock(^BOOL(NSView *view) {
        return !patch->on && accessible && accessible(view, @selector(isAccessibilityElement));
    }));
}

CATransform3D RTShrunk(CALayer *layer) {
    CGFloat x = (0.5 - layer.anchorPoint.x) * NSWidth(layer.bounds), y = (0.5 - layer.anchorPoint.y) * NSHeight(layer.bounds);
    return CATransform3DTranslate(CATransform3DScale(CATransform3DMakeTranslation(x, y, 0), 0.94, 0.94, 1), -x, -y, 0);
}

/// Fades and shrinks a little, or the other way around.
static void Fade(NSView *view, BOOL hide) {
    CALayer *layer = view.layer, *now = layer.presentationLayer;
    float opacity = now ? now.opacity : layer.opacity;
    CATransform3D size = now ? now.transform : CATransform3DIdentity;
    view.alphaValue = hide ? 0 : 1;
    if (!layer || !view.window.visible || opacity == layer.opacity) return;
    CATransform3D small = RTShrunk(layer);
    CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"opacity"], *scale = [CABasicAnimation animationWithKeyPath:@"transform"];
    fade.fromValue = @(opacity);
    scale.fromValue = [NSValue valueWithCATransform3D:!hide && opacity == 0 ? small : size];
    scale.toValue = [NSValue valueWithCATransform3D:hide ? small : CATransform3DIdentity];
    CAAnimationGroup *both = [CAAnimationGroup animation];
    both.animations = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion ? @[ fade ] : @[ fade, scale ];
    both.duration = hide ? 0.12 : 0.2;
    both.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
    [layer addAnimation:both forKey:@"RTFade"];
}

void RTApplyHide(RTPatch *patch) {
    for (NSView *view in RTViews(patch->hides)) Fade(view, patch->on);
}

NSString *RTVerifyHide(RTPatch *patch) {
    for (NSView *view in RTViews(patch->hides))
        if ((view.alphaValue == 0) != patch->on) return [NSString stringWithFormat:@"a %s is %@", patch->hides, patch->on ? @"showing" : @"hidden"];
    return nil;
}
