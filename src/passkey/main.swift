// safari-passkey makes one passkey request in Safari for the Passkeys tweak. The request is a line of JSON on
// standard input, which stays open for as long as the answer is wanted. The answer is JSON on standard output.
//
// Safari only shows a passkey prompt in a window that's visible and in front. So the site is loaded in a
// window behind Radian first. That one opens a small pop-up, and only the pop-up comes to the front.
import AppKit
import MachO

struct Request: Decodable {
    let kind, origin: String
    let center: [Double]
}

enum Problem: Error {
    case missing(String)        // something people have to turn on: automation or javascript
    case failed(String)
    case closed                 // the window, by someone who doesn't want to sign in
    case script(Int, String)
}

/// As wide as the prompt, which hangs below the title bar and covers the rest.
let size = (width: 486.0, height: 100.0)

nonisolated(unsafe) var cancelled = false

func pause(_ seconds: Double) throws {
    RunLoop.current.run(until: Date(timeIntervalSinceNow: seconds))
    if cancelled { throw Problem.failed("Cancelled.") }
}

func wait(_ seconds: Double, or problem: Problem, until ready: () throws -> Bool) throws {
    let end = Date(timeIntervalSinceNow: seconds)
    while try !ready() {
        if Date() > end { throw problem }
        try pause(0.05)
    }
}

// MARK: Safari

let safariID = "com.apple.Safari"
var safari: NSRunningApplication? { NSRunningApplication.runningApplications(withBundleIdentifier: safariID).first { !$0.isTerminated } }

@discardableResult func tell(_ script: String) throws -> NSAppleEventDescriptor {
    var error: NSDictionary?
    let result = NSAppleScript(source: "tell application id \"\(safariID)\"\n\(script)\nend tell")?.executeAndReturnError(&error)
    guard let result, error == nil else {
        let number = error?[NSAppleScript.errorNumber] as? Int ?? 0
        if number == errAEEventNotPermitted { throw Problem.missing("automation") }
        throw Problem.script(number, error?[NSAppleScript.errorMessage] as? String ?? "")
    }
    return result
}

func quote(_ text: String) -> String {
    "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
}

struct Window {
    let id: Int32

    /// A window is found by something in its address or title, because opening one doesn't say which it is.
    init(_ name: String) throws {
        var found: Int32 = 0
        try wait(20, or: .failed("Safari didn't open a window.")) {
            found = (try? tell("""
                repeat with each in windows
                    try
                        if URL of current tab of each contains \(quote(name)) or name of each contains \(quote(name)) then return id of each
                    end try
                end repeat
                return 0
                """).int32Value) ?? 0
            if found == 0 { try tell("count windows") }  // for what's wrong, if it isn't that
            return found != 0
        }
        id = found
    }

    func run(_ script: String) throws -> String {
        do {
            return try tell("do JavaScript \(quote(script)) in current tab of window id \(id)").stringValue ?? ""
        } catch Problem.script(let number, let message) {
            if number == errAENoSuchObject { throw Problem.closed }
            if number == 8 || message.contains("Allow JavaScript from Apple Events") { throw Problem.missing("javascript") }
            throw Problem.script(number, message)
        }
    }

    func close() { _ = try? tell("close window id \(id)") }
}

// MARK: The request

func ask(_ request: Request, _ json: String) throws -> String {
    let name = "radiantweaks-" + UUID().uuidString
    // robots.txt is on the site, but isn't one of its pages.
    let address = "\(request.origin)/robots.txt#\(name)"
    if safari != nil {
        try tell("make new document with properties {URL:\(quote(address))}")
    } else {
        guard let url = URL(string: address), let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: safariID) else { throw Problem.failed("Safari can't be opened.") }
        let options = NSWorkspace.OpenConfiguration()
        options.activates = false
        options.addsToRecentItems = false
        NSWorkspace.shared.open([url], withApplicationAt: app, configuration: options)
    }

    let page = try Window(name)
    let popup: Window
    do {
        defer { page.close() }
        try wait(20, or: .failed("Safari couldn't open \(request.origin).")) {
            try page.run("document.readyState + location.origin") == "complete" + request.origin
        }
        _ = try page.run("open('', '', 'popup,width=\(size.width),height=\(size.height)').document.title = '\(name)-popup'")
        popup = try Window(name + "-popup")
    }
    defer { popup.close() }

    let left = Int(request.center[0] - size.width / 2), top = Int(request.center[1] - size.height)
    try tell("set bounds of window id \(popup.id) to {\(left), \(top), \(left + Int(size.width)), \(top + Int(size.height))}")
    safari?.activate()
    try wait(10, or: .failed("Safari didn't come to the front.")) { try popup.run("String(document.hasFocus())") == "true" }

    _ = try popup.run(embedded("__safari_js").replacingOccurrences(of: "REQUEST", with: json))
    var answer = ""
    try wait(5 * 60, or: .failed("The passkey request timed out.")) {
        try pause(0.1)
        answer = try popup.run("JSON.stringify(window.answer) || ''")
        return !answer.isEmpty
    }
    return answer
}

func embedded(_ section: String) -> String {
    var size: UInt = 0
    let start = getsectiondata(#dsohandle.assumingMemoryBound(to: mach_header_64.self), "__TEXT", section, &size)
    return String(decoding: UnsafeBufferPointer(start: start, count: Int(size)), as: UTF8.self)
}

/// macOS holds Radian responsible for what it starts, and refuses to let it control Safari without asking,
/// because Radian isn't signed for that. So this starts itself over, responsible for itself. Chromium does the
/// same for the programs that extensions talk to.
func standAlone() {
    guard CommandLine.arguments.count == 1, let path = Bundle.main.executablePath,
          let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_spawnattrs_setdisclaim") else { return }
    let disclaim = unsafeBitCast(symbol, to: (@convention(c) (UnsafeMutablePointer<posix_spawnattr_t?>, Int32) -> Int32).self)
    var attributes: posix_spawnattr_t?
    posix_spawnattr_init(&attributes)
    posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETEXEC))  // in place of this process, not next to it
    guard disclaim(&attributes, 1) == 0 else { return }
    var arguments = [strdup(path), strdup("--alone"), nil]
    posix_spawn(nil, path, nil, &attributes, &arguments, environ)
}

/// Radian may have quit by now.
func reply(_ answer: String) { try? FileHandle.standardOutput.write(contentsOf: Data(answer.utf8)) }

func reply(_ answer: [String: Any]) {
    if let data = try? JSONSerialization.data(withJSONObject: answer) { reply(String(decoding: data, as: UTF8.self)) }
}

standAlone()
signal(SIGPIPE, SIG_IGN)
signal(SIGTERM) { _ in cancelled = true }  // macOS can stop this along with Radian, and Safari has to be put back first
guard let line = readLine(), let request = try? JSONDecoder().decode(Request.self, from: Data(line.utf8)), request.center.count == 2,
      ["get", "create"].contains(request.kind) else { exit(1) }
Thread.detachNewThread {
    while readLine() != nil {}
    cancelled = true
}

let front = NSWorkspace.shared.frontmostApplication, wasOpen = safari != nil
do {
    reply(try ask(request, line))
} catch Problem.missing(let what) {
    reply(["missing": what])
    // Without permission there's no closing just the window.
    if what == "automation", !wasOpen { safari?.terminate() }
} catch Problem.closed {
    reply(["error": ["name": "NotAllowedError", "message": "The Safari window was closed."]])
} catch Problem.failed(let message) {
    reply(["error": ["name": "NotAllowedError", "message": message]])
} catch Problem.script(let number, let message) {
    reply(["error": ["name": "NotAllowedError", "message": "Safari: \(message) (\(number))"]])
}
try? FileHandle.standardOutput.close()  // Radian has the answer, so the page can go on

if NSWorkspace.shared.frontmostApplication?.bundleIdentifier == safariID { front?.activate() }
// Leave Safari as it was, unless someone has started using it. Its windows take a moment to close.
cancelled = false
if !wasOpen, let safari {
    try? wait(2, or: .closed) { try tell("count windows").int32Value == 0 }
    if (try? tell("count windows").int32Value) == 0 {
        safari.terminate()
        try? wait(5, or: .closed) { safari.isTerminated }
    }
}
