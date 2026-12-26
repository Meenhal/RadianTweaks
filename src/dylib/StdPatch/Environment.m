#import "StdPatch/Environment.h"
#import <dlfcn.h>
#import <mach-o/dyld.h>
#import <mach-o/getsect.h>
#import <objc/runtime.h>
#import <sys/mman.h>

// The setter of EnvironmentValues[key], which SwiftUI exports. Radian calls it through a pointer in its
// own data, and only that pointer is changed. Its arguments are the new value, the key's type twice, how
// the type is a key, and the EnvironmentValues.
static const char kSetter[] = "$s7SwiftUI17EnvironmentValuesVy5ValueQzxmcAA0C3KeyRzluis";
#define SWIFT __attribute__((swiftcall))
typedef SWIFT void (*Setter)(void *value, const void *key, const void *type, const void *conformance, __attribute__((swift_context)) void *values);

typedef struct { const void *key; CFTypeRef change; } Handler;
static Handler sHandlers[8];
static int sCount;
static Setter sOriginal;

static SWIFT void Set(void *value, const void *key, const void *type, const void *conformance, __attribute__((swift_context)) void *values) {
    for (int i = 0; i < sCount; i++)
        if (sHandlers[i].key == type) *(bool *)value = ((__bridge BOOL (^)(BOOL))sHandlers[i].change)(*(bool *)value);
    sOriginal(value, key, type, conformance, values);
}

static const void *Relative(const int32_t *offset) { return *offset ? (const char *)offset + *offset : NULL; }

/// Swift lists every type in the binary. @Entry names a key's type after the value.
static const void *Key(const char *name) {
    unsigned long size = 0;
    const struct mach_header_64 *radian = (const void *)_dyld_get_image_header(0);
    const int32_t *types = (const void *)getsectiondata(radian, "__TEXT", "__swift5_types", &size);
    NSString *wanted = [@"__Key_" stringByAppendingString:@(name)];
    for (unsigned long i = 0; types && i < size / sizeof(int32_t); i++) {
        if (types[i] & 3) continue;  // not in this binary
        const int32_t *type = Relative(&types[i]);
        if ((type[0] & 0x1F) != 17 && (type[0] & 0x1F) != 18) continue;  // not a struct or enum
        const char *found = Relative(&type[2]);
        if (!found || strcmp(found, wanted.UTF8String)) continue;
        SWIFT const void *(*metadata)(size_t) = Relative(&type[3]);
        return metadata ? metadata(0) : NULL;
    }
    return NULL;
}

static BOOL Install(void) {
    if (sOriginal) return YES;
    unsigned long size = 0;
    Setter setter = (Setter)dlsym(RTLD_DEFAULT, kSetter);
    Setter *slots = (Setter *)getsectiondata((const void *)_dyld_get_image_header(0), "__DATA_CONST", "__got", &size);
    for (unsigned long i = 0; setter && slots && i < size / sizeof(Setter); i++) {
        if (slots[i] != setter) continue;
        void *page = (void *)((uintptr_t)&slots[i] & ~(vm_page_size - 1));
        if (mprotect(page, vm_page_size, PROT_READ | PROT_WRITE)) return NO;
        sOriginal = setter;
        slots[i] = Set;
        mprotect(page, vm_page_size, PROT_READ);
        return YES;
    }
    return NO;
}

BOOL RTHasEnvironment(const char *name) { return Key(name) && dlsym(RTLD_DEFAULT, kSetter); }

BOOL RTChangeEnvironment(const char *name, BOOL (^change)(BOOL)) {
    const void *key = Key(name);
    if (!key || sCount == sizeof(sHandlers) / sizeof(*sHandlers) || !Install()) {
        RTLog(@"%s is gone, so it can't be changed", name);
        return NO;
    }
    sHandlers[sCount] = (Handler){ key, CFBridgingRetain([change copy]) };
    sCount++;
    return YES;
}

static void Hosts(NSView *view, NSMutableArray<NSView *> *found) {
    for (Class class = view.class; class; class = class_getSuperclass(class))
        if ([NSStringFromClass(class) containsString:@"NSHostingView"]) return [found addObject:view];
    for (NSView *sub in view.subviews) Hosts(sub, found);
}

/// SwiftUI passes values down again when one above them changes. Light and dark mode is one, so it's
/// changed and put back before anything is drawn.
void RTRefreshEnvironment(void) {
    NSMutableArray<NSView *> *hosts = [NSMutableArray array];
    for (NSWindow *window in NSApp.windows) if (window.contentView) Hosts(window.contentView, hosts);
    [CATransaction begin];
    CATransaction.disableActions = YES;
    for (NSView *host in hosts) {
        NSAppearance *own = host.appearance;
        BOOL dark = [[host.effectiveAppearance bestMatchFromAppearancesWithNames:@[ NSAppearanceNameAqua, NSAppearanceNameDarkAqua ]] isEqual:NSAppearanceNameDarkAqua];
        host.appearance = [NSAppearance appearanceNamed:dark ? NSAppearanceNameAqua : NSAppearanceNameDarkAqua];
        [host layoutSubtreeIfNeeded];
        host.appearance = own;
        [host layoutSubtreeIfNeeded];
    }
    [CATransaction commit];
}
