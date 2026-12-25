#import "Sparkle.h"
#include <libkern/OSByteOrder.h>
#include <mach-o/fat.h>
#include <mach-o/loader.h>

NSString *const kLink = @"Contents/Frameworks/RadianTweaks.dylib";
// Sparkle's header has room for one short path, so this can't be the add-on's full one.
static const char kLoad[] = "@rpath/RadianTweaks.dylib";

NSString *sparklePath(void) { return inApp(@"Contents/Frameworks/Sparkle.framework/Versions/B"); }

/// The Apple silicon part of a Mach-O file, which is all Radian uses.
static NSData *arm64(NSString *path) {
    NSData *data = [NSData dataWithContentsOfFile:path];
    if (data.length < sizeof(struct mach_header_64)) return nil;
    const struct fat_header *fat = data.bytes;
    if (fat->magic == FAT_CIGAM) {
        const struct fat_arch *archs = (const void *)(fat + 1);
        uint32_t count = OSSwapBigToHostInt32(fat->nfat_arch), found = 0;
        if (sizeof *fat + (uint64_t)count * sizeof *archs > data.length) return nil;
        while (found < count && OSSwapBigToHostInt32(archs[found].cputype) != (uint32_t)CPU_TYPE_ARM64) found++;
        if (found == count) return nil;
        uint64_t offset = OSSwapBigToHostInt32(archs[found].offset), size = OSSwapBigToHostInt32(archs[found].size);
        if (offset + size > data.length) return nil;
        data = [data subdataWithRange:NSMakeRange(offset, size)];
    }
    const struct mach_header_64 *header = data.bytes;
    BOOL valid = data.length > sizeof *header && header->magic == MH_MAGIC_64 && header->cputype == CPU_TYPE_ARM64
        && sizeof *header + header->sizeofcmds <= data.length;
    return valid ? data : nil;
}

/// Calls visit for each load command. NO if they don't add up.
static BOOL eachCommand(NSData *data, void (^visit)(const struct load_command *command)) {
    const struct mach_header_64 *header = data.bytes;
    const char *next = (const char *)(header + 1), *end = next + header->sizeofcmds;
    for (uint32_t i = 0; i < header->ncmds; i++) {
        const struct load_command *command = (const void *)next;
        if (end - next < (long)sizeof *command || command->cmdsize < sizeof *command || command->cmdsize > end - next) return NO;
        visit(command);
        next += command->cmdsize;
    }
    return YES;
}

BOOL isPatched(void) {
    NSData *data = arm64([sparklePath() stringByAppendingPathComponent:@"Sparkle"]);
    __block BOOL found = NO;
    if (data) eachCommand(data, ^(const struct load_command *command) {
        if (command->cmd != LC_LOAD_WEAK_DYLIB || command->cmdsize < sizeof(struct dylib_command)) return;
        uint32_t offset = ((const struct dylib_command *)command)->dylib.name.offset;
        if (offset + sizeof kLoad <= command->cmdsize && !memcmp((const char *)command + offset, kLoad, sizeof kLoad)) found = YES;
    });
    return found;
}

BOOL isOfficial(NSString **problem) {
    NSString *requirement = testing() ? env("RADIANPATCH_REQUIREMENT") : nil;
    requirement = requirement ?: @"anchor apple generic and identifier \"studio.lustral.browser\" and certificate leaf[subject.OU] = \"HC9H2R7Z77\"";
    return run(@[ @"/usr/bin/codesign", @"--verify", @"--deep", @"--strict", @"-R", [@"=" stringByAppendingString:requirement], gApp ], problem) == 0;
}

static BOOL addLoadCommand(NSString *path) {
    NSMutableData *data = [arm64(path) mutableCopy];
    if (!data) return fail(@"%@ isn't an Apple silicon library.", path);
    __block uint64_t firstSection = data.length;
    BOOL valid = eachCommand(data, ^(const struct load_command *command) {
        if (command->cmd != LC_SEGMENT_64) return;
        const struct segment_command_64 *segment = (const void *)command;
        const struct section_64 *sections = (const void *)(segment + 1);
        if (sizeof *segment + (uint64_t)segment->nsects * sizeof *sections > segment->cmdsize) return;
        for (uint32_t i = 0; i < segment->nsects; i++) if (sections[i].offset) firstSection = MIN(firstSection, sections[i].offset);
    });
    struct mach_header_64 *header = data.mutableBytes;
    uint32_t size = (sizeof(struct dylib_command) + sizeof kLoad + 7) & ~7u;
    uint64_t end = sizeof *header + header->sizeofcmds;
    char *place = (char *)header + end;
    // codesign adds a command of its own afterwards.
    BOOL room = valid && end + size + sizeof(struct linkedit_data_command) <= firstSection;
    for (uint32_t i = 0; room && i < size; i++) room = !place[i];
    if (!room) return fail(@"RadianTweaks doesn't work with this version of Radian yet: there's no room to load it.");
    *(struct dylib_command *)place = (struct dylib_command){ LC_LOAD_WEAK_DYLIB, size, { { sizeof(struct dylib_command) }, 2, 0x10000, 0x10000 } };
    memcpy(place + sizeof(struct dylib_command), kLoad, sizeof kLoad);
    header->ncmds++;
    header->sizeofcmds += size;
    NSError *error;
    return [data writeToFile:path options:0 error:&error] || fail(@"Can't write %@: %@", path, error.localizedDescription);
}

BOOL patchSparkle(NSString *copy) {
    NSString *binary = [copy stringByAppendingPathComponent:@"Sparkle"];
    return check(@[ @"/usr/bin/codesign", @"--remove-signature", binary ]) && addLoadCommand(binary)
        && check(@[ @"/usr/bin/codesign", @"--force", @"--sign", @"-", copy ]);
}
