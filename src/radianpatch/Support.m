#import "Support.h"
#include <libproc.h>
#include <spawn.h>
#include <sys/clonefile.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <sys/xattr.h>
#include <fts.h>

extern char **environ;
NSString *gHome, *gApp;
static FILE *sLog;
static int sLock = -1;

NSString *env(const char *name) {
    const char *value = getenv(name);
    return value && *value ? @(value) : nil;
}

BOOL testing(void) { return env("RADIANPATCH_HOME") != nil; }
NSString *inHome(NSString *name) { return [gHome stringByAppendingPathComponent:name]; }
NSString *inApp(NSString *name) { return [gApp stringByAppendingPathComponent:name]; }

#pragma mark Output

static void record(NSString *line) {
    if (!sLog) {
        NSString *path = inHome(@"radianpatch.log");
        struct stat info;
        BOOL full = stat(path.fileSystemRepresentation, &info) == 0 && info.st_size > 1 << 20;
        sLog = fopen(path.fileSystemRepresentation, full ? "we" : "ae");
        if (!sLog) return;
        setvbuf(sLog, NULL, _IOLBF, 0);
    }
    char stamp[20];
    time_t now = time(NULL);
    strftime(stamp, sizeof stamp, "%F %T", localtime(&now));
    fprintf(sLog, "%s [%d] %s\n", stamp, getpid(), line.UTF8String);
}

#define TEXT(format)                                                             \
    ({                                                                           \
        va_list arguments;                                                       \
        va_start(arguments, format);                                             \
        NSString *line = [[NSString alloc] initWithFormat:format arguments:arguments]; \
        va_end(arguments);                                                       \
        line;                                                                    \
    })

void note(NSString *format, ...) { record(TEXT(format)); }

BOOL say(NSString *format, ...) {
    NSString *line = TEXT(format);
    record(line);
    printf("%s\n", line.UTF8String);
    fflush(stdout);
    return YES;
}

BOOL fail(NSString *format, ...) {
    NSString *line = TEXT(format);
    record([@"error: " stringByAppendingString:line]);
    fprintf(stderr, "%s\n", line.UTF8String);
    return NO;
}

BOOL lockHome(void) {
    if (!makeFolder(gHome)) return NO;
    sLock = open(inHome(@".lock").fileSystemRepresentation, O_RDWR | O_CREAT | O_CLOEXEC, 0600);
    if (sLock < 0) return fail(@"Can't write to %@: %s.", gHome, strerror(errno));
    if (flock(sLock, LOCK_EX | LOCK_NB) == 0) return YES;
    say(@"Waiting for another radianpatch to finish.");
    while (flock(sLock, LOCK_EX) != 0) if (errno != EINTR) return fail(@"Can't lock %@: %s.", gHome, strerror(errno));
    return YES;
}

void unlockHome(void) {
    if (sLock >= 0) close(sLock);
    sLock = -1;
}

#pragma mark Tools and files

int run(NSArray<NSString *> *arguments, NSString **output) {
    NSTask *task = [NSTask new];
    NSPipe *pipe = [NSPipe pipe];
    task.executableURL = [NSURL fileURLWithPath:arguments[0]];
    task.arguments = [arguments subarrayWithRange:NSMakeRange(1, arguments.count - 1)];
    task.standardInput = NSFileHandle.fileHandleWithNullDevice;
    task.standardOutput = task.standardError = pipe;
    if (![task launchAndReturnError:nil]) return -1;
    NSData *data = [pipe.fileHandleForReading readDataToEndOfFile];
    [task waitUntilExit];
    NSString *text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: @"";
    if (output) *output = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    return task.terminationStatus;
}

BOOL check(NSArray<NSString *> *arguments) {
    NSString *output;
    int status = run(arguments, &output);
    return status == 0 || fail(@"%@ failed (%d): %@", arguments[0].lastPathComponent, status, output);
}

BOOL exists(NSString *path) { return [NSFileManager.defaultManager fileExistsAtPath:path]; }

BOOL makeFolder(NSString *path) {
    NSError *error;
    return [NSFileManager.defaultManager createDirectoryAtPath:path withIntermediateDirectories:YES attributes:nil error:&error]
        || fail(@"Can't make %@: %@", path, error.localizedDescription);
}

BOOL removeItem(NSString *path) {
    NSError *error;
    return [NSFileManager.defaultManager removeItemAtPath:path error:&error] || error.code == NSFileNoSuchFileError
        || fail(@"Can't remove %@: %@", path, error.localizedDescription);
}

BOOL copyItem(NSString *from, NSString *to) {
    if (!removeItem(to) || !makeFolder(to.stringByDeletingLastPathComponent)) return NO;
    NSError *error;
    // Takes no extra space where macOS supports it.
    if (clonefile(from.fileSystemRepresentation, to.fileSystemRepresentation, 0) != 0
        && ![NSFileManager.defaultManager copyItemAtPath:from toPath:to error:&error])
        return fail(@"Can't copy %@: %@", from, error.localizedDescription);
    removeQuarantine(to);
    return YES;
}

static NSString *problem(NSString *path, int error) {
    if (![path hasPrefix:[gApp stringByAppendingString:@"/"]] || (error != EPERM && error != EACCES)) return @(strerror(error));
    return @"macOS didn't allow it. Turn on your terminal in System Settings > Privacy & Security > App Management, then try again";
}

BOOL moveFile(NSString *from, NSString *to) {
    return rename(from.fileSystemRepresentation, to.fileSystemRepresentation) == 0
        || fail(@"Can't change %@: %@.", to, problem(to, errno));
}

BOOL swapFolders(NSString *from, NSString *to) {
    return renamex_np(from.fileSystemRepresentation, to.fileSystemRepresentation, RENAME_SWAP) == 0
        || fail(@"Can't change %@: %@.", to, problem(to, errno));
}

void removeQuarantine(NSString *path) {
    char *paths[] = { (char *)path.fileSystemRepresentation, NULL };
    FTS *tree = fts_open(paths, FTS_PHYSICAL | FTS_NOCHDIR, NULL);
    for (FTSENT *entry; tree && (entry = fts_read(tree));)
        if (entry->fts_info != FTS_DP) removexattr(entry->fts_accpath, "com.apple.quarantine", XATTR_NOFOLLOW);
    if (tree) fts_close(tree);
}

#pragma mark Radian

NSString *infoValue(NSString *key) {
    return [NSDictionary dictionaryWithContentsOfFile:inApp(@"Contents/Info.plist")][key];
}

NSString *radianVersion(void) {
    NSString *version = infoValue(@"CFBundleShortVersionString"), *build = infoValue(@"CFBundleVersion");
    return version && build ? [NSString stringWithFormat:@"%@ (%@)", version, build] : nil;
}

/// The first process whose executable matches, or 0.
static pid_t processMatching(BOOL (^match)(const char *path)) {
    char path[PROC_PIDPATHINFO_MAXSIZE];
    pid_t pids[8192];
    int count = proc_listallpids(pids, sizeof pids);
    for (int i = 0; i < count; i++) if (proc_pidpath(pids[i], path, sizeof path) > 0 && match(path)) return pids[i];
    return 0;
}

pid_t radianPID(void) {
    char *wanted = realpath(inApp(@"Contents/MacOS/Radian").fileSystemRepresentation, NULL);
    pid_t pid = wanted ? processMatching(^BOOL(const char *path) { return !strcmp(path, wanted); }) : 0;
    free(wanted);
    return pid;
}

BOOL radianIsUpdating(void) {
    // Sparkle's installer runs from the app, or from a copy in Radian's caches.
    return processMatching(^BOOL(const char *path) {
        const char *name = strrchr(path, '/');
        return name && (!strcmp(name, "/Autoupdate") || !strcmp(name, "/Updater"))
            && (strstr(path, "/studio.lustral.browser/") || strstr(path, inApp(@"").fileSystemRepresentation));
    }) != 0;
}

BOOL waitForQuit(pid_t pid, int seconds) {
    for (int i = 0; i < seconds * 10; i++) {
        if (pid > 0) waitpid(pid, NULL, WNOHANG);  // tests open Radian as a child, which stays around until this
        if (pid <= 0 || (kill(pid, 0) != 0 && errno == ESRCH)) return YES;
        usleep(100000);
    }
    return NO;
}

BOOL quitRadian(void) {
    pid_t pid = radianPID();
    if (!pid) return YES;
    NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
    if (!app || ![app terminate]) kill(pid, SIGTERM);
    return waitForQuit(pid, 60) || fail(@"Radian didn't quit, so nothing was changed. Quit it, then try again.");
}

BOOL openRadian(void) {
    if (!testing()) {
        // Opening can fail for a moment right after Radian quits.
        for (int i = 0; i < 20; i++) {
            if (run(@[ @"/usr/bin/open", gApp ], NULL) == 0) return YES;
            usleep(500000);
        }
        return fail(@"Radian didn't open. Open it yourself to finish.");
    }
    NSString *executable = inApp(@"Contents/MacOS/Radian");
    char *arguments[] = { (char *)executable.fileSystemRepresentation, "--isolated-profile", NULL };  // never your own browsing data
    pid_t pid;
    return posix_spawn(&pid, arguments[0], NULL, NULL, arguments, environ) == 0 || fail(@"Radian didn't open.");
}
