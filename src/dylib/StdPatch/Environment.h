#import "StdPatch/StdPatch.h"

/// Radian passes some values down to its SwiftUI views as environment values. This changes one,
/// by its name in Radian, just before the views get it. `value` points to it. Whatever Radian made it from stays the same.
/// Handlers run in the order they were added. NO if this Radian doesn't have the value.
BOOL RTChangeEnvironment(const char *name, void (^change)(void *value));
BOOL RTHasEnvironment(const char *name);
/// Makes Radian pass its environment values down again.
void RTRefreshEnvironment(void);
