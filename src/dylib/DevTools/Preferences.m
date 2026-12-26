// Only for tests. A test copy shares Radian's preferences, so what it changes there stays in its memory. Turned on
// by RT_BACKGROUND. The tweaks' own switches aren't in there and are saved as always.
#import <Foundation/Foundation.h>
#import <objc/runtime.h>

static void Keep(NSUserDefaults *defaults, NSString *key, id value) {
    // What was on the command line comes before what's saved.
    NSMutableDictionary *kept = [[defaults volatileDomainForName:NSArgumentDomain] mutableCopy] ?: [NSMutableDictionary dictionary];
    kept[key] = value;
    [defaults setVolatileDomain:kept forName:NSArgumentDomain];
    [NSNotificationCenter.defaultCenter postNotificationName:NSUserDefaultsDidChangeNotification object:defaults];
}

__attribute__((constructor)) static void Preferences(void) {
    if (!getenv("RT_BACKGROUND")) return;
    NSUserDefaults *standard = NSUserDefaults.standardUserDefaults;
#define KEEP(NAME, TYPE, VALUE) { \
        Method method = class_getInstanceMethod(NSUserDefaults.class, @selector(NAME:forKey:)); \
        void (*original)(id, SEL, TYPE, NSString *) = (void *)method_getImplementation(method); \
        method_setImplementation(method, imp_implementationWithBlock(^(NSUserDefaults *self, TYPE value, NSString *key) { \
            if (self == standard && key) Keep(self, key, VALUE); else original(self, @selector(NAME:forKey:), value, key); \
        })); \
    }
    KEEP(setObject, id, value)
    KEEP(setBool, BOOL, @(value))
    KEEP(setInteger, NSInteger, @(value))
    KEEP(setDouble, double, @(value))
    KEEP(setFloat, float, @(value))
    KEEP(setURL, NSURL *, value ? [NSKeyedArchiver archivedDataWithRootObject:value requiringSecureCoding:NO error:nil] : nil)
    Method method = class_getInstanceMethod(NSUserDefaults.class, @selector(removeObjectForKey:));
    void (*original)(id, SEL, NSString *) = (void *)method_getImplementation(method);
    method_setImplementation(method, imp_implementationWithBlock(^(NSUserDefaults *self, NSString *key) {
        if (self == standard && key) Keep(self, key, nil); else original(self, @selector(removeObjectForKey:), key);
    }));
}
