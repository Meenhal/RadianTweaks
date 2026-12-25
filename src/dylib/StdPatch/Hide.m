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
}

void RTApplyHide(RTPatch *patch) {
    for (NSView *view in RTViews(patch->hides)) view.alphaValue = patch->on ? 0 : 1;
}

NSString *RTVerifyHide(RTPatch *patch) {
    for (NSView *view in RTViews(patch->hides))
        if ((view.alphaValue == 0) != patch->on) return [NSString stringWithFormat:@"a %s is %@", patch->hides, patch->on ? @"showing" : @"hidden"];
    return nil;
}
