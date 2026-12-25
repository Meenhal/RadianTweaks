#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>

#define RT_VERSION @"0.1.0"

#pragma mark Runtime

void RTLog(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);

/// Finds one of Radian's classes by its Swift name, private ones included.
Class RTClass(NSString *name);

/// Replaces a method on this class only. Returns the original, or NULL if Radian no longer has it.
IMP RTHook(NSString *className, SEL selector, IMP replacement);

/// Reads an object from a Swift property. Nil if the property is gone or doesn't hold an object.
id RTObject(id object, const char *property);
BOOL RTBool(id object, const char *property);

/// Part of the Swift runtime. Values.swift uses it to look up a property's type.
const void *swift_getTypeByMangledNameInContext(const void *name, size_t length, const void *context, const void *arguments);

/// Every view of a class, in all windows.
NSArray<NSView *> *RTViews(NSString *className);

#pragma mark Tweaks

@interface RTTweak : NSObject
@property(copy) NSString *key;      // saved in settings.plist, so never rename it
@property(copy) NSString *title;
@property(copy) NSString *section;
@property(copy) NSArray<NSString *> *classes;  // what it needs from Radian
@property(copy) void (^install)(void);         // adds hooks, once per launch
@property(copy) void (^changed)(BOOL on);      // applies or undoes it in open windows
@property(readonly) BOOL available;            // NO when Radian no longer has the classes
@property(nonatomic) BOOL enabled;             // the saved switch
@property(readonly) BOOL on;                   // enabled, and tweaks are running
@end

/// Defines a tweak: RT_TWEAK { tweak.key = @"..."; ... }
#define RT_TWEAK \
    static void RTDefine(RTTweak *tweak); \
    __attribute__((constructor)) static void RTAdd(void) { RTRegister(^(RTTweak *tweak) { RTDefine(tweak); }); } \
    static void RTDefine(RTTweak *tweak)

void RTRegister(void (^define)(RTTweak *tweak));
NSArray<RTTweak *> *RTTweaks(void);
RTTweak *RTTweakNamed(NSString *key);

/// While on, views of the class are invisible and can't be clicked. Their space stays.
void RTHidesViews(RTTweak *tweak, NSString *className);

#pragma mark State

extern NSNotificationName const RTStateChanged;
BOOL RTPaused(void);
void RTSetPaused(BOOL paused);
BOOL RTSafeMode(void);
void RTLeaveSafeMode(void);
void RTInstallTweaks(void);
void RTLaunchSucceeded(void);

#pragma mark Settings

void RTInstallSettings(void);
