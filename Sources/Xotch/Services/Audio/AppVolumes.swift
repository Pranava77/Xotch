import CoreAudio
import Foundation
import Observation

/// A volume of its own for each app. macOS has none, so for an app that's
/// turned down Xotch takes its sound (a Core Audio process tap, macOS 14.2 and
/// later), makes it quieter and plays it on the same speakers. An app at full
/// volume is left alone. Nothing is kept or recorded.
@MainActor
@Observable
final class AppVolumes {
    static let shared = AppVolumes()

    enum Problem: Equatable {
        case needsPermission
        case failed(String)
    }

    /// 0..<1 by app; apps at full volume aren't in it.
    private(set) var volumes: [String: Double]
    private(set) var problem: Problem?
    @ObservationIgnored private var taps: [String: AppVolumeTap] = [:]
    @ObservationIgnored private var outputWatch: AudioWatch?
    @ObservationIgnored private lazy var saver = SaveScheduler { [weak self] in
        guard let self else { return }
        UserDefaults.standard.set(self.volumes, forKey: SettingsKey.appVolumes)
    }
    @ObservationIgnored private var isAsking = false

    static var isSupported: Bool {
        if #available(macOS 14.2, *) { return true }
        return false
    }

    private init() {
        volumes = (UserDefaults.standard.dictionary(forKey: SettingsKey.appVolumes) as? [String: Double] ?? [:]).filter { (0..<1).contains($0.value) }
    }

    /// Volumes that were set before are used again; called at launch.
    func start() {
        outputWatch = AudioWatch(.system, kAudioHardwarePropertyDefaultOutputDevice) { AppVolumes.shared.outputChanged() }
        update()
    }

    func volume(of app: AudioApp) -> Double { volumes[app.id] ?? 1 }

    func set(_ volume: Double, for app: AudioApp) {
        // The last bit of the slider is full volume, so it's easy to hit.
        let new = volume > 0.985 ? nil : max(0, volume)
        guard volumes[app.id] != new else { return }
        volumes[app.id] = new
        saver.schedule()
        if let new, let tap = taps[app.id] { tap.setVolume(Self.loudness(new)) } else { update() }
    }

    func reset() {
        volumes = [:]
        problem = nil
        saver.schedule()
        update()
    }

    /// Hearing works in steps of loudness, so half the slider is a good deal less than half the signal.
    nonisolated static func loudness(_ volume: Double) -> Float { Float(volume * volume) }

    private func outputChanged() {
        taps.values.forEach { $0.stop() }
        taps = [:]
        update()
    }

    /// Brings the taps in line with what's playing and how loud it should be.
    func update() {
        guard !volumes.isEmpty || !taps.isEmpty else { return }
        guard #available(macOS 14.2, *) else { return }
        let items = AudioProcesses.shared.items.filter { volumes[$0.app.id] != nil }
        let wanted = Dictionary(grouping: items, by: \.app.id)
        for (id, tap) in taps where wanted[id] == nil || tap.objects != Set(wanted[id]!.map(\.object)) {
            tap.stop()
            taps[id] = nil
        }
        guard !wanted.isEmpty, let output = SystemVolume.outputDevice()?.readText(kAudioDevicePropertyDeviceUID) else { return }
        switch SoundPermission.status {
        case .denied:
            problem = .needsPermission
            return
        case .unknown:
            return ask()
        case .allowed:
            if problem == .needsPermission { problem = nil }
        }
        for (id, group) in wanted {
            let tap: AppVolumeTap
            if let existing = taps[id] {
                tap = existing
            } else {
                tap = AppVolumeTap(objects: Set(group.map(\.object)), output: output, volume: Self.loudness(volumes[id] ?? 1))
                taps[id] = tap
                tap.start { message in
                    Task { @MainActor in AppVolumes.shared.failed(tap, id, message) }
                }
            }
            tap.setPlaying(group.contains(where: \.isPlaying))
        }
    }

    private func failed(_ tap: AppVolumeTap, _ id: String, _ message: String) {
        guard taps[id] === tap else { return }
        tap.stop()
        problem = .failed(message)
    }

    private func ask() {
        guard !isAsking else { return }
        isAsking = true
        SoundPermission.request {
            Task { @MainActor in
                let volumes = AppVolumes.shared
                volumes.isAsking = false
                // Without an answer there's nothing to wait for, and asking again would loop.
                if SoundPermission.status == .allowed { volumes.update() } else { volumes.problem = .needsPermission }
            }
        }
    }

    /// Looks again after someone may have allowed it in System Settings.
    func checkPermission() {
        guard problem == .needsPermission, SoundPermission.status == .allowed else { return }
        update()
    }

    #if DEBUG
    var debugStatus: String {
        "volumes: permission=\(SoundPermission.status) problem=\(problem.map { "\($0)" } ?? "-") "
            + taps.sorted { $0.key < $1.key }.map { "\($0.key)=\(volumes[$0.key] ?? 1) \($0.value.debugLevels)" }.joined(separator: ", ")
    }

    func withSample(_ body: () -> Void) {
        let before = (volumes, problem)
        (volumes, problem) = (["com.apple.Music": 0.45], nil)
        body()
        (volumes, problem) = before
    }
    #endif
}

/// Whether Xotch may take other apps' sound (Privacy & Security › System Audio
/// Recording). Without it a tap is silent, which would leave the app silent
/// too, so this has to be known first. macOS has no public way to ask; when the
/// private one is missing, the tap itself makes macOS ask.
enum SoundPermission {
    enum Status { case allowed, denied, unknown }

    private typealias Preflight = @convention(c) (CFString, CFDictionary?) -> Int
    private typealias Request = @convention(c) (CFString, CFDictionary?, @escaping @convention(block) (Bool) -> Void) -> Void
    private static var service: CFString { "kTCCServiceAudioCapture" as CFString }
    nonisolated(unsafe) private static let library = dlopen("/System/Library/PrivateFrameworks/TCC.framework/Versions/A/TCC", RTLD_NOW)

    private static func function<Function>(_ name: String, as type: Function.Type) -> Function? {
        library.flatMap { dlsym($0, name) }.map { unsafeBitCast($0, to: type) }
    }

    static var status: Status {
        guard let preflight = function("TCCAccessPreflight", as: Preflight.self) else { return .allowed }
        return switch preflight(service, nil) {
        case 0: .allowed
        case 1: .denied
        default: .unknown
        }
    }

    static func request(_ answered: @escaping @Sendable () -> Void) {
        guard let request = function("TCCAccessRequest", as: Request.self) else { return answered() }
        request(service, nil) { @Sendable _ in answered() }
    }
}

/// One app's sound on its way through Xotch. The app is silent on its own for
/// as long as this exists, also while it's paused, so nothing is heard at full
/// volume when it starts to play again.
final class AppVolumeTap: @unchecked Sendable {
    let objects: Set<AudioObjectID>
    private let output: String
    /// Starting and stopping can wait on the audio server, so it's never done on the main thread.
    private static let control = DispatchQueue(label: "com.pranava.xotch.app-volumes", qos: .userInitiated)
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private var isRunning = false

    /// Read by the audio thread: the volume to reach, the one it's at, and the
    /// highest level that came in and went out.
    private final class Levels: @unchecked Sendable {
        let values = UnsafeMutablePointer<Float>.allocate(capacity: 4)
        init(_ volume: Float) {
            values.initialize(repeating: 0, count: 4)
            (values[0], values[1]) = (volume, volume)
        }
        deinit { values.deallocate() }
    }
    private let levels: Levels
    private var isSettled = false
    private var step = "begin"

    init(objects: Set<AudioObjectID>, output: String, volume: Float) {
        (self.objects, self.output, levels) = (objects, output, Levels(volume))
    }

    func setVolume(_ volume: Float) { levels.values[0] = volume }

    @available(macOS 14.2, *)
    func start(failed: @escaping @Sendable (String) -> Void) {
        Self.control.async { [self] in
            do { try create() } catch { failed(error.localizedDescription) }
            isSettled = true
        }
        // The app is silent from the moment its sound is taken. If the audio
        // server then never answers, give the sound back.
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 5) { [self] in
            guard !isSettled else { return }
            if tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID) }
            failed("macOS's sound system didn't answer while Xotch tried to \(step).")
        }
    }

    /// Runs only while the app plays, so a paused app costs nothing.
    func setPlaying(_ playing: Bool) {
        Self.control.async { [self] in
            guard let procID, playing != isRunning else { return }
            isRunning = playing
            if playing { AudioDeviceStart(aggregateID, procID) } else { AudioDeviceStop(aggregateID, procID) }
        }
    }

    func stop() {
        Self.control.async { [self] in destroy() }
    }

    @available(macOS 14.2, *)
    private func create() throws {
        let description = CATapDescription(stereoMixdownOfProcesses: objects.sorted())
        description.uuid = UUID()
        description.name = "Xotch app volume"
        description.muteBehavior = .muted
        description.isPrivate = true
        func check(_ step: String, _ status: OSStatus) throws {
            guard status != noErr else { return }
            destroy()
            throw AudioTapError(step: step, status: status)
        }
        step = "take the app's sound"
        try check(step, AudioHardwareCreateProcessTap(description, &tapID))
        guard let format = tapID.read(kAudioTapPropertyFormat, start: AudioStreamBasicDescription()),
              format.mFormatID == kAudioFormatLinearPCM, format.mFormatFlags & kAudioFormatFlagIsFloat != 0, format.mBitsPerChannel == 32 else {
            destroy()
            throw AudioTapError(step: "use the app's sound", status: -1)
        }
        let settings: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Xotch app volume",
            kAudioAggregateDeviceUIDKey: "com.pranava.xotch.volume.\(UUID().uuidString)",
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceMainSubDeviceKey: output,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: output]],
            kAudioAggregateDeviceTapListKey: [
                [kAudioSubTapUIDKey: description.uuid.uuidString, kAudioSubTapDriftCompensationKey: true],
            ],
        ]
        step = "play the app's sound"
        try check(step, AudioHardwareCreateAggregateDevice(settings as CFDictionary, &aggregateID))
        // The tap's channels come after any the speakers have themselves, such as a headset's microphone.
        let buffers = format.mFormatFlags & kAudioFormatFlagIsNonInterleaved == 0 ? 1 : Int(format.mChannelsPerFrame)
        let levels = levels
        step = "start the app's sound"
        try check(step, AudioDeviceCreateIOProcIDWithBlock(&procID, aggregateID, nil) { @Sendable _, input, _, output, _ in
            Self.render(input, output, tapBuffers: buffers, levels: levels.values)
        })
    }

    private func destroy() {
        if let procID {
            AudioDeviceStop(aggregateID, procID)
            AudioDeviceDestroyIOProcID(aggregateID, procID)
        }
        if aggregateID != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(aggregateID) }
        if tapID != kAudioObjectUnknown, #available(macOS 14.2, *) { AudioHardwareDestroyProcessTap(tapID) }
        (procID, aggregateID, tapID, isRunning) = (nil, kAudioObjectUnknown, kAudioObjectUnknown, false)
    }

    /// On the audio thread: no locks, no memory, no Swift objects.
    private static func render(_ input: UnsafePointer<AudioBufferList>, _ output: UnsafeMutablePointer<AudioBufferList>,
                               tapBuffers: Int, levels: UnsafeMutablePointer<Float>) {
        let ins = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        let outs = UnsafeMutableAudioBufferListPointer(output)
        for index in 0..<outs.count {
            if let data = outs[index].mData { memset(data, 0, Int(outs[index].mDataByteSize)) }
        }
        guard ins.count >= tapBuffers, tapBuffers > 0 else { return }
        let first = ins[ins.count - tapBuffers]
        guard let leftData = first.mData else { return }
        let step = max(Int(first.mNumberChannels), 1)
        let left = leftData.assumingMemoryBound(to: Float.self)
        let right: UnsafeMutablePointer<Float>
        if tapBuffers > 1, let data = ins[ins.count - tapBuffers + 1].mData {
            right = data.assumingMemoryBound(to: Float.self)
        } else {
            right = step > 1 ? left + 1 : left
        }
        var channels = 0
        for index in 0..<outs.count { channels += Int(outs[index].mNumberChannels) }
        let available = Int(first.mDataByteSize) / (MemoryLayout<Float>.size * step)
        let (target, start) = (levels[0], levels[1])
        var volume = start
        var (loudestIn, loudestOut): (Float, Float) = (0, 0)
        var channel = 0
        for index in 0..<outs.count {
            let count = max(Int(outs[index].mNumberChannels), 1)
            defer { channel += count }
            guard channel < 2, let data = outs[index].mData else { continue }
            let samples = data.assumingMemoryBound(to: Float.self)
            let frames = min(available, Int(outs[index].mDataByteSize) / (MemoryLayout<Float>.size * count))
            volume = start
            for frame in 0..<frames {
                // Slides to a new volume in a few hundredths of a second, without a click.
                volume += (target - volume) * 0.002
                let (l, r) = (left[frame * step], right[frame * step])
                loudestIn = max(loudestIn, abs(l))
                if channels == 1 {
                    samples[frame * count] = (l + r) / 2 * volume
                } else {
                    if channel == 0 { samples[frame * count] = l * volume }
                    let second = 1 - channel
                    if second < count { samples[frame * count + second] = r * volume }
                }
                loudestOut = max(loudestOut, abs(samples[frame * count]))
            }
        }
        levels[1] = volume
        (levels[2], levels[3]) = (loudestIn, loudestOut)
    }

    #if DEBUG
    var debugLevels: String { String(format: "in=%.3f out=%.3f running=%@", levels.values[2], levels.values[3], isRunning ? "true" : "false") }
    #endif
}
