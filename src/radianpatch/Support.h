#import <AppKit/AppKit.h>

/// Where RadianTweaks' files are, and the Radian it works on.
extern NSString *gHome, *gApp;

/// Set for tests: RADIANPATCH_HOME points somewhere else, and Radian isn't opened through macOS.
BOOL testing(void);
NSString *env(const char *name);
NSString *inHome(NSString *name);
NSString *inApp(NSString *name);

/// Everything said is also written to radianpatch.log. fail returns NO.
void note(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);
BOOL say(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);
BOOL fail(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);

/// Only one radianpatch changes things at a time.
BOOL lockHome(void);
void unlockHome(void);

/// Runs a tool and returns its exit status, or -1 if it didn't start.
int run(NSArray<NSString *> *arguments, NSString **output);
/// Runs a tool, and fails with what it printed.
BOOL check(NSArray<NSString *> *arguments);

BOOL exists(NSString *path);
BOOL makeFolder(NSString *path);
BOOL removeItem(NSString *path);
/// Copies a file or folder without the marks a download leaves.
BOOL copyItem(NSString *from, NSString *to);
/// Replaces a file by renaming, so a running Radian keeps the one it has open.
BOOL moveFile(NSString *from, NSString *to);
/// Trades two folders in one step. Nothing is ever missing or half there.
BOOL swapFolders(NSString *from, NSString *to);
/// macOS doesn't load downloaded files that aren't notarized until this mark is gone.
void removeQuarantine(NSString *path);

NSString *infoValue(NSString *key);
/// Like "27.5.8 (55)". Nil if there's no Radian.
NSString *radianVersion(void);
/// Radian's process, or 0.
pid_t radianPID(void);
/// Whether Sparkle is installing an update to Radian, which it does while Radian is closed.
BOOL radianIsUpdating(void);
/// Asks Radian to quit and waits. NO if it's still open, for example because a page asked to stay.
BOOL quitRadian(void);
BOOL waitForQuit(pid_t pid, int seconds);
BOOL openRadian(void);
