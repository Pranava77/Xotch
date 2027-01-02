import AppKit
import SwiftUI

/// Download progress beside the notch. Safari, Chrome and other apps publish
/// an NSProgress for files they download; Xotch listens for ones in the
/// Downloads folder. Off by default, because macOS may ask for access to it.
@MainActor
final class DownloadsService {
    static let shared = DownloadsService()

    private final class Tracked {
        let progress: Progress
        var observation: NSKeyValueObservation?
        let started = Date()
        /// Kept from the start, because the browser may clear it at the end.
        var url: URL?
        init(progress: Progress) {
            self.progress = progress
            url = progress.fileURL
        }
    }

    private var token: Any?
    private var tracked: [ObjectIdentifier: Tracked] = [:]
    private var updateScheduled = false
    private var folder: URL?
    /// Takes the Open button away again.
    private var offer: Task<Void, Never>?
    private static let offerTime: Duration = .seconds(10)

    func settingsChanged() {
        if UserDefaults.standard.bool(forKey: SettingsKey.downloadProgress),
           let folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first {
            start(watching: folder)
        } else {
            stop()
        }
    }

    private func start(watching folder: URL) {
        guard token == nil else { return }
        self.folder = folder
        token = Progress.addSubscriber(forFileURL: folder) { @Sendable [weak self] progress in
            let id = ObjectIdentifier(progress)
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.began(progress) }
            }
            return { @Sendable in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { self?.ended(id) }
                }
            }
        }
    }

    private func stop() {
        if let token {
            Progress.removeSubscriber(token)
        }
        token = nil
        tracked.removeAll()
        offer?.cancel()
        ActivityCenter.shared.setOngoing(nil, for: "downloads")
    }

    private func began(_ progress: Progress) {
        offer?.cancel()
        offer = nil
        let item = Tracked(progress: progress)
        // fractionCompleted changes many times a second; redraw at most twice a second.
        item.observation = progress.observe(\.fractionCompleted) { @Sendable [weak self] _, _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.scheduleUpdate() }
            }
        }
        tracked[ObjectIdentifier(progress)] = item
        update()
    }

    private func ended(_ id: ObjectIdentifier) {
        guard let item = tracked.removeValue(forKey: id) else { return }
        // The last step of the progress can come too late to be seen, so a
        // finished file counts as well.
        let finished = item.progress.fractionCompleted >= 0.999
        update()
        #if DEBUG
        debugLast = "ended at \(item.progress.fractionCompleted) cancelled=\(item.progress.isCancelled) url=\(item.url?.lastPathComponent ?? "-")"
        #endif
        guard !item.progress.isCancelled else { return }
        offer?.cancel()
        offer = Task { [weak self] in
            // The browser gives the file its real name once it's complete.
            var file: URL?
            for _ in 0..<12 where file == nil {
                file = self?.finishedFile(item)
                if file == nil { try? await Task.sleep(for: .milliseconds(250)) }
                if Task.isCancelled { return }
            }
            guard let self, self.token != nil else { return }
            guard let file, self.tracked.isEmpty else {
                self.offer = nil
                guard finished || file != nil else { return }
                ActivityCenter.shared.post(LiveActivity(moduleID: "downloads", symbol: "arrow.down.circle.fill",
                                                        content: .text("Done"), tint: Theme.accent, duration: .seconds(3)))
                return
            }
            self.offerToOpen(file)
            try? await Task.sleep(for: Self.offerTime)
            guard !Task.isCancelled else { return }
            self.withdraw()
        }
    }

    private func offerToOpen(_ file: URL) {
        let name = FileManager.default.displayName(atPath: file.path)
        ActivityCenter.shared.setOngoing(
            LiveActivity(moduleID: "downloads", symbol: "checkmark", content: .button("Open"), tint: Theme.accent,
                         action: .init(title: "Open \(name)") { [weak self] in
                             NSWorkspace.shared.open(file)
                             self?.withdraw()
                         }),
            for: "downloads")
        Haptics.tick()
    }

    private func withdraw() {
        offer?.cancel()
        offer = nil
        update()
    }

    /// The finished file. What the browser named may be its working copy, such
    /// as "Report.pdf.download", and Safari unpacks zips, so "Photos.zip" can be
    /// a folder called "Photos" by the time it's done.
    private func finishedFile(_ item: Tracked) -> URL? {
        guard let named = item.url ?? item.progress.fileURL else { return nil }
        let working: Set<String> = ["download", "crdownload", "part", "partial", "opdownload"]
        let files = FileManager.default
        var candidates = [named]
        if working.contains(named.pathExtension.lowercased()) { candidates = [named.deletingPathExtension()] }
        if candidates[0].pathExtension.lowercased() == "zip" { candidates.append(candidates[0].deletingPathExtension()) }
        if let found = candidates.first(where: { isWhole($0) }) { return found }
        // Chrome can use a made-up name until the end: take what has just appeared.
        guard let folder, let list = try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.addedToDirectoryDateKey],
                                                                    options: .skipsHiddenFiles) else { return nil }
        let fresh = list.compactMap { url -> (URL, Date)? in
            guard !working.contains(url.pathExtension.lowercased()),
                  let date = try? url.resourceValues(forKeys: [.addedToDirectoryDateKey]).addedToDirectoryDate,
                  date > Date(timeIntervalSinceNow: -5) else { return nil }
            return (url, date)
        }
        return fresh.max { $0.1 < $1.1 }?.0
    }

    /// Firefox keeps an empty file with the real name beside its working copy.
    private func isWhole(_ file: URL) -> Bool {
        let files = FileManager.default
        guard let attributes = try? files.attributesOfItem(atPath: file.path) else { return false }
        return attributes[.type] as? FileAttributeType == .typeDirectory
            || (attributes[.size] as? Int ?? 0) > 0 && !files.fileExists(atPath: file.path + ".part")
    }

    private func scheduleUpdate() {
        guard !updateScheduled else { return }
        updateScheduled = true
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            self?.updateScheduled = false
            self?.update()
        }
    }

    private func update() {
        // Show the newest download; the count says how many are going.
        guard let newest = tracked.values.max(by: { $0.started < $1.started }) else {
            // The Open button leaves by itself.
            if offer != nil { return }
            ActivityCenter.shared.setOngoing(nil, for: "downloads")
            return
        }
        let fraction = newest.progress.fractionCompleted
        let known = newest.progress.totalUnitCount > 0 && !newest.progress.isIndeterminate
        let label = tracked.count > 1 ? "\(tracked.count) files" : (known ? "\(Int(fraction * 100))%" : "…")
        ActivityCenter.shared.setOngoing(
            LiveActivity(moduleID: "downloads", symbol: "arrow.down", content: .text(label),
                         tint: Theme.accent,
                         progress: .fraction(known ? fraction : 0)),
            for: "downloads"
        )
    }

    #if DEBUG
    private(set) var debugLast = "nothing ended"
    /// Watches another folder, so the self-test can publish a fake download
    /// without touching ~/Downloads. Nil stops watching.
    func debugWatch(_ folder: URL?) {
        stop()
        if let folder {
            start(watching: folder)
        }
    }
    #endif
}
