import AppKit
import CoreAudio
import Observation

/// An app as the person knows it. Browsers and others play sound from helper
/// processes, so several processes can belong to one.
struct AudioApp: Identifiable, Equatable {
    /// The bundle identifier, or the path of a program without one.
    let id: String
    let name: String
    /// The app, or the program, whose icon it is.
    let file: URL?

    /// Only asked for by what draws it: macOS can take seconds over the first icon after a start.
    @MainActor var icon: NSImage? { file.map { NSWorkspace.shared.icon(forFile: $0.path) } }

    static func == (one: AudioApp, other: AudioApp) -> Bool { one.id == other.id }
}

/// Which apps are playing sound and which are listening to a microphone. Core
/// Audio tells (macOS 14.2 and later); nothing is heard or recorded for it.
@MainActor
@Observable
final class AudioProcesses {
    static let shared = AudioProcesses()

    struct Item: Equatable {
        let object: AudioObjectID
        let app: AudioApp
        var isPlaying: Bool
        var isListening: Bool
    }

    private(set) var items: [Item] = []
    /// Apps that have played something since Xotch started, so one that's paused can still be found.
    private(set) var heard: [AudioApp] = []
    @ObservationIgnored private var apps: [AudioObjectID: AudioApp?] = [:]
    @ObservationIgnored private var listWatch: AudioWatch?
    @ObservationIgnored private var watches: [AudioObjectID: [AudioWatch]] = [:]

    private init() {}

    /// Starts watching; called at launch.
    func start() {
        listWatch = AudioWatch(.system, kAudioHardwarePropertyProcessObjectList) { AudioProcesses.shared.changed() }
        refresh()
    }

    /// Running apps to list with a volume: those playing now first, then those that did.
    var playable: [AudioApp] {
        let running = Set(items.map(\.app.id))
        let playing = Set(items.filter(\.isPlaying).map(\.app.id))
        return heard.filter { running.contains($0.id) }.sorted {
            playing.contains($0.id) != playing.contains($1.id) ? playing.contains($0.id)
                : $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    func isPlaying(_ app: AudioApp) -> Bool { items.contains { $0.isPlaying && $0.app.id == app.id } }

    /// Apps using a microphone now.
    var listening: [AudioApp] {
        items.filter(\.isListening).reduce(into: []) { list, item in
            if !list.contains(item.app) { list.append(item.app) }
        }
    }

    /// Looks now and once more when things have settled, as the news can come before the facts.
    func changed() {
        refresh()
        settle?.cancel()
        settle = Task {
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { refresh() }
        }
    }
    @ObservationIgnored private var settle: Task<Void, Never>?

    private func refresh() {
        let objects = AudioObjectID.system.readObjects(kAudioHardwarePropertyProcessObjectList)
        let known = Set(objects)
        apps = apps.filter { known.contains($0.key) }
        watches = watches.filter { known.contains($0.key) }
        var new: [Item] = []
        for object in objects {
            if apps[object] == nil {
                let found = Self.app(of: object)
                apps[object] = .some(found)
                if found != nil {
                    // Core Audio never says that "is running output" or "input" changed,
                    // only that the process started, stopped or took another device.
                    watches[object] = [
                        AudioWatch(object, kAudioProcessPropertyIsRunning) { AudioProcesses.shared.changed() },
                        AudioWatch(object, kAudioProcessPropertyDevices, kAudioObjectPropertyScopeWildcard) { AudioProcesses.shared.changed() },
                    ]
                }
            }
            guard let app = apps[object] ?? nil else { continue }
            new.append(Item(object: object, app: app,
                            isPlaying: object.readFlag(kAudioProcessPropertyIsRunningOutput),
                            isListening: object.readFlag(kAudioProcessPropertyIsRunningInput)))
        }
        for item in new where item.isPlaying && !heard.contains(item.app) { heard.append(item.app) }
        guard new != items else { return }
        items = new
        AppVolumes.shared.update()
        SensorWatch.shared.update()
    }

    // MARK: - Whose process is it

    /// The app behind a process, or nil for parts of macOS and Xotch itself.
    private static func app(of object: AudioObjectID) -> AudioApp? {
        guard let pid = object.read(kAudioProcessPropertyPID, start: pid_t(0)), pid > 0,
              pid != ProcessInfo.processInfo.processIdentifier else { return nil }
        let owner = responsible(for: pid)
        for candidate in owner == pid ? [pid] : [owner, pid] {
            guard let app = NSRunningApplication(processIdentifier: candidate), let id = app.bundleIdentifier,
                  app.activationPolicy != .prohibited, id != Bundle.main.bundleIdentifier else { continue }
            return AudioApp(id: id, name: app.localizedName ?? id, file: app.bundleURL)
        }
        guard let path = path(of: pid) else { return nil }
        // FaceTime's calls run in a part of macOS.
        if path.hasSuffix("/avconferenced") {
            let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.FaceTime")
            return AudioApp(id: "com.apple.FaceTime", name: "FaceTime", file: url)
        }
        // A helper inside an app: the outermost app counts.
        if let end = path.range(of: ".app/"), !path.hasPrefix("/System/Library/") {
            let bundle = String(path[..<end.lowerBound]) + ".app"
            guard let id = Bundle(path: bundle)?.bundleIdentifier, id != Bundle.main.bundleIdentifier else { return nil }
            return AudioApp(id: id, name: FileManager.default.displayName(atPath: bundle), file: URL(fileURLWithPath: bundle))
        }
        guard !path.hasPrefix("/System/"), !path.hasPrefix("/usr/libexec/"), !path.hasPrefix("/usr/sbin/"), !path.hasPrefix("/Library/") else { return nil }
        return AudioApp(id: path, name: (path as NSString).lastPathComponent, file: URL(fileURLWithPath: path))
    }

    private static func path(of pid: pid_t) -> String? {
        var buffer = [UInt8](repeating: 0, count: 4096)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        return length > 0 ? String(decoding: buffer.prefix(Int(length)), as: UTF8.self) : nil
    }

    private typealias Responsible = @convention(c) (pid_t) -> pid_t
    /// What macOS itself uses to say "Safari" for a page's process. It isn't in
    /// the public headers, so it's looked up, and done without when it's missing.
    private static let findResponsible: Responsible? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid")
        .map { unsafeBitCast($0, to: Responsible.self) }

    private static func responsible(for pid: pid_t) -> pid_t {
        guard let owner = findResponsible?(pid), owner > 0 else { return pid }
        return owner
    }

    #if DEBUG
    func withSample(_ body: () -> Void) {
        let before = (items, heard)
        func app(_ id: String, _ name: String) -> AudioApp {
            AudioApp(id: id, name: name, file: NSWorkspace.shared.urlForApplication(withBundleIdentifier: id))
        }
        heard = [app("com.apple.Music", "Music"), app("com.apple.Safari", "Safari"), app("com.apple.FaceTime", "FaceTime")]
        items = heard.enumerated().map { Item(object: AudioObjectID($0.offset + 1), app: $0.element, isPlaying: $0.offset < 2, isListening: $0.offset == 2) }
        body()
        (items, heard) = before
    }

    var debugStatus: String {
        "audio: " + items.filter { $0.isPlaying || $0.isListening }.map { "\($0.app.name)\($0.isPlaying ? " plays" : "")\($0.isListening ? " listens" : "")" }.joined(separator: ", ")
    }
    #endif
}
