#import "StdPatch/StdPatch.h"

/// Checks for a new RadianTweaks when Radian opens, downloads it, and installs it when Radian quits.
/// Builds from source are left alone.
void RTInstallUpdates(void);

/// The installed release, like "v1.2.0". Nil for a build from source.
NSString *RTInstalledVersion(void);
/// The release that's downloaded and waiting, or nil.
NSString *RTWaitingVersion(void);

/// A Radian that RadianTweaks has been tested with and is newer than this one, or nil. A changed
/// Radian isn't told about its own updates, so this is the only reminder.
NSString *RTNewerRadian(void);

BOOL RTAutoUpdate(void);
void RTSetAutoUpdate(BOOL on);

/// Quits Radian, installs the waiting release and opens Radian again.
void RTRelaunchToUpdate(void);
/// Quits Radian and opens the original so it can update itself. The tweaks come back after that.
void RTUpdateRadian(void);
