import SwiftUI

/// The switches people look for in the middle of a call: where the sound goes,
/// how loud each app is, the microphone, and staying awake.
@MainActor
final class ControlsModule: NotchModule {
    let id = "controls"
    let title = "Controls"
    let symbol = "slider.horizontal.3"
    func expandedView() -> AnyView { AnyView(ControlsView()) }
}

private struct ControlsView: View {
    private var speakers: Speakers { .shared }
    private var microphones: Microphones { .shared }
    private var awake: StayAwake { .shared }
    private var sensors: SensorWatch { .shared }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Tile(padding: 10) { outputs }
                .frame(width: 206)
            Tile(padding: 10) { AppVolumeList() }
            VStack(spacing: 10) {
                SwitchTile(symbol: microphones.isMuted ? "mic.slash.fill" : "mic.fill",
                           title: microphones.isMuted ? "Muted" : "Microphone",
                           detail: microphoneDetail,
                           isOn: microphones.isMuted, tint: Theme.negative) { microphones.toggle() }
                    .disabled(!microphones.canMute)
                    .help(microphones.isMuted ? "Turn the microphone on  ⌃⌥⇧M" : "Mute every microphone, in every app  ⌃⌥⇧M")
                    .debugFrame("controls.mic")
                SwitchTile(symbol: awake.isOn ? "cup.and.saucer.fill" : "cup.and.saucer",
                           title: "Stay awake",
                           detail: awake.isOn ? "The screen stays on" : "Off",
                           isOn: awake.isOn, tint: Theme.accent) { awake.toggle() }
                    .help(awake.isOn ? "Let the Mac sleep again" : "Keep the Mac and its screen on")
                    .debugFrame("controls.awake")
            }
            .frame(width: 176)
        }
    }

    private var microphoneDetail: String {
        if !microphones.canMute { return microphones.name == nil ? "None connected" : "Can't be muted" }
        if let app = sensors.listeners.first {
            return sensors.listeners.count > 1 ? "\(sensors.listeners.count) apps use it" : "\(app.name) uses it"
        }
        return microphones.isMuted ? "In every app" : "On"
    }

    private var outputs: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionLabel("Play sound on")
            NotchScroll {
                VStack(spacing: 2) {
                    ForEach(speakers.outputs) { output in
                        let isCurrent = output.id == speakers.currentID
                        Button { withAnimation(Motion.press) { speakers.use(output) } } label: {
                            HStack(spacing: 8) {
                                Image(systemName: output.symbol)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(isCurrent ? Theme.accent : Theme.secondaryInk)
                                    .frame(width: 20)
                                Text(output.name)
                                    .font(.system(size: 12, weight: isCurrent ? .semibold : .regular))
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer(minLength: 0)
                                if isCurrent {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(Theme.accent)
                                }
                            }
                            .padding(.horizontal, 6)
                            .frame(height: 30)
                        }
                        .buttonStyle(HoverButtonStyle(cornerRadius: 8))
                        .accessibilityAddTraits(isCurrent ? .isSelected : [])
                    }
                }
            }
            if speakers.outputs.isEmpty {
                Text("Nothing to play sound on.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondaryInk)
            }
        }
    }
}

/// A large switch: the whole tile is the button, and it fills with colour when it's on.
private struct SwitchTile: View {
    let symbol: String
    let title: String
    let detail: String
    let isOn: Bool
    let tint: Color
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(isOn ? RGBA(tint).onColor : Theme.ink)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(isOn ? tint : Theme.raisedFill))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                    Text(detail)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.secondaryInk)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(isOn ? tint.opacity(0.16) : Theme.fill, in: shape)
            .contentShape(shape)
            .opacity(isEnabled ? 1 : 0.5)
        }
        .buttonStyle(.plain)
        .animation(Motion.press, value: isOn)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// A slider for each app that plays sound.
private struct AppVolumeList: View {
    private var volumes: AppVolumes { .shared }
    private var processes: AudioProcesses { .shared }

    var body: some View {
        let apps = processes.playable
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                SectionLabel("Volume of each app")
                Spacer()
                if !volumes.volumes.isEmpty {
                    Button("Reset") { volumes.reset() }
                        .buttonStyle(.plain)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Theme.secondaryInk)
                }
            }
            if !AppVolumes.isSupported {
                note("This needs macOS 14.2 or later.")
            } else if apps.isEmpty {
                note("Play something, and the app shows up here with its own volume.")
            } else {
                NotchScroll {
                    VStack(spacing: 4) {
                        ForEach(apps) { AppVolumeRow(app: $0) }
                    }
                }
            }
            switch volumes.problem {
            case .needsPermission:
                HStack(spacing: 8) {
                    Text("Allow Xotch under System Audio Recording to change the volume of an app.")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.warning)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button("Open") { PrivacyPane.audioCapture.open() }
                        .buttonStyle(PillButtonStyle(prominent: false))
                }
            case .failed(let message):
                Text(message)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.warning)
                    .lineLimit(2)
            case nil:
                EmptyView()
            }
        }
        .onAppear { volumes.checkPermission() }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(Theme.secondaryInk)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct AppVolumeRow: View {
    let app: AudioApp
    private var volumes: AppVolumes { .shared }

    var body: some View {
        let volume = volumes.volume(of: app)
        HStack(spacing: 8) {
            Button { volumes.set(volume == 0 ? 1 : 0, for: app) } label: {
                Group {
                    if let icon = app.icon {
                        Image(nsImage: icon).resizable()
                    } else {
                        Image(systemName: "app.fill").foregroundStyle(Theme.secondaryInk)
                    }
                }
                .frame(width: 22, height: 22)
                .opacity(volume == 0 ? 0.35 : 1)
                .overlay {
                    if volume == 0 { Image(systemName: "speaker.slash.fill").font(.system(size: 10, weight: .bold)) }
                }
            }
            .buttonStyle(.plain)
            .help(volume == 0 ? "Turn \(app.name) back on" : "Silence \(app.name)")
            .accessibilityLabel(volume == 0 ? "Turn \(app.name) back on" : "Silence \(app.name)")
            Text(app.name)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(AudioProcesses.shared.isPlaying(app) ? Theme.ink : Theme.secondaryInk)
                .lineLimit(1)
                .frame(width: 74, alignment: .leading)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.raisedFill)
                    Capsule().fill(volume < 1 ? Theme.accent : Theme.ink)
                        .frame(width: max(5, geo.size.width * volume))
                }
                .frame(height: 5)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                    volumes.set(Double(min(max(value.location.x / geo.size.width, 0), 1)), for: app)
                })
            }
            .frame(height: 22)
            Text("\(Int((volume * 100).rounded()))")
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Theme.tertiaryInk)
                .frame(width: 24, alignment: .trailing)
        }
        .frame(height: 30)
        .accessibilityElement(children: .contain)
        .accessibilityValue("\(Int((volume * 100).rounded())) percent")
        .accessibilityAdjustableAction { direction in
            volumes.set(min(max(volume + (direction == .increment ? 0.1 : -0.1), 0), 1), for: app)
        }
    }
}
