import SwiftUI

@main
struct XotchApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    init() {
        AppSettings.registerDefaults()
    }

    var body: some Scene {
        MenuBarExtra("Xotch", systemImage: "rectangle.topthird.inset.filled") {
            MenuContent()
        }
    }
}

private struct MenuContent: View {
    @AppStorage(Diagnostics.shareKey) private var shareDiagnostics = false
    private var diagnostics: Diagnostics { .shared }
    private var capture: CaptureService { .shared }
    private var updater: Updater { .shared }

    var body: some View {
        Button("Open Notch") { ScreenManager.shared.openPrimary() }
        Button("Welcome to Xotch…") { ScreenManager.shared.showWelcome() }
        Divider()
        Button("Take Screenshot") { capture.takeScreenshot(.area) }
        if capture.isRecording {
            Button("Stop Recording") { capture.stopRecording() }
        } else {
            Button("Record Screen") { capture.startRecording(.screen) }
                .disabled(!CaptureService.canRecord)
        }
        Divider()
        Button("Send a Test Live Activity") { ActivityCenter.shared.postDemo() }
        Divider()
        if shareDiagnostics, diagnostics.lastCrashReport != nil {
            Button("Xotch Quit Unexpectedly: Email Report…") { diagnostics.emailCrashReport() }
        }
        if case .ready(let version) = updater.status {
            Button("Restart and Update to \(version)") { updater.install() }
        } else {
            Button("Check for Updates…") {
                UserDefaults.standard.set(SettingsPane.general.rawValue, forKey: SettingsKey.settingsPane)
                SettingsWindow.show()
                Task { await updater.check() }
            }
        }
        Button("Send Feedback…") { diagnostics.sendFeedback() }
        Button("Settings…") { SettingsWindow.show() }
            .keyboardShortcut(",")
        Button("Quit Xotch") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}
