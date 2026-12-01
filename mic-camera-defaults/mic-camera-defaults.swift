// mic-camera-defaults: default macOS mic mode and camera effects for every app.
//
// macOS keeps the Mic Mode and the camera effects (Center Stage, Portrait and
// the rest) per app, with no global default. This agent gives each app the
// defaults below once, then follows the user:
//   - a setting the user changes later is recorded and kept;
//   - at start (login, reboot) a setting that no longer matches the record was
//     reset by macOS, so it is put back, now or once the app can take it.
//
// The mic mode can only be set after the app first opened the mic with Apple's
// voice processing; camera effects can be set for any app ahead of time.
//
// It uses private AVFCapture functions (the ones Control Center calls). An OS
// update can remove them; the agent then exits 2 and the wrapper reports it.
//
//   mic-camera-defaults-agent          run forever (LaunchAgent)
//   mic-camera-defaults-agent --once   one sweep of installed and running apps
//   mic-camera-defaults-agent --status print the recorded settings
import AppKit
import AVFoundation

setvbuf(stdout, nil, _IOLBF, 0)

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("mic-camera-defaults: \(message)\n".utf8))
    exit(2)
}

func log(_ message: String) {
    print("\(ISO8601DateFormatter().string(from: Date())) \(message)")
}

_ = AVCaptureDevice.preferredMicrophoneMode  // loads AVFCapture
func symbol(_ name: String) -> UnsafeMutableRawPointer {
    guard let pointer = dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) else {
        fail("private symbol \(name) is missing; macOS changed it")
    }
    return pointer
}
func constant(_ name: String) -> String {
    symbol(name).assumingMemoryBound(to: NSString.self).pointee as String
}

let mic = "AVControlCenterMicrophoneModesModule"
let video = "AVControlCenterVideoEffectsModule"
let getMode = unsafeBitCast(symbol(mic + "GetMicrophoneModeForBundleID"),
                            to: (@convention(c) (NSString) -> Int).self)
let setMode = unsafeBitCast(symbol(mic + "SetMicrophoneModeForBundleID"),
                            to: (@convention(c) (Int, NSString) -> Void).self)
let getSupportedModes = unsafeBitCast(symbol(mic + "GetSupportedMicrophoneModesForBundleID"),
                                      to: (@convention(c) (NSString) -> AnyObject?).self)
let isEffectSupported = unsafeBitCast(symbol(video + "IsEffectSupportedForBundleID"),
                                      to: (@convention(c) (NSString, NSString) -> Bool).self)
let isEffectEnabled = unsafeBitCast(symbol(video + "IsEffectEnabledForBundleID"),
                                    to: (@convention(c) (NSString, NSString) -> Bool).self)
let setEffectEnabled = unsafeBitCast(symbol(video + "SetEffectEnabledForBundleID"),
                                     to: (@convention(c) (NSString, Bool, NSString) -> Void).self)

func supportedModes(_ id: String) -> [Int] {
    (getSupportedModes(id as NSString) as? [NSNumber])?.map(\.intValue) ?? []
}

struct Setting {
    let name: String
    let defaultValue: Int
    let canSet: (String, Int) -> Bool
    let get: (String) -> Int
    let set: (String, Int) -> Void
}

// Mic modes: 0 Standard, 1 Wide Spectrum, 2 Voice Isolation.
let micMode = Setting(
    name: "mic-mode", defaultValue: 2,
    canSet: { id, value in supportedModes(id).contains(value) },
    get: { id in getMode(id as NSString) },
    set: { id, value in setMode(value, id as NSString) })

func effect(_ name: String, _ constantName: String, on: Bool) -> Setting {
    let key = constant("AVControlCenterVideoEffect" + constantName) as NSString
    return Setting(
        name: name, defaultValue: on ? 1 : 0,
        canSet: { id, _ in isEffectSupported(key, id as NSString) },
        get: { id in isEffectEnabled(key, id as NSString) ? 1 : 0 },
        set: { id, value in setEffectEnabled(key, value == 1, id as NSString) })
}

let settings = [
    micMode,
    effect("center-stage", "CenterStage", on: false),
    effect("portrait", "BackgroundBlur", on: true),
    effect("gesture-reactions", "Gestures", on: false),
]

// State: one line per app and setting, "<bundle id> <setting> <value>": the
// value the agent last saw or set. Delete a line to apply the default again.
let stateDir = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent(".local/state/mic-camera-defaults")
let stateFile = stateDir.appendingPathComponent("settings")
var recorded: [String: Int] = [:]

func readState() -> [String: Int] {
    var state: [String: Int] = [:]
    for line in ((try? String(contentsOf: stateFile, encoding: .utf8)) ?? "").split(separator: "\n") {
        let parts = line.split(separator: " ")
        if parts.count == 3, let value = Int(parts[2]) { state["\(parts[0]) \(parts[1])"] = value }
    }
    return state
}

func writeState() {
    try? FileManager.default.createDirectory(at: stateDir, withIntermediateDirectories: true)
    let text = recorded.keys.sorted().map { "\($0) \(recorded[$0]!)\n" }.joined()
    do { try text.write(to: stateFile, atomically: true, encoding: .utf8) } catch {
        fail("cannot write \(stateFile.path): \(error)")
    }
}

// Records found at start that may have been reset by macOS while the agent was
// not running. They are put back instead of being taken as the user's choice.
var toRestore: Set<String> = []

func put(_ setting: Setting, _ id: String, _ value: Int, _ why: String) {
    let before = setting.get(id)
    setting.set(id, value)
    let after = setting.get(id)
    if after != value { fail("set \(id) \(setting.name) to \(value), but it reads \(after)") }
    log("\(id) \(setting.name): \(before) -> \(value) (\(why))")
}

func apply(_ id: String) {
    for setting in settings {
        let key = "\(id) \(setting.name)"
        guard let wanted = recorded[key] else {
            guard setting.canSet(id, setting.defaultValue) else { continue }
            if setting.get(id) != setting.defaultValue { put(setting, id, setting.defaultValue, "default") }
            recorded[key] = setting.defaultValue
            writeState()
            continue
        }
        if toRestore.contains(key) {
            guard setting.canSet(id, wanted) else { continue }
            if setting.get(id) != wanted { put(setting, id, wanted, "restored after macOS reset it") }
            toRestore.remove(key)
            continue
        }
        let now = setting.get(id)
        if now != wanted, setting.canSet(id, now) {
            recorded[key] = now
            writeState()
            log("\(id) \(setting.name): user chose \(now)")
        }
    }
}

func sweep(_ ids: [String]) {
    recorded = readState()
    Set(ids).forEach(apply)
}

func installedApps() -> [String] {
    let home = FileManager.default.homeDirectoryForCurrentUser.path
    var ids: [String] = []
    for root in ["/Applications", "/System/Applications", "\(home)/Applications"] {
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

func recordedApps() -> [String] {
    recorded.keys.compactMap { $0.split(separator: " ").first.map(String.init) }
}

let usage = "usage: mic-camera-defaults-agent [--once | --status]"
let args = Array(CommandLine.arguments.dropFirst())
if args == ["--help"] { print(usage); exit(0) }
if args.count > 1 || !(args.isEmpty || args == ["--once"] || args == ["--status"]) {
    FileHandle.standardError.write(Data("\(usage)\n".utf8))
    exit(64)
}

recorded = readState()
if args.first == "--status" {
    for key in recorded.keys.sorted() {
        let parts = key.split(separator: " ").map(String.init)
        let now = settings.first { $0.name == parts[1] }?.get(parts[0])
        print(key, "recorded", recorded[key]!, "now", now.map(String.init) ?? "?")
    }
    exit(0)
}

// Everything recorded before this start may have been reset by macOS.
toRestore = Set(recorded.keys)
sweep(installedApps() + runningApps() + recordedApps())
if args.first == "--once" { exit(0) }
if !toRestore.isEmpty {
    log("\(toRestore.count) settings wait until their app can take them again")
}

// An app registers its mic modes the first time it opens voice processing.
let micModesChanged = Notification.Name(constant(mic + "SupportedMicrophoneModesDidChangeNotification"))
let bundleKey = constant("AVControlCenterModulesNotificationBundleIdentifierKey")
NotificationCenter.default.addObserver(forName: micModesChanged, object: nil, queue: .main) { note in
    if let id = note.userInfo?[bundleKey] as? String { sweep([id]) }
}
// Running apps every 10 seconds; installed apps every 10 minutes, so a newly
// installed app gets its camera defaults before its first call.
Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { _ in
    sweep(runningApps() + toRestore.compactMap { $0.split(separator: " ").first.map(String.init) })
}
Timer.scheduledTimer(withTimeInterval: 600, repeats: true) { _ in sweep(installedApps()) }

let jobStatus = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent(".local/bin/job-status")
func reportHealthy() {
    let process = Process()
    process.executableURL = jobStatus
    process.arguments = ["ok", "mic-camera-defaults", "--max-age", "26"]
    try? process.run()
}
reportHealthy()
Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { _ in reportHealthy() }

log("watching; \(recorded.count) settings recorded")
RunLoop.main.run()
