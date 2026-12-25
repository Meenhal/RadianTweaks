// Radian's copy of the Sparkle framework is the only part of Radian that changes. It gets one extra
// load command and a new signature. Radian's own executable keeps its developer's signature, which
// is what its iCloud and keychain access depend on.
#import "Support.h"

extern NSString *const kLink;  // the add-on's place inside Radian: a link to the one in gHome

/// Where Sparkle is inside Radian.
NSString *sparklePath(void);
BOOL isPatched(void);
/// Whether Radian is exactly as its developer signed it.
BOOL isOfficial(NSString **problem);
/// Makes a copy that loads the add-on.
BOOL patchSparkle(NSString *copy);
