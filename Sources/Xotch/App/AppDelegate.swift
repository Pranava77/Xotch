import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var terminationSource: DispatchSourceSignal?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // `kill` and logout send SIGTERM; quit normally so notes are saved.
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler { NSApp.terminate(nil) }
        source.resume()
        terminationSource = source

        // Info.plist sets LSUIElement; this also covers running the bare binary.
        NSApp.setActivationPolicy(.accessory)
        // Writing to the media bridge after it exits must not kill Xotch.
        signal(SIGPIPE, SIG_IGN)
        // Before anything reads Storage or the settings.
        Migration.run()
        LegacyCleanup.run()
        Diagnostics.shared.sessionStarted()
        ModuleRegistry.syncRunning()
        DownloadsService.shared.settingsChanged()
        DropService.shared.start()
        Updater.shared.start()
        ScreenManager.shared.start()
        // After the notch is there, as the audio server and cameras can take a moment to answer.
        Microphones.shared.start()
        AudioProcesses.shared.start()
        AppVolumes.shared.start()
        SensorWatch.shared.settingsChanged()
        GlobalHotKeys.update()
        // Say hello the first time, once the notch is in place.
        if !UserDefaults.standard.bool(forKey: SettingsKey.welcomeSeen) {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1.2))
                ScreenManager.shared.showWelcome()
            }
        }
        #if DEBUG
        DebugHooks.install()
        #endif
    }

    /// Quitting mid-recording would leave an unplayable file; stop it first.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard CaptureService.shared.isRecording else { return .terminateNow }
        CaptureService.shared.stopRecording()
        Task {
            for _ in 0..<50 where CaptureService.shared.isRecording {
                try? await Task.sleep(for: .milliseconds(100))
            }
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        PCControl.shared.end()
        PhoneDrop.shared.stop()
        NotesService.shared.flush()
        AIChatService.shared.flush()
        TodoService.shared.stop()
        ClaudeLiveService.shared.stop()
        Diagnostics.shared.sessionEnded()
    }
}
