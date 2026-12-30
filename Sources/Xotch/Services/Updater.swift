import AppKit
import CryptoKit
import Observation

/// Looks for a new release on GitHub, downloads it in the background, and
/// installs it when asked, or when nobody has used the Mac for a while.
///
/// A release is trusted because GitHub serves it over HTTPS from Xotch's own
/// repository, and its SHA-256 has to match the one GitHub lists for it.
@MainActor
@Observable
final class Updater {
    static let shared = Updater()

    enum Status: Equatable {
        case idle, upToDate, checking, downloading(String), ready(String)
        case failed(String)
    }

    private(set) var status: Status = .idle

    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"

    @ObservationIgnored private var newApp: URL?
    @ObservationIgnored private var loop: Task<Void, Never>?
    private static let firstCheck = Duration.seconds(30), every = 4 * 3600.0, unused = 600.0

    private static var feed: URL {
        #if DEBUG
        // The test points this at a local file.
        if let test = ProcessInfo.processInfo.environment["XOTCH_UPDATES"] { return URL(fileURLWithPath: test) }
        #endif
        return URL(string: "https://api.github.com/repos/Pranava77/Xotch/releases/latest")!
    }

    /// Starts the checks. Debug builds only look when asked.
    func start() {
        #if !DEBUG
        guard loop == nil else { return }
        loop = Task {
            try? await Task.sleep(for: Self.firstCheck)
            var last = Date.distantPast
            while !Task.isCancelled {
                if AppSettings.autoUpdate {
                    if case .ready = status {
                        if isSafeToRestart { install() }
                    } else if Date().timeIntervalSince(last) >= Self.every {
                        last = Date()
                        await check()
                    }
                }
                try? await Task.sleep(for: .seconds(60), tolerance: .seconds(30))
            }
        }
        #endif
    }

    func check() async {
        switch status {
        case .checking, .downloading, .ready: return
        case .idle, .upToDate, .failed: break
        }
        status = .checking
        do {
            guard let release = try await Self.latest(), Self.isNewer(release.version, than: Self.version) else {
                status = .upToDate
                return
            }
            status = .downloading(release.version)
            newApp = try await Self.download(release)
            status = .ready(release.version)
        } catch {
            newApp = nil
            status = .failed((error as? UpdateError)?.message ?? "Couldn't get the update. Check your connection and try again.")
        }
    }

    /// Puts the new version where this one is, then quits and opens it.
    func install() {
        guard case .ready = status, let newApp else { return }
        let current = Bundle.main.bundleURL
        do {
            // macOS runs an app from a hidden copy until it's been moved to Applications.
            guard !current.path.contains("/AppTranslocation/"), current.pathExtension == "app" else {
                throw UpdateError("Move Xotch to your Applications folder first, then open it and try again.")
            }
            do {
                _ = try FileManager.default.replaceItemAt(current, withItemAt: newApp)
            } catch {
                throw UpdateError("macOS didn't let Xotch replace itself. Allow Xotch under Privacy & Security › App Management, then try again.")
            }
            let relaunch = Process()
            relaunch.executableURL = URL(fileURLWithPath: "/bin/sh")
            relaunch.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; exec /usr/bin/open \"$2\"",
                                  "sh", String(ProcessInfo.processInfo.processIdentifier), current.path]
            try relaunch.run()
            NSApp.terminate(nil)
        } catch {
            self.newApp = nil
            status = .failed((error as? UpdateError)?.message ?? "Couldn't install the update. Try again.")
        }
    }

    /// Nobody is at the Mac, and a restart would interrupt nothing.
    private var isSafeToRestart: Bool {
        guard let anyInput = CGEventType(rawValue: ~0) else { return false }
        return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput) >= Self.unused
            && TimerService.shared.kind == nil && TimerService.shared.stopwatchStarted == nil && TimerService.shared.stopwatchBanked == 0
            && !CaptureService.shared.isRecording && !DictationService.shared.isListening
            && !AIChatService.shared.isStreaming && DropService.shared.current == nil && !PCControl.shared.isActive
    }

    // MARK: - Getting a release

    struct Release: Equatable {
        var version: String
        var url: URL
        var sha256: String
    }

    struct UpdateError: Error {
        let message: String
        init(_ message: String) { self.message = message }
    }

    /// The newest release, or nil when there isn't one yet.
    private nonisolated static func latest() async throws -> Release? {
        var request = URLRequest(url: await feed, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse {
            if http.statusCode == 404 { return nil }
            guard http.statusCode == 200 else { throw URLError(.badServerResponse) }
        }
        return try release(from: data)
    }

    nonisolated static func release(from data: Data) throws -> Release {
        struct Answer: Decodable {
            struct Asset: Decodable {
                var name: String
                var browser_download_url: URL
                var digest: String?
            }
            var tag_name: String
            var assets: [Asset]
        }
        let answer = try JSONDecoder().decode(Answer.self, from: data)
        guard let asset = answer.assets.first(where: { $0.name == "Xotch.zip" }),
              let digest = asset.digest, digest.hasPrefix("sha256:") else { throw URLError(.cannotParseResponse) }
        let version = answer.tag_name.hasPrefix("v") ? String(answer.tag_name.dropFirst()) : answer.tag_name
        return Release(version: version, url: asset.browser_download_url, sha256: String(digest.dropFirst("sha256:".count)).lowercased())
    }

    /// Compares the numbers between the dots: 0.10.0 is newer than 0.9.3.
    nonisolated static func isNewer(_ new: String, than old: String) -> Bool {
        func numbers(_ version: String) -> [Int]? {
            let parts = version.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
            return parts.contains(nil) ? nil : parts.compactMap { $0 }
        }
        guard let new = numbers(new), let old = numbers(old) else { return false }
        for index in 0..<max(new.count, old.count) {
            let (a, b) = (index < new.count ? new[index] : 0, index < old.count ? old[index] : 0)
            if a != b { return a > b }
        }
        return false
    }

    private nonisolated static func download(_ release: Release) async throws -> URL {
        let (file, response) = try await URLSession.shared.download(from: release.url)
        defer { try? FileManager.default.removeItem(at: file) }
        if let http = response as? HTTPURLResponse, http.statusCode != 200 { throw URLError(.badServerResponse) }
        guard try sha256(of: file) == release.sha256 else { throw UpdateError("The download was damaged. Try again.") }

        let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("com.pranava.xotch/Update", isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try await run("/usr/bin/ditto", ["-x", "-k", file.path, folder.path])
        let app = folder.appendingPathComponent("Xotch.app", isDirectory: true)
        // Whole, and really the version it said it was.
        try await run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path])
        let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
        guard info?["CFBundleIdentifier"] as? String == "com.pranava.xotch",
              info?["CFBundleShortVersionString"] as? String == release.version else {
            throw UpdateError("The download wasn't the version it should be. Try again later.")
        }
        return app
    }

    private nonisolated static func sha256(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hash = SHA256()
        while let part = try handle.read(upToCount: 1 << 20), !part.isEmpty { hash.update(data: part) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private nonisolated static func run(_ tool: String, _ arguments: [String]) async throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let code: Int32 = try await withCheckedThrowingContinuation { continuation in
            process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
            do { try process.run() } catch { continuation.resume(throwing: error) }
        }
        guard code == 0 else { throw UpdateError("The download was damaged. Try again.") }
    }

    #if DEBUG
    var debugStatus: String { "update: version=\(Self.version) status=\(status)" }

    static func selfTest() -> [String] {
        let pairs = [("0.3.0", "0.2.0", true), ("0.10.0", "0.9.3", true), ("1.0", "1.0.0", false), ("0.2.0", "0.3.0", false), ("1.0-beta", "0.1", false)]
        let wrong = pairs.filter { isNewer($0.0, than: $0.1) != $0.2 }.map { "\($0.0)>\($0.1)" }
        return ["update versions: wrong=\(wrong) → \(wrong.isEmpty ? "PASS" : "FAILED")"]
    }
    #endif
}
