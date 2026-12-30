import AppKit
import Carbon.HIToolbox
import Observation
import SwiftUI

/// Uses the paired Windows PC with this Mac's mouse and keyboard: push the
/// pointer past the side of the screen where the PC is. The PC's owner has to
/// allow it in WinNotch, and it's off here too until asked for.
///
/// While the pointer is on the Mac this only looks at pointer moves, with a
/// passive monitor. The keyboard is read only while you control the PC.
@MainActor
@Observable
final class PCControl {
    static let shared = PCControl()

    /// The PC's answer: nil until it says something, as WinNotch before 1.6 never does.
    private(set) var isAllowed: Bool?
    private(set) var isActive = false

    @ObservationIgnored private var channel: DropChannel?
    @ObservationIgnored private var monitors: [Any] = []
    @ObservationIgnored private var waitTask: Task<Void, Never>?
    @ObservationIgnored private var pushed = 0.0
    @ObservationIgnored private var restUntil = ContinuousClock.now
    // One visit to the PC.
    @ObservationIgnored private var id: UInt32 = 0
    @ObservationIgnored private var tap: ControlTap?
    @ObservationIgnored private var outbox: ControlOutbox?
    @ObservationIgnored private var pings: Task<Void, Never>?
    @ObservationIgnored private var heard = ContinuousClock.now
    @ObservationIgnored private var parked = CGPoint.zero
    @ObservationIgnored private var onRight = true
    @ObservationIgnored private var awake: (any NSObjectProtocol)?

    /// How far to push past the edge, in points, so that the pointer doesn't slip out.
    private static let push = 40.0

    private init() {
        // Locking the Mac or switching users must never leave the input with the PC.
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.screensDidSleepNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { PCControl.shared.end() }
            }
        }
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { PCControl.shared.end() }
        }
    }

    // MARK: - The connection

    func connected(_ new: DropChannel) {
        disconnected()
        channel = new
    }

    func disconnected() {
        end(tellPC: false, say: isActive ? "Lost the PC" : nil)
        channel = nil
        isAllowed = nil
        settingsChanged()
    }

    func received(_ message: DropMessage) {
        switch message.state {
        case "allowed":
            isAllowed = true
            settingsChanged()
        case "denied":
            isAllowed = false
            end(tellPC: false, say: isActive ? "The PC ended it" : nil)
            settingsChanged()
        case "alive" where message.id == id: heard = .now
        case "left" where message.id == id: end(at: message.at ?? 0.5, tellPC: false)
        case "taken" where message.id == id: end(tellPC: false, say: "The PC took over")
        case "blocked" where message.id == id: end(tellPC: false, say: "Continue on the PC")
        default: break
        }
    }

    // MARK: - Waiting at the edge

    /// Called when a setting, the permission or the PC's answer changes.
    func settingsChanged() {
        guard AppSettings.pcControl else {
            end()
            unwatch()
            waitTask?.cancel()
            waitTask = nil
            return
        }
        guard channel != nil, isAllowed == true else { return unwatch() }
        if AXIsProcessTrusted() { watch() } else { unwatch(); waitForPermission() }
    }

    /// Permission can be granted while Xotch runs, and nothing tells us.
    private func waitForPermission() {
        guard waitTask == nil else { return }
        waitTask = Task { [weak self] in
            while !Task.isCancelled, !AXIsProcessTrusted() {
                try? await Task.sleep(for: .seconds(2))
            }
            guard let self, !Task.isCancelled else { return }
            waitTask = nil
            settingsChanged()
        }
    }

    private func watch() {
        guard monitors.isEmpty else { return }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved, handler: { event in
            MainActor.assumeIsolated { PCControl.shared.moved(event.deltaX) }
        }) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved, handler: { event in
            MainActor.assumeIsolated { PCControl.shared.moved(event.deltaX) }
            return event
        }) { monitors.append(local) }
    }

    private func unwatch() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        pushed = 0
    }

    private func moved(_ deltaX: CGFloat) {
        guard !isActive, ContinuousClock.now >= restUntil else { return }
        let onRight = AppSettings.pcControlOnRight
        let outward = onRight ? deltaX : -deltaX
        guard outward > 0, let point = CGEvent(source: nil)?.location,
              let at = ControlEdge.position(of: point, displays: Self.displays, onRight: onRight),
              // A drag would lose its end, and a held ⌘ would stay held for the Mac.
              NSEvent.pressedMouseButtons == 0,
              NSEvent.modifierFlags.isDisjoint(with: [.shift, .control, .option, .command]) else {
            pushed = 0
            return
        }
        pushed += outward
        if pushed >= Self.push { begin(from: point, at: at, onRight: onRight) }
    }

    private static var displays: [CGRect] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(16, &ids, &count) == .success else { return [] }
        return ids.prefix(Int(count)).map(CGDisplayBounds)
    }

    // MARK: - On the PC

    private func begin(from point: CGPoint, at: Double, onRight: Bool) {
        pushed = 0
        guard !isActive, let channel, isAllowed == true else { return }
        // While a password field is in use, macOS hides the keyboard from
        // Xotch: what you type for the PC would go into that field.
        guard !IsSecureEventInputEnabled() else {
            restUntil = .now + .seconds(4)
            return say("A password field is open")
        }
        let outbox = ControlOutbox()
        let tap = ControlTap(outbox: outbox) {
            Task { @MainActor in PCControl.shared.end() }
        }
        guard tap.start() else {
            restUntil = .now + .seconds(4)
            return say("Allow Accessibility first")
        }
        (self.outbox, self.tap, self.onRight, parked) = (outbox, tap, onRight, point)
        id &+= 1
        isActive = true
        heard = .now
        outbox.add(.enter(id: id, fromRight: !onRight, at: at))
        Task.detached(priority: .userInitiated) {
            for await _ in outbox.wakes {
                while let input = outbox.take() {
                    do { try await channel.send(DropChannel.input, input) } catch { return }
                }
            }
        }
        // The pointer stays where it is, out of sight; only its moves count now.
        CGAssociateMouseAndMouseCursorPosition(0)
        Self.allowHidingInBackground()
        CGDisplayHideCursor(CGMainDisplayID())

        let visit = id
        pings = Task { [weak self] in
            while !Task.isCancelled {
                outbox.add(.ping)
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled, id == visit else { return }
                if ContinuousClock.now - heard > .seconds(3) { return end(say: "Lost the PC") }
            }
        }
        awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleDisplaySleepDisabled], reason: "Controlling the PC")
        ActivityCenter.shared.setOngoing(LiveActivity(moduleID: "control", symbol: "desktopcomputer", content: .text("⌥⌘Esc to return"), tint: .cyan), for: "control")
    }

    /// Gives the mouse and keyboard back to the Mac. `at` puts the pointer that
    /// far down the edge it left by.
    func end(at: Double? = nil, tellPC: Bool = true, say text: String? = nil) {
        guard isActive else { return }
        isActive = false
        tap?.stop()
        if tellPC { outbox?.add(.leave) }
        outbox?.finish()
        pings?.cancel()
        (tap, outbox, pings) = (nil, nil, nil)
        if let at, let display = Self.displays.first(where: { $0.insetBy(dx: -1, dy: -1).contains(parked) }) {
            CGWarpMouseCursorPosition(CGPoint(x: onRight ? display.maxX - 4 : display.minX + 4,
                                              y: display.minY + at * (display.height - 1)))
        }
        CGAssociateMouseAndMouseCursorPosition(1)
        CGDisplayShowCursor(CGMainDisplayID())
        restUntil = .now + .milliseconds(300)
        if let awake { ProcessInfo.processInfo.endActivity(awake) }
        awake = nil
        ActivityCenter.shared.setOngoing(nil, for: "control")
        if let text { say(text) }
    }

    private func say(_ text: String) {
        ActivityCenter.shared.post(LiveActivity(moduleID: "control", symbol: "desktopcomputer", content: .text(text),
                                                tint: .orange, maxContentWidth: 190, duration: .seconds(3)))
    }

    /// macOS only lets the app in front hide the pointer, and Xotch never is.
    /// This private setting lifts that. Without it the pointer just stays visible.
    private static func allowHidingInBackground() {
        typealias Connection = @convention(c) () -> Int32
        typealias SetProperty = @convention(c) (Int32, Int32, CFString, CFTypeRef) -> Int32
        let anywhere = UnsafeMutableRawPointer(bitPattern: -2) // RTLD_DEFAULT
        guard let connection = dlsym(anywhere, "CGSMainConnectionID"), let set = dlsym(anywhere, "CGSSetConnectionProperty") else { return }
        let mine = unsafeBitCast(connection, to: Connection.self)()
        _ = unsafeBitCast(set, to: SetProperty.self)(mine, mine, "SetsCursorInBackground" as CFString, kCFBooleanTrue)
    }

    #if DEBUG
    var debugStatus: String {
        "control: allowed=\(isAllowed.map(String.init) ?? "-") trusted=\(AXIsProcessTrusted()) watching=\(!monitors.isEmpty) active=\(isActive) visit=\(id)"
    }
    #endif
}
