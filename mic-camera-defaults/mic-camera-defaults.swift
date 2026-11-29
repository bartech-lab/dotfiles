// mic-voice-isolation: give every app the macOS "Voice Isolation" mic mode.
//
// macOS keeps the mic mode per app and only lets it be set for an app that has
// opened the mic with Apple's voice processing at least once. This agent sets
// Voice Isolation the first time it sees each such app, then never touches that
// app again, so a later manual choice in the Mic Mode menu sticks.
//
// It uses private AVFCapture functions (the ones Control Center calls). An OS
// update can remove them; the agent then exits 2 and the wrapper reports it.
//
//   mic-voice-isolation-agent          run forever (LaunchAgent)
//   mic-voice-isolation-agent --once   one sweep of installed and running apps
//   mic-voice-isolation-agent --status print mode and supported modes per app
import AppKit
import AVFoundation

setvbuf(stdout, nil, _IOLBF, 0)

let voiceIsolation = 2
let prefix = "AVControlCenterMicrophoneModesModule"

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("mic-voice-isolation: \(message)\n".utf8))
    exit(2)
}

func log(_ message: String) {
    print("\(ISO8601DateFormatter().string(from: Date())) \(message)")
}

_ = AVCaptureDevice.preferredMicrophoneMode  // loads AVFCapture
func symbol(_ name: String) -> UnsafeMutableRawPointer {
    guard let pointer = dlsym(UnsafeMutableRawPointer(bitPattern: -2), prefix + name) else {
        fail("private function \(prefix + name) is missing; macOS changed it")
    }
    return pointer
}

let getMode = unsafeBitCast(symbol("GetMicrophoneModeForBundleID"),
                            to: (@convention(c) (NSString) -> Int).self)
let setMode = unsafeBitCast(symbol("SetMicrophoneModeForBundleID"),
                            to: (@convention(c) (Int, NSString) -> Void).self)
let getSupported = unsafeBitCast(symbol("GetSupportedMicrophoneModesForBundleID"),
                                 to: (@convention(c) (NSString) -> AnyObject?).self)
let supportedChanged = symbol("SupportedMicrophoneModesDidChangeNotification")
    .assumingMemoryBound(to: NSString.self).pointee as String

func supported(_ id: String) -> [Int] {
    (getSupported(id as NSString) as? [NSNumber])?.map(\.intValue) ?? []
}

let stateDir = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent(".local/state/mic-voice-isolation")
let doneFile = stateDir.appendingPathComponent("done")
func readDone() -> Set<String> {
    Set(((try? String(contentsOf: doneFile, encoding: .utf8)) ?? "")
        .split(separator: "\n").map(String.init))
}
var done = readDone()

// Re-read the list on every sweep, so a line deleted by hand is set again.
func sweep(_ ids: [String]) {
    done = readDone()
    ids.forEach(apply)
}

func markDone(_ id: String) {
    done.insert(id)
    try? FileManager.default.createDirectory(at: stateDir, withIntermediateDirectories: true)
    let sorted = done.sorted().joined(separator: "\n") + "\n"
    do { try sorted.write(to: doneFile, atomically: true, encoding: .utf8) } catch {
        fail("cannot write \(doneFile.path): \(error)")
    }
}

func apply(_ id: String) {
    if done.contains(id) || !supported(id).contains(voiceIsolation) { return }
    let before = getMode(id as NSString)
    if before != voiceIsolation {
        setMode(voiceIsolation, id as NSString)
        let after = getMode(id as NSString)
        if after != voiceIsolation { fail("set \(id) to Voice Isolation, but it reads \(after)") }
        log("\(id): mode \(before) -> Voice Isolation")
    }
    markDone(id)
}

func installedApps() -> [String] {
    let home = FileManager.default.homeDirectoryForCurrentUser.path
    let roots = ["/Applications", "/System/Applications", "\(home)/Applications"]
    var ids: [String] = []
    for root in roots {
        guard let walker = FileManager.default.enumerator(
            at: URL(fileURLWithPath: root), includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]) else { continue }
        for case let url as URL in walker where url.pathExtension == "app" {
            walker.skipDescendants()
            if let id = Bundle(url: url)?.bundleIdentifier { ids.append(id) }
        }
    }
    return ids
}

func runningApps() -> [String] {
    NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)
}

let usage = "usage: mic-voice-isolation-agent [--once | --status]"
let args = Array(CommandLine.arguments.dropFirst())
if args == ["--help"] { print(usage); exit(0) }
if args.count > 1 || !(args.isEmpty || args == ["--once"] || args == ["--status"]) {
    FileHandle.standardError.write(Data("\(usage)\n".utf8))
    exit(64)
}
if args.first == "--status" {
    for id in Set(installedApps() + runningApps()).sorted() where !supported(id).isEmpty {
        print(id, "mode", getMode(id as NSString), "supported", supported(id),
              done.contains(id) ? "done" : "")
    }
    exit(0)
}

sweep(installedApps() + runningApps())
if args.first == "--once" { exit(0) }

// A handled app that no longer reads Voice Isolation was changed by hand, or
// macOS dropped the setting. Log it so a reset by macOS shows up.
for id in done.sorted() where getMode(id as NSString) != voiceIsolation {
    log("\(id): handled earlier, now mode \(getMode(id as NSString)) (left as is)")
}

// An app registers its mic modes the first time it opens voice processing.
// React at once to the notification, and sweep running apps as a fallback.
NotificationCenter.default.addObserver(forName: Notification.Name(supportedChanged),
                                       object: nil, queue: .main) { note in
    if let id = note.userInfo?["AVControlCenterModulesNotificationBundleIdentifierKey"] as? String {
        sweep([id])
    }
}
Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { _ in sweep(runningApps()) }

let jobStatus = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent(".local/bin/job-status")
func reportHealthy() {
    let process = Process()
    process.executableURL = jobStatus
    process.arguments = ["ok", "mic-voice-isolation", "--max-age", "26"]
    try? process.run()
}
reportHealthy()
Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { _ in reportHealthy() }

log("watching; \(done.count) apps already handled")
RunLoop.main.run()
