// radiantweaks: adds RadianTweaks to the installed Radian, and takes it out again.
//
// Only the bundled Sparkle framework changes. It gains one weak load command and
// an ad-hoc signature. Radian's own executable keeps the developer's signature,
// so activation and keychain items keep working, and Radian still opens if the
// add-on goes missing.
import Foundation

struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ text: String) { description = text }
}

let files = FileManager.default
let bundleID = "studio.lustral.browser"
let teamID = "HC9H2R7Z77"
let dylibName = "RadianTweaks.dylib"
let loadName = "@rpath/RadianTweaks.dylib"

struct Paths {
    var app: URL
    var support: URL
    var frameworks: URL { app.appending(path: "Contents/Frameworks") }
    var sparkle: URL { frameworks.appending(path: "Sparkle.framework/Versions/B") }
    var link: URL { frameworks.appending(path: dylibName) }
    var dylib: URL { support.appending(path: dylibName) }
    var tool: URL { support.appending(path: "radiantweaks") }

    func info(_ key: String) -> String {
        let plist = NSDictionary(contentsOf: app.appending(path: "Contents/Info.plist"))
        return plist?[key] as? String ?? "unknown"
    }
    var version: String { info("CFBundleShortVersionString") }
    var original: URL { support.appending(path: "originals/\(version)-\(info("CFBundleVersion"))/B") }
}

@discardableResult
func run(_ tool: String, _ arguments: [String]) throws -> String {
    let process = Process(), pipe = Pipe()
    process.executableURL = URL(filePath: tool)
    process.arguments = arguments
    process.standardOutput = pipe
    process.standardError = pipe
    try process.run()
    let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
        throw Failure("\(tool) failed: \(output.trimmingCharacters(in: .whitespacesAndNewlines))")
    }
    return output
}

// MARK: Mach-O

extension Data {
    func u32(_ offset: Int) -> UInt32 {
        withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self) }
    }
    mutating func put(_ value: UInt32, at offset: Int) {
        Swift.withUnsafeBytes(of: value) { replaceSubrange(offset..<offset + 4, with: $0) }
    }
}

func arm64Slice(of file: URL) throws -> Data {
    let data = try Data(contentsOf: file)
    guard data.count > 32 else { throw Failure("\(file.path) is not a Mach-O file") }
    if data.u32(0) == MH_MAGIC_64 { return data }
    guard data.u32(0) == FAT_CIGAM else { throw Failure("\(file.path) is not a Mach-O file") }
    for index in 0..<Int(data.u32(4).byteSwapped) {
        let entry = 8 + index * 20
        guard entry + 20 <= data.count else { break }
        guard data.u32(entry).byteSwapped == UInt32(bitPattern: CPU_TYPE_ARM64) else { continue }
        let start = Int(data.u32(entry + 8).byteSwapped), size = Int(data.u32(entry + 12).byteSwapped)
        guard start + size <= data.count else { break }
        return Data(data[start..<start + size])
    }
    throw Failure("\(file.path) has no arm64 code")
}

struct LoadCommands {
    var dylibs: [String] = []
    var end = 0
    var firstSection = Int.max

    init(_ data: Data) throws {
        guard data.count > 32, data.u32(0) == MH_MAGIC_64 else { throw Failure("not a 64-bit Mach-O file") }
        end = 32 + Int(data.u32(20))
        firstSection = data.count
        guard end <= data.count else { throw Failure("malformed load commands") }
        var offset = 32
        for _ in 0..<data.u32(16) {
            guard offset + 8 <= end else { throw Failure("malformed load commands") }
            let command = data.u32(offset), size = Int(data.u32(offset + 4))
            guard size >= 8, offset + size <= end else { throw Failure("malformed load commands") }
            if command == LC_LOAD_DYLIB || command == LC_LOAD_WEAK_DYLIB {
                let name = data[(offset + Int(data.u32(offset + 8)))..<(offset + size)].prefix { $0 != 0 }
                dylibs.append(String(decoding: name, as: UTF8.self))
            } else if command == LC_SEGMENT_64 {
                for section in 0..<Int(data.u32(offset + 64)) {
                    let start = Int(data.u32(offset + 72 + section * 80 + 48))
                    if start > 0 { firstSection = min(firstSection, start) }
                }
            }
            offset += size
        }
    }
}

/// Appends a weak load command. The code signature must already be removed.
func addLoadCommand(to file: URL) throws {
    var data = try Data(contentsOf: file)
    let commands = try LoadCommands(data)
    let name = Data(loadName.utf8) + [0]
    let size = (24 + name.count + 7) & ~7
    // codesign adds its own 16-byte command afterwards.
    guard commands.end + size + 16 <= commands.firstSection,
          data[commands.end..<commands.end + size].allSatisfy({ $0 == 0 })
    else { throw Failure("this version of Radian has no room to load RadianTweaks") }
    var command = Data()
    for value in [UInt32(LC_LOAD_WEAK_DYLIB), UInt32(size), 24, 2, 0x10000, 0x10000] {
        Swift.withUnsafeBytes(of: value) { command.append(contentsOf: $0) }
    }
    command.append(name)
    command.append(Data(count: size - command.count))
    data.replaceSubrange(commands.end..<commands.end + size, with: command)
    data.put(data.u32(16) + 1, at: 16)
    data.put(data.u32(20) + UInt32(size), at: 20)
    try data.write(to: file)
}

// MARK: Commands

func isPatched(_ paths: Paths) throws -> Bool {
    try LoadCommands(arm64Slice(of: paths.sparkle.appending(path: "Sparkle"))).dylibs.contains(loadName)
}

func verifyOfficial(_ paths: Paths) throws {
    let requirement = "=anchor apple generic and identifier \"\(bundleID)\" and certificate leaf[subject.OU] = \"\(teamID)\""
    do { try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", "-R", requirement, paths.app.path]) }
    catch { throw Failure("\(paths.app.path) isn't an unmodified copy of Radian. Reinstall Radian, then try again.\n\(error)") }
}

/// Swaps in `source` by rename, so a running Radian keeps the files it has mapped.
func replaceSparkle(_ paths: Paths, with source: URL) throws {
    let staged = paths.sparkle.deletingLastPathComponent().appending(path: ".radiantweaks-\(getpid())")
    try? files.removeItem(at: staged)
    defer { try? files.removeItem(at: staged) }
    try files.copyItem(at: source, to: staged)
    guard renamex_np(staged.path, paths.sparkle.path, UInt32(RENAME_SWAP)) == 0 else {
        throw Failure("can't change \(paths.app.path): \(String(cString: strerror(errno))). "
            + "Allow your terminal under System Settings > Privacy & Security > App Management.")
    }
}

func copyOver(_ source: URL, _ target: URL) throws {
    guard source.standardizedFileURL != target.standardizedFileURL else { return }
    let staged = target.deletingLastPathComponent().appending(path: ".\(target.lastPathComponent).new")
    try? files.removeItem(at: staged)
    try files.copyItem(at: source, to: staged)
    guard rename(staged.path, target.path) == 0 else { throw Failure("can't write \(target.path)") }
}

func install(_ paths: Paths) throws {
    let here = Bundle.main.executableURL!.resolvingSymlinksInPath().deletingLastPathComponent()
    let built = here.appending(path: dylibName)
    guard files.fileExists(atPath: built.path) else { throw Failure("\(built.path) is missing. Run make first.") }
    let patched = try isPatched(paths)
    if !patched { try verifyOfficial(paths) }

    try files.createDirectory(at: paths.support, withIntermediateDirectories: true)
    try copyOver(built, paths.dylib)
    try copyOver(Bundle.main.executableURL!.resolvingSymlinksInPath(), paths.tool)
    guard !patched else { return print("Updated RadianTweaks. Quit and reopen Radian to load it.") }

    let original = paths.original
    try? files.removeItem(at: original)
    try files.createDirectory(at: original.deletingLastPathComponent(), withIntermediateDirectories: true)
    try files.copyItem(at: paths.sparkle, to: original)

    let work = paths.support.appending(path: "staged/B")
    try? files.removeItem(at: work)
    defer { try? files.removeItem(at: work.deletingLastPathComponent()) }
    try files.createDirectory(at: work.deletingLastPathComponent(), withIntermediateDirectories: true)
    try files.copyItem(at: paths.sparkle, to: work)
    let binary = work.appending(path: "Sparkle")
    try arm64Slice(of: binary).write(to: binary)
    try run("/usr/bin/codesign", ["--remove-signature", binary.path])
    try addLoadCommand(to: binary)
    try run("/usr/bin/codesign", ["--force", "--sign", "-", work.path])

    try? files.removeItem(at: paths.link)
    try files.createSymbolicLink(at: paths.link, withDestinationURL: paths.dylib)
    do { try replaceSparkle(paths, with: work) } catch {
        try? files.removeItem(at: paths.link)
        throw error
    }
    print("Installed RadianTweaks in Radian \(paths.version). Quit and reopen Radian, then open Settings > Tweaks.")
}

func uninstall(_ paths: Paths) throws {
    if try isPatched(paths) {
        guard files.fileExists(atPath: paths.original.path) else {
            throw Failure("the original files for Radian \(paths.version) are missing. Reinstall Radian to remove RadianTweaks.")
        }
        try replaceSparkle(paths, with: paths.original)
    }
    if (try? files.destinationOfSymbolicLink(atPath: paths.link.path)) != nil { try files.removeItem(at: paths.link) }
    try verifyOfficial(paths)
    print("Restored the original Radian \(paths.version). Quit and reopen Radian to finish.")
}

func status(_ paths: Paths) throws {
    let patched = try isPatched(paths)
    print("Radian \(paths.version): \(patched ? "RadianTweaks installed" : "original")")
    if patched, !files.fileExists(atPath: paths.link.path) {
        print("The add-on is missing, so no tweaks load. Run radiantweaks install.")
    }
}

let usage = """
usage: radiantweaks <command> [--app <path to Radian.app>]

  install    add RadianTweaks to Radian, or update it
  uninstall  put the original Radian back
  status     show whether RadianTweaks is installed
"""

do {
    var arguments = Array(CommandLine.arguments.dropFirst())
    var app = URL(filePath: "/Applications/Radian.app")
    if let flag = arguments.firstIndex(of: "--app") {
        guard flag + 1 < arguments.count else { throw Failure(usage) }
        app = URL(filePath: arguments[flag + 1])
        arguments.removeSubrange(flag...flag + 1)
    }
    let environment = ProcessInfo.processInfo.environment
    let support = environment["RADIANTWEAKS_HOME"].map { URL(filePath: $0) }
        ?? URL.applicationSupportDirectory.appending(path: "RadianTweaks")
    let paths = Paths(app: app.standardizedFileURL, support: support.standardizedFileURL)
    guard arguments.count == 1 else { throw Failure(usage) }
    guard ["install", "uninstall", "status"].contains(arguments[0]) else { throw Failure(usage) }
    guard files.fileExists(atPath: paths.sparkle.path) else { throw Failure("no Radian at \(paths.app.path)") }
    switch arguments[0] {
    case "install": try install(paths)
    case "uninstall": try uninstall(paths)
    default: try status(paths)
    }
} catch {
    FileHandle.standardError.write(Data("\(error)\n".utf8))
    exit(1)
}
