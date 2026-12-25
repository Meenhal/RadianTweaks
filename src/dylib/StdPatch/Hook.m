#import "StdPatch/StdPatch.h"
#import <mach-o/dyld.h>
#import <malloc/malloc.h>
#import <objc/runtime.h>

void RTLog(NSString *format, ...) {
    va_list arguments;
    va_start(arguments, format);
    NSString *text = [[NSString alloc] initWithFormat:format arguments:arguments];
    va_end(arguments);
    NSLog(@"RadianTweaks: %@", text);
}

// Private Swift classes have names like _TtC6RadianP33_<hash>18SettingsSidebarRow.
// The hash can change between versions, so they're matched by the part after it.
Class RTClass(const char *name) {
    static NSDictionary<NSString *, Class> *classes;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableDictionary *found = [NSMutableDictionary dictionary];
        NSRegularExpression *mangled = [NSRegularExpression regularExpressionWithPattern:@"^_TtC6RadianP33_[0-9A-F]{32}[0-9]+(.+)$" options:0 error:nil];
        unsigned count = 0;
        const char **names = objc_copyClassNamesForImage(_dyld_get_image_name(0), &count);
        for (unsigned i = 0; i < count; i++) {
            NSString *full = @(names[i]), *shortName = nil;
            if ([full hasPrefix:@"Radian."]) shortName = [full substringFromIndex:7];
            NSTextCheckingResult *match = [mangled firstMatchInString:full options:0 range:NSMakeRange(0, full.length)];
            if (match) shortName = [full substringWithRange:[match rangeAtIndex:1]];
            if (shortName && !found[shortName]) found[shortName] = objc_getClass(names[i]);
        }
        free(names);
        classes = found;
    });
    return classes[@(name)];
}

IMP RTHook(const char *className, SEL selector, IMP replacement) {
    Class class = RTClass(className);
    Method method = class ? class_getInstanceMethod(class, selector) : NULL;
    if (!method) {
        RTLog(@"%s -%@ is gone, so its hook was skipped", className, NSStringFromSelector(selector));
        return NULL;
    }
    // Gives the class its own copy first, so an inherited NSView method isn't changed for every view.
    IMP original = method_getImplementation(method);
    if (class_addMethod(class, selector, replacement, method_getTypeEncoding(method))) return original;
    return method_setImplementation(method, replacement);
}

static void *Property(id object, const char *name) {
    Ivar ivar = object ? class_getInstanceVariable(object_getClass(object), name) : NULL;
    return ivar ? (char *)(__bridge void *)object + ivar_getOffset(ivar) : NULL;
}

id RTObject(id object, const char *name) {
    void **slot = Property(object, name);
    void *value = slot ? *slot : NULL;
    if (!value || ((uintptr_t)value & 7) || !malloc_zone_from_ptr(value)) return nil;
    return (__bridge id)value;
}

BOOL RTBool(id object, const char *name) {
    uint8_t *slot = Property(object, name);
    return slot && (*slot & 1);
}

static void Collect(NSView *view, Class class, NSMutableArray *found) {
    if ([view isKindOfClass:class]) [found addObject:view];
    for (NSView *sub in view.subviews) Collect(sub, class, found);
}

NSArray<NSView *> *RTViews(const char *className) {
    NSMutableArray *found = [NSMutableArray array];
    Class class = RTClass(className);
    if (class) for (NSWindow *window in NSApp.windows) if (window.contentView) Collect(window.contentView, class, found);
    return found;
}
