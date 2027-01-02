import CoreAudio
import Foundation
import Observation

/// Where the Mac plays sound, and switching it, as in Control Center.
@MainActor
@Observable
final class Speakers {
    static let shared = Speakers()

    struct Output: Identifiable, Equatable {
        let id: AudioObjectID
        let uid: String
        let name: String
        let symbol: String
    }

    private(set) var outputs: [Output] = []
    private(set) var currentID: AudioObjectID = kAudioObjectUnknown
    @ObservationIgnored private var watches: [AudioWatch] = []

    private init() {
        refresh()
        watches = [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice].map {
            AudioWatch(.system, $0) { Speakers.shared.refresh() }
        }
    }

    var current: Output? { outputs.first { $0.id == currentID } }

    func use(_ output: Output) {
        guard output.id != currentID, AudioObjectID.system.set(kAudioHardwarePropertyDefaultOutputDevice, to: output.id) else { return }
        // Alerts follow the sound, as they do when you switch in Control Center.
        if output.id.read(kAudioDevicePropertyDeviceCanBeDefaultSystemDevice, kAudioObjectPropertyScopeOutput, start: UInt32(0)) == 1 {
            AudioObjectID.system.set(kAudioHardwarePropertyDefaultSystemOutputDevice, to: output.id)
        }
        currentID = output.id
        Haptics.tick()
    }

    private func refresh() {
        let new = AudioObjectID.system.readObjects(kAudioHardwarePropertyDevices).compactMap { device -> Output? in
            guard device.hasStreams(kAudioObjectPropertyScopeOutput), !device.readFlag(kAudioDevicePropertyIsHidden),
                  device.read(kAudioDevicePropertyDeviceCanBeDefaultDevice, kAudioObjectPropertyScopeOutput, start: UInt32(0)) != 0,
                  let uid = device.readText(kAudioDevicePropertyDeviceUID),
                  // The private devices Xotch makes for the music bars and the volume of each app.
                  !uid.hasPrefix("com.pranava.xotch."),
                  let name = device.readText(kAudioObjectPropertyName) else { return nil }
            return Output(id: device, uid: uid, name: name, symbol: Self.symbol(for: device))
        }
        if new != outputs { outputs = new }
        let now = SystemVolume.outputDevice() ?? kAudioObjectUnknown
        if now != currentID { currentID = now }
    }

    private static func symbol(for device: AudioObjectID) -> String {
        switch device.read(kAudioDevicePropertyTransportType, start: UInt32(0)) {
        case kAudioDeviceTransportTypeBuiltIn:
            // The headphone socket is part of the built-in device and says so in its data source.
            device.read(kAudioDevicePropertyDataSource, kAudioObjectPropertyScopeOutput, start: UInt32(0)) == 0x6864_706E /* hdpn */ ? "headphones" : "laptopcomputer"
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: "headphones"
        case kAudioDeviceTransportTypeAirPlay: "airplayaudio"
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort, kAudioDeviceTransportTypeThunderbolt: "display"
        case kAudioDeviceTransportTypeUSB: "hifispeaker.fill"
        default: "speaker.wave.2.fill"
        }
    }

    #if DEBUG
    func withSample(_ body: () -> Void) {
        let before = (outputs, currentID)
        outputs = [Output(id: 1, uid: "a", name: "MacBook Pro Speakers", symbol: "laptopcomputer"),
                   Output(id: 2, uid: "b", name: "AirPods Pro", symbol: "headphones"),
                   Output(id: 3, uid: "c", name: "Studio Display", symbol: "display")]
        currentID = 2
        body()
        (outputs, currentID) = before
    }
    #endif
}
