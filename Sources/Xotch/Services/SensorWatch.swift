import CoreMediaIO
import Foundation
import Observation
import SwiftUI

/// Whether an app uses the microphone or a camera, for the dots beside the
/// notch. macOS says that they're in use; nothing is heard or seen for it.
@MainActor
@Observable
final class SensorWatch {
    static let shared = SensorWatch()

    /// Apps listening to a microphone.
    private(set) var listeners: [AudioApp] = []
    private(set) var cameraIsOn = false
    @ObservationIgnored private var cameras: [CameraWatch] = []
    @ObservationIgnored private var listWatch: CameraWatch?

    private static var isEnabled: Bool { UserDefaults.standard.bool(forKey: SettingsKey.sensorDots) }

    var microphoneIsOn: Bool { !listeners.isEmpty }
    var dots: Int { (microphoneIsOn ? 1 : 0) + (cameraIsOn ? 1 : 0) }

    /// Called at launch and when the setting changes.
    func settingsChanged() {
        if Self.isEnabled, listWatch == nil {
            listWatch = CameraWatch(CMIOObjectID(kCMIOObjectSystemObject), kCMIOHardwarePropertyDevices) { SensorWatch.shared.camerasChanged() }
            camerasChanged()
        } else if !Self.isEnabled {
            listWatch = nil
            cameras = []
        }
        update()
    }

    func update() {
        let apps = Self.isEnabled ? AudioProcesses.shared.listening : []
        let camera = Self.isEnabled && cameras.contains { $0.object.isRunning }
        guard apps != listeners || camera != cameraIsOn else { return }
        withAnimation(Motion.activity) { (listeners, cameraIsOn) = (apps, camera) }
    }

    private func camerasChanged() {
        cameras = CMIOObjectID.cameras.map { camera in
            CameraWatch(camera, kCMIODevicePropertyDeviceIsRunningSomewhere) { SensorWatch.shared.update() }
        }
        update()
    }

    /// "Zoom is using the microphone", for the page with the switches.
    var summary: String? {
        let names = listeners.map(\.name).joined(separator: " and ")
        let uses = listeners.count > 1 ? "use" : "uses"
        return switch (microphoneIsOn, cameraIsOn) {
        case (true, true): "\(names) \(uses) the microphone, and the camera is on"
        case (true, false): "\(names) \(uses) the microphone"
        case (false, true): "The camera is on"
        default: nil
        }
    }

    #if DEBUG
    func withSample(microphone: Bool, camera: Bool, _ body: () -> Void) {
        let before = (listeners, cameraIsOn)
        (listeners, cameraIsOn) = (microphone ? [AudioApp(id: "us.zoom.xos", name: "Zoom", file: nil)] : [], camera)
        body()
        (listeners, cameraIsOn) = before
    }

    var debugStatus: String { "sensors: microphone=\(listeners.map(\.name)) camera=\(cameraIsOn) cameras=\(cameras.count)" }
    #endif
}

private extension CMIOObjectID {
    static func address(_ selector: Int) -> CMIOObjectPropertyAddress {
        CMIOObjectPropertyAddress(mSelector: CMIOObjectPropertySelector(selector), mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                                  mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
    }

    static var cameras: [CMIOObjectID] {
        let system = CMIOObjectID(kCMIOObjectSystemObject)
        var address = address(kCMIOHardwarePropertyDevices)
        var size: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(system, &address, 0, nil, &size) == 0, size > 0 else { return [] }
        var list = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyData(system, &address, 0, nil, size, &used, &list) == 0 else { return [] }
        return Array(list.prefix(Int(used) / MemoryLayout<CMIOObjectID>.size))
    }

    var isRunning: Bool {
        var address = Self.address(kCMIODevicePropertyDeviceIsRunningSomewhere)
        var value: UInt32 = 0
        var used: UInt32 = 0
        return CMIOObjectGetPropertyData(self, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &used, &value) == 0 && value != 0
    }
}

/// Calls back on the main actor when a camera property changes, until it's let go.
private final class CameraWatch: @unchecked Sendable {
    let object: CMIOObjectID
    private var address: CMIOObjectPropertyAddress
    private let block: CMIOObjectPropertyListenerBlock

    init(_ object: CMIOObjectID, _ selector: Int, changed: @escaping @MainActor @Sendable () -> Void) {
        self.object = object
        address = CMIOObjectID.address(selector)
        block = { @Sendable _, _ in Task { @MainActor in changed() } }
        CMIOObjectAddPropertyListenerBlock(object, &address, .main, block)
    }

    deinit {
        CMIOObjectRemovePropertyListenerBlock(object, &address, .main, block)
    }
}
