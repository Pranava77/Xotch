import CoreGraphics
import Foundation

// This Mac's mouse and keyboard, on their way to WinNotch on a Windows PC. The
// format is in WinNotch's src/WinNotch.Core/Drop/PROTOCOL.md; change both apps
// together. Everything here is plain logic, so the self-test covers it.

enum ControlInput: Equatable, Sendable {
    /// `at` is how far down the PC's edge, 0...1.
    case enter(id: UInt32, fromRight: Bool, at: Double)
    /// Points right and down.
    case move(Int, Int)
    /// 0 left, 1 right, 2 middle, 3 back, 4 forward.
    case button(Int, isDown: Bool)
    /// 120ths of a wheel step, right and up.
    case scroll(Int, Int)
    /// A Windows scan code.
    case key(Int, isDown: Bool)
    case leave
    case ping

    func write(to data: inout Data) {
        func big<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.bigEndian) { data.append(contentsOf: $0) } }
        switch self {
        case .enter(let id, let fromRight, let at):
            data.append(1)
            big(id)
            data.append(fromRight ? 1 : 0)
            big(UInt16((min(max(at, 0), 1) * 65535).rounded()))
        case .move(let x, let y):
            data.append(2)
            big(Int16(clamping: x))
            big(Int16(clamping: y))
        case .button(let button, let isDown):
            data.append(contentsOf: [3, UInt8(clamping: button), isDown ? 1 : 0])
        case .scroll(let right, let up):
            data.append(4)
            big(Int16(clamping: right))
            big(Int16(clamping: up))
        case .key(let code, let isDown):
            data.append(5)
            big(UInt16(clamping: code))
            data.append(isDown ? 1 : 0)
        case .leave: data.append(6)
        case .ping: data.append(7)
        }
    }
}

/// Input waiting for the network, in order. While the network is busy, moves
/// add up to one, so a slow moment is caught up at once instead of played back.
final class ControlOutbox: @unchecked Sendable {
    /// Says that something is waiting. Ends after `finish`.
    let wakes: AsyncStream<Void>
    private let wake: AsyncStream<Void>.Continuation
    private let lock = NSLock()
    private var waiting: [ControlInput] = []

    init() {
        (wakes, wake) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
    }

    func add(_ input: ControlInput) {
        lock.withLock {
            switch (waiting.last, input) {
            case (.move(let x, let y), .move(let dx, let dy)):
                waiting[waiting.count - 1] = .move(x + dx, y + dy)
            case (.scroll(let x, let y), .scroll(let dx, let dy)):
                waiting[waiting.count - 1] = .scroll(x + dx, y + dy)
            default:
                waiting.append(input)
            }
        }
        wake.yield()
    }

    /// Everything that's waiting, as one frame's body.
    func take() -> Data? {
        let inputs = lock.withLock {
            defer { waiting = [] }
            return waiting
        }
        guard !inputs.isEmpty else { return nil }
        var data = Data()
        inputs.forEach { $0.write(to: &data) }
        return data
    }

    func finish() { wake.finish() }
}

/// The Mac's scrolling in Windows's measure: 120 for one step of a wheel, which
/// is three lines or about 50 points. Sideways, the two count in opposite
/// directions.
struct ControlWheel {
    // Parts of a 120th too small to send yet.
    private var restRight = 0.0
    private var restUp = 0.0
    // How much each direction moved lately.
    private var sideways = 0.0
    private var upright = 0.0

    /// A trackpad or Magic Mouse, in points. Fingers never move perfectly
    /// straight, and Windows programs would sway with them, so only the main
    /// direction counts.
    mutating func smooth(left: Int, up: Int) -> (right: Int, up: Int) {
        sideways = sideways * 0.8 + Double(abs(left))
        upright = upright * 0.8 + Double(abs(up))
        if sideways > upright { restRight -= Double(left) * 2.4 } else { restUp += Double(up) * 2.4 }
        let whole = (right: Int(restRight), up: Int(restUp))
        restRight -= Double(whole.right)
        restUp -= Double(whole.up)
        return whole
    }

    /// A wheel that clicks, in lines. A slow click is one line on the Mac and a
    /// full step on Windows; fast ones count for more on the Mac.
    func clicks(left: Int, up: Int) -> (right: Int, up: Int) {
        func steps(_ lines: Int) -> Int { lines.signum() * max(1, (abs(lines) + 1) / 3) * 120 }
        return (-steps(left), steps(up))
    }
}

enum ControlEdge {
    /// How far down the Mac's outer edge a pointer is, or nil when it isn't at
    /// that edge or another display continues behind it. Coordinates are
    /// Core Graphics' own: y goes down.
    static func position(of point: CGPoint, displays: [CGRect], onRight: Bool) -> Double? {
        guard let display = displays.first(where: { $0.insetBy(dx: -1, dy: -1).contains(point) && isAt(point, $0, onRight) }) else { return nil }
        let beyond = CGPoint(x: onRight ? display.maxX + 2 : display.minX - 2, y: point.y)
        guard !displays.contains(where: { $0.contains(beyond) }) else { return nil }
        return min(max((point.y - display.minY) / max(display.height - 1, 1), 0), 1)
    }

    private static func isAt(_ point: CGPoint, _ display: CGRect, _ onRight: Bool) -> Bool {
        onRight ? point.x >= display.maxX - 1.5 : point.x <= display.minX + 1.5
    }
}

/// Mac key codes to Windows scan codes. Both name a place on the keyboard, so
/// the PC's own layout decides the letter.
///
/// Command works as Ctrl, because that is what the hand reaches for: ⌘C copies
/// on both. Control is the Windows key and Option is Alt.
enum ControlKeys {
    static func scanCode(_ keyCode: Int) -> Int? { codes[keyCode] }

    /// The bit in an event's flags that says whether this very key is down;
    /// the usual flags don't tell left from right.
    static let modifierBits: [Int: UInt64] = [
        59: 0x1, 56: 0x2, 60: 0x4, 55: 0x8, 54: 0x10, 58: 0x20, 61: 0x40, 62: 0x2000,
    ]
    static let capsLock = 57
    static let escape = 53

    private static let codes: [Int: Int] = [
        // Letters
        0: 0x1E, 1: 0x1F, 2: 0x20, 3: 0x21, 4: 0x23, 5: 0x22, 6: 0x2C, 7: 0x2D, 8: 0x2E, 9: 0x2F, 11: 0x30,
        12: 0x10, 13: 0x11, 14: 0x12, 15: 0x13, 16: 0x15, 17: 0x14, 31: 0x18, 32: 0x16, 34: 0x17, 35: 0x19,
        37: 0x26, 38: 0x24, 40: 0x25, 45: 0x31, 46: 0x32,
        // Digits and signs
        18: 0x02, 19: 0x03, 20: 0x04, 21: 0x05, 23: 0x06, 22: 0x07, 26: 0x08, 28: 0x09, 25: 0x0A, 29: 0x0B,
        24: 0x0D, 27: 0x0C, 30: 0x1B, 33: 0x1A, 39: 0x28, 41: 0x27, 42: 0x2B, 43: 0x33, 44: 0x35, 47: 0x34,
        50: 0x29, 10: 0x56, 93: 0x7D, 94: 0x73,
        // Return, Tab, Space, Delete, Esc
        36: 0x1C, 48: 0x0F, 49: 0x39, 51: 0x0E, 53: 0x01,
        // Command, Shift, Caps Lock, Option, Control
        55: 0x1D, 54: 0xE01D, 56: 0x2A, 60: 0x36, 57: 0x3A, 58: 0x38, 61: 0xE038, 59: 0xE05B, 62: 0xE05C,
        // F1 to F12, and F13 as Print Screen
        122: 0x3B, 120: 0x3C, 99: 0x3D, 118: 0x3E, 96: 0x3F, 97: 0x40, 98: 0x41, 100: 0x42, 101: 0x43, 109: 0x44,
        103: 0x57, 111: 0x58, 105: 0xE037,
        // Help (Insert), Home, Page Up, Forward Delete, End, Page Down, arrows
        114: 0xE052, 115: 0xE047, 116: 0xE049, 117: 0xE053, 119: 0xE04F, 121: 0xE051,
        123: 0xE04B, 124: 0xE04D, 125: 0xE050, 126: 0xE048,
        // Number pad
        65: 0x53, 67: 0x37, 69: 0x4E, 75: 0xE035, 76: 0xE01C, 78: 0x4A, 82: 0x52, 83: 0x4F, 84: 0x50, 85: 0x51,
        86: 0x4B, 87: 0x4C, 88: 0x4D, 89: 0x47, 91: 0x48, 92: 0x49,
    ]
}
