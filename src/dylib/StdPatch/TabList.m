#import "StdPatch/TabList.h"
#import "StdPatch/Hide.h"
#import <mach-o/getsect.h>
#import <mach-o/dyld.h>
#import <objc/runtime.h>

// Radian works out where everything in the tab list goes in code that can't be changed: saved tabs, a divider,
// the Add Tab button, then the other tabs. So the button's space is folded away instead. Radian keeps counting
// with it, and whenever it gives macOS a place in the list or asks for one, this takes the space out or puts it
// back. That way clicking, dragging and scrolling still agree with what's on screen.

static BOOL sHidden, sLowered;
static BOOL Folds(void) { return sHidden || sLowered; }

/// The button is as high as a tab looks, and they're this far apart. Its space goes from half of that above it.
static const CGFloat kBetween = 4;

@interface RTFold : NSObject {
@public
    CGFloat top, height;  // of the space
    BOOL lowered;         // the button has been put below the tabs before
}
@end
@implementation RTFold
@end

static const void *kFold = &kFold, *kPlace = &kPlace;

/// Nil when there's nothing to fold.
static RTFold *FoldIn(NSView *list) { return Folds() && list ? objc_getAssociatedObject(list, kFold) : nil; }

/// From where Radian puts something to where it is on screen. Tabs that are being dragged can be anywhere.
static CGFloat ToScreen(RTFold *fold, CGFloat middle) { return fold && middle >= fold->top + fold->height / 2 ? -fold->height : 0; }
static CGFloat ToRadian(RTFold *fold, CGFloat middle) { return fold && middle >= fold->top ? fold->height : 0; }

/// macOS asks views the same questions as Radian does, and needs the real answer.
static BOOL IsRadian(void *caller) {
    static uintptr_t start;
    static unsigned long size;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ start = (uintptr_t)getsectiondata((const void *)_dyld_get_image_header(0), "__TEXT", "__text", &size); });
    return (uintptr_t)caller - start < size;
}
#define CALLED_BY_RADIAN IsRadian(__builtin_return_address(0))

#pragma mark Tabs

/// Where Radian thinks a view is.
static NSRect Place(NSView *view) {
    NSValue *place = objc_getAssociatedObject(view, kPlace);
    return place ? place.rectValue : view.frame;
}

static void SetPlace(NSView *view, NSRect place) {
    objc_setAssociatedObject(view, kPlace, [NSValue valueWithRect:place], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static NSRect OnScreen(NSView *view, NSRect place) { return NSOffsetRect(place, 0, ToScreen(FoldIn(view.superview), NSMidY(place))); }

// A tab that moves also moves the views behind it, to where the tab is on screen. Its highlight (RTRadianTabArtwork)
// always goes exactly there, so it isn't hooked.
static BOOL sMoving;
static CGFloat sMoved;

static void Move(CGFloat moved, void (^move)(void)) {
    BOOL moving = sMoving;
    CGFloat before = sMoved;
    sMoving = YES;
    sMoved = moved;
    move();
    sMoving = moving;
    sMoved = before;
}

static void FollowSoon(NSView *list);

static void HookPlaces(const char *name) {
    __block NSRect (*frame)(id, SEL);
    frame = (void *)RTHook(name, @selector(frame), imp_implementationWithBlock(^NSRect(NSView *view) {
        NSValue *place = Folds() && !sMoving && CALLED_BY_RADIAN ? objc_getAssociatedObject(view, kPlace) : nil;
        return place ? place.rectValue : frame(view, @selector(frame));
    }));
    __block void (*setFrame)(id, SEL, NSRect);
    setFrame = (void *)RTHook(name, @selector(setFrame:), imp_implementationWithBlock(^(NSView *view, NSRect rect) {
        if (Folds() && CALLED_BY_RADIAN) {
            SetPlace(view, sMoving ? NSOffsetRect(rect, 0, -sMoved) : rect);
            if (!sMoving) rect = OnScreen(view, rect);
        }
        Move(NSMinY(rect) - NSMinY(Place(view)), ^{ setFrame(view, @selector(setFrame:), rect); });
        if (FoldIn(view.superview)) FollowSoon(view.superview);
    }));
    __block void (*setOrigin)(id, SEL, NSPoint);
    setOrigin = (void *)RTHook(name, @selector(setFrameOrigin:), imp_implementationWithBlock(^(NSView *view, NSPoint origin) {
        if (!sMoving && Folds() && CALLED_BY_RADIAN) {
            NSRect place = { origin, view.frame.size };
            SetPlace(view, place);
            origin = OnScreen(view, place).origin;
        }
        Move(origin.y - NSMinY(Place(view)), ^{ setOrigin(view, @selector(setFrameOrigin:), origin); });
        if (FoldIn(view.superview)) FollowSoon(view.superview);
    }));
}

#pragma mark List

static NSView *AddTabRow(NSView *list) {
    for (NSView *view in list.subviews) if ([view isKindOfClass:RTClass(RTRadianAddTabRow)]) return view;
    return nil;
}

/// The springs Radian moves its tabs with. The one for when a tab closes is softer.
static void Slide(NSView *view, CGFloat moved, BOOL closes) {
    CASpringAnimation *move = [CASpringAnimation animationWithKeyPath:@"position"];
    move.stiffness = closes ? 438.65 : 1093.58;
    move.damping = closes ? 41.89 : 66.14;
    move.duration = closes ? 0.5 : 0.3;
    move.additive = YES;
    move.fromValue = @(NSMakePoint(0, moved));
    move.toValue = @(NSZeroPoint);
    [view.layer addAnimation:move forKey:nil];
}

/// Puts everything in the list where it belongs now. The button isn't part of that.
static void Arrange(NSView *list, BOOL animated) {
    NSArray<NSView *> *views = [list.subviews filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSView *view, id _) { return ![view isKindOfClass:RTClass(RTRadianAddTabRow)]; }]];
    NSMutableArray<NSNumber *> *before = [NSMutableArray array];  // moving a tab also moves what's behind it
    for (NSView *view in views) [before addObject:@(NSMinY(view.frame))];
    for (NSView *view in views) {
        if ([view isKindOfClass:RTClass(RTRadianTabArtwork)]) continue;
        NSRect place = Place(view);
        if (Folds()) SetPlace(view, place);
        else objc_setAssociatedObject(view, kPlace, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        view.frame = Folds() ? OnScreen(view, place) : place;
    }
    [views enumerateObjectsUsingBlock:^(NSView *view, NSUInteger i, BOOL *stop) {
        CGFloat moved = before[i].doubleValue - NSMinY(view.frame);
        if (!animated || !moved) return;
        Slide(view, moved, NO);
    }];
}

static void SetFold(NSView *list, NSRect button) {
    RTFold *fold = objc_getAssociatedObject(list, kFold) ?: [RTFold new];
    fold->top = NSMinY(button) - kBetween / 2;
    fold->height = NSHeight(button) + kBetween;
    objc_setAssociatedObject(list, kFold, fold, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

/// Below the button, the list is as long as before.
static CGFloat Shorter(RTFold *fold) { return fold && !(sLowered && !sHidden) ? fold->height : 0; }

static void SetHeight(NSView *list) {
    NSRect place = Place(list);
    if (!Folds()) objc_setAssociatedObject(list, kPlace, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    CGFloat visible = NSHeight(list.superview.bounds);
    [list setFrameSize:NSMakeSize(NSWidth(place), MAX(visible, NSHeight(place) - Shorter(FoldIn(list))))];
}

#pragma mark Button

/// Right below the last tab. A tab that's being dragged further down doesn't push it.
static CGFloat Bottom(NSView *list, NSView **last) {
    RTFold *fold = FoldIn(list);
    CGFloat end = fold->top, all = 0;
    for (NSView *view in list.subviews) {
        if (![view isKindOfClass:RTClass(RTRadianTabRow)]) continue;
        NSRect place = Place(view);
        if (!ToScreen(fold, NSMidY(place))) continue;  // a saved one
        if (NSMaxY(view.frame) > end) {
            end = NSMaxY(view.frame);
            if (last) *last = view;
        }
        all += NSHeight(place);
    }
    return MIN(end, fold->top + all) + kBetween / 2;
}

static void PutButton(NSView *button, CGFloat y) { button.frame = (NSRect){ { NSMinX(button.frame), y }, button.frame.size }; }

/// Fades out where it was, and back in where it is now, instead of going past every tab.
static void Reappear(NSView *button, CGFloat moved) {
    NSArray *times = @[ @0, @0.375, @1 ];
    CAKeyframeAnimation *place = [CAKeyframeAnimation animationWithKeyPath:@"position"], *fade = [CAKeyframeAnimation animationWithKeyPath:@"opacity"], *scale = [CAKeyframeAnimation animationWithKeyPath:@"transform"];
    place.additive = YES;
    place.calculationMode = kCAAnimationDiscrete;
    place.values = @[ @(NSMakePoint(0, moved)), @(NSZeroPoint) ];
    fade.values = @[ @1, @0, @1 ];
    NSValue *full = [NSValue valueWithCATransform3D:CATransform3DIdentity];
    scale.values = @[ full, [NSValue valueWithCATransform3D:RTShrunk(button.layer)], full ];
    place.keyTimes = fade.keyTimes = scale.keyTimes = times;
    CAMediaTimingFunction *out = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
    fade.timingFunctions = scale.timingFunctions = @[ out, out ];
    CAAnimationGroup *all = [CAAnimationGroup animation];
    all.animations = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion ? @[ place, fade ] : @[ place, fade, scale ];
    all.duration = 0.32;
    [button.layer addAnimation:all forKey:@"RTFade"];
}

/// Radian has several ways to move a tab. If the last one just moved this far, the button does the same.
static BOOL MoveAlong(NSView *button, NSView *tab, CGFloat moved) {
    for (NSString *key in tab.layer.animationKeys.reverseObjectEnumerator) {
        CABasicAnimation *move = (CABasicAnimation *)[tab.layer animationForKey:key];
        if (![move isKindOfClass:CABasicAnimation.class] || !move.additive || ![move.keyPath isEqual:@"position"] || ![move.fromValue isKindOfClass:NSValue.class]) continue;
        if (fabs([move.fromValue pointValue].y - moved) > 0.5) continue;
        [button.layer addAnimation:[move copy] forKey:nil];
        return YES;
    }
    return NO;
}

/// Follows the last tab.
static void Follow(NSView *list) {
    NSView *button = AddTabRow(list);
    RTFold *fold = FoldIn(list);
    if (!button || !fold || !sLowered || sHidden) return;
    NSView *last;
    CGFloat before = NSMinY(button.frame), y = Bottom(list, &last);
    if (fold->lowered && before == y) return;
    PutButton(button, y);
    if (fold->lowered && list.window.visible && !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion && !MoveAlong(button, last, before - y)) Slide(button, before - y, y < before);
    fold->lowered = YES;
}

/// Once Radian is done moving tabs, but in time to be drawn together with them.
static void FollowSoon(NSView *list) {
    static NSHashTable *lists;
    static CFRunLoopObserverRef observer;
    // Radian also takes the tabs out of a list while deleting it, and a weak reference to it then would crash.
    if (!sLowered || !list.superview) return;
    if (!observer) {
        lists = [NSHashTable weakObjectsHashTable];
        // Core Animation draws at 2000000.
        observer = CFRunLoopObserverCreateWithHandler(NULL, kCFRunLoopBeforeWaiting | kCFRunLoopExit, true, 1999000, ^(CFRunLoopObserverRef _, CFRunLoopActivity activity) {
            NSArray *changed = lists.allObjects;
            [lists removeAllObjects];
            for (NSView *list in changed) Follow(list);
        });
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, kCFRunLoopCommonModes);
    }
    [lists addObject:list];
}

#pragma mark Hooks

static void HookList(void) {
    __block void (*setSize)(id, SEL, NSSize);
    setSize = (void *)RTHook(RTRadianTabListContent, @selector(setFrameSize:), imp_implementationWithBlock(^(NSView *list, NSSize size) {
        RTFold *fold = CALLED_BY_RADIAN ? FoldIn(list) : nil;
        if (fold) {
            SetPlace(list, (NSRect){ list.frame.origin, size });
            size.height = MAX(NSHeight(list.superview.bounds), size.height - Shorter(fold));
        }
        setSize(list, @selector(setFrameSize:), size);
    }));
    __block NSRect (*frame)(id, SEL);
    frame = (void *)RTHook(RTRadianTabListContent, @selector(frame), imp_implementationWithBlock(^NSRect(NSView *list) {
        NSValue *place = Folds() && CALLED_BY_RADIAN ? objc_getAssociatedObject(list, kPlace) : nil;
        return place ? place.rectValue : frame(list, @selector(frame));
    }));
    // A tab can get its place before it's in the list, or come from the pinned ones.
    __block void (*added)(id, SEL, NSView *);
    added = (void *)RTHook(RTRadianTabListContent, @selector(didAddSubview:), imp_implementationWithBlock(^(NSView *list, NSView *view) {
        added(list, @selector(didAddSubview:), view);
        if (![view isKindOfClass:RTClass(RTRadianAddTabRow)] && FoldIn(list) && objc_getAssociatedObject(view, kPlace)) view.frame = OnScreen(view, Place(view));
        FollowSoon(list);
    }));
    __block void (*removes)(id, SEL, NSView *);
    removes = (void *)RTHook(RTRadianTabListContent, @selector(willRemoveSubview:), imp_implementationWithBlock(^(NSView *list, NSView *view) {
        removes(list, @selector(willRemoveSubview:), view);
        FollowSoon(list);
    }));
    // Radian places the button before the tabs. Once it's below them, or hidden, it stays where it is.
    __block void (*setButton)(id, SEL, NSRect);
    setButton = (void *)RTHook(RTRadianAddTabRow, @selector(setFrame:), imp_implementationWithBlock(^(NSView *button, NSRect rect) {
        NSView *list = button.superview;
        if (!Folds() || !CALLED_BY_RADIAN || ![list isKindOfClass:RTClass(RTRadianTabListContent)]) return setButton(button, @selector(setFrame:), rect);
        RTFold *fold = FoldIn(list);
        CGFloat top = fold ? fold->top : -1;
        SetPlace(button, rect);
        SetFold(list, rect);
        if (fold && fold->lowered) rect.origin.y = NSMinY(button.frame);
        setButton(button, @selector(setFrame:), rect);
        if (!fold) SetHeight(list);
        if (!fold || fold->top != top) Arrange(list, NO);
        FollowSoon(list);
    }));
    // Radian checks whether it's on screen.
    __block NSRect (*buttonFrame)(id, SEL);
    buttonFrame = (void *)RTHook(RTRadianAddTabRow, @selector(frame), imp_implementationWithBlock(^NSRect(NSView *button) {
        RTFold *fold = Folds() && CALLED_BY_RADIAN ? FoldIn(button.superview) : nil;
        NSRect rect = buttonFrame(button, @selector(frame));
        return fold && fold->lowered ? NSOffsetRect(rect, 0, ToRadian(fold, NSMidY(rect))) : rect;
    }));
}

#pragma mark Scrolling and dragging

/// How far down the list is scrolled, on screen.
static CGFloat Scrolled(NSScrollView *scroll) { return NSMinY(scroll.contentView.bounds); }

/// Whether the button's space would be scrolled away. At the very top it never is, or Radian draws a line there.
static BOOL IsPast(RTFold *fold, CGFloat scrolled) { return scrolled > 0 && scrolled >= fold->top; }

static NSScrollView *ScrollIn(NSView *sidebar) {
    for (NSView *view in sidebar.subviews) if ([view isKindOfClass:NSScrollView.class]) return (NSScrollView *)view;
    return nil;
}

/// Radian finds the tab under the pointer from the pointer's place in the sidebar and how far it's scrolled.
/// If the button's space is on screen, everything below it is further down for Radian.
static NSPoint InSidebar(NSView *sidebar, NSPoint point, BOOL toRadian) {
    NSScrollView *scroll = ScrollIn(sidebar);
    RTFold *fold = FoldIn(scroll.documentView);
    if (!fold || IsPast(fold, Scrolled(scroll)) || point.y < NSMinY(scroll.frame)) return point;
    CGFloat inList = point.y - NSMinY(scroll.frame) + Scrolled(scroll);
    point.y += toRadian ? ToRadian(fold, inList) : ToScreen(fold, inList);
    return point;
}

static BOOL IsPressing(void) {
    NSEventType type = NSApp.currentEvent.type;
    return type == NSEventTypeLeftMouseDown || type == NSEventTypeLeftMouseDragged || type == NSEventTypeLeftMouseUp;
}

static void HookSidebar(void) {
    __block NSPoint (*from)(id, SEL, NSPoint, id);
    from = (void *)RTHook(RTRadianTabList, @selector(convertPoint:fromView:), imp_implementationWithBlock(^NSPoint(NSView *sidebar, NSPoint point, NSView *view) {
        // When the pointer only hovers, Radian compares it with the views themselves.
        BOOL folds = Folds() && CALLED_BY_RADIAN && IsPressing();
        point = from(sidebar, @selector(convertPoint:fromView:), point, view);
        return folds ? InSidebar(sidebar, point, YES) : point;
    }));
    __block NSPoint (*to)(id, SEL, NSPoint, id);
    to = (void *)RTHook(RTRadianTabList, @selector(convertPoint:toView:), imp_implementationWithBlock(^NSPoint(NSView *sidebar, NSPoint point, NSView *view) {
        if (Folds() && CALLED_BY_RADIAN) point = InSidebar(sidebar, point, NO);
        return to(sidebar, @selector(convertPoint:toView:), point, view);
    }));
    __block NSRect (*rectTo)(id, SEL, NSRect, id);
    rectTo = (void *)RTHook(RTRadianTabList, @selector(convertRect:toView:), imp_implementationWithBlock(^NSRect(NSView *sidebar, NSRect rect, NSView *view) {
        if (Folds() && CALLED_BY_RADIAN) rect.origin.y += InSidebar(sidebar, NSMakePoint(0, NSMidY(rect)), NO).y - NSMidY(rect);
        return rectTo(sidebar, @selector(convertRect:toView:), rect, view);
    }));
}

/// Which part of the list Radian thinks is visible. It doesn't draw tabs outside that.
static void HookClip(NSView *clip) {
    static BOOL hooked;
    if (hooked || !clip) return;
    hooked = YES;
    Method method = class_getInstanceMethod(clip.class, @selector(bounds));
    NSRect (*bounds)(id, SEL) = (void *)method_getImplementation(method);
    IMP replacement = imp_implementationWithBlock(^NSRect(NSClipView *clip) {
        NSRect visible = bounds(clip, @selector(bounds));
        RTFold *fold = Folds() && CALLED_BY_RADIAN ? FoldIn(clip.subviews.firstObject) : nil;
        if (!fold) return visible;
        if (IsPast(fold, NSMinY(visible))) visible.origin.y += fold->height;
        else if (NSMaxY(visible) > fold->top) visible.size.height += fold->height;
        return visible;
    });
    if (!class_addMethod(clip.class, @selector(bounds), replacement, method_getTypeEncoding(method))) method_setImplementation(method, replacement);
}

#pragma mark Tweaks

static void Update(void) {
    static BOOL hooked;
    if (!hooked) {
        if (!Folds()) return;
        hooked = YES;
        for (const char *const *name = RTClasses(RTRadianTabRow, RTRadianFolderRow, RTRadianSelectedTab); *name; name++) HookPlaces(*name);
        HookList();
        HookSidebar();
    }
    BOOL animated = !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
    for (NSView *list in RTViews(RTRadianTabListContent)) {
        HookClip(list.superview);
        NSView *button = AddTabRow(list);
        if (!button) continue;
        CGFloat before = NSMinY(button.frame);
        if (Folds()) {
            SetPlace(button, Place(button));
            SetFold(list, Place(button));
        }
        Arrange(list, animated && list.window.visible);
        SetHeight(list);
        if (!sHidden) {
            // Below the tabs, or back above them.
            PutButton(button, sLowered ? Bottom(list, NULL) : NSMinY(Place(button)));
            if (sLowered) FoldIn(list)->lowered = YES;
            else objc_setAssociatedObject(list, kFold, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            // If it's fading in already, it was hidden before.
            if (list.window.visible && before != NSMinY(button.frame) && ![button.layer animationForKey:@"RTFade"]) Reappear(button, before - NSMinY(button.frame));
        }
        if (!Folds()) objc_setAssociatedObject(button, kPlace, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        list.superview.superview.superview.needsLayout = YES;
    }
}

void RTHideAddTab(BOOL on) { if (sHidden != on) sHidden = on, Update(); }
void RTLowerAddTab(BOOL on) { if (sLowered != on) sLowered = on, Update(); }

NSString *RTVerifyAddTab(void) {
    for (NSView *list in RTViews(RTRadianTabListContent)) {
        NSView *button = AddTabRow(list);
        if (!button) continue;
        NSRect place = Place(button);
        CGFloat first = CGFLOAT_MAX;  // the tab closest to the button's own place
        for (NSView *view in list.subviews)
            if ([view isKindOfClass:RTClass(RTRadianTabRow)] && NSMidY(view.frame) > NSMinY(place)) first = MIN(first, NSMinY(view.frame));
        if (first != CGFLOAT_MAX && (first < NSMidY(place)) != Folds()) return Folds() ? @"the button's space is still there" : @"a tab is on top of the button";
        NSMutableSet *rows = [NSMutableSet set];
        for (NSView *view in list.subviews) if (![view isKindOfClass:RTClass(RTRadianTabArtwork)]) [rows addObject:@(NSMinY(view.frame))];
        for (NSView *view in list.subviews)
            if ([view isKindOfClass:RTClass(RTRadianTabArtwork)] && ![rows containsObject:@(NSMinY(view.frame))]) return @"a tab's highlight isn't behind it";
        if (!sHidden && NSMinY(button.frame) != (sLowered ? Bottom(list, NULL) : NSMinY(place))) return @"the button is in the wrong place";
    }
    return nil;
}
