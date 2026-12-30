import CoreGraphics
import Foundation

/// Takes the Mac's mouse and keyboard while they work on the PC: nothing you do
/// reaches the Mac's own apps meanwhile. It needs Accessibility, and exists only
/// while you control the PC, so the rest of the time nothing passes through it.
///
/// It has a thread of its own, so a busy notch can't make the pointer stutter.
final class ControlTap: @unchecked Sendable {
    private let outbox: ControlOutbox
    private let onEscape: @Sendable () -> Void
    // Set before the thread starts, or by it before `start` returns.
    private var port: CFMachPort?
    private var loop: CFRunLoop?
    // For the thread only.
    private var wheel = ControlWheel()

    /// `onEscape` is called for ⌥⌘Esc, which always gives the Mac back.
    init(outbox: ControlOutbox, onEscape: @escaping @Sendable () -> Void) {
        self.outbox = outbox
        self.onEscape = onEscape
    }

    /// False when macOS doesn't allow it.
    func start() -> Bool {
        let types: [CGEventType] = [
            .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
            .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp,
            .scrollWheel, .keyDown, .keyUp, .flagsChanged,
        ]
        let mask = types.reduce(CGEventMask(0)) { $0 | 1 << CGEventMask($1.rawValue) }
        // At the hardware end, so macOS's own shortcuts such as ⌘Tab go to the PC too.
        guard let created = CGEvent.tapCreate(tap: .cghidEventTap, place: .headInsertEventTap, options: .defaultTap,
                                              eventsOfInterest: mask, callback: controlTapCallback,
                                              userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        port = created
        let ready = DispatchSemaphore(value: 0)
        // The thread keeps this object alive for as long as the tap may call it.
        let thread = Thread { [self] in
            loop = CFRunLoopGetCurrent()
            CFRunLoopAddSource(loop, CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0), .commonModes)
            ready.signal()
            CFRunLoopRun()
        }
        thread.name = "PC control"
        thread.qualityOfService = .userInteractive
        thread.start()
        ready.wait()
        return true
    }

    func stop() {
        guard let port, let loop else { return }
        CGEvent.tapEnable(tap: port, enable: false)
        CFMachPortInvalidate(port)
        CFRunLoopStop(loop)
    }

    fileprivate func handle(_ type: CGEventType, _ event: CGEvent) {
        func whole(_ field: CGEventField) -> Int { Int(event.getIntegerValueField(field)) }
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let port, CFMachPortIsValid(port) { CGEvent.tapEnable(tap: port, enable: true) }
        case .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            outbox.add(.move(whole(.mouseEventDeltaX), whole(.mouseEventDeltaY)))
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            outbox.add(.button(whole(.mouseEventButtonNumber), isDown: true))
        case .leftMouseUp, .rightMouseUp, .otherMouseUp:
            outbox.add(.button(whole(.mouseEventButtonNumber), isDown: false))
        case .scrollWheel:
            let isSmooth = whole(.scrollWheelEventIsContinuous) != 0
            let (right, up) = isSmooth
                ? wheel.smooth(left: whole(.scrollWheelEventPointDeltaAxis2), up: whole(.scrollWheelEventPointDeltaAxis1))
                : wheel.clicks(left: whole(.scrollWheelEventDeltaAxis2), up: whole(.scrollWheelEventDeltaAxis1))
            if right != 0 || up != 0 { outbox.add(.scroll(right, up)) }
        case .keyDown, .keyUp:
            let key = whole(.keyboardEventKeycode)
            if key == ControlKeys.escape, event.flags.isSuperset(of: [.maskCommand, .maskAlternate]) {
                if type == .keyDown { onEscape() }
            } else if let code = ControlKeys.scanCode(key) {
                outbox.add(.key(code, isDown: type == .keyDown))
            }
        case .flagsChanged:
            let key = whole(.keyboardEventKeycode)
            guard let code = ControlKeys.scanCode(key) else { return }
            if key == ControlKeys.capsLock {
                // A Mac reports the light going on or off, Windows wants a press.
                outbox.add(.key(code, isDown: true))
                outbox.add(.key(code, isDown: false))
            } else if let bit = ControlKeys.modifierBits[key] {
                outbox.add(.key(code, isDown: event.flags.rawValue & bit != 0))
            }
        default: break
        }
    }
}

/// Swallows everything it's asked about. The tap only exists while the PC is
/// being controlled.
private func controlTapCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent,
                                info: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    guard let info else { return Unmanaged.passUnretained(event) }
    Unmanaged<ControlTap>.fromOpaque(info).takeUnretainedValue().handle(type, event)
    return nil
}
