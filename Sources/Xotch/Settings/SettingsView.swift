import ServiceManagement
import SwiftUI

/// A page of Settings, listed in the sidebar.
enum SettingsPane: String, CaseIterable, Identifiable {
    case general, appearance, modules, media, controls, todos, shelf, capture, ai, dictation, privacy, updates

    var id: String { rawValue }

    /// The sidebar's groups, separated by a gap.
    static let groups: [[SettingsPane]] = [
        [.general, .appearance, .modules],
        [.media, .controls, .todos, .shelf, .capture, .ai, .dictation],
        [.privacy, .updates],
    ]

    var title: String {
        switch self {
        case .general: "General"
        case .appearance: "Appearance"
        case .modules: "Modules"
        case .media: "Media"
        case .controls: "Controls & Weather"
        case .todos: "To-dos & Timers"
        case .shelf: "Shelf & Clipboard"
        case .capture: "Capture"
        case .ai: "AI"
        case .dictation: "Dictation"
        case .privacy: "Privacy & Feedback"
        case .updates: "Updates"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape.fill"
        case .appearance: "paintbrush.fill"
        case .modules: "square.grid.2x2.fill"
        case .media: "music.note"
        case .controls: "slider.horizontal.3"
        case .todos: "checklist"
        case .shelf: "tray.full.fill"
        case .capture: "camera.viewfinder"
        case .ai: "sparkles"
        case .dictation: "waveform"
        case .privacy: "hand.raised.fill"
        case .updates: "arrow.triangle.2.circlepath"
        }
    }

    var color: Color {
        switch self {
        case .general: .gray
        case .appearance: .blue
        case .modules: .indigo
        case .media: .pink
        case .controls: .cyan
        case .todos: .orange
        case .shelf: .teal
        case .capture: .red
        case .ai: .purple
        case .dictation: .red
        case .privacy: .blue
        case .updates: .green
        }
    }
}

/// The sidebar of the Settings window. `SettingsWindow` puts it beside `SettingsDetail`.
struct SettingsSidebar: View {
    @AppStorage(SettingsKey.settingsPane) private var pane: SettingsPane = .general

    var body: some View {
        List(selection: Binding<SettingsPane?>(get: { pane }, set: { if let new = $0 { pane = new } })) {
            ForEach(SettingsPane.groups, id: \.self) { group in
                Section {
                    ForEach(group) { pane in
                        Label { Text(pane.title) } icon: { PaneIcon(pane: pane) }
                            .tag(pane)
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom, spacing: 0) { MakerLink() }
    }
}

/// Who makes Xotch, at the foot of the sidebar. The logo has a dark outline, so
/// it reads in light and dark mode.
private struct MakerLink: View {
    private static let logo = Bundle.main.url(forResource: "Webfixus", withExtension: "png")
        .flatMap { NSImage(contentsOf: $0) }

    var body: some View {
        if let logo = Self.logo {
            Link(destination: URL(string: "https://www.webfixus.com")!) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Made by")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Image(nsImage: logo)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                        .frame(width: 140)
                }
            }
            .help("www.webfixus.com")
            .accessibilityLabel("Made by Webfixus")
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
        }
    }
}

/// The page picked in the sidebar.
struct SettingsDetail: View {
    @AppStorage(SettingsKey.settingsPane) private var pane: SettingsPane = .general

    var body: some View {
        page
            .formStyle(.grouped)
            .background(WindowTitle(title: pane.title))
    }

    @ViewBuilder private var page: some View {
        switch pane {
        case .general: GeneralPane()
        case .appearance: AppearancePane()
        case .modules: ModulesPane()
        case .media: MediaPane()
        case .controls: ControlsPane()
        case .todos: TodosPane()
        case .shelf: ShelfPane()
        case .capture: CapturePane()
        case .ai: AISettingsPane()
        case .dictation: DictationSettingsPane()
        case .privacy: PrivacyFeedbackPane()
        case .updates: UpdatesPane()
        }
    }
}

/// Explanatory text under a section, lined up with its rows. A grouped form
/// puts footers on the trailing edge, which leaves paragraphs ragged on the left.
struct SettingsFootnote: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
    }
}

/// Names the window after the page, as System Settings does. The window is
/// AppKit's, so `navigationTitle` doesn't reach it, and its title follows its
/// content view controller's, so that's the one to set.
private struct WindowTitle: NSViewRepresentable {
    let title: String

    func makeNSView(context: Context) -> TitleView { TitleView() }
    func updateNSView(_ view: TitleView, context: Context) { view.title = title }

    final class TitleView: NSView {
        var title = "" { didSet { apply() } }
        override func viewDidMoveToWindow() { apply() }

        private func apply() {
            window?.contentViewController?.title = title
        }
    }
}

/// A white symbol on a coloured tile, like System Settings' sidebar.
private struct PaneIcon: View {
    let pane: SettingsPane

    var body: some View {
        Image(systemName: pane.symbol)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 20, height: 20)
            .background(pane.color.gradient, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
    }
}

// MARK: - General

private struct GeneralPane: View {
    @AppStorage(SettingsKey.openBehavior) private var openBehavior: OpenBehavior = .hover
    @AppStorage(SettingsKey.hoverDelay) private var hoverDelay: Double = 150
    @AppStorage(SettingsKey.display) private var display = DisplayChoice.automatic
    @AppStorage(SettingsKey.hideInFullScreen) private var hideInFullScreen = true
    @AppStorage(SettingsKey.haptics) private var haptics = true
    @AppStorage(SettingsKey.retroSounds) private var retroSounds = false
    @AppStorage(SettingsKey.retroSoundVolume) private var retroSoundVolume = 0.5
    @State private var openAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginMessage: String?

    var body: some View {
        Form {
            Section("Startup") {
                Toggle("Open Xotch at login", isOn: $openAtLogin)
                    .onChange(of: openAtLogin) { _, enabled in setOpenAtLogin(enabled) }
                if let loginMessage {
                    Text(loginMessage)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Opening the notch") {
                Picker("Open the notch on", selection: $openBehavior) {
                    ForEach(OpenBehavior.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)

                LabeledContent("Hover delay") {
                    HStack {
                        Slider(value: $hoverDelay, in: 50...600, step: 25)
                        Text("\(Int(hoverDelay)) ms")
                            .monospacedDigit()
                            .frame(width: 56, alignment: .trailing)
                    }
                }
                .disabled(openBehavior == .click)
            }

            Section {
                Picker("Show the notch on", selection: $display) {
                    Text("All displays").tag(DisplayChoice.all)
                    Text("Only the built-in notch").tag(DisplayChoice.automatic)
                    Divider()
                    ForEach(NSScreen.screens.map(\.localizedName), id: \.self) { name in
                        Text(name).tag(DisplayChoice.named(name))
                    }
                }
                Toggle("Hide the notch while an app is full screen", isOn: $hideInFullScreen)
            } header: {
                Text("Displays")
            } footer: {
                SettingsFootnote("A display without a notch gets one drawn in its menu bar, sized to the screen — external monitors, an iMac, a Mac mini or a Studio all work.")
            }

            Section("Sound and haptics") {
                Toggle("Haptic feedback", isOn: $haptics)
                Toggle("Arcade sound effects", isOn: $retroSounds)
                    .onChange(of: retroSounds) { _, on in
                        if on { RetroSound.play(.complete, force: true) }
                    }
                if retroSounds {
                    LabeledContent("Volume") {
                        Slider(value: $retroSoundVolume, in: 0.05...1, onEditingChanged: { editing in
                            if !editing { RetroSound.play(.tick, force: true) }
                        })
                        .frame(maxWidth: 180)
                    }
                }
            }
        }
    }

    private func setOpenAtLogin(_ enabled: Bool) {
        let service = SMAppService.mainApp
        guard enabled != (service.status == .enabled) else { return }
        do {
            if enabled {
                try service.register()
            } else {
                try service.unregister()
            }
            if service.status == .requiresApproval {
                loginMessage = "Approve Xotch in System Settings › General › Login Items."
                SMAppService.openSystemSettingsLoginItems()
            } else {
                loginMessage = nil
            }
        } catch {
            loginMessage = "Couldn't change this: \(error.localizedDescription)"
            openAtLogin = service.status == .enabled
        }
    }
}

// MARK: - Updates

private struct UpdatesPane: View {
    @AppStorage(SettingsKey.autoUpdate) private var autoUpdate = true
    private var updater: Updater { .shared }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    badge
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title)
                            .font(.headline)
                        if case .downloading = updater.status {
                            progress
                        } else {
                            Text(detail)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    button
                }
                .frame(minHeight: 52)
                .padding(.vertical, 4)
            }

            Section {
                Toggle("Update automatically", isOn: $autoUpdate)
            } footer: {
                SettingsFootnote("Xotch asks GitHub for new versions every 4 hours, and installs one when nobody has used the Mac for 10 minutes. Turn this off to check only when you press Check Now.")
            }
        }
    }

    /// The state at a glance: a symbol in its colour on a soft circle.
    private var badge: some View {
        let (symbol, color): (String, Color) = switch updater.status {
        case .idle: ("arrow.triangle.2.circlepath", .secondary)
        case .checking: ("arrow.triangle.2.circlepath", .blue)
        case .upToDate: ("checkmark", .green)
        case .downloading, .ready: ("arrow.down", .blue)
        case .failed: ("exclamationmark", .orange)
        }
        return Image(systemName: symbol)
            .font(.system(size: 18, weight: .semibold))
            .foregroundStyle(color)
            .frame(width: 44, height: 44)
            .background(Circle().fill(color.opacity(0.18)))
            .accessibilityHidden(true)
    }

    private var progress: some View {
        VStack(alignment: .leading, spacing: 2) {
            if updater.size > 0 {
                ProgressView(value: min(Double(updater.received) / Double(updater.size), 1))
                Text("\(Self.megabytes(updater.received)) of \(Self.megabytes(updater.size))")
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            } else {
                ProgressView()
                    .progressViewStyle(.linear)
            }
        }
    }

    private static func megabytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    @ViewBuilder private var button: some View {
        switch updater.status {
        case .checking, .downloading: EmptyView()
        case .ready:
            Button("Restart and Update") { updater.install() }
                .buttonStyle(.borderedProminent)
        case .failed: Button("Try Again") { check() }
        case .idle, .upToDate: Button("Check Now") { check() }
        }
    }

    private func check() {
        Task { await updater.check() }
    }

    private var title: String {
        switch updater.status {
        case .idle: "Xotch \(Updater.version)"
        case .upToDate: "Xotch is up to date"
        case .checking: "Looking for a new version…"
        case .downloading(let version): "Downloading Xotch \(version)"
        case .ready(let version): "Xotch \(version) is ready"
        case .failed: "The update didn't work"
        }
    }

    private var detail: String {
        switch updater.status {
        case .idle: "Not checked yet."
        case .upToDate: "Version \(Updater.version). Checked \(checkedWhen)."
        case .checking: "You have version \(Updater.version)."
        case .downloading: ""
        case .ready: autoUpdate ? "It also installs while you're away." : "Restart Xotch to install it. It takes a few seconds."
        case .failed(let message): message
        }
    }

    private var checkedWhen: String {
        guard let date = updater.lastChecked else { return "just now" }
        let time = date.formatted(date: .omitted, time: .shortened)
        return Calendar.current.isDateInToday(date) ? "today at \(time)" : "\(date.formatted(.dateTime.day().month(.wide))) at \(time)"
    }
}

// MARK: - Appearance

private struct AppearancePane: View {
    @AppStorage(SettingsKey.earCompanion) private var earCompanion = AppSettings.earCompanion.rawValue
    @AppStorage(SettingsKey.homeMascot) private var homeMascot = true
    @AppStorage(SettingsKey.homeMirror) private var homeMirror = true
    @AppStorage(SettingsKey.mascotCharacter) private var mascotCharacter = "fox"

    var body: some View {
        Form {
            Section {
                Picker("Beside the closed notch", selection: $earCompanion) {
                    ForEach(EarCompanion.allCases) { companion in
                        Text(companion.label).tag(companion.rawValue)
                    }
                }
                Toggle("Show the mascot on Home", isOn: $homeMascot)
                MascotPicker(selection: $mascotCharacter)
            } header: {
                Text("Companion")
            } footer: {
                SettingsFootnote("The mascot turns to watch your pointer and reacts when you click it, beside the notch or on Home. Characters from page-mascot by Kamran Ahmed, MIT licence.")
            }

            Section {
                Toggle("Show a mirror on Home", isOn: $homeMirror)
            } header: {
                Text("Mirror")
            } footer: {
                SettingsFootnote("Click the mirror to see yourself through the camera. It's on only after you click, and goes off when the notch closes. Nothing is recorded.")
            }
        }
    }
}

/// The mascots as a grid of faces; click one to choose it.
private struct MascotPicker: View {
    @Binding var selection: String
    @State private var faces: [String: CGImage] = [:]

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(58), spacing: 8), count: 6), alignment: .leading, spacing: 8) {
            ForEach(MascotCharacter.all) { character in
                let chosen = character.id == selection
                Button { selection = character.id } label: {
                    Group {
                        if let face = faces[character.id] {
                            Image(decorative: face, scale: 2)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                        } else {
                            Color.clear
                        }
                    }
                    .frame(width: 50, height: 50)
                    .padding(4)
                    .background(RoundedRectangle(cornerRadius: 10).fill(chosen ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.05)))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(chosen ? Color.accentColor : .clear, lineWidth: 2))
                }
                .buttonStyle(.plain)
                .help(character.name)
                .accessibilityLabel(character.name)
                .accessibilityAddTraits(chosen ? .isSelected : [])
            }
        }
        .padding(.vertical, 4)
        .task {
            // Small faces only; the full sheets stay on disk.
            for character in MascotCharacter.all where faces[character.id] == nil {
                faces[character.id] = MascotSprites.thumbnail(character, pixels: 100)
            }
        }
    }
}

// MARK: - Modules

private struct ModulesPane: View {
    @AppStorage(SettingsKey.moduleOrder) private var moduleOrder = ""
    @AppStorage(SettingsKey.hiddenModules) private var hiddenModules = ""

    var body: some View {
        Form {
            Section {
                ForEach(Array(orderedModules.enumerated()), id: \.element.id) { index, module in
                    HStack(spacing: 10) {
                        Image(systemName: module.symbol)
                            .frame(width: 20)
                            .foregroundStyle(.secondary)
                        Toggle(module.title, isOn: visibility(of: module.id))
                        Spacer()
                        Button { move(index, by: -1) } label: { Image(systemName: "chevron.up") }
                            .disabled(index == 0)
                            .accessibilityLabel("Move \(module.title) up")
                        Button { move(index, by: 1) } label: { Image(systemName: "chevron.down") }
                            .disabled(index == orderedModules.count - 1)
                            .accessibilityLabel("Move \(module.title) down")
                    }
                    .buttonStyle(.borderless)
                }
            } header: {
                Text("Show and order")
            } footer: {
                SettingsFootnote("The first five get a tab beside the camera; the rest are under ···. ⌘1–9 picks a module in this order, and a two-finger swipe moves between them. Esc closes the notch.")
            }
        }
    }

    private var orderedModules: [ModuleInfo] {
        ModuleRegistry.ordered(order: moduleOrder).map { $0.info }
    }

    private var hiddenIDs: Set<String> {
        Set(hiddenModules.split(separator: ",").map(String.init))
    }

    private func visibility(of id: String) -> Binding<Bool> {
        Binding(
            get: { !hiddenIDs.contains(id) },
            set: { visible in
                var hidden = hiddenIDs
                if visible {
                    hidden.remove(id)
                } else {
                    // Keep at least one module visible.
                    guard orderedModules.count - hidden.count > 1 else { return }
                    hidden.insert(id)
                }
                hiddenModules = hidden.sorted().joined(separator: ",")
            }
        )
    }

    private func move(_ index: Int, by offset: Int) {
        var ids = orderedModules.map(\.id)
        let target = index + offset
        guard ids.indices.contains(target) else { return }
        ids.swapAt(index, target)
        moduleOrder = ids.joined(separator: ",")
    }
}

// MARK: - Media

private struct MediaPane: View {
    @AppStorage(SettingsKey.mediaActivity) private var mediaActivity = true
    @AppStorage(SettingsKey.realAudioLevels) private var realAudioLevels = false
    @AppStorage(SettingsKey.ledTitle) private var ledTitle = true
    @AppStorage(SettingsKey.scrollForVolume) private var scrollForVolume = true
    @AppStorage(SettingsKey.mediaKeysHUD) private var mediaKeysHUD = false
    @State private var keysTrusted = MediaKeys.isTrusted

    var body: some View {
        Form {
            Section {
                Toggle("Show music beside the notch while it plays", isOn: $mediaActivity)
                    .onChange(of: mediaActivity) { _, _ in MediaService.shared.settingsChanged() }
                Toggle("Move the music bars with the real sound", isOn: $realAudioLevels)
                    .onChange(of: realAudioLevels) { _, _ in AudioLevels.shared.settingsChanged() }
                if realAudioLevels {
                    AudioLevelsStatus()
                }
                Toggle("Show the track on a dot-matrix display", isOn: $ledTitle)
            } header: {
                Text("Now Playing")
            } footer: {
                SettingsFootnote("Real sound needs permission to record system audio; Xotch only measures how loud it is and keeps nothing.")
            }

            Section {
                Toggle("Scroll on the closed notch to change the volume", isOn: $scrollForVolume)
                Toggle("Show volume and brightness in the notch", isOn: $mediaKeysHUD)
                    .onChange(of: mediaKeysHUD) { _, on in
                        if on, !MediaKeys.isTrusted { MediaKeys.requestPermission() }
                        keysTrusted = MediaKeys.isTrusted
                    }
                if mediaKeysHUD, !keysTrusted {
                    LabeledContent("Needs permission") {
                        Button("Open Accessibility settings") { PrivacyPane.accessibility.open() }
                    }
                }
            } header: {
                Text("Volume and brightness")
            } footer: {
                SettingsFootnote("The keys show their level in the notch instead of macOS's popup. Needs Accessibility permission. Brightness works on the built-in display only; Shift+Option gives smaller steps.")
            }
        }
        .task {
            // Permission is granted in System Settings, and nothing tells us.
            while !Task.isCancelled {
                keysTrusted = MediaKeys.isTrusted
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }
}

// MARK: - Controls and weather

private struct ControlsPane: View {
    @AppStorage(SettingsKey.sensorDots) private var sensorDots = true
    @AppStorage(SettingsKey.muteHotKey) private var muteHotKey = true
    @AppStorage(SettingsKey.weather) private var weather = false
    @AppStorage(SettingsKey.weatherUnit) private var weatherUnit = "auto"

    var body: some View {
        Form {
            Section {
                Toggle("Show a dot while the microphone or camera is in use", isOn: $sensorDots)
                    .onChange(of: sensorDots) { _, _ in SensorWatch.shared.settingsChanged() }
                Toggle(isOn: $muteHotKey) {
                    Text("Mute the microphone with ⌃⌥⇧M")
                    if muteHotKey, GlobalHotKeys.taken.contains(.muteMicrophone) { Text("Another app already uses this shortcut.") }
                }
                .onChange(of: muteHotKey) { _, _ in GlobalHotKeys.update() }
            } header: {
                Text("Microphone and camera")
            } footer: {
                SettingsFootnote("Orange is the microphone, red the microphone while you're muted, and green the camera. Muting works in every app at once and stays on if you quit Xotch.")
            }

            Section {
                Toggle("Show the weather in the open notch", isOn: $weather)
                    .onChange(of: weather) { _, _ in WeatherService.shared.update() }
                if weather {
                    CityPicker()
                    Picker("Temperature in", selection: $weatherUnit) {
                        Text("Automatic").tag("auto")
                        Text("Celsius").tag("c")
                        Text("Fahrenheit").tag("f")
                    }
                    .onChange(of: weatherUnit) { _, _ in WeatherService.shared.update() }
                }
            } header: {
                Text("Weather")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    SettingsFootnote("The city you choose is sent to Open-Meteo to get its weather. Xotch never reads your own location.")
                    Link("Weather data by Open-Meteo.com", destination: URL(string: "https://open-meteo.com/")!)
                        .padding(.horizontal, 10)
                }
            }

            Section {
                LabeledContent("Apps with their own volume") {
                    HStack {
                        Text("\(AppVolumes.shared.volumes.count)").foregroundStyle(.secondary)
                        Button("Reset") { AppVolumes.shared.reset() }
                            .disabled(AppVolumes.shared.volumes.isEmpty)
                    }
                }
            } header: {
                Text("Volume of each app")
            } footer: {
                SettingsFootnote("Change it under Controls in the notch. macOS has no volume for each app, so Xotch plays a quieter app's sound itself. macOS asks for permission the first time and shows that Xotch is using system audio. Nothing is recorded or kept.")
            }
        }
    }
}

/// Finds a city by name; picking one of the matches chooses it.
private struct CityPicker: View {
    @State private var query = ""
    @State private var found: [WeatherPlace] = []
    @State private var message: String?
    @State private var isSearching = false

    var body: some View {
        LabeledContent("City") {
            Text(WeatherService.shared.place?.name ?? "Not chosen yet").foregroundStyle(.secondary)
        }
        HStack {
            TextField("Find a city", text: $query, prompt: Text("Pune"))
                .onSubmit(search)
            Button("Find", action: search)
                .disabled(isSearching || query.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        ForEach(found, id: \.self) { place in
            LabeledContent(place.name) {
                Button("Choose") {
                    WeatherService.shared.choose(place)
                    (query, found) = ("", [])
                }
            }
        }
        if let message { Text(message).foregroundStyle(.secondary) }
    }

    private func search() {
        let city = query.trimmingCharacters(in: .whitespaces)
        guard !city.isEmpty, !isSearching else { return }
        isSearching = true
        message = nil
        Task {
            let places = await WeatherService.find(city)
            isSearching = false
            found = places ?? []
            if places == nil {
                message = "Couldn't reach Open-Meteo. Check the connection and try again."
            } else if found.isEmpty {
                message = "No city called \(city) was found."
            }
        }
    }
}

// MARK: - To-dos and timers

private struct TodosPane: View {
    @AppStorage(SettingsKey.todoRollover) private var todoRollover = true
    @AppStorage(SettingsKey.todoActivity) private var todoActivity = false
    @AppStorage(SettingsKey.celebrateFocus) private var celebrateFocus = true

    var body: some View {
        Form {
            Section {
                Toggle("Carry unfinished to-dos over to the next day", isOn: $todoRollover)
                Toggle("Show how many to-dos are left beside the notch", isOn: $todoActivity)
                    .onChange(of: todoActivity) { _, _ in TodoService.shared.updateActivity() }
                LabeledContent("Your to-do file") {
                    Button("Show in Finder") { TodoService.shared.revealStore() }
                }
            } header: {
                Text("To-dos")
            } footer: {
                SettingsFootnote("Your to-dos live in todos.json on this Mac.")
            }

            Section("Timers") {
                Toggle("Celebrate finished focus sessions", isOn: $celebrateFocus)
                LabeledContent("Try it") {
                    Button("Celebrate") {
                        ActivityCenter.shared.celebrate()
                        ScreenManager.shared.openPrimaryForPreview()
                    }
                }
            }
        }
    }
}

// MARK: - Shelf and clipboard

private struct ShelfPane: View {
    @AppStorage(SettingsKey.shelfExpiryHours) private var shelfExpiryHours = 24
    @AppStorage(SettingsKey.clipboardHistory) private var clipboardHistory = true
    @AppStorage(SettingsKey.downloadProgress) private var downloadProgress = false
    @State private var confirmClearClipboard = false

    var body: some View {
        Form {
            Section("Shelf") {
                Picker("Keep shelf items for", selection: $shelfExpiryHours) {
                    Text("1 hour").tag(1)
                    Text("1 day").tag(24)
                    Text("1 week").tag(168)
                    Text("Until removed").tag(0)
                }
            }

            PCSection()
            if DropService.shared.pcName != nil {
                PCClipboardSection()
                PCControlSection()
            }

            Section {
                LabeledContent("Photos and files from a phone") {
                    Button("Show the Code") { PhoneDrop.shared.open() }
                }
            } header: {
                Text("Your phone")
            } footer: {
                SettingsFootnote("Scan the code with the phone's camera and pick what to send. It needs no app, only the same Wi-Fi as this Mac. The page works until you press Done, and files arrive in Downloads and on the Shelf.")
            }

            Section("Clipboard") {
                Toggle("Keep clipboard history", isOn: $clipboardHistory)
                LabeledContent("Clipboard history") {
                    Button("Clear…") { confirmClearClipboard = true }
                }
                .confirmationDialog("Clear clipboard history?", isPresented: $confirmClearClipboard) {
                    Button("Clear History", role: .destructive) { ClipboardService.shared.clearUnpinned() }
                } message: {
                    Text("Pinned items stay. This can't be undone.")
                }
            }

            Section {
                Toggle("Show download progress beside the notch", isOn: $downloadProgress)
                    .onChange(of: downloadProgress) { _, _ in DownloadsService.shared.settingsChanged() }
            } header: {
                Text("Downloads")
            } footer: {
                SettingsFootnote("A finished download has an Open button for ten seconds. Download progress works with Safari, Chrome and other apps that report it, and macOS may ask for access to your Downloads folder.")
            }
        }
    }
}

/// Connecting a Windows PC that runs WinNotch.
private struct PCSection: View {
    private var drop: DropService { .shared }

    var body: some View {
        Section {
            switch drop.pairing {
            case .none:
                if let pc = drop.pcName {
                    LabeledContent {
                        Button("Remove") { drop.forget() }
                    } label: {
                        Text(pc)
                        Text(drop.isConnected ? "Connected" : "Not connected. Is the PC awake, on this network, and running WinNotch?")
                    }
                } else {
                    LabeledContent("Send files to and from a PC") {
                        Button("Connect a PC") { drop.openPairing() }
                    }
                }
                if let problem = drop.pairingProblem {
                    Text(problem).foregroundStyle(.orange)
                }
            case .open:
                LabeledContent {
                    Button("Cancel") { drop.cancelPairing() }
                } label: {
                    Text("Waiting for the PC…")
                    Text("On the PC, open WinNotch's settings, find Send files to your Mac, and pick \(DropService.macName).")
                    if let address { Text("Not listed there? Type \(address)").textSelection(.enabled) }
                }
            case .compare(let code, let name):
                VStack(alignment: .leading, spacing: 8) {
                    Text("Does \(name) show this same code? If it doesn't, press Cancel.")
                    CodeText(code: code)
                    HStack {
                        Spacer()
                        Button("Cancel") { drop.cancelPairing() }
                        Button("The Codes Match") { drop.confirmPairing() }
                            .buttonStyle(.borderedProminent)
                    }
                }
            case .waitingForPC(let code):
                VStack(alignment: .leading, spacing: 8) {
                    Text("Now confirm the code on the PC.")
                    CodeText(code: code)
                    HStack {
                        Spacer()
                        Button("Cancel") { drop.cancelPairing() }
                    }
                }
            }
        } header: {
            Text("Your PC")
        } footer: {
            SettingsFootnote("Needs WinNotch on the PC, and both on the same network. Files go straight from one computer to the other, encrypted, and arrive in Downloads.")
        }
        .onDisappear { if drop.pairing != .none { drop.cancelPairing() } }
    }

    private var address: String? {
        guard let port = drop.listeningPort, let first = DropService.addresses.first else { return nil }
        return port == DropService.port ? first : "\(first):\(port)"
    }

    private struct CodeText: View {
        let code: String

        var body: some View {
            Text(code)
                .font(.system(size: 34, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .textSelection(.enabled)
                .frame(maxWidth: .infinity)
        }
    }
}

/// Copied text on both computers.
private struct PCClipboardSection: View {
    private var drop: DropService { .shared }
    private var clipboard: ClipboardService { .shared }
    private var pc: String { drop.pcName ?? "the PC" }

    var body: some View {
        Section {
            Toggle(isOn: Binding(get: { drop.sharesClipboard }, set: { drop.setSharesClipboard($0) })) {
                Text("Share the clipboard with the PC")
                if drop.sharesClipboard, let status { Text(status) }
            }
            if drop.sharesClipboard, clipboard.access != .allowed {
                LabeledContent("macOS has to let Xotch read what you copy. Set it to always allow.") {
                    Button("Allow…") {
                        if clipboard.access == .denied { ClipboardService.openPrivacySettings() } else { clipboard.requestAccess() }
                    }
                }
            }
        } header: {
            Text("Shared clipboard")
        } footer: {
            SettingsFootnote("Copy text on one computer and paste it on the other. Turn it on in both apps. Pictures and files aren't shared, and what password managers copy never leaves this Mac.")
        }
        .task {
            // Permission is granted in System Settings, and nothing tells us.
            while !Task.isCancelled {
                clipboard.refreshAccess()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    private var status: String? {
        guard drop.isConnected else { return "\(pc) isn't connected." }
        return switch drop.pcSharesClipboard {
        case true: clipboard.access == .allowed ? "On. Copied text goes both ways." : nil
        case false: "On \(pc), open WinNotch's settings, choose Your Mac, and turn on Share the clipboard with this Mac."
        default: "\(pc) needs WinNotch 1.8 or later."
        }
    }
}

/// Using the paired PC with this Mac's mouse and keyboard.
private struct PCControlSection: View {
    @AppStorage(SettingsKey.pcControl) private var isOn = false
    @AppStorage(SettingsKey.pcControlOnRight) private var onRight = true
    @State private var isTrusted = MediaKeys.isTrusted
    private var pc: String { DropService.shared.pcName ?? "the PC" }

    var body: some View {
        Section {
            Toggle(isOn: $isOn) {
                Text("Control the PC from this Mac")
                if isOn, let status { Text(status) }
            }
            .onChange(of: isOn) { _, on in
                if on, !MediaKeys.isTrusted { MediaKeys.requestPermission() }
                PCControl.shared.settingsChanged()
            }
            if isOn {
                Picker("The PC is", selection: $onRight) {
                    Text("Left of this Mac").tag(false)
                    Text("Right of this Mac").tag(true)
                }
                if !isTrusted {
                    LabeledContent("Needs permission") {
                        Button("Open Accessibility settings") { PrivacyPane.accessibility.open() }
                    }
                }
            }
        } header: {
            Text("Mouse and keyboard")
        } footer: {
            SettingsFootnote("Push the pointer past the side of the screen where the PC is. To come back, push it over the edge it came from, or press ⌥⌘Esc. ⌘ works as Ctrl, ⌥ as Alt and ⌃ as the Windows key.")
        }
        .task {
            // Permission is granted in System Settings, and nothing tells us.
            while !Task.isCancelled {
                isTrusted = MediaKeys.isTrusted
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    private var status: String? {
        guard DropService.shared.isConnected else { return "\(pc) isn't connected." }
        return switch PCControl.shared.isAllowed {
        case true: isTrusted ? "Ready. Push the pointer past the \(onRight ? "right" : "left") side of the screen." : nil
        case false: "On \(pc), open WinNotch's settings, choose Your Mac, and turn on Let this Mac control this PC."
        default: "\(pc) needs WinNotch 1.6 or later."
        }
    }
}

// MARK: - Capture

private struct CapturePane: View {
    @AppStorage(SettingsKey.captureFolder) private var captureFolder = ""
    @AppStorage(SettingsKey.captureCopies) private var captureCopies = true
    @AppStorage(SettingsKey.captureIncludesMac) private var captureIncludesMac = true
    @AppStorage(SettingsKey.captureKeepDays) private var captureKeepDays = 7
    @AppStorage(SettingsKey.captureSystemAudio) private var captureSystemAudio = true
    @AppStorage(SettingsKey.captureMicrophone) private var captureMicrophone = false
    @AppStorage(SettingsKey.captureShowsClicks) private var captureShowsClicks = false

    var body: some View {
        Form {
            Section {
                LabeledContent("Save to") {
                    HStack {
                        Text(captureFolderName)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Button("Choose…") { chooseCaptureFolder() }
                        if !captureFolder.isEmpty {
                            Button("Use Pictures › Xotch") { captureFolder = "" }
                        }
                    }
                }
                Toggle("Copy screenshots to the clipboard", isOn: $captureCopies)
                Toggle("List screenshots taken with ⌘⇧3, ⌘⇧4 and ⌘⇧5", isOn: $captureIncludesMac)
                Picker("Keep captures in the list for", selection: $captureKeepDays) {
                    Text("1 day").tag(1)
                    Text("1 week").tag(7)
                    Text("Always").tag(0)
                }
            } header: {
                Text("Screenshots")
            } footer: {
                SettingsFootnote("Listing ⌘⇧3 and ⌘⇧4 screenshots may need access to the folder macOS saves them in, which is Desktop unless you've changed it.")
            }

            Section {
                Toggle("Record system audio", isOn: $captureSystemAudio)
                Toggle("Record from the microphone", isOn: $captureMicrophone)
                Toggle("Show clicks in recordings", isOn: $captureShowsClicks)
            } header: {
                Text("Recordings")
            } footer: {
                SettingsFootnote("macOS asks for Screen Recording permission the first time you capture, and for the microphone only if you record with it. Recording needs macOS 15.")
            }
        }
    }

    private var captureFolderName: String {
        let url = captureFolder.isEmpty ? CaptureService.defaultFolder : URL(fileURLWithPath: captureFolder)
        return FileManager.default.displayName(atPath: url.deletingLastPathComponent().path) + " › "
            + FileManager.default.displayName(atPath: url.path)
    }

    private func chooseCaptureFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Save Here"
        panel.message = "Choose where Xotch saves screenshots and recordings."
        panel.directoryURL = captureFolder.isEmpty ? CaptureService.defaultFolder : URL(fileURLWithPath: captureFolder)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        captureFolder = url.path
    }
}

// MARK: - Privacy and feedback

private struct PrivacyFeedbackPane: View {
    @AppStorage(SettingsKey.hideFromScreenSharing) private var hideFromSharing = false
    @AppStorage(Diagnostics.shareKey) private var shareDiagnostics = false

    var body: some View {
        Form {
            Section {
                Toggle("Hide the notch from screen sharing and recordings", isOn: $hideFromSharing)
            } header: {
                Text("Screen sharing")
            } footer: {
                SettingsFootnote("This asks macOS to leave the notch out of shared screens and recordings, but some apps and macOS versions capture it anyway — check with a test call before relying on it.")
            }

            Section {
                Toggle("Keep crash reports I can choose to send", isOn: $shareDiagnostics)
                    .onChange(of: shareDiagnostics) { _, _ in Diagnostics.shared.settingsChanged() }
                if shareDiagnostics, Diagnostics.shared.lastCrashReport != nil {
                    LabeledContent("Xotch quit unexpectedly last time") {
                        HStack {
                            Button("Show Report") { Diagnostics.shared.revealCrashReport() }
                            Button("Email Report…") { Diagnostics.shared.emailCrashReport() }
                        }
                    }
                }
            } header: {
                Text("Crash reports")
            } footer: {
                SettingsFootnote("Xotch never sends anything by itself. With this on, it keeps macOS's crash details on this Mac so you can attach them to an email.")
            }

            Section("Feedback") {
                LabeledContent("Ideas, bugs or questions") {
                    Button("Send Feedback…") { Diagnostics.shared.sendFeedback() }
                }
            }
        }
    }
}

private struct AudioLevelsStatus: View {
    private var levels: AudioLevels { .shared }

    var body: some View {
        switch levels.status {
        case .off, .listening:
            Text("The bars follow the music while they're showing. macOS asks for permission the first time.")
                .font(.callout)
                .foregroundStyle(.secondary)
        case .silent:
            LabeledContent {
                Button("Open Settings") { PrivacyPane.audioCapture.open() }
            } label: {
                Text("Xotch isn't hearing any sound. If music is playing, allow Xotch under Privacy & Security › Screen & System Audio Recording.")
                    .font(.callout)
            }
        case .failed(let message):
            Text("Real sound isn't available: \(message) The bars use their own animation.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }
}
