import CoreAudio
import AudioToolbox
import Foundation
import Observation
import SwiftUI

/// Mutes every microphone, in every app at once. It uses macOS's own mute, or
/// turns the input level down to nothing on microphones without one, so they
/// stay muted if Xotch quits, and the level comes back when you unmute.
@MainActor
@Observable
final class Microphones {
    static let shared = Microphones()

    private(set) var isMuted = false
    /// False for the few that have neither a mute nor a level.
    private(set) var canMute = false
    private(set) var name: String?

    @ObservationIgnored private var watches: [AudioWatch] = []
    @ObservationIgnored private var deviceWatches: [AudioWatch] = []
    @ObservationIgnored private var known: Set<AudioObjectID> = []
    private static let input = kAudioObjectPropertyScopeInput
    private static let level = kAudioHardwareServiceDeviceProperty_VirtualMainVolume

    private init() {
        known = Set(Self.all)
        refresh()
        watches = [
            AudioWatch(.system, kAudioHardwarePropertyDefaultInputDevice) { Microphones.shared.refresh() },
            AudioWatch(.system, kAudioHardwarePropertyDevices) { Microphones.shared.devicesChanged() },
        ]
    }

    /// Starts watching; called at launch.
    func start() {}

    func toggle() { setMuted(!isMuted) }

    func setMuted(_ muted: Bool) {
        guard canMute else {
            say("mic.badge.xmark", "Can't mute", .orange)
            return
        }
        for device in Self.all { Self.set(device, muted: muted) }
        refresh()
        say(isMuted ? "mic.slash.fill" : "mic.fill", isMuted ? "Muted" : "Mic on", isMuted ? Theme.negative : Theme.positive)
    }

    private func say(_ symbol: String, _ text: String, _ tint: Color) {
        ActivityCenter.shared.showHUD(LiveActivity(moduleID: "microphone", symbol: symbol, content: .text(text), tint: tint))
        Haptics.tick()
    }

    // MARK: - Devices

    private static var all: [AudioObjectID] {
        AudioObjectID.system.readObjects(kAudioHardwarePropertyDevices).filter {
            $0.hasStreams(input) && $0.readText(kAudioDevicePropertyDeviceUID)?.hasPrefix("com.pranava.xotch.") == false
        }
    }

    private static var current: AudioObjectID? {
        AudioObjectID.system.read(kAudioHardwarePropertyDefaultInputDevice, start: AudioObjectID(kAudioObjectUnknown))
            .flatMap { $0 == kAudioObjectUnknown ? nil : $0 }
    }

    private static func isMuted(_ device: AudioObjectID) -> Bool {
        if device.canSet(kAudioDevicePropertyMute, input) { return device.readFlag(kAudioDevicePropertyMute, input) }
        return device.canSet(level, input) && device.read(level, input, start: Float32(1)) == 0
    }

    private static func set(_ device: AudioObjectID, muted: Bool) {
        guard isMuted(device) != muted else { return }
        if device.canSet(kAudioDevicePropertyMute, input) {
            device.set(kAudioDevicePropertyMute, input, to: UInt32(muted ? 1 : 0))
        } else if device.canSet(level, input), let uid = device.readText(kAudioDevicePropertyDeviceUID) {
            var levels = UserDefaults.standard.dictionary(forKey: SettingsKey.mutedMicLevels) ?? [:]
            if muted {
                levels[uid] = Double(device.read(level, input, start: Float32(0)) ?? 0.75)
                device.set(level, input, to: Float32(0))
            } else {
                device.set(level, input, to: Float32(levels.removeValue(forKey: uid) as? Double ?? 0.75))
            }
            UserDefaults.standard.set(levels, forKey: SettingsKey.mutedMicLevels)
        }
    }

    /// Headphones that connect while you're muted are muted too.
    private func devicesChanged() {
        let now = Set(Self.all)
        if isMuted { now.subtracting(known).forEach { Self.set($0, muted: true) } }
        known = now
        refresh()
    }

    private func refresh() {
        let device = Self.current
        let can = device.map { $0.canSet(kAudioDevicePropertyMute, Self.input) || $0.canSet(Self.level, Self.input) } ?? false
        let muted = device.map(Self.isMuted) ?? false
        if can != canMute { canMute = can }
        if muted != isMuted { isMuted = muted }
        let called = device?.readText(kAudioObjectPropertyName)
        if called != name {
            name = called
        }
        // Someone can also mute it in System Settings or on a headset.
        guard device != watched else { return }
        watched = device
        deviceWatches = device.map { device in
            [kAudioDevicePropertyMute, Self.level].filter { device.has($0, Self.input) }.map {
                AudioWatch(device, $0, Self.input) { Microphones.shared.refresh() }
            } + [AudioWatch(device, kAudioDevicePropertyDeviceIsRunningSomewhere) { AudioProcesses.shared.changed() }]
        } ?? []
    }
    @ObservationIgnored private var watched: AudioObjectID?

    #if DEBUG
    func withSample(muted: Bool, _ body: () -> Void) {
        let before = (isMuted, canMute, name)
        (isMuted, canMute, name) = (muted, true, "MacBook Pro Microphone")
        body()
        (isMuted, canMute, name) = before
    }
    #endif
}
