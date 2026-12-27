// RadianTweaks' own updates. A release has RadianTweaks.zip and release.json, which says its tag,
// the zip's digest and the Radian it was tested with.
#import "Support.h"

/// The release that's installed. Nil for a build from source.
NSDictionary *installedRelease(void);
/// The release that's downloaded and waiting. Nil if there is none.
NSDictionary *stagedRelease(void);
/// Asks for the latest release.
NSDictionary *latestRelease(NSString **problem);
BOOL isNewRelease(NSDictionary *latest);
/// Downloads the latest release, if it's new.
BOOL stageRelease(void);
/// Takes one from a folder, which has to have all of its files.
BOOL takeRelease(NSString *folder);
/// Puts a downloaded release in place. Radian loads it the next time it opens.
BOOL applyRelease(void);
