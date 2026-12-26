#import "StdPatch/StdPatch.h"
#import <mach-o/getsect.h>
#import <mach-o/dyld.h>
#import <objc/runtime.h>

// Radian works out where everything in the tab list goes in code that can't be changed: saved tabs, a divider,
// the Add Tab button, then the other tabs. So the button's space is folded away instead. Radian keeps counting
// with it, and whenever it gives macOS a place in the list or asks for one, this takes the space out or puts it
// back. That way clicking, dragging and scrolling still agree with what's on screen.

static RTPatch *sPatch;

/// The button is as high as a tab looks, and they're this far apart. Its space goes from half of that above it.
static const CGFloat kBetween = 4;

@interface RTFold : NSObject {
@public
    CGFloat top, height;  // of the space
}
@end
@implementation RTFold
@end

static const void *kFold = &kFold, *kPlace = &kPlace;

/// Nil when there's nothing to fold.
static RTFold *FoldIn(NSView *list) { return sPatch->on && list ? objc_getAssociatedObject(list, kFold) : nil; }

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

// A tab that moves also moves the view behind it, to where the tab is on screen.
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

static void HookPlaces(const char *name) {
    __block NSRect (*frame)(id, SEL);
    frame = (void *)RTHook(name, @selector(frame), imp_implementationWithBlock(^NSRect(NSView *view) {
        NSValue *place = sPatch->on && !sMoving && CALLED_BY_RADIAN ? objc_getAssociatedObject(view, kPlace) : nil;
        return place ? place.rectValue : frame(view, @selector(frame));
    }));
    __block void (*setFrame)(id, SEL, NSRect);
    setFrame = (void *)RTHook(name, @selector(setFrame:), imp_implementationWithBlock(^(NSView *view, NSRect rect) {
        if (sPatch->on && CALLED_BY_RADIAN) {
            SetPlace(view, sMoving ? NSOffsetRect(rect, 0, -sMoved) : rect);
            if (!sMoving) rect = OnScreen(view, rect);
        }
        Move(NSMinY(rect) - NSMinY(Place(view)), ^{ setFrame(view, @selector(setFrame:), rect); });
    }));
    __block void (*setOrigin)(id, SEL, NSPoint);
    setOrigin = (void *)RTHook(name, @selector(setFrameOrigin:), imp_implementationWithBlock(^(NSView *view, NSPoint origin) {
        if (!sMoving && sPatch->on && CALLED_BY_RADIAN) {
            NSRect place = { origin, view.frame.size };
            SetPlace(view, place);
            origin = OnScreen(view, place).origin;
        }
        Move(origin.y - NSMinY(Place(view)), ^{ setOrigin(view, @selector(setFrameOrigin:), origin); });
    }));
}

#pragma mark List

static NSView *AddTabRow(NSView *list) {
    for (NSView *view in list.subviews) if ([view isKindOfClass:RTClass(RTRadianAddTabRow)]) return view;
    return nil;
}

/// Puts everything in the list where it belongs now, with the same spring Radian moves its tabs with.
static void Arrange(NSView *list, BOOL animated) {
    NSArray<NSView *> *views = [list.subviews filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSView *view, id _) { return ![view isKindOfClass:RTClass(RTRadianAddTabRow)]; }]];
    NSMutableArray<NSNumber *> *before = [NSMutableArray array];  // moving a tab also moves what's behind it
    for (NSView *view in views) [before addObject:@(NSMinY(view.frame))];
    for (NSView *view in views) {
        NSRect place = Place(view);
        if (sPatch->on) SetPlace(view, place);
        else objc_setAssociatedObject(view, kPlace, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        view.frame = sPatch->on ? OnScreen(view, place) : place;
    }
    [views enumerateObjectsUsingBlock:^(NSView *view, NSUInteger i, BOOL *stop) {
        CGFloat moved = before[i].doubleValue - NSMinY(view.frame);
        if (!animated || !moved) return;
        CASpringAnimation *move = [CASpringAnimation animationWithKeyPath:@"position"];
        move.stiffness = 1093.58;
        move.damping = 66.14;
        move.duration = 0.3;
        move.additive = YES;
        move.fromValue = @(NSMakePoint(0, moved));
        move.toValue = @(NSZeroPoint);
        [view.layer addAnimation:move forKey:nil];
    }];
}

static void SetFold(NSView *list, NSRect button) {
    RTFold *fold = [RTFold new];
    fold->top = NSMinY(button) - kBetween / 2;
    fold->height = NSHeight(button) + kBetween;
    objc_setAssociatedObject(list, kFold, fold, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void SetHeight(NSView *list) {
    NSRect place = Place(list);
    if (!sPatch->on) objc_setAssociatedObject(list, kPlace, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    CGFloat visible = NSHeight(list.superview.bounds);
    [list setFrameSize:NSMakeSize(NSWidth(place), sPatch->on && FoldIn(list) ? MAX(visible, NSHeight(place) - FoldIn(list)->height) : NSHeight(place))];
}

static void HookList(void) {
    __block void (*setSize)(id, SEL, NSSize);
    setSize = (void *)RTHook(RTRadianTabListContent, @selector(setFrameSize:), imp_implementationWithBlock(^(NSView *list, NSSize size) {
        RTFold *fold = CALLED_BY_RADIAN ? FoldIn(list) : nil;
        if (fold) {
            SetPlace(list, (NSRect){ list.frame.origin, size });
            size.height = MAX(NSHeight(list.superview.bounds), size.height - fold->height);
        }
        setSize(list, @selector(setFrameSize:), size);
    }));
    __block NSRect (*frame)(id, SEL);
    frame = (void *)RTHook(RTRadianTabListContent, @selector(frame), imp_implementationWithBlock(^NSRect(NSView *list) {
        NSValue *place = sPatch->on && CALLED_BY_RADIAN ? objc_getAssociatedObject(list, kPlace) : nil;
        return place ? place.rectValue : frame(list, @selector(frame));
    }));
    // A tab can get its place before it's in the list, or come from the pinned ones.
    __block void (*added)(id, SEL, NSView *);
    added = (void *)RTHook(RTRadianTabListContent, @selector(didAddSubview:), imp_implementationWithBlock(^(NSView *list, NSView *view) {
        added(list, @selector(didAddSubview:), view);
        if (FoldIn(list) && objc_getAssociatedObject(view, kPlace)) view.frame = OnScreen(view, Place(view));
    }));
    // Radian places the button before the tabs.
    __block void (*setButton)(id, SEL, NSRect);
    setButton = (void *)RTHook(RTRadianAddTabRow, @selector(setFrame:), imp_implementationWithBlock(^(NSView *button, NSRect place) {
        setButton(button, @selector(setFrame:), place);
        NSView *list = button.superview;
        if (!sPatch->on || ![list isKindOfClass:RTClass(RTRadianTabListContent)]) return;
        RTFold *fold = FoldIn(list);
        SetFold(list, place);
        if (!fold) SetHeight(list);
        if (!fold || fold->top != FoldIn(list)->top) Arrange(list, NO);
    }));
}

#pragma mark Scrolling and dragging

/// How far down the list is scrolled, on screen.
static CGFloat Scrolled(NSScrollView *scroll) { return NSMinY(scroll.contentView.bounds); }

static NSScrollView *ScrollIn(NSView *sidebar) {
    for (NSView *view in sidebar.subviews) if ([view isKindOfClass:NSScrollView.class]) return (NSScrollView *)view;
    return nil;
}

/// Radian finds the tab under the pointer from the pointer's place in the sidebar and how far it's scrolled.
/// If the button's space is on screen, everything below it is further down for Radian.
static NSPoint InSidebar(NSView *sidebar, NSPoint point, BOOL toRadian) {
    NSScrollView *scroll = ScrollIn(sidebar);
    RTFold *fold = FoldIn(scroll.documentView);
    if (!fold || Scrolled(scroll) >= fold->top || point.y < NSMinY(scroll.frame)) return point;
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
        BOOL folds = sPatch->on && CALLED_BY_RADIAN && IsPressing();
        point = from(sidebar, @selector(convertPoint:fromView:), point, view);
        return folds ? InSidebar(sidebar, point, YES) : point;
    }));
    __block NSPoint (*to)(id, SEL, NSPoint, id);
    to = (void *)RTHook(RTRadianTabList, @selector(convertPoint:toView:), imp_implementationWithBlock(^NSPoint(NSView *sidebar, NSPoint point, NSView *view) {
        if (sPatch->on && CALLED_BY_RADIAN) point = InSidebar(sidebar, point, NO);
        return to(sidebar, @selector(convertPoint:toView:), point, view);
    }));
    __block NSRect (*rectTo)(id, SEL, NSRect, id);
    rectTo = (void *)RTHook(RTRadianTabList, @selector(convertRect:toView:), imp_implementationWithBlock(^NSRect(NSView *sidebar, NSRect rect, NSView *view) {
        if (sPatch->on && CALLED_BY_RADIAN) rect.origin.y += InSidebar(sidebar, NSMakePoint(0, NSMidY(rect)), NO).y - NSMidY(rect);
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
        RTFold *fold = sPatch->on && CALLED_BY_RADIAN ? FoldIn(clip.subviews.firstObject) : nil;
        if (!fold) return visible;
        if (NSMinY(visible) >= fold->top) visible.origin.y += fold->height;
        else if (NSMaxY(visible) > fold->top) visible.size.height += fold->height;
        return visible;
    });
    if (!class_addMethod(clip.class, @selector(bounds), replacement, method_getTypeEncoding(method))) method_setImplementation(method, replacement);
}

#pragma mark Tweak

static void Install(RTPatch *patch) {
    sPatch = patch;
    for (const char *const *name = (const char *const[]){ RTRadianTabRow, RTRadianFolderRow, RTRadianTabArtwork, RTRadianSelectedTab, NULL }; *name; name++) HookPlaces(*name);
    HookList();
    HookSidebar();
}

static void Apply(RTPatch *patch) {
    BOOL animated = !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
    for (NSView *list in RTViews(RTRadianTabListContent)) {
        HookClip(list.superview);
        NSView *button = AddTabRow(list);
        if (!button) continue;
        if (patch->on) SetFold(list, button.frame);
        Arrange(list, animated && list.window.visible);
        SetHeight(list);
        list.superview.superview.superview.needsLayout = YES;
    }
}

static NSString *Verify(RTPatch *patch) {
    for (NSView *list in RTViews(RTRadianTabListContent)) {
        NSView *button = AddTabRow(list);
        CGFloat first = CGFLOAT_MAX;  // the tab closest to the button's place
        for (NSView *view in list.subviews)
            if (button && [view isKindOfClass:RTClass(RTRadianTabRow)] && NSMidY(view.frame) > NSMinY(button.frame)) first = MIN(first, NSMinY(view.frame));
        if (first == CGFLOAT_MAX) continue;
        BOOL covers = first < NSMidY(button.frame);
        if (covers != patch->on) return covers ? @"a tab is on top of the button" : @"its space is still there";
    }
    return nil;
}

RT_PATCH(HideAddTabButton) {
    .key = @"hideAddTabButton",
    .order = 10,
    .title = @"Hide Add Tab Button",
    .detail = @"Hide the Add Tab button in the sidebar.",
    .section = @"Sidebar",
    .classes = RTClasses(RTRadianTabList, RTRadianTabListContent, RTRadianTabRow, RTRadianFolderRow, RTRadianTabArtwork, RTRadianSelectedTab),
    .hides = RTRadianAddTabRow,
    .install = Install,
    .apply = Apply,
    .verify = Verify,
};
