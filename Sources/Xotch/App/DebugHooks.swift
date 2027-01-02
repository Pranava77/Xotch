#if DEBUG
import AppKit
import AVFoundation
import Metal
import QuickLookUI
import SwiftUI

/// Debug builds only: drive the notch from the command line.
///
///     scripts/debug.sh open [module] | close | activity | activity-media |
///                      activity-timer | activity-claude | activity-download |
///                      activity-recording | clear-activities [module] |
///                      capture <area|window|screen> | record <area|window|screen> |
///                      record-stop | celebrate | palette | ripple |
///                      rebuild <count> |
///                      status <file> | snapshot <folder> | effects <folder> |
///                      marketing <folder> | selftest <file> |
///                      drop-pair | drop-confirm | drop-send <path> | drop-cancel | drop-forget
///                      control-on | control-off | control-end |
///                      drop-snapshot <folder> | drop-selftest <file> |
///                      clipboard-share <on|off> | phone-start | phone-stop | mic-toggle | awake-toggle |
///                      app-volume <app>=<0...1> | output <name> |
///                      features-snapshot <folder> | features-selftest <file> |
///                      update-check | update-install | update-sample <state>
///
/// `snapshot` renders every notch state to PNGs with ImageRenderer, so the
/// shell can be checked without screen-recording permission.
enum DebugHooks {
    static let notificationName = Notification.Name("com.pranava.xotch.debug")
    /// The window `settings:` opens, kept so `settings-close` can shut it.
    @MainActor private static var debugSettingsWindow: NSWindow?

    static func install() {
        DistributedNotificationCenter.default().addObserver(
            forName: notificationName, object: nil, queue: .main
        ) { note in
            let command = note.object as? String ?? ""
            MainActor.assumeIsolated { run(command) }
        }
    }

    @MainActor
    private static func run(_ command: String) {
        switch command {
        case "open": ScreenManager.shared.openPrimary()
        case "close": ScreenManager.shared.closeAll()
        case "activity": ActivityCenter.shared.postDemo()
        case "activity-media":
            ActivityCenter.shared.setOngoing(LiveActivity(moduleID: "media", symbol: "music.note", content: .playing,
                                                          tint: .pink), for: "media")
        case "activity-timer":
            let end = Date().addingTimeInterval(90)
            ActivityCenter.shared.setOngoing(LiveActivity(moduleID: "timers", symbol: TimerKind.focus.symbol,
                                                          content: .countdown(until: end),
                                                          tint: TimerKind.focus.tint,
                                                          progress: .timed(start: end.addingTimeInterval(-120), end: end)),
                                             for: "timers")
        case "activity-claude":
            ActivityCenter.shared.setOngoing(LiveActivity(moduleID: "claude", symbol: "sparkle", content: .text("Editing"),
                                                          tint: ClaudeLiveService.tint, pulse: .calm),
                                             for: "claude")
        case "activity-download":
            ActivityCenter.shared.setOngoing(LiveActivity(moduleID: "downloads", symbol: "arrow.down", content: .text("62%"),
                                                          tint: Theme.accent, progress: .fraction(0.62)),
                                             for: "downloads")
        case "activity-recording":
            ActivityCenter.shared.setOngoing(CaptureService.recordingActivity(since: Date().addingTimeInterval(-42)),
                                             for: "capture")
        case "record-stop":
            CaptureService.shared.stopRecording()
        case "drop-pair": DropService.shared.openPairing()
        case "drop-confirm": DropService.shared.confirmPairing()
        case "drop-cancel": DropService.shared.cancel()
        case "drop-forget": DropService.shared.forget()
        case "control-on", "control-off":
            UserDefaults.standard.set(command == "control-on", forKey: SettingsKey.pcControl)
            PCControl.shared.settingsChanged()
        case "control-end": PCControl.shared.end()
        case "phone-start": PhoneDrop.shared.start()
        case "phone-stop": PhoneDrop.shared.stop()
        case "mic-toggle": Microphones.shared.toggle()
        case "awake-toggle": StayAwake.shared.toggle()
        case "stopwatch-toggle": TimerService.shared.toggleStopwatch()
        case "stopwatch-reset": TimerService.shared.resetStopwatch()
        case "update-check": Task { await Updater.shared.check() }
        case "update-install": Updater.shared.install()
        case "celebrate":
            ActivityCenter.shared.celebrate()
        case "palette":
            ScreenManager.shared.debugPalette()
        case "ripple":
            ScreenManager.shared.debugRipple()
        case "calendar-refresh":
            CalendarService.shared.refresh()
        case "clear-activities":
            for id in ["media", "timers", "claude", "notes", "downloads", "capture"] {
                ActivityCenter.shared.setOngoing(nil, for: id)
            }
        default:
            if command.hasPrefix("clear-activities:") {
                ActivityCenter.shared.setOngoing(nil, for: String(command.dropFirst("clear-activities:".count)))
            } else if command.hasPrefix("update-sample:") {
                Updater.shared.debugSample(String(command.dropFirst("update-sample:".count)))
            } else if command.hasPrefix("drop-send:") {
                DropService.shared.send([URL(fileURLWithPath: String(command.dropFirst("drop-send:".count)))])
            } else if command.hasPrefix("clipboard-share:") {
                DropService.shared.setSharesClipboard(command.hasSuffix(":on"))
            } else if command.hasPrefix("app-volume:") {
                let pair = command.dropFirst("app-volume:".count).split(separator: "=").map(String.init)
                if pair.count == 2, let volume = Double(pair[1]),
                   let app = AudioProcesses.shared.heard.first(where: { $0.name == pair[0] || $0.id == pair[0] }) {
                    AppVolumes.shared.set(volume, for: app)
                }
            } else if command.hasPrefix("todo-remove:") {
                let title = String(command.dropFirst("todo-remove:".count))
                TodoService.shared.todos.filter { $0.title == title }.forEach { TodoService.shared.delete($0) }
            } else if command.hasPrefix("output:") {
                let name = String(command.dropFirst("output:".count))
                if let output = Speakers.shared.outputs.first(where: { $0.name == name }) { Speakers.shared.use(output) }
            } else if command.hasPrefix("features-snapshot:") {
                featureSnapshots(to: String(command.dropFirst("features-snapshot:".count)))
            } else if command.hasPrefix("home-snapshot:") {
                featureSnapshots(to: String(command.dropFirst("home-snapshot:".count)), homeOnly: true)
            } else if command.hasPrefix("features-selftest:") {
                let path = String(command.dropFirst("features-selftest:".count))
                Task {
                    let lines = await featuresSelfTest()
                    try? (lines.joined(separator: "\n") + "\n").write(toFile: path, atomically: true, encoding: .utf8)
                }
            } else if command.hasPrefix("trace-spaces:") {
                ScreenManager.shared.debugTraceSpaces(to: String(command.dropFirst("trace-spaces:".count)))
            } else if command.hasPrefix("capture:"),
                      let target = CaptureTarget(rawValue: String(command.dropFirst("capture:".count))) {
                CaptureService.shared.takeScreenshot(target)
            } else if command.hasPrefix("record:"),
                      let target = CaptureTarget(rawValue: String(command.dropFirst("record:".count))) {
                CaptureService.shared.startRecording(target)
            } else if command.hasPrefix("click:") {
                // Either "x,y" in window coordinates, or the name a control
                // gave itself with `.debugFrame(_:)`.
                let target = String(command.dropFirst("click:".count))
                let parts = target.split(separator: ",").compactMap { Double($0) }
                if parts.count == 2 {
                    ScreenManager.shared.debugClick(at: CGPoint(x: parts[0], y: parts[1]))
                } else {
                    NotchPanel.debugNamedClick = ScreenManager.shared.debugClick(named: target)
                }
            } else if command.hasPrefix("type:") {
                ScreenManager.shared.debugType(String(command.dropFirst("type:".count)))
            } else if command.hasPrefix("probe:") {
                ScreenManager.shared.debugProbe(writingTo: String(command.dropFirst("probe:".count)))
            } else if command.hasPrefix("open:") {
                let target = String(command.dropFirst("open:".count)).split(separator: "@", maxSplits: 1)
                ScreenManager.shared.debugOpen(moduleID: String(target[0]),
                                               screen: target.count > 1 ? Int(target[1]) : nil)
            } else if command.hasPrefix("rebuild:") {
                let count = Int(command.dropFirst("rebuild:".count)) ?? 1
                for _ in 0..<count {
                    ScreenManager.shared.debugForceRebuild()
                }
            } else if command.hasPrefix("status:") {
                let path = String(command.dropFirst("status:".count))
                let lines = [
                    "screens: \(ScreenManager.shared.debugSummary)",
                    "ongoing: [\(ActivityCenter.shared.debugOngoingIDs)]",
                    "activity: \(ActivityCenter.shared.current?.moduleID ?? "-") waiting=\(ActivityCenter.shared.waitingCount) \(ActivityCenter.shared.debugRotation)",
                    DropService.shared.debugStatus,
                    PCControl.shared.debugStatus,
                    PhoneDrop.shared.debugStatus,
                    AudioProcesses.shared.debugStatus,
                    AppVolumes.shared.debugStatus,
                    SensorWatch.shared.debugStatus,
                    "microphone: muted=\(Microphones.shared.isMuted) canMute=\(Microphones.shared.canMute) name=\(Microphones.shared.name ?? "-")",
                    "awake: \(StayAwake.shared.isOn)",
                    "outputs: \(Speakers.shared.outputs.map(\.name).joined(separator: ", ")) current=\(Speakers.shared.current?.name ?? "-")",
                    TimerService.shared.debugStatus,
                    Updater.shared.debugStatus,
                    "shaders: ready=\(ShaderKit.shared.isReady) compile=\(ShaderKit.shared.compileTime.map { "\($0)" } ?? "-") failure=\(ShaderKit.shared.failure ?? "-")",
                    "audio levels: \(AudioLevels.shared.status)",
                    "media: hasNowPlaying=\(MediaService.shared.nowPlaying != nil) title=\(MediaService.shared.nowPlaying?.title ?? "-") hasArtwork=\(MediaService.shared.artwork != nil)",
                    "media log: \(MediaService.shared.debugLog.joined(separator: " | "))",
                    "ai steps: \((AIChatService.shared.messages.last?.rounds ?? []).flatMap(\.steps).map { "\($0.call.name):\($0.status.rawValue)" }.joined(separator: ", "))",
                    "dictation: phase=\(DictationService.shared.phase) model=\(WhistleModel.shared.state) engine=\(WhistleEngine.isSupported ? (WhistleEngine.shared.isRunning ? "running" : "stopped") : "unsupported") fn=\(FnKey.shared.isActive ? "on" : "off") mic=\(MicRecorder.permission.rawValue) live=“\(DictationService.shared.liveText.suffix(60))” delivered=“\(DictationService.shared.debugDelivered.prefix(160))” problem=\(DictationService.shared.problem ?? "-")",
                    "mascot: companion=\(ActivityCenter.shared.companion.rawValue) character=\(AppSettings.mascotCharacter) looking=\(MascotTracker.shared.directions.sorted { $0.key < $1.key }.map { "\($0.key):\($0.value)" }.joined(separator: ","))",
                    "ai log: \(AIChatService.shared.debugLog.joined(separator: " | "))",
                    "ai: messages=\(AIChatService.shared.messages.count) streaming=\(AIChatService.shared.isStreaming) provider=\(AIProviderStore.shared.active.map { "\($0.kind)/\($0.model)" } ?? "-") notice=\(AIChatService.shared.notice ?? "-") last=\(AIChatService.shared.messages.last.map { "\($0.role) \($0.text.count) chars error=\($0.isError) fix=\($0.fix?.title ?? "-") text=“\($0.text.prefix(140))”" } ?? "-")",
                    "clipboard access: \(ClipboardService.shared.access) polling=\(ClipboardService.shared.debugPolling) polls=\(ClipboardService.shared.debugPolls)",
                    "todos: open today=\(TodoService.shared.openToday) total=\(TodoService.shared.todos.count) newest=\(TodoService.shared.todos.first?.title ?? "-")",
                    Storage.damaged.isEmpty ? "store: all files read cleanly"
                        : "store: DAMAGED, kept as \(Storage.damaged.joined(separator: ", "))",
                    "mirror: camera=\(AVCaptureDevice.authorizationStatus(for: .video).rawValue) state=\(MirrorCamera.shared.state) running=\(MirrorCamera.shared.isRunning) \(MirrorPreviewView.latest?.debugState ?? "preview=none")",
                    "capture: permission=\(CaptureService.hasScreenPermission) items=\(CaptureService.shared.items.count) recording=\(CaptureService.shared.isRecording) starting=\(CaptureService.shared.isStartingRecording) stopping=\(CaptureService.shared.isStoppingRecording) notice=\(CaptureService.shared.notice.map { "\($0)" } ?? "-") quickLook=\(QLPreviewPanel.sharedPreviewPanelExists() && QLPreviewPanel.shared().isVisible)",
                    String(format: "pointer events: %.1f/s", ScreenManager.shared.debugPointerRate()),
                ]
                try? (lines.joined(separator: "\n") + "\n").write(toFile: path, atomically: true, encoding: .utf8)
            } else if command.hasPrefix("settings:") {
                // Shows the Settings view in its own window and writes the window
                // number to a file, for `screencapture -l`.
                let path = String(command.dropFirst("settings:".count))
                let window = SettingsWindow.makeWindow()
                window.orderFrontRegardless()
                debugSettingsWindow = window
                try? "\(window.windowNumber)".write(toFile: path, atomically: true, encoding: .utf8)
            } else if command.hasPrefix("settings-scroll:") {
                // Scrolls the debug Settings window's form to a point: `settings-scroll 900`.
                let y = Double(command.dropFirst("settings-scroll:".count)) ?? 0
                func scrollView(in view: NSView?) -> NSScrollView? {
                    guard let view else { return nil }
                    if let found = view as? NSScrollView { return found }
                    for sub in view.subviews { if let found = scrollView(in: sub) { return found } }
                    return nil
                }
                if let scroll = scrollView(in: debugSettingsWindow?.contentView) {
                    scroll.contentView.scroll(to: NSPoint(x: 0, y: y))
                    scroll.reflectScrolledClipView(scroll.contentView)
                }
            } else if command.hasPrefix("settings-pane:") {
                // Switches Settings to a page: `settings-pane media`.
                UserDefaults.standard.set(String(command.dropFirst("settings-pane:".count)),
                                          forKey: SettingsKey.settingsPane)
            } else if command == "settings-close" {
                debugSettingsWindow?.close()
                debugSettingsWindow = nil
            } else if command.hasPrefix("key:") {
                // Sends a media key through the same handler the event tap uses,
                // with no Accessibility permission: `debug.sh key volup`.
                let names: [String: MediaKey] = ["volup": .volumeUp, "voldown": .volumeDown, "mute": .mute,
                                                 "brightup": .brightnessUp, "brightdown": .brightnessDown]
                if let key = names[String(command.dropFirst("key:".count))] {
                    _ = MediaKeys.shared.handle(key, isDown: true, flags: [])
                }
            } else if command.hasPrefix("sound:") {
                // Plays one cue whether or not sounds are switched on: `debug.sh sound complete`.
                if let cue = RetroCue(rawValue: String(command.dropFirst("sound:".count))) {
                    RetroSound.play(cue, force: true)
                }
            } else if command.hasPrefix("mascot-look:") {
                let parts = command.dropFirst("mascot-look:".count).split(separator: ":")
                if parts.count == 2, let cell = Int(parts[1]) {
                    MascotTracker.shared.debugLook(String(parts[0]), cell)
                }
            } else if command == "ai-fix" {
                // Carries out the fix offered on the last, failed reply.
                if let fix = AIChatService.shared.messages.last?.fix {
                    AIChatService.shared.apply(fix)
                }
            } else if command.hasPrefix("ai-ask:") {
                // Asks the AI chat a question without the UI: `debug.sh ai-ask "…"`.
                AIChatService.shared.ask(String(command.dropFirst("ai-ask:".count)))
            } else if command.hasPrefix("ai-tools:") {
                // The tools the AI can call, one per line: `debug.sh ai-tools <file>`.
                let path = String(command.dropFirst("ai-tools:".count))
                let lines = NotchTools.all.map { tool in
                    "\(tool.name) [\(tool.asks ? "asks" : "looks")] \(tool.description) \(String(decoding: tool.spec.parameters, as: UTF8.self))"
                }
                try? (lines.joined(separator: "\n") + "\n").write(toFile: path, atomically: true, encoding: .utf8)
            } else if command == "dictation-download" {
                WhistleModel.shared.download()
            } else if command.hasPrefix("dictation-feed:") {
                // A 16 kHz float WAV through the whole pipeline, into the debug sink.
                let url = URL(fileURLWithPath: String(command.dropFirst("dictation-feed:".count)))
                Task { await DictationService.shared.debugFeed(file: url) }
            } else if command.hasPrefix("dictate-file:") {
                // One pass over a 16 kHz float WAV; the result goes to <file>.txt.
                let path = String(command.dropFirst("dictate-file:".count))
                Task {
                    let result = await DictationService.shared.debugTranscribe(file: URL(fileURLWithPath: path))
                    try? (result + "\n").write(toFile: path + ".txt", atomically: true, encoding: .utf8)
                }
            } else if command.hasPrefix("default:") {
                // Sets a string setting, as Settings would: `debug.sh default earCompanion=mascot`.
                let pair = command.dropFirst("default:".count).split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
                if pair.count == 2 {
                    UserDefaults.standard.set(pair[1], forKey: pair[0])
                }
            } else if command == "ai-stop" {
                AIChatService.shared.stop()
            } else if command.hasPrefix("ai-provider:") {
                // Makes a provider active by name, for testing: `debug.sh ai-provider Gemini`.
                let name = String(command.dropFirst("ai-provider:".count)).lowercased()
                let store = AIProviderStore.shared
                if let provider = store.providers.first(where: { $0.name.lowercased() == name }) {
                    store.activate(provider.id)
                }
            } else if command.hasPrefix("ai-decide:") {
                // Answers the first card waiting in the last reply: allow, dont or all.
                let chat = AIChatService.shared
                if let reply = chat.messages.last,
                   let step = (reply.rounds ?? []).flatMap(\.steps).first(where: { $0.status == .waiting }) {
                    switch command.dropFirst("ai-decide:".count) {
                    case "all": chat.allowAll(in: reply)
                    case "dont": chat.decide(step, allow: false)
                    default: chat.decide(step, allow: true)
                    }
                }
            } else if command == "ai-undo" {
                // Undoes the last finished card in the last reply.
                let chat = AIChatService.shared
                if let reply = chat.messages.last,
                   let step = (reply.rounds ?? []).flatMap(\.steps).last(where: { chat.canUndo($0) }) {
                    chat.undo(step, in: reply)
                }
            } else if command.hasPrefix("ai-rewrite:") {
                // Shorter, longer or retry on the last reply: `debug.sh ai-rewrite shorter`.
                let chat = AIChatService.shared
                if let last = chat.messages.last {
                    switch command.dropFirst("ai-rewrite:".count) {
                    case "shorter": chat.regenerate(last, as: .shorter)
                    case "longer": chat.regenerate(last, as: .longer)
                    default: chat.regenerate(last, as: .retry)
                    }
                }
            } else if command.hasPrefix("marketing:") {
                let folder = String(command.dropFirst("marketing:".count))
                Task { await MarketingShots.render(to: folder) }
            } else if command.hasPrefix("effects:") {
                let folder = String(command.dropFirst("effects:".count))
                Task { await renderEffects(to: folder) }
            } else if command.hasPrefix("snapshot:") {
                snapshot(to: String(command.dropFirst("snapshot:".count)))
            } else if command.hasPrefix("drop-snapshot:") {
                // The shelf with a PC, without the rest of the notch.
                snapshot(to: String(command.dropFirst("drop-snapshot:".count)), dropOnly: true)
            } else if command.hasPrefix("drop-selftest:") {
                // The file sending part of the self-test on its own.
                let path = String(command.dropFirst("drop-selftest:".count))
                try? (dropSelfTest() + Updater.selfTest()).joined(separator: "\n").appending("\n").write(toFile: path, atomically: true, encoding: .utf8)
            } else if command.hasPrefix("selftest:") {
                let path = String(command.dropFirst("selftest:".count))
                Task { await selfTest(writingTo: path) }
            }
        }
    }

    /// Exercises the real services and writes a report. Records states and
    /// counts only, never clipboard contents, notes or track titles.
    @MainActor
    private static func selfTest(writingTo path: String) async {
        var lines: [String] = []
        let stats = StatsService.shared
        stats.sampleNow()
        try? await Task.sleep(for: .seconds(1.5))
        stats.sampleNow()
        if let s = stats.snapshot {
            lines.append(String(format: "stats: cpu %.1f%%, memory %@ of %@, down %@, up %@, disk free %@ of %@",
                                s.cpu * 100, Format.bytes(s.memoryUsed), Format.bytes(s.memoryTotal),
                                Format.rate(s.download), Format.rate(s.upload),
                                Format.bytes(s.diskFree), Format.bytes(s.diskTotal)))
            if let b = s.battery {
                lines.append("battery: \(b.percent)% charging=\(b.isCharging) onPower=\(b.onPower) minutesLeft=\(b.minutesLeft.map(String.init) ?? "-") health=\(b.health.map { String(format: "%.2f", $0) } ?? "-") cycles=\(b.cycles.map(String.init) ?? "-")")
            }
        } else {
            lines.append("stats: no snapshot")
        }

        let media = MediaService.shared
        lines.append("media: available=\(media.isAvailable) hasNowPlaying=\(media.nowPlaying != nil) playing=\(media.nowPlaying?.isPlaying ?? false) app=\(media.nowPlaying?.bundleID ?? "-") hasArtwork=\(media.artwork != nil) hasDuration=\((media.nowPlaying?.duration ?? 0) > 0)")

        let calendar = CalendarService.shared
        lines.append("calendar: events=\(calendar.eventAccess) reminders=\(calendar.reminderAccess)")
        lines.append("clipboard: \(ClipboardService.shared.items.count) items, history=\(AppSettings.clipboardHistory)")
        lines.append("shelf: \(ShelfService.shared.items.count) items, airdrop=\(ShelfService.shared.canAirDrop)")
        lines.append("notes: \(NotesService.shared.notes.count) notes")
        lines += captureSelfTest()
        lines += todoSelfTest()
        lines += chatMarkdownSelfTest()
        lines += mascotSelfTest()
        lines += earMetricsSelfTest()
        lines += dropSelfTest()
        lines += Updater.selfTest()
        lines.append(mirrorSelfTest())
        lines.append(lmStudioSelfTest())
        lines.append("welcome: hello is one paced stroke that fits=\(HelloLetteringView.debugLettering) → \(HelloLetteringView.debugLettering ? "PASS" : "FAILED")")
        lines += await dictationSelfTest()
        lines += await harnessSelfTest()
        lines += retroSoundSelfTest()
        lines += mediaKeysSelfTest()

        // Phase 5
        if #available(macOS 15.4, *) {
            lines.append("pasteboard accessBehavior raw=\(NSPasteboard.general.accessBehavior.rawValue) → xotch access \(ClipboardService.shared.access)")
        }
        lines += FullScreenDetector.selfTest()
        let wrapped = StatsService.cpuUsage(from: [UInt32.max - 99, 10, 1_000, 0], to: [100, 110, 1_300, 0])
        let normal = StatsService.cpuUsage(from: [100, 50, 800, 10], to: [150, 70, 1_000, 10])
        lines.append("cpu wrap: wrapped=\(wrapped.map { String(format: "%.3f", $0) } ?? "nil") (expect 0.500) normal=\(normal.map { String(format: "%.3f", $0) } ?? "nil") (expect 0.259)")
        lines.append("clock format: \(Format.clock(0)) \(Format.clock(59.2)) \(Format.clock(3725)) \(Format.clock(.infinity)) \(Format.clock(-5)) \(Format.clock(1e12))")
        let crashFolder = URL(fileURLWithPath: path).deletingLastPathComponent().appendingPathComponent("crash-test", isDirectory: true)
        try? FileManager.default.removeItem(at: crashFolder)
        try? FileManager.default.createDirectory(at: crashFolder, withIntermediateDirectories: true)
        let markerFile = crashFolder.appendingPathComponent("session.lock")
        let sessionStart = Date().addingTimeInterval(-600)
        try? String(sessionStart.timeIntervalSince1970).write(to: markerFile, atomically: true, encoding: .utf8)
        let oldReport = crashFolder.appendingPathComponent("Xotch-2026-01-01-000000.ips")
        let newReport = crashFolder.appendingPathComponent("Xotch-2026-09-16-120000.ips")
        let otherApp = crashFolder.appendingPathComponent("Safari-2026-09-16-120500.ips")
        for file in [oldReport, newReport, otherApp] {
            try? "{}".write(to: file, atomically: true, encoding: .utf8)
        }
        try? FileManager.default.setAttributes([.modificationDate: sessionStart.addingTimeInterval(-3600)], ofItemAtPath: oldReport.path)
        let found = Diagnostics.crashReport(markerURL: markerFile, reportsFolder: crashFolder)
        try? FileManager.default.removeItem(at: markerFile)
        let noMarker = Diagnostics.crashReport(markerURL: markerFile, reportsFolder: crashFolder)
        try? FileManager.default.removeItem(at: crashFolder)
        lines.append("crash detection: found=\(found?.lastPathComponent ?? "nil") (expect Xotch-2026-09-16-120000.ips) withoutMarker=\(noMarker?.lastPathComponent ?? "nil") (expect nil)")
        lines.append("diagnostics: sharing=\(Diagnostics.shared.isSharingEnabled) lastCrash=\(Diagnostics.shared.lastCrashReport?.lastPathComponent ?? "none") version=\(Diagnostics.versionString)")

        // Claude Code
        let reportFolder = URL(fileURLWithPath: path).deletingLastPathComponent()
        let settings = reportFolder.appendingPathComponent("claude-settings-test.json")
        let original = #"{"model":"opus","permissions":{"allow":["Bash(ls:*)"]},"hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"echo existing"}]}]}}"#
        try? FileManager.default.removeItem(at: settings)
        try? FileManager.default.removeItem(at: settings.appendingPathExtension("xotch-backup"))
        try? original.write(to: settings, atomically: true, encoding: .utf8)
        do {
            try ClaudeHookInstaller.install(at: settings)
            try ClaudeHookInstaller.install(at: settings)
            let installed = try JSONSerialization.jsonObject(with: Data(contentsOf: settings)) as? [String: Any] ?? [:]
            let hooks = installed["hooks"] as? [String: Any] ?? [:]
            let preToolGroups = (hooks["PreToolUse"] as? [[String: Any]])?.count ?? 0
            lines.append("hook install: detected=\(ClaudeHookInstaller.isInstalled(at: settings)) events=\(hooks.keys.sorted()) preToolUseGroups=\(preToolGroups) keptModel=\(installed["model"] as? String ?? "-") backup=\(FileManager.default.fileExists(atPath: settings.appendingPathExtension("xotch-backup").path))")
            try ClaudeHookInstaller.uninstall(at: settings)
            let after = try JSONSerialization.jsonObject(with: Data(contentsOf: settings)) as? NSDictionary
            let before = try JSONSerialization.jsonObject(with: Data(original.utf8)) as? NSDictionary
            lines.append("hook uninstall: detected=\(ClaudeHookInstaller.isInstalled(at: settings)) restoredExactly=\(after == before)")
        } catch {
            lines.append("hook installer failed: \(error)")
        }
        lines.append("hook command: \(ClaudeHookInstaller.command)")
        lines.append("claude live: listening=\(ClaudeLiveService.shared.isListening) socket=\(ClaudeLiveService.socketPath) sessions=\(ClaudeLiveService.shared.sessions.map { "\($0.project):\($0.stateLabel)" })")

        let started = Date()
        await ClaudeUsageService.shared.reload()
        if let usage = ClaudeUsageService.shared.summary {
            let today = usage.today
            lines.append(String(format: "claude usage (%.2fs): logs=%@ streak=%d today tokens=%d (in %d, out %d, cache %d) replies=%d tools=%d sessions=%d week=%@",
                                Date().timeIntervalSince(started), String(usage.foundLogs), usage.streak, today.totalTokens,
                                today.inputTokens, today.outputTokens, today.cacheReadTokens + today.cacheWriteTokens,
                                today.replies, today.toolCalls, today.sessions.count,
                                usage.week.map { String($0.totalTokens) }.joined(separator: ",")))
        }
        let rescan = Date()
        await ClaudeUsageService.shared.reload()
        lines.append(String(format: "claude usage cached rescan: %.3fs", Date().timeIntervalSince(rescan)))
        lines.append("activity: current=\(ActivityCenter.shared.current?.moduleID ?? "-")")

        lines += await phase4SelfTest(folder: reportFolder)

        try? (lines.joined(separator: "\n") + "\n").write(toFile: path, atomically: true, encoding: .utf8)
    }

    /// Signature UI: palette parsing, gestures, shaders, audio analysis,
    /// download progress and themes.
    @MainActor
    private static func phase4SelfTest(folder: URL) async -> [String] {
        var lines: [String] = []

        let durations = ["10", "10m", "timer 25 min", "90s", "1h", "2 hours", "0", "abc", "1000"]
            .map { "\($0)=\(CommandCatalog.duration(in: $0).map { String(Int($0)) } ?? "nil")" }
        lines.append("palette durations: \(durations.joined(separator: " ")) (expect 600 600 1500 90 3600 7200 nil nil nil)")
        let actions = SnapshotActions()
        // Sample data: the palette also searches the clipboard.
        withSampleData {
            for query in ["", "cal", "gcal", "10 min", "theme", "pause", "xotch", "zzzz"] {
                let titles = CommandCatalog.commands(for: query, actions: actions).map(\.title)
                lines.append("palette \"\(query)\": \(titles.count) → \(titles.prefix(3).joined(separator: " | "))")
            }
        }

        let bands = [-300, -44, 0, 10, 44, 300].map { String(format: "%.1f", NotchWindowController.rubberBand(for: $0)) }
        lines.append("rubber band for -300 -44 0 10 44 300: \(bands.joined(separator: " ")) (limit ±56)")

        let bitmap = DotMatrix.render("Xotch 42 — Café ✓", rows: 9)
        let lit = bitmap.values.filter { $0 > 128 }.count
        lines.append("dot matrix: \(bitmap.columns)×\(bitmap.rows) lit=\(lit) of \(bitmap.values.count)")
        lines.append(DotMatrix.ascii(bitmap))

        let kit = ShaderKit.shared
        kit.prepare()
        for _ in 0..<40 where !kit.isReady && kit.failure == nil {
            try? await Task.sleep(for: .milliseconds(50))
        }
        lines.append("shaders: ready=\(kit.isReady) compile=\(kit.compileTime.map { "\($0)" } ?? "-") failure=\(kit.failure ?? "-")")

        // Bands are bass to treble, one per bar beside the notch.
        let bandCount = SpectrumAnalyzer.bandCount
        lines.append(spectrumCheck("80 Hz", frequency: 80, peakIn: 0...2))
        lines.append(spectrumCheck("2.5 kHz", frequency: 2500, peakIn: bandCount / 2...bandCount - 3))
        lines.append(spectrumCheck("7 kHz", frequency: 7000, peakIn: bandCount - 3...bandCount - 1))
        let silence = spectrum(frequency: 0)
        lines.append("spectrum silence: \(format(silence)) → \(silence.allSatisfy { $0 == 0 } ? "PASS" : "FAILED: not all 0")")
        lines.append("audio levels: enabled=\(AudioLevels.shared.isEnabled) status=\(AudioLevels.shared.status)")
        let volume = SystemVolume.volume
        lines.append("volume: device=\(SystemVolume.outputDevice() != nil) readable=\(volume != nil) settable=\(SystemVolume.canSetVolume) muted=\(SystemVolume.isMuted) symbol=\(SystemVolume.symbol(for: volume ?? 0, muted: SystemVolume.isMuted))")

        // A fake download in a scratch folder.
        let downloads = folder.appendingPathComponent("downloads-test", isDirectory: true)
        try? FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
        let file = downloads.appendingPathComponent("xotch-test.zip.crdownload")
        FileManager.default.createFile(atPath: file.path, contents: Data())
        let center = ActivityCenter.shared
        DownloadsService.shared.debugWatch(downloads)
        try? await Task.sleep(for: .milliseconds(300))
        let progress = Progress(totalUnitCount: 100)
        progress.kind = .file
        progress.fileOperationKind = .downloading
        progress.fileURL = file
        progress.publish()
        progress.completedUnitCount = 40
        try? await Task.sleep(for: .milliseconds(1200))
        let during = center.ongoing["downloads"]
        progress.completedUnitCount = 100
        try? await Task.sleep(for: .milliseconds(700))
        progress.unpublish()
        try? await Task.sleep(for: .milliseconds(500))
        let after = center.ongoing["downloads"]
        let doneBanner = center.banner?.moduleID == "downloads" || center.hud?.moduleID == "downloads"
        lines.append("downloads: during=\(describe(during)) after=\(describe(after)) doneBanner=\(doneBanner)")
        DownloadsService.shared.settingsChanged()
        try? FileManager.default.removeItem(at: downloads)

        lines.append("controls: glass api=\(glassAvailable) forcedFallback=\(GlassFallback.forced)")

        let ringNow = RingView.fraction(of: .timed(start: Date().addingTimeInterval(-30), end: Date().addingTimeInterval(90)), at: .now)
        lines.append(String(format: "ring: timed 30 s of 120 s = %.2f (expect 0.25)", ringNow))
        lines.append("cleanup: done=\(UserDefaults.standard.bool(forKey: "cleanup.removedConnectedModules")) module list \"home,revenue,media,weather,analytics,stats\" → \"\(LegacyCleanup.strippingRemoved(from: "home,revenue,media,weather,analytics,stats"))\" (expect home,media,stats)")
        return lines
    }

    /// Key decoding, step maths and modifier rules, plus what this Mac can do.
    /// Reads the brightness but never changes it.
    @MainActor
    private static func mediaKeysSelfTest() -> [String] {
        // data1 for a key: code << 16 | flags, where 0xA00 is pressed and 0xB00 released.
        func data(_ key: Int, down: Bool) -> Int { key << 16 | (down ? 0xA00 : 0xB00) }
        func describe(_ code: Int, down: Bool) -> String {
            guard let result = MediaKeyLogic.decode(data1: data(code, down: down)) else { return "nil" }
            return "\(result.key)/\(result.isDown)"
        }
        let decoded: [String] = [describe(0, down: true), describe(7, down: false), describe(21, down: true)]
        let steps: [Double] = [
            MediaKeyLogic.step(0.5, up: true, fine: false),      // 9/16
            MediaKeyLogic.step(0.52, up: true, fine: false),     // snaps: 9/16
            MediaKeyLogic.step(1, up: true, fine: false),        // stays 1
            MediaKeyLogic.step(0, up: false, fine: false),       // stays 0
            MediaKeyLogic.step(0.5, up: false, fine: true),      // 31/64
        ]
        let modifiers: [MediaKeyLogic.Modifiers] = [MediaKeyLogic.modifiers([]), MediaKeyLogic.modifiers([.shift, .option]),
                                                    MediaKeyLogic.modifiers([.option]), MediaKeyLogic.modifiers([.command])]
        let expectedSteps: [Double] = [9.0 / 16, 9.0 / 16, 1, 0, 31.0 / 64]
        let stepsOK = steps == expectedSteps
        let ok = decoded == ["volumeUp/true", "mute/false", "nil"] && stepsOK
            && modifiers == [.plain, .fine, .passThrough, .passThrough]
        let brightness = Brightness.level.map { String(format: "%.2f", $0) } ?? "unavailable"
        let stepText = steps.map { String(format: "%.3f", $0) }.joined(separator: ",")
        let verdict = ok ? "PASS" : "FAILED"
        let first = "media keys: decode=\(decoded.joined(separator: ",")) steps=\(stepText) modifiers=\(modifiers) → \(verdict)"
        let enabled = AppSettings.mediaKeysHUD
        let trusted = MediaKeys.isTrusted
        let running = MediaKeys.shared.isRunning
        let canSet = SystemVolume.canSetVolume
        let canShow = ScreenManager.shared.canShowHUD
        let second = "media keys on this Mac: enabled=\(enabled) trusted=\(trusted) tapRunning=\(running) canSetVolume=\(canSet) brightness=\(brightness) canShowHUD=\(canShow)"
        return [first, second]
    }

    /// Renders every cue and checks it is audible, not clipped, short, and
    /// starts and ends at silence (a click is a jump at either edge).
    @MainActor
    private static func retroSoundSelfTest() -> [String] {
        var problems: [String] = []
        var summary: [String] = []
        for cue in RetroCue.allCases {
            let samples = RetroSynth.render(cue)
            let peak = samples.map(abs).max() ?? 0
            let ms = Int(Double(samples.count) / RetroSynth.sampleRate * 1000)
            let edge = max(abs(samples.first ?? 1), abs(samples.last ?? 1))
            summary.append("\(cue.rawValue)=\(ms)ms/\(String(format: "%.2f", peak))")
            if peak < 0.2 { problems.append("\(cue.rawValue) is nearly silent") }
            if peak > RetroSynth.peak + 0.001 { problems.append("\(cue.rawValue) clips") }
            if ms > 900 { problems.append("\(cue.rawValue) is too long") }
            if edge > 0.05 { problems.append("\(cue.rawValue) would click at its edge") }
        }
        return ["retro sounds: \(summary.joined(separator: " ")) enabled=\(AppSettings.retroSounds) engineRunning=\(RetroSound.shared.isEngineRunning) → \(problems.isEmpty ? "PASS" : "FAILED: " + problems.joined(separator: "; "))"]
    }

    /// Adds a real to-do, ticks it, moves it and deletes it: the same calls the
    /// buttons make, so a broken save shows up here.
    /// Dictation without a microphone: the tidy, the resampler, reading a
    /// WAV, and, when the model is downloaded, a sentence spoken by `say`
    /// heard back through the real engine.
    @MainActor
    private static func dictationSelfTest() async -> [String] {
        var lines: [String] = []
        let tidyCases: [(String, String)] = [
            ("um so I think we should uh ship it", "So I think we should ship it."),
            ("hello new line world", "Hello\nWorld."),
            ("the the plan is ready. next we test", "The plan is ready. Next we test."),
            ("visit example.com and pay 3.5 dollars", "Visit example.com and pay 3.5 dollars."),
            ("you know, it works", "It works."),
            ("Is it ready?", "Is it ready?"),
        ]
        for (input, expected) in tidyCases {
            let got = TextTidy.tidy(input)
            lines.append("dictation tidy “\(input)”: “\(got.replacingOccurrences(of: "\n", with: "⏎"))” → \(got == expected ? "PASS" : "FAILED: expected \(expected.replacingOccurrences(of: "\n", with: "⏎"))")")
        }

        // Half a second of a 440 Hz tone at 48 kHz becomes 8000 samples at 16 kHz.
        if let source = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 1, interleaved: false),
           let converter = AVAudioConverter(from: source, to: MicRecorder.format),
           let buffer = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: 24_000) {
            buffer.frameLength = 24_000
            for index in 0..<24_000 {
                buffer.floatChannelData![0][index] = 0.5 * sin(2 * .pi * 440 * Float(index) / 48_000)
            }
            let samples = MicRecorder.convert(buffer, with: converter)
            let ok = abs(samples.count - 8_000) <= 64 && MicRecorder.level(samples) > 0.5
            lines.append("dictation resample: \(samples.count) samples, level \(String(format: "%.2f", MicRecorder.level(samples))) → \(ok ? "PASS" : "FAILED")")
        }

        // A 70 s dictation is heard in three pieces of at most 30 s, cut where
        // it's quiet: here, a silent gap planted at 25 s and 52 s.
        var long = (0..<(70 * 16_000)).map { Float(sin(Double($0) * 0.05)) * 0.3 }
        for gap in [25 * 16_000, 52 * 16_000] { for index in gap..<(gap + 3_200) { long[index] = 0 } }
        let pieces = DictationService.pieces(long)
        let lengths = pieces.map { Double($0.count) / 16_000 }
        let cutsOK = pieces.count == 3 && lengths.allSatisfy { $0 <= 30 } && abs(lengths[0] - 25.1) < 0.2
        lines.append("dictation pieces for 70 s: \(lengths.map { String(format: "%.1f s", $0) }.joined(separator: ", ")) → \(cutsOK ? "PASS" : "FAILED")")

        guard WhistleEngine.isSupported else {
            lines.append("dictation engine: not supported on this Mac (needs Apple silicon and macOS 26)")
            return lines
        }
        guard WhistleModel.shared.isReady else {
            lines.append("dictation engine: model not downloaded, skipped (debug.sh dictation-download)")
            return lines
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("xotch-selftest-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let aiff = folder.appendingPathComponent("phrase.aiff"), wav = folder.appendingPathComponent("phrase.wav")
        func run(_ tool: String, _ arguments: [String]) async {
            await withCheckedContinuation { continuation in
                let process = Process()
                process.executableURL = URL(fileURLWithPath: tool)
                process.arguments = arguments
                process.terminationHandler = { _ in continuation.resume() }
                if (try? process.run()) == nil { continuation.resume() }
            }
        }
        await run("/usr/bin/say", ["-o", aiff.path, "Remind me to call the bank tomorrow, and add milk to my shopping list."])
        await run("/usr/bin/afconvert", ["-f", "WAVE", "-d", "LEF32@16000", "-c", "1", aiff.path, wav.path])
        guard let data = try? Data(contentsOf: wav), let samples = DictationService.samples(wav: data) else {
            lines.append("dictation engine: couldn't make the test clip → FAILED")
            return lines
        }
        let started = Date()
        do {
            let text = try await WhistleEngine.shared.transcribe(samples)
            let ms = Date().timeIntervalSince(started) * 1000
            let heard = ["bank", "tomorrow", "shopping"].allSatisfy { text.lowercased().contains($0) }
            lines.append(String(format: "dictation engine: %.1f s of speech in %.0f ms: “%@” → %@",
                                Double(samples.count) / 16_000, ms, text, heard ? "PASS" : "FAILED"))
        } catch {
            lines.append("dictation engine: \(error.localizedDescription) → FAILED")
        }
        return lines
    }

    /// The page mascots: every sheet loads and cuts into equal cells, the
    /// head turns the right way, and boops go blink, payoff, dizzy.
    @MainActor
    private static func mascotSelfTest() -> [String] {
        var lines: [String] = []
        var broken: [String] = []
        for character in MascotCharacter.all {
            for sheet in ["directions", "reactions"] {
                guard let cells = MascotSprites.cut(character.id + "-" + sheet), cells.count == 9,
                      Set(cells.map { "\($0.width)x\($0.height)" }).count == 1 else {
                    broken.append(character.id + "-" + sheet)
                    continue
                }
            }
        }
        lines.append("mascot sheets: \(MascotCharacter.all.count) characters\(broken.isEmpty ? "" : ", broken: " + broken.joined(separator: ",")) → \(broken.isEmpty ? "PASS" : "FAILED")")

        typealias Cell = MascotMotion.Cell
        func look(_ degreesBelow: Double, _ distance: Double = 200, from previous: Int = Cell.center) -> Int {
            let radians = degreesBelow * .pi / 180
            // Screen coordinates are y up, so "below" is a negative dy.
            return MascotMotion.direction(dx: cos(radians) * distance, dy: -sin(radians) * distance, previous: previous)
        }
        let cases: [(String, Int, Int)] = [
            ("pointer to the right", look(0), Cell.right),
            ("below and left", look(135), Cell.downLeft),
            ("straight below", look(90), Cell.down),
            ("above", look(-90), Cell.up),
            ("within 70 pt", look(45, 40), Cell.center),
            ("27° below, was right (hysteresis)", look(27, from: Cell.right), Cell.right),
            ("27° below, was centre", look(27), Cell.downRight),
        ]
        for (name, got, expected) in cases {
            lines.append("mascot looks \(name): \(got) → \(got == expected ? "PASS" : "FAILED: expected \(expected)")")
        }

        var counter = BoopCounter()
        let start = Date()
        let boops = [0, 0.5, 1.0, 1.4, 4.0].map { counter.boop(at: start.addingTimeInterval($0)) }
        let expected = [MascotMotion.Reaction.heart, MascotMotion.Reaction.sparkle, MascotMotion.Reaction.delighted,
                        MascotMotion.Reaction.dizzy, MascotMotion.Reaction.heart]
        lines.append("mascot boops: \(boops) → \(boops == expected ? "PASS" : "FAILED: expected \(expected)")")

        // Turns pass through the poses between, one grid step at a time.
        typealias C = MascotMotion.Cell
        let routes = [MascotMotion.path(from: C.left, to: C.right), MascotMotion.path(from: C.upLeft, to: C.downRight),
                      MascotMotion.path(from: C.center, to: C.right), MascotMotion.path(from: C.up, to: C.downLeft)]
        let expectedRoutes = [[C.center, C.right], [C.center, C.downRight], [C.right], [C.left, C.downLeft]]
        lines.append("mascot turns: \(routes) → \(routes == expectedRoutes ? "PASS" : "FAILED: expected \(expectedRoutes)")")

        // The layer view nests breath, squash and sprite, and starts breathing.
        let view = MascotLayerView(breath: 0.025, phase: 0.3)
        view.frame = NSRect(x: 0, y: 0, width: 132, height: 132)
        view.layout()
        view.show(MascotSprites.cut("fox-directions")?[MascotMotion.Cell.center])
        let state = view.debugState
        let wanted = Motion.reduceMotion ? "layers=true breathing=false" : "layers=true breathing=true"
        lines.append("mascot layers: \(state) → \(state == wanted ? "PASS" : "FAILED: expected \(wanted)")")
        return lines
    }

    /// Local models: embedding models are never picked to chat, a failed
    /// reply's fix survives being saved, and a refused connection to LM
    /// Studio's port offers to start its server (when it's installed).
    @MainActor
    private static func lmStudioSelfTest() -> String {
        let picks = !LMStudio.canChat("text-embedding-nomic-embed-text-v1.5") && LMStudio.canChat("qwen/qwen3.8-27b")
        var message = ChatMessage(role: .assistant, text: "x")
        message.fix = .useModel("qwen/qwen3.8-27b")
        let saved = (try? JSONDecoder().decode(ChatMessage.self, from: JSONEncoder().encode(message)))?.fix == message.fix
        let refused = AIBackends.describe(URLError(.cannotConnectToHost), kind: .openAICompatible,
                                    url: URL(string: "http://localhost:\(LMStudio.port)/v1/chat/completions"))
        let offers = !LMStudio.isInstalled || refused.fix == .startLMStudio
        return "local models: embeddings skipped=\(picks) fix saved=\(saved) LM Studio offer=\(offers) → \(picks && saved && offers ? "PASS" : "FAILED")"
    }

    /// Mirror can ask for the camera, and leaves it off while Home isn't showing.
    @MainActor
    private static func mirrorSelfTest() -> String {
        let asks = Bundle.main.object(forInfoDictionaryKey: "NSCameraUsageDescription") != nil
        let camera = MirrorCamera.shared
        let showing = ScreenManager.shared.isOpen(module: "home")
        let off = showing || (!camera.isRunning && camera.state == .idle)
        return "mirror: usage string=\(asks) off while hidden=\(off) → \(asks && off ? "PASS" : "FAILED")"
    }

    /// The ears fit their content: what `EarMetrics` works out from the font
    /// matches what SwiftUI lays out, for text and for running clocks.
    @MainActor
    private static func dropSelfTest() -> [String] {
        // The same numbers as WinNotch's test, so the two apps derive the same keys.
        func fill(_ byte: UInt8) -> Data { Data(repeating: byte, count: 32) }
        let pair = DropHandshake.pairingKeys(shared: fill(1), transcript: fill(2))
        let session = DropHandshake.sessionKeys(shared: fill(1), pairingKey: fill(3), transcript: fill(2))
        let keys = [pair.key, pair.pc, pair.mac, session.pc, session.mac]
            .map { $0.prefix(4).map { String(format: "%02X", $0) }.joined() }.joined(separator: " ") + " " + pair.code
        let paths: [(String, String?)] = [("a/b.txt", "a/b.txt"), ("../a", nil), ("a/../b", nil), ("/etc/x", nil), ("a//b", nil),
                                          ("", nil), (".", nil), ("9:41.pdf", "9_41.pdf"), ("a\nb", "a_b")]
        let wrong = paths.filter { DropFiles.safe($0.0)?.joined(separator: "/") != $0.1 }.map(\.0)
        let long = DropFiles.safe(String(repeating: "é", count: 300) + ".png")?.first ?? ""
        let name = DropHandshake.cleanName("Sam's\n\u{202E} PC")
        // The same bytes as WinNotch's test. The two moves become one.
        let outbox = ControlOutbox()
        for input: ControlInput in [.enter(id: 7, fromRight: false, at: 0.5), .move(-2, 1), .move(-3, 2), .button(1, isDown: true),
                                    .scroll(10, -120), .key(ControlKeys.scanCode(54) ?? 0, isDown: true), .leave, .ping] {
            outbox.add(input)
        }
        let input = (outbox.take() ?? Data()).map { String(format: "%02X", $0) }.joined()
        var wheel = ControlWheel()
        // Fingers going down with some sway, then clearly to the left; then a wheel's slow click and a fast one.
        let down = (0..<10).map { wheel.smooth(left: $0 % 3 - 1, up: -5) }
        let left = (0..<20).map { _ in wheel.smooth(left: 5, up: 0) }
        let scrolls = "\(down.map(\.right).reduce(0, +)),\(down.map(\.up).reduce(0, +)) \(left.last!) \(wheel.clicks(left: 0, up: -1)) \(wheel.clicks(left: 1, up: 9))"
        let displays = [CGRect(x: 0, y: 0, width: 1000, height: 500), CGRect(x: 1000, y: 0, width: 800, height: 300)]
        let edges = [(CGPoint(x: 999.9, y: 400), true), (CGPoint(x: 999.9, y: 100), true), (CGPoint(x: 1799.5, y: 0), true),
                     (CGPoint(x: 0, y: 499), false), (CGPoint(x: 500, y: 100), true)]
            .map { ControlEdge.position(of: $0.0, displays: displays, onRight: $0.1).map { String(format: "%.1f", $0) } ?? "-" }.joined(separator: " ")
        return [
            "drop keys match WinNotch: \(keys) → \(keys == "515EE0A5 C7D0BA84 12E24B36 779A39A4 A1FD8093 676799" ? "PASS" : "FAILED")",
            "drop paths: wrong=\(wrong) long=\(long.utf8.count) → \(wrong.isEmpty && long.utf8.count <= 200 && long.hasSuffix(".png") ? "PASS" : "FAILED")",
            "drop names: \(name) → \(name == "Sam's PC" ? "PASS" : "FAILED")",
            "control bytes match WinNotch: \(input) → \(input == "010000000700800002FFFB000303010104000AFF8805E01D010607" ? "PASS" : "FAILED")",
            "control scrolling: \(scrolls) → \(scrolls == "0,-120 (right: -12, up: 0) (right: 0, up: -120) (right: -120, up: 360)" ? "PASS" : "FAILED")",
            "control edges: \(edges) → \(edges == "0.8 - 0.0 1.0 -" ? "PASS" : "FAILED")",
        ]
    }

    @MainActor
    private static func earMetricsSelfTest() -> [String] {
        func laidOut<V: View>(_ view: V) -> CGFloat {
            NSHostingView(rootView: view
                .font(.system(size: EarMetrics.fontSize, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .fixedSize()).fittingSize.width
        }
        var misses: [String] = []
        for text in ["Editing", "Needs you", "Done", "62%", "100%", "3 left", "Writing…", "Copied"] {
            let worked = EarMetrics.textWidth(text), real = laidOut(Text(text))
            if worked < real || worked - real > 1 { misses.append("\(text) \(worked)≠\(real)") }
        }
        let now = Date()
        for seconds in [5.0, 65, 605, 3605, 36005] {
            let down = LiveActivity(moduleID: "t", symbol: "timer", content: .countdown(until: now.addingTimeInterval(seconds)), tint: .white)
            let up = LiveActivity(moduleID: "t", symbol: "timer", content: .stopwatch(since: now.addingTimeInterval(-seconds)), tint: .white)
            let realDown = laidOut(Text(timerInterval: now...now.addingTimeInterval(seconds), countsDown: true))
            let realUp = laidOut(Text(now.addingTimeInterval(-seconds), style: .timer))
            for (name, worked, real) in [("countdown", EarMetrics.contentWidth(down, at: now), realDown),
                                         ("stopwatch", EarMetrics.contentWidth(up, at: now), realUp)]
            where worked < real || worked - real > 1 {
                misses.append("\(name) \(Int(seconds))s \(worked)≠\(real)")
            }
        }
        var lines = ["ear widths match layout: \(misses.isEmpty ? "PASS" : "FAILED: " + misses.joined(separator: ", "))"]
        let long = LiveActivity(moduleID: "notes", symbol: "note.text",
                                content: .text("A very long first line of a note that would fill the menu bar"), tint: .white)
        let capped = EarMetrics.contentWidth(long)
        lines.append("ear caps long text: \(capped) → \(capped == long.maxContentWidth ? "PASS" : "FAILED")")
        return lines
    }

    /// The AI harness without a network: tool schemas, a canned stream from
    /// each provider, Gemini's thought signature making the round trip, and
    /// a to-do added then undone.
    @MainActor
    private static func harnessSelfTest() async -> [String] {
        var lines: [String] = []
        func check(_ name: String, _ ok: Bool, _ detail: String = "") -> String {
            "harness \(name): \(detail.isEmpty ? "" : detail + " ")→ \(ok ? "PASS" : "FAILED")"
        }

        // Every schema is an object whose required fields exist.
        let bad = NotchTools.all.filter { tool in
            let schema = tool.spec.parameterObject
            let properties = schema["properties"] as? [String: Any] ?? [:]
            let required = schema["required"] as? [String] ?? []
            return schema["type"] as? String != "object" || !required.allSatisfy { properties[$0] != nil }
        }
        lines.append(check("schemas", bad.isEmpty, "\(NotchTools.all.count) tools\(bad.isEmpty ? "" : ", bad: " + bad.map(\.name).joined(separator: ","))"))

        func calls(_ parser: any StreamParser, _ input: [String]) -> [ToolCall] {
            var events = input.flatMap { (try? parser.parse($0)) ?? [] }
            events += parser.finish()
            return events.compactMap { if case .toolCall(let call) = $0 { call } else { nil } }
        }
        func title(_ call: ToolCall?) -> String { call?.argumentObject["title"] as? String ?? "-" }

        let gemini = calls(GeminiParser(), [
            #"data: {"candidates":[{"content":{"parts":[{"functionCall":{"name":"add_todo","args":{"title":"Milk"}},"thoughtSignature":"SIG123"}]}}]}"#,
        ])
        lines.append(check("gemini stream", gemini.count == 1 && gemini.first?.name == "add_todo" && title(gemini.first) == "Milk",
                           "\(gemini.map(\.name)) title=\(title(gemini.first))"))
        if let call = gemini.first {
            let request = ChatRequest(baseURL: "", model: "", apiKey: nil, system: "", turns: [
                ChatTurn(role: .user, text: "Add milk"),
                ChatTurn(role: .assistant, text: "", toolCalls: [call]),
                ChatTurn(role: .tool, text: "", toolResults: [ToolResult(callID: call.id, name: call.name, content: #"{"added":true}"#)]),
            ], tools: NotchTools.specs)
            let body = AIBackends.json(GeminiBackend.body(request))
            lines.append(check("gemini signature round trip",
                               body.contains("SIG123") && body.contains("functionResponse") && body.contains("functionDeclarations")))
        }

        let openAI = calls(OpenAIParser(), [
            #"data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"call_1","function":{"name":"add_todo","arguments":"{\"ti"}}]}}]}"#,
            #"data: {"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"arguments":"tle\":\"Milk\"}"}}]}}]}"#,
            #"data: {"choices":[{"delta":{},"finish_reason":"tool_calls"}]}"#,
        ])
        lines.append(check("openai stream", openAI.count == 1 && openAI.first?.id == "call_1" && title(openAI.first) == "Milk",
                           "\(openAI.map(\.name)) title=\(title(openAI.first))"))

        let anthropic = calls(AnthropicParser(), [
            #"data: {"type":"content_block_start","index":1,"content_block":{"type":"tool_use","id":"toolu_1","name":"add_todo","input":{}}}"#,
            #"data: {"type":"content_block_delta","index":1,"delta":{"type":"input_json_delta","partial_json":"{\"title\":"}}"#,
            #"data: {"type":"content_block_delta","index":1,"delta":{"type":"input_json_delta","partial_json":"\"Milk\"}"}}"#,
            #"data: {"type":"content_block_stop","index":1}"#,
        ])
        lines.append(check("anthropic stream", anthropic.count == 1 && anthropic.first?.id == "toolu_1" && title(anthropic.first) == "Milk",
                           "\(anthropic.map(\.name)) title=\(title(anthropic.first))"))

        let ollama = calls(OllamaParser(), [
            #"{"message":{"content":"","tool_calls":[{"function":{"name":"add_todo","arguments":{"title":"Milk"}}}]}}"#,
        ])
        lines.append(check("ollama stream", ollama.count == 1 && title(ollama.first) == "Milk",
                           "\(ollama.map(\.name)) title=\(title(ollama.first))"))

        // A question whose answer failed doesn't ride along with the next.
        var failed = ChatMessage(role: .assistant, text: "Can't reach the server.")
        failed.isError = true
        let turns = AIChatService.shared.debugTurns(for: [
            ChatMessage(role: .user, text: "take screenshot"), failed,
            ChatMessage(role: .user, text: "What's on my agenda?"),
        ])
        let sent = turns.map(\.text).joined(separator: " / ")
        lines.append(check("failed question left out", sent == "What's on my agenda?", "sent=\(sent)"))

        // A to-do added for someday, then taken back with Undo.
        if let tool = NotchTools.tool(named: "add_todo") {
            let name = "Xotch harness self-test"
            do {
                let outcome = try await tool.run(ToolArgs(values: ["title": name, "day": "someday"]))
                let added = TodoService.shared.someday.contains { $0.title == name }
                outcome.undo?()
                let removed = !TodoService.shared.todos.contains { $0.title == name }
                lines.append(check("add_todo and undo", added && removed, "added=\(added) undone=\(removed)"))
            } catch {
                lines.append(check("add_todo and undo", false, error.localizedDescription))
            }
        }
        return lines
    }

    /// Parses replies the way they arrive, finished and half-streamed, and
    /// checks the blocks the chat would draw.
    private static func chatMarkdownSelfTest() -> [String] {
        func kinds(_ text: String) -> String {
            ChatMarkdown.blocks(text).map { block in
                switch block {
                case .heading(let level, _): "h\(level)"
                case .paragraph: "p"
                case .list(let items): "list(" + items.map { "\($0.isOrdered ? "n" : "b")\($0.indent)" }.joined(separator: ",") + ")"
                case .code(let language, _): "code(\(language ?? "-"))"
                case .quote: "quote"
                case .table(let header, let rows): "table(\(header.count)x\(rows.count))"
                case .rule: "rule"
                }
            }.joined(separator: " ")
        }
        let cases: [(String, String, String)] = [
            ("full", """
            ## Plan for C#
            Three steps:
            1. Install it
            2. Configure
               - set the key
               - restart
            3. Run

            | Tool | Cost |
            |---|:---:|
            | A | Free |

            > Note this.

            ---
            ```swift
            print("hi")
            ```
            """, "h2 p list(n0,n0,b1,b1,n0) table(2x1) quote rule code(swift)"),
            ("streaming code", "Try this:\n```swift\nlet a = 1", "p code(swift)"),
            ("streaming table", "| a | b |", "p"),
            ("loose list", "1. one\n\n2. two\n\nAfter.", "list(n0,n0) p"),
            ("not a list", "**Bold** start\n2024 was a year", "p"),
        ]
        var lines = cases.map { name, text, expected in
            let got = kinds(text)
            return "chat markdown \(name): \(got) → \(got == expected ? "PASS" : "FAILED: expected \(expected)")"
        }

        // Code colours: which kinds of token a line splits into.
        func shape(_ code: String, _ language: String?) -> String {
            CodeHighlighter.tokens(code, language: language)
                .filter { !$0.0.trimmingCharacters(in: .whitespaces).isEmpty || $0.1 != .plain }
                .map { "\($0.1)" }.joined(separator: ",")
        }
        let code: [(String, String, String?, String)] = [
            ("swift", #"let name = "Xotch" // hi"#, "swift", "keyword,plain,string,comment"),
            ("shell", #"echo "$HOME" # where"#, "bash", "plain,string,comment"),
            ("type and number", "View(width: 42)", "swift", "type,plain,number,plain"),
            ("python", "def f(): return None", "python", "keyword,plain,keyword,keyword"),
        ]
        for (name, text, language, expected) in code {
            let got = shape(text, language)
            lines.append("code colours \(name): \(got) → \(got == expected ? "PASS" : "FAILED: expected \(expected)")")
        }

        // Follow-up questions: finished, half-streamed, missing.
        let follow: [(String, String, String)] = [
            ("finished", "Answer.\nFollow-ups: One? | Two? | Three?", "Answer.|One?,Two?,Three?"),
            ("bold label", "Answer.\n**Follow-ups:** One | Two", "Answer.|One,Two"),
            ("streaming", "Answer.\nFollow-u", "Answer.|"),
            ("none", "Answer.\nFine.", "Answer.\nFine.|"),
        ]
        for (name, text, expected) in follow {
            let parts = ChatMarkdown.splitFollowUps(text)
            let got = parts.body + "|" + parts.followUps.joined(separator: ",")
            lines.append("follow-ups \(name): \(got.replacingOccurrences(of: "\n", with: "⏎")) → \(got == expected ? "PASS" : "FAILED")")
        }

        // Callouts.
        let callouts: [(String, ChatMarkdown.Callout?, String)] = [
            ("**Note:** testers need it", .info, "testers need it"),
            ("[!WARNING] Back up first", .warning, "Back up first"),
            ("Tip: press ⌘K", .tip, "press ⌘K"),
            ("Just a quote", nil, ""),
            ("Note that this is a plain quote", nil, ""),
            ("**Important**: keep the key safe", .warning, "keep the key safe"),
        ]
        for (text, kind, body) in callouts {
            let got = ChatMarkdown.callout(text)
            let ok = got?.kind == kind && (kind == nil || got?.body == body)
            lines.append("callout “\(text)”: \(got.map { "\($0.kind) “\($0.body)”" } ?? "none") → \(ok ? "PASS" : "FAILED")")
        }
        return lines
    }

    @MainActor
    private static func todoSelfTest() -> [String] {
        var lines: [String] = []
        let todos = TodoService.shared
        let before = todos.todos.count
        let todo = todos.add("Self-test to-do", on: TodoService.today)
        let added = todo != nil
        var ticked = false, moved = false
        if let todo {
            todos.toggle(todo)
            ticked = todos.todos.first { $0.id == todo.id }?.isDone ?? false
            todos.move(todo, to: nil)
            moved = todos.todos.first { $0.id == todo.id }?.day == nil
            todos.delete(todo)
        }
        let cleaned = todos.todos.count == before
        lines.append("todos round trip: added=\(added) ticked=\(ticked) movedToSomeday=\(moved) cleanedUp=\(cleaned) → \(added && ticked && moved && cleaned ? "PASS" : "FAILED")")
        let renamed = UserDefaults.standard.bool(forKey: "migration.renamedFromBrim")
        let oldFolder = FileManager.default.fileExists(atPath: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Brim").path)
        lines.append("rename: migrated=\(renamed) oldFolderLeft=\(oldFolder) oldSettings=\(Migration.oldSettings()?.count ?? 0) keys, support=\(Storage.directory.lastPathComponent), hook=\(ClaudeHookInstaller.marker)")
        lines.append("todos: \(todos.todos.count) to-dos, rollover=\(AppSettings.todoRollover), ear=\(AppSettings.todoActivity)")
        return lines
    }

    /// File naming, folders and the Spotlight query, without taking a capture.
    @MainActor
    private static func captureSelfTest() -> [String] {
        let capture = CaptureService.shared
        var lines: [String] = []
        var parts = DateComponents()
        (parts.year, parts.month, parts.day, parts.hour, parts.minute, parts.second) = (2026, 9, 17, 15, 4, 5)
        let date = Calendar.current.date(from: parts) ?? .now
        lines.append("capture names: \"\(CaptureService.fileName(prefix: "Screenshot", date: date, extension: "png"))\" \"\(CaptureService.fileName(prefix: "Screen Recording", date: date, extension: "mov", attempt: 2))\" (expect \"Screenshot 2026-09-17 at 15.04.05.png\" \"Screen Recording 2026-09-17 at 15.04.05 (2).mov\")")
        let since = Date(timeIntervalSince1970: 1_800_000_000)
        lines.append("capture query: \(CaptureService.macScreenshotPredicate(since: since).predicateFormat) | \(CaptureService.macScreenshotPredicate(since: nil).predicateFormat)")
        lines.append("capture folders: xotch=\(capture.folder.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")) mac=\(CaptureService.macScreenshotFolder.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))")
        let main = CGMainDisplayID()
        lines.append("capture display: pointer=\(CaptureService.screencaptureIndex(of: CaptureService.displayUnderPointer())) main=\(CaptureService.screencaptureIndex(of: main)) (expect main=1) unknown=\(CaptureService.screencaptureIndex(of: 999_999)) (expect 1)")
        if let screen = NSScreen.screens.first {
            let height = screen.frame.height
            let picked = RegionPicker.selection(for: NSRect(x: 100, y: height - 300, width: 400.4, height: 200), on: screen)
            let tiny = RegionPicker.selection(for: NSRect(x: 10, y: 10, width: 8, height: 40), on: screen)
            let edge = RegionPicker.selection(for: NSRect(x: -50, y: -50, width: 150, height: 150), on: screen)
            lines.append("capture area: rect=\(picked.map { "\($0.rect)" } ?? "nil") (expect (100.0, 100.0, 401.0, 200.0)) tiny=\(tiny == nil ? "nil" : "rect") (expect nil) edge=\(edge.map { "\($0.rect.size)" } ?? "nil") (expect (100.0, 100.0))")
        }
        lines.append("capture: permission=\(CaptureService.hasScreenPermission) canRecord=\(CaptureService.canRecord) items=\(capture.items.count) keepDays=\(AppSettings.captureKeepDays) includesMac=\(AppSettings.captureIncludesMac) copies=\(AppSettings.captureCopies)")
        let actions = SnapshotActions()
        var titles: [String] = []
        for query in ["shot", "record", "screenshot win"] {
            let found = CommandCatalog.commands(for: query, actions: actions).map(\.title)
            titles.append("\"\(query)\" → \(found.prefix(3).joined(separator: " | "))")
        }
        lines.append("capture palette: \(titles.joined(separator: "; "))")
        return lines
    }

    private static var glassAvailable: Bool {
        if #available(macOS 26.0, *) { return true }
        return false
    }

    private static func describe(_ activity: LiveActivity?) -> String {
        guard let activity else { return "none" }
        var text = "\(activity.content)"
        if let progress = activity.progress { text += " ring=\(progress)" }
        return text
    }

    /// Which band a sine wave lights up most, and whether that's where it belongs.
    private static func spectrumCheck(_ name: String, frequency: Double, peakIn expected: ClosedRange<Int>) -> String {
        let levels = spectrum(frequency: frequency)
        let peak = levels.indices.max { levels[$0] < levels[$1] } ?? -1
        let verdict = expected.contains(peak) ? "PASS" : "FAILED: expected band \(expected.lowerBound)–\(expected.upperBound)"
        return "spectrum \(name): \(format(levels)) peak band \(peak) → \(verdict)"
    }

    private static func format(_ levels: [Float]) -> String {
        levels.map { String(format: "%.2f", $0) }.joined(separator: " ")
    }

    /// Band levels after a few windows of a sine wave.
    private static func spectrum(frequency: Double) -> [Float] {
        let analyzer = SpectrumAnalyzer(sampleRate: 48_000)
        var phase = 0.0
        var levels: [Float] = []
        for _ in 0..<24 {
            var buffer = [Float](repeating: 0, count: 512)
            for index in buffer.indices {
                buffer[index] = frequency > 0 ? Float(sin(phase)) * 0.5 : 0
                phase += 2 * .pi * frequency / 48_000
            }
            if let result = buffer.withUnsafeBufferPointer({ analyzer.add($0.baseAddress!, count: 512, stride: 1) }) {
                levels = result
            }
        }
        return levels
    }

    /// Draws each Metal effect into an image, so they can be checked without
    /// screen recording.
    @MainActor
    private static func renderEffects(to directory: String) async {
        let folder = URL(fileURLWithPath: directory, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let kit = ShaderKit.shared
        kit.prepare()
        for _ in 0..<60 where !kit.isReady {
            try? await Task.sleep(for: .milliseconds(50))
        }
        guard kit.isReady, let device = kit.device else { return }
        let accent = Theme.accentRGBA

        func save(_ name: String, effect: ShaderEffect, size: CGSize, texture: MTLTexture? = nil,
                  uniforms: ShaderUniforms) {
            guard let effectImage = kit.image(effect, size: size, scale: 2, uniforms: uniforms, texture: texture) else { return }
            let width = effectImage.width, height = effectImage.height
            // Composite over the notch's black so the image shows what you'd see.
            guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            context.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.draw(effectImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            guard let image = context.makeImage(),
                  let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return }
            try? png.write(to: folder.appendingPathComponent("\(name).png"))
        }

        let open = Layout.openSize
        for time in [0.12, 0.35, 0.7] {
            var uniforms = ShaderUniforms(time: time, size: open, scale: 2, colorA: accent, colorB: .white)
            uniforms[12] = 300
            uniforms[13] = 150
            save("ripple-\(Int(time * 100))", effect: .ripple, size: open, uniforms: uniforms)
        }
        let glowSize = CGSize(width: 132 + 52, height: 132 + 52)
        for (name, colors) in [("pink", (RGBA(hex: 0xFF5E9C), RGBA(hex: 0xFFB05E))),
                               ("blue", (RGBA(hex: 0x4FA3FF), RGBA(hex: 0x9B6BFF)))] {
            for time in [0.0, 2.5] {
                var uniforms = ShaderUniforms(time: time, size: glowSize, scale: 2, colorA: colors.0, colorB: colors.1)
                uniforms[12] = 26
                uniforms[13] = 21
                uniforms[14] = 0.75
                save("glow-\(name)-\(Int(time * 10))", effect: .glow, size: glowSize, uniforms: uniforms)
            }
        }
        let bitmap = DotMatrix.render("Midnight City — M83", rows: 9)
        let texture = DotMatrix.texture(bitmap, device: device)
        let ledSize = CGSize(width: 330, height: 27)
        for (name, offset, wraps) in [("start", 0, false), ("scrolled", 70, true)] {
            var uniforms = ShaderUniforms(time: 0, size: ledSize, scale: 2, colorA: accent,
                                          colorB: RGBA(red: accent.red, green: accent.green, blue: accent.blue, alpha: 0.1))
            uniforms[12] = 3
            uniforms[13] = 9
            uniforms[14] = Float(offset)
            uniforms[15] = Float(wraps ? bitmap.columns + 10 : bitmap.columns)
            uniforms[16] = wraps ? 1 : 0
            uniforms[17] = Float(bitmap.columns)
            uniforms[18] = wraps ? 1 : 0
            save("led-\(name)", effect: .led, size: ledSize, texture: texture, uniforms: uniforms)
        }

        // Core Animation pieces, drawn from their layers.
        func saveLayer(_ name: String, view: NSView, size: CGSize) {
            view.frame = CGRect(origin: .zero, size: size)
            view.layout()
            guard let layer = view.layer,
                  let context = CGContext(data: nil, width: Int(size.width * 2), height: Int(size.height * 2),
                                          bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            context.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: size.width * 2, height: size.height * 2))
            context.scaleBy(x: 2, y: 2)
            layer.render(in: context)
            guard let image = context.makeImage(),
                  let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return }
            try? png.write(to: folder.appendingPathComponent("\(name).png"))
        }
        let ring = RingView(frame: .zero)
        ring.update(progress: .fraction(0.62), tint: accent.nsColor)
        saveLayer("ring-62", view: ring, size: CGSize(width: 46, height: 46))
        // The Core Animation versions of the glow and the LED display.
        let glow = GlowView(frame: .zero)
        glow.update(colors: [RGBA(hex: 0xFF5E9C), RGBA(hex: 0xFFB05E)], padding: 24, cornerRadius: 21, animating: false)
        saveLayer("glowview", view: glow, size: CGSize(width: 180, height: 180))
        for (name, text) in [("fits", "Xotch — 42"), ("scrolls", "Midnight City — M83 — Hurry Up, We're Dreaming")] {
            let led = LEDView(frame: .zero)
            led.update(text: text, color: accent, rows: 9, pitch: 3, animating: false)
            saveLayer("ledview-\(name)", view: led, size: CGSize(width: 330, height: 27))
        }
    }

    /// The download button, the phone's file names and the weather's answers.
    @MainActor
    private static func featuresSelfTest() async -> [String] {
        func check(_ name: String, _ ok: Bool, _ detail: String) -> String { "\(name): \(detail) → \(ok ? "PASS" : "FAILED")" }
        var lines: [String] = []

        // A download the way Chrome does it: a working name, then the real one.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("xotch-downloads-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        DownloadsService.shared.debugWatch(folder)
        try? await Task.sleep(for: .milliseconds(300))
        let working = folder.appendingPathComponent("Report.pdf.crdownload"), real = folder.appendingPathComponent("Report.pdf")
        FileManager.default.createFile(atPath: working.path, contents: Data("hi".utf8))
        let progress = Progress(totalUnitCount: 100)
        progress.kind = .file
        progress.fileOperationKind = .downloading
        progress.fileURL = working
        progress.publish()
        progress.completedUnitCount = 40
        try? await Task.sleep(for: .milliseconds(1200))
        let during = ActivityCenter.shared.ongoing["downloads"]?.content
        progress.completedUnitCount = 100
        try? await Task.sleep(for: .milliseconds(300))
        progress.unpublish()
        try? await Task.sleep(for: .milliseconds(400))
        try? FileManager.default.moveItem(at: working, to: real)
        try? await Task.sleep(for: .milliseconds(1500))
        let offer = ActivityCenter.shared.ongoing["downloads"]
        lines.append(check("download", during == .text("40%") && offer?.content == .button("Open") && offer?.action?.title == "Open Report.pdf",
                           "\(during.map { "\($0)" } ?? "-"), then \(offer?.action?.title ?? offer.map { "\($0.content)" } ?? "-")"))
        try? await Task.sleep(for: .seconds(10))
        lines.append(check("the Open button leaves", ActivityCenter.shared.ongoing["downloads"] == nil, ""))
        DownloadsService.shared.settingsChanged()
        try? FileManager.default.removeItem(at: folder)

        let weather = Weather.parse(Data(#"{"current":{"temperature_2m":-0.3,"weather_code":2,"is_day":0},"daily":{"precipitation_probability_max":[35]}}"#.utf8))
        lines.append(check("weather", weather?.degrees == "0°" && weather?.text == "Partly cloudy" && weather?.symbol == "cloud.moon.fill" && weather?.rain == 35,
                           "\(weather.map { "\($0.degrees) \($0.text) \($0.rain ?? -1)" } ?? "-")"))
        let places = Weather.places(Data(#"{"results":[{"name":"Pune","latitude":18.51957,"longitude":73.85535,"admin1":"Maharashtra","country":"India"},{"name":"Singapore","latitude":1.2,"longitude":103.8,"country":"Singapore"}]}"#.utf8)) ?? []
        lines.append(check("cities", places.map(\.name) == ["Pune, Maharashtra, India", "Singapore"] && Weather.places(Data("{}".utf8)) == [], "\(places.map(\.name))"))
        let url = places.first.flatMap { Weather.forecast(for: $0, fahrenheit: true) }?.absoluteString ?? "-"
        lines.append(check("weather request", url.contains("latitude=18.52&longitude=73.86&") && url.hasSuffix("fahrenheit"), url))
        func rows(_ hidden: String, _ events: Int, _ todos: Int) -> String {
            let rows = HomeParts(hidden: hidden).rows(events: events, todos: todos)
            return "\(rows.events)+\(rows.todos)"
        }
        let fits = [rows("", 5, 9), rows("", 1, 9), rows("", 0, 9), rows("", 9, 1), rows("", 9, 0), rows("calendar", 0, 9), rows("todos", 9, 0)]
        let widths = ["", "favourites", "controls,capture,favourites", "calendar,todos", "calendar,todos,media,timers,claude,controls,capture,favourites"]
            .map { Int(HomeParts(hidden: $0).width) }
        lines.append(check("home", fits == ["2+2", "1+3", "0+3", "2+1", "3+0", "0+5", "4+0"] && widths == [1018, 1018, 832, 740, 740],
                           "\(fits.joined(separator: " ")), \(widths)"))
        let page = PhonePage.html(computer: "Sam's <Mac>", key: "abc")
        lines.append(check("phone page", page.contains("Send to Sam's &lt;Mac&gt;") && page.contains("'/abc/file?name='") && !page.contains("{key}"), "\(page.count) characters"))
        return lines
    }

    /// The pages and the dots added with the controls, over sample data.
    @MainActor
    private static func featureSnapshots(to directory: String, homeOnly: Bool = false) {
        guard let screen = NSScreen.screens.first else { return }
        let folder = URL(fileURLWithPath: directory, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stashed = ActivityCenter.shared.debugStash()
        defer { ActivityCenter.shared.debugRestore(stashed) }
        func render(_ name: String, height: CGFloat = 330, at date: Date? = nil, _ configure: (NotchViewModel) -> Void) {
            let model = NotchViewModel(geometry: NotchGeometry(screen: screen))
            configure(model)
            let renderer = ImageRenderer(content: ShellView(model: model, actions: SnapshotActions())
                .frame(width: height < 100 ? 460 : 1120, height: height, alignment: .top)
                .background(Color(white: 0.84))
                .environment(\.snapshotDate, date)
                .environment(\.snapshotMode, true))
            renderer.scale = 2
            guard let image = renderer.cgImage, let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return }
            try? png.write(to: folder.appendingPathComponent("\(name).png"))
        }
        func open(_ name: String, _ module: String, at date: Date? = nil) {
            render(name, at: date) {
                $0.phase = .open
                $0.selectedModuleID = module
            }
        }
        let morning = Calendar.current.date(bySettingHour: 9, minute: 41, second: 0, of: .now)
        func home() {
            Speakers.shared.withSample {
                CalendarService.shared.withSample(morning: true) {
                    Microphones.shared.withSample(muted: true) { StayAwake.shared.withSample { open("home", "home", at: morning) } }
                }
                Microphones.shared.withSample(muted: false) {
                    MediaService.shared.withNothingPlaying {
                        TimerService.shared.withSample(.focus, total: 1500, remaining: 1122) { open("home-focus", "home") }
                    }
                }
                // Home without some of its parts.
                let hidden = AppSettings.hiddenModules
                for (name, modules) in [("home-less", "calendar,timers,controls,capture"), ("home-least", "calendar,todos,favourites,claude")] {
                    UserDefaults.standard.set(modules, forKey: SettingsKey.hiddenModules)
                    open(name, "home")
                }
                UserDefaults.standard.set(hidden, forKey: SettingsKey.hiddenModules)
            }
        }
        // A Mac where nothing is set up yet.
        MediaService.shared.withNothingPlaying {
            CalendarService.shared.withNothing { TodoService.shared.withNothing { open("home-new", "home") } }
        }
        if homeOnly {
            // Only what Home shows: the Shelf's samples have icons, and not every Mac in the cloud draws those.
            MediaService.shared.withSample {
                CalendarService.shared.withSample {
                    TodoService.shared.withSample {
                        ClaudeLiveService.shared.withSample { WeatherService.shared.withSample { home() } }
                    }
                }
            }
            return
        }
        withSampleData {
            WeatherService.shared.withSample {
                Speakers.shared.withSample {
                    AudioProcesses.shared.withSample {
                        AppVolumes.shared.withSample {
                            Microphones.shared.withSample(muted: false) { open("controls", "controls") }
                            Microphones.shared.withSample(muted: true) {
                                StayAwake.shared.withSample {
                                    SensorWatch.shared.withSample(microphone: true, camera: true) { open("controls-on", "controls") }
                                }
                            }
                        }
                    }
                }
                FavouritesService.shared.withSample {
                    open("favourites", "favourites")
                    home()
                }
                open("shelf", "shelf")
                PhoneDrop.shared.withSample(receiving: false) { open("phone", "shelf") }
                PhoneDrop.shared.withSample(receiving: true) { open("phone-receiving", "shelf") }
            }
        }
        let center = ActivityCenter.shared
        func ears(_ name: String) { render(name, height: 60) { _ in } }
        SensorWatch.shared.withSample(microphone: true, camera: true) {
            ears("ear-dots")
            center.setOngoing(LiveActivity(moduleID: "media", symbol: "music.note", content: .playing, tint: .pink), for: "media")
            ears("ear-dots-music")
            center.setOngoing(nil, for: "media")
            center.debugShowCompanion(.mascot)
            ears("ear-dots-mascot")
            center.debugShowCompanion(.none)
        }
        center.setOngoing(LiveActivity(moduleID: "downloads", symbol: "checkmark", content: .button("Open"), tint: Theme.accent,
                                       action: .init(title: "Open Report.pdf") {}), for: "downloads")
        ears("ear-open")
        withSampleData { open("open-button", "todos") }
        center.setOngoing(nil, for: "downloads")
    }

    @MainActor
    private static func snapshot(to directory: String, dropOnly: Bool = false) {
        guard let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.screens.first else {
            return
        }
        let folder = URL(fileURLWithPath: directory, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let actions = SnapshotActions()
        // Your own live activities (music, Claude) would cover the samples.
        let stashed = ActivityCenter.shared.debugStash()
        defer { ActivityCenter.shared.debugRestore(stashed) }

        func save<V: View>(_ name: String, _ view: V) {
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            guard let image = renderer.cgImage,
                  let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
                return
            }
            try? png.write(to: folder.appendingPathComponent("\(name).png"))
        }

        func render(_ name: String, configure: (NotchViewModel) -> Void) {
            let model = NotchViewModel(geometry: NotchGeometry(screen: screen))
            configure(model)
            let view = ShellView(model: model, actions: actions)
                .frame(width: Layout.panelSize.width, height: Layout.panelSize.height)
                .background(Color(white: 0.84))
                .environment(\.snapshotMode, true)
            save(name, view)
        }

        func renderDrop() {
            for (name, sending) in [("4-open-shelf-pc", false), ("4-open-shelf-sending", true)] {
                DropService.shared.withSample(transfer: sending) {
                    render(name) {
                        $0.phase = .open
                        $0.selectedModuleID = "shelf"
                    }
                }
            }
        }
        /// The timer's modes: being set, running, and the stopwatch with laps.
        func renderTimers() {
            func timers(_ name: String, tab: String) {
                TimersModule.debugTab = tab
                render("4-open-timers-\(name)") {
                    $0.phase = .open
                    $0.selectedModuleID = "timers"
                }
                TimersModule.debugTab = nil
            }
            let service = TimerService.shared
            service.withSample { timers("set", tab: "Timer") }
            service.withSample(.countdown, total: 15 * 60, remaining: 9 * 60 + 18) { timers("running", tab: "Timer") }
            service.withSample(.countdown, total: 2 * 3600, remaining: 83 * 60) { timers("long", tab: "Timer") }
            service.withSample(.focus, total: 25 * 60, remaining: 18 * 60 + 24) { timers("focus", tab: "Focus") }
            service.withSample(.shortBreak, total: 5 * 60, remaining: 200) { timers("break", tab: "Focus") }
            service.withSample { timers("stopwatch", tab: "Stopwatch") }
            service.withSample(laps: [71.4, 58.12, 39.87, 21.3], elapsed: 74.62) { timers("laps", tab: "Stopwatch") }
        }
        if dropOnly {
            ShelfService.shared.withSample(usingSystem: false) {
                for (name, sending) in [("4-open-shelf-pc", false), ("4-open-shelf-sending", true)] {
                    DropService.shared.withSample(transfer: sending) {
                        save(name, ShelfModule().expandedView()
                            .padding(16)
                            .frame(width: Layout.openSize.width, height: Layout.openSize.height)
                            .foregroundStyle(Theme.ink)
                            .background(Color.black)
                            .environment(\.colorScheme, .dark)
                            .environment(\.snapshotMode, true))
                    }
                }
            }
            return
        }

        render("1-closed") { _ in }
        render("2-peek") { $0.phase = .peek }
        // Sample data, so snapshots never show your own clipboard, notes, calendar or media.
        withSampleData {
            for module in ModuleRegistry.all {
                render("4-open-\(module.id)") {
                    $0.phase = .open
                    $0.selectedModuleID = module.id
                }
            }
            renderDrop()
            renderTimers()
            // Every kind of block in a reply, at both sizes.
            // Home with nothing playing: the clock, and the mascot beside it.
            MediaService.shared.withNothingPlaying {
                render("4-open-home-mascot") {
                    $0.phase = .open
                    $0.selectedModuleID = "home"
                }
            }
            AIChatService.shared.withRichSample {
                render("4-open-ai-rich") {
                    $0.phase = .open
                    $0.selectedModuleID = AIModule.moduleID
                }
                AIChatService.shared.withExpanded {
                    render("4-open-ai-expanded") {
                        $0.phase = .open
                        $0.selectedModuleID = AIModule.moduleID
                    }
                }
            }
            AIChatService.shared.withCodeSample {
                render("4-open-ai-code") {
                    $0.phase = .open
                    $0.selectedModuleID = AIModule.moduleID
                }
                // Tall enough for the action bar and follow-up chips.
                AIChatService.shared.withExpanded {
                    render("4-open-ai-code-expanded") {
                        $0.phase = .open
                        $0.selectedModuleID = AIModule.moduleID
                    }
                }
            }
            // Dictation: its page, as things stand on this Mac.
            render("4-open-dictation") {
                $0.phase = .open
                $0.selectedModuleID = "dictation"
            }
            AIChatService.shared.withToolSample {
                AIChatService.shared.withExpanded {
                    render("4-open-ai-tools") {
                        $0.phase = .open
                        $0.selectedModuleID = AIModule.moduleID
                    }
                }
            }
            AIChatService.shared.withStreamingSample {
                render("4-open-ai-streaming") {
                    $0.phase = .open
                    $0.selectedModuleID = AIModule.moduleID
                }
            }
        }
        withSampleData {
            // A volume key pressed while the notch is open: the level takes the header.
            ActivityCenter.shared.showHUD(LiveActivity(moduleID: "volume", symbol: "speaker.wave.2.fill",
                                                       content: .level(0.56), tint: Theme.ink),
                                          for: .seconds(30))
            render("4-open-key-hud") {
                $0.phase = .open
                $0.selectedModuleID = "home"
            }
            // Its timer can't fire while the snapshots run, so it would cover
            // every activity rendered after this.
            ActivityCenter.shared.debugClearHUD()
        }
        withSampleData {
            CaptureService.shared.debugSetRecording(since: Date().addingTimeInterval(-75))
            render("4-open-capture-recording") {
                $0.phase = .open
                $0.selectedModuleID = "capture"
            }
            render("4-open-home-recording") {
                $0.phase = .open
                $0.selectedModuleID = "home"
            }
        }
        render("4-open-capture-empty") {
            $0.phase = .open
            $0.selectedModuleID = "capture"
        }
        render("5-open-pinned") {
            $0.phase = .open
            $0.isPinned = true
        }
        render("5-open-welcome") {
            $0.phase = .open
            $0.showsWelcome = true
        }
        render("5-open-welcome-setup") {
            $0.phase = .open
            $0.showsWelcome = true
            $0.welcomeAtSetup = true
        }
        // Signature UI
        withSampleData {
        for query in ["", "10 min", "cal"] {
            render("6-palette-\(query.isEmpty ? "empty" : query.replacingOccurrences(of: " ", with: ""))") {
                $0.phase = .open
                $0.isPinned = true
                $0.selectedModuleID = "home"
                $0.palette.isOpen = true
                $0.palette.query = query
            }
        }
        render("6-rubber-band") {
            $0.phase = .open
            $0.selectedModuleID = ModuleRegistry.visibleNow.first?.id ?? "home"
            $0.rubberBand = NotchWindowController.rubberBand(for: 140)
        }
        }
        let center = ActivityCenter.shared
        center.setOngoing(LiveActivity(moduleID: "timers", symbol: TimerKind.focus.symbol,
                                       content: .countdown(until: Date().addingTimeInterval(24 * 60 + 59)),
                                       tint: TimerKind.focus.tint), for: "timers")
        render("3-activity-timer") { _ in }
        center.setOngoing(nil, for: "timers")
        center.setOngoing(LiveActivity(moduleID: "notes", symbol: "note.text", content: .text("Call the bank before 5"),
                                       tint: .yellow), for: "notes")
        render("3-activity-note") { _ in }
        center.setOngoing(nil, for: "notes")
        // Dictating: the microphone and its waveform, held in the ear.
        center.setOngoing(LiveActivity(moduleID: "dictation", symbol: "mic.fill", content: .listening,
                                       tint: DictationService.tint, pulse: .calm), for: "dictation")
        render("3-activity-dictation") { _ in }
        center.setOngoing(nil, for: "dictation")
        // The mascot in the left ear, watching (down and left in snapshots).
        center.debugShowCompanion(.mascot)
        render("3-activity-mascot") { _ in }
        center.debugShowCompanion(.none)
        // The music wave on its own, then with the mascot taking the left ear.
        center.setOngoing(LiveActivity(moduleID: "media", symbol: "music.note", content: .playing, tint: .pink), for: "media")
        render("3-activity-music") { _ in }
        center.debugShowCompanion(.mascot)
        render("3-activity-music-mascot") { _ in }
        center.debugShowCompanion(.none)
        center.setOngoing(nil, for: "media")
        let end = Date().addingTimeInterval(18 * 60)
        // The newest live activity takes the ear first; the dots show the round.
        center.setOngoing(LiveActivity(moduleID: "media", symbol: "music.note", content: .playing, tint: .pink), for: "media")
        center.setOngoing(LiveActivity(moduleID: "timers", symbol: TimerKind.focus.symbol,
                                       content: .countdown(until: end), tint: TimerKind.focus.tint,
                                       progress: .timed(start: end.addingTimeInterval(-25 * 60), end: end)), for: "timers")
        render("3-activity-ring-waiting") { _ in }
        // A turn later, music has the ear and the second dot is lit.
        center.showNext()
        render("3-activity-turns-next") { _ in }
        center.setOngoing(nil, for: "timers")
        center.setOngoing(nil, for: "media")
        center.setOngoing(LiveActivity(moduleID: "claude", symbol: "sparkle", content: .text("Editing"),
                                       tint: ClaudeLiveService.tint, pulse: .calm), for: "claude")
        render("3-activity-claude") { _ in }
        center.setOngoing(nil, for: "claude")
        center.setOngoing(LiveActivity(moduleID: "downloads", symbol: "arrow.down", content: .text("62%"),
                                       tint: Theme.accent, progress: .fraction(0.62)), for: "downloads")
        render("3-activity-download") { _ in }
        center.setOngoing(nil, for: "downloads")
        center.setOngoing(CaptureService.recordingActivity(since: Date().addingTimeInterval(-42)), for: "capture")
        render("3-activity-recording") { _ in }
        center.setOngoing(nil, for: "capture")
        center.setOngoing(LiveActivity(moduleID: "volume", symbol: "speaker.wave.2.fill", content: .level(0.56),
                                       tint: Theme.ink), for: "volume")
        render("3-activity-volume") { _ in }
        center.setOngoing(nil, for: "volume")
        NotesService.shared.start()
        center.post(LiveActivity(moduleID: "timers", symbol: "checkmark.circle.fill",
                                 content: .text("Done"), tint: Theme.positive))
        render("3-activity") { _ in }
        Updater.shared.debugSample("ready")
        render("4-open-update") { $0.phase = .open }
        Updater.shared.debugSample("idle")
    }
}

/// Swaps every module's data for samples while `body` runs.
@MainActor
func withSampleData(_ body: () -> Void) {
    MediaService.shared.withSample {
    CalendarService.shared.withSample {
    ClipboardService.shared.withSample {
    NotesService.shared.withSample {
    ShelfService.shared.withSample {
    CaptureService.shared.withSample {
    TodoService.shared.withSample {
    StatsService.shared.withSample {
    ClaudeUsageService.shared.withSample {
    ClaudeLiveService.shared.withSample {
    AIProviderStore.shared.withSample {
    AIContextStore.shared.withSample {
    AIChatService.shared.withSample {
        body()
    }
    }
    }
    }
    }
    }
    }
    }
    }
    }
    }
    }
    }
}

@MainActor
final class SnapshotActions: NotchActions {
    var isPinned = false
    func tapped() {}
    func togglePin() {}
    func select(moduleID: String) {}
    func closeNotch() {}
    func togglePalette() {}
    func closePalette() {}
    func run(_ command: PaletteCommand) {}
}
#endif
