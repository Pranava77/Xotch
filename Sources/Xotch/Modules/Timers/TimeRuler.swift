import SwiftUI

/// A ruler that slides under a fixed pointer. What is left of the pointer (the
/// time still to go, or the time gone by on the stopwatch) takes the tint.
struct TimeRuler: View, Animatable {
    static let spacing: CGFloat = 13
    static let height: CGFloat = 64

    /// Where the pointer stands, in marks.
    var value: Double
    /// The last mark; nil goes on for ever.
    let last: Int?
    let tint: Color
    /// Places marked with a dot, like laps.
    var flags: [Double] = []
    var label: (Int) -> String = TimeRuler.minutes

    nonisolated var animatableData: Double {
        get { value }
        set { value = newValue }
    }

    var body: some View {
        Canvas { context, size in
            let middle = size.width / 2
            let reach = Double(middle / Self.spacing)
            func x(_ mark: Double) -> CGFloat { middle + CGFloat(mark - value) * Self.spacing }
            /// Marks fade out toward both ends.
            func fade(_ x: CGFloat) -> Double { Double(min(max(min(x, size.width - x) / 90, 0), 1)) }

            let first = max(0, Int((value - reach).rounded(.up)))
            let end = min(last ?? .max, Int(value + reach))
            for mark in first...max(first, end) where mark <= end {
                let at = x(Double(mark))
                let isMajor = mark % 5 == 0
                let isLit = Double(mark) <= value
                let top: CGFloat = isMajor ? 14 : 20
                let line = Path(roundedRect: CGRect(x: at - 1, y: top, width: 2, height: 42 - top), cornerRadius: 1)
                context.opacity = fade(at) * (isLit ? (isMajor ? 1 : 0.6) : (isMajor ? 0.75 : 0.28))
                context.fill(line, with: .color(isLit ? tint : Theme.ink))
                if isMajor {
                    context.opacity = fade(at) * (isLit ? 1 : 0.58)
                    context.draw(Text(label(mark))
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(isLit ? tint : Theme.ink), at: CGPoint(x: at, y: 55))
                }
            }
            for flag in flags where abs(flag - value) < reach {
                context.opacity = fade(x(flag))
                context.fill(Path(ellipseIn: CGRect(x: x(flag) - 2.5, y: 5, width: 5, height: 5)), with: .color(Theme.ink))
            }

            context.opacity = 1
            var tip = Path()
            tip.move(to: CGPoint(x: middle - 6, y: 1))
            tip.addLine(to: CGPoint(x: middle + 6, y: 1))
            tip.addLine(to: CGPoint(x: middle, y: 9))
            tip.closeSubpath()
            context.fill(tip, with: .color(tint))
            context.fill(Path(roundedRect: CGRect(x: middle - 1.5, y: 5, width: 3, height: 39), cornerRadius: 1.5),
                         with: .color(tint))
        }
        .frame(height: Self.height)
    }

    /// 45, 1 h, 1:05
    nonisolated static func minutes(_ mark: Int) -> String {
        if mark < 60 { return "\(mark)" }
        return mark % 60 == 0 ? "\(mark / 60) h" : String(format: "%ld:%02ld", mark / 60, mark % 60)
    }
}

/// The ruler that sets the timer: drag it, flick it, swipe it with two fingers,
/// or click a mark. While the timer runs it only shows what's left.
struct SettableRuler: View {
    static let range = 1.0...600.0

    @Binding var minutes: Int
    let tint: Color
    /// The minutes left while a timer is on.
    let running: Double?

    /// Between two marks while it's being moved, then the mark it settled on.
    @State private var position: Double?
    @State private var dragStart: Double?
    @State private var isSwiping = false
    @State private var isHovered = false

    private var current: Double { position ?? Double(minutes) }

    var body: some View {
        GeometryReader { geo in
            // A timer typed into the palette can be longer than the ruler sets.
            TimeRuler(value: running ?? current, last: max(Int(Self.range.upperBound), Int((running ?? 0).rounded(.up))), tint: tint)
                .contentShape(Rectangle())
                .gesture(drag(width: geo.size.width), including: running == nil ? .all : .none)
        }
        .frame(height: TimeRuler.height)
        .onHover {
            isHovered = $0
            aimScroll()
        }
        .onChange(of: running == nil) { _, _ in
            dragStart = nil
            aimScroll()
        }
        .onDisappear {
            isHovered = false
            aimScroll()
        }
        .accessibilityElement()
        .accessibilityLabel("Timer length")
        .accessibilityValue("\(Int((running ?? Double(minutes)).rounded(.up))) minutes")
        .accessibilityAdjustableAction { direction in
            guard running == nil else { return }
            settle(at: Double(minutes + (direction == .increment ? 1 : -1)))
        }
    }

    private func drag(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                let start = dragStart ?? current
                dragStart = start
                guard abs(value.translation.width) >= 3 || position.map({ $0 != $0.rounded() }) == true else { return }
                move(to: start - Double(value.translation.width / TimeRuler.spacing))
            }
            .onEnded { value in
                let start = dragStart ?? current
                dragStart = nil
                if abs(value.translation.width) < 3, abs(value.predictedEndTranslation.width) < 3 {
                    // A click goes to the mark under it.
                    settle(at: start + Double((value.location.x - width / 2) / TimeRuler.spacing))
                } else {
                    // A flick carries on, by half an hour at most.
                    let carry = Double((value.translation.width - value.predictedEndTranslation.width) / TimeRuler.spacing)
                    settle(at: start - Double(value.translation.width / TimeRuler.spacing) + min(max(carry, -30), 30))
                }
            }
    }

    private func clamped(_ value: Double) -> Double {
        min(max(value, Self.range.lowerBound), Self.range.upperBound)
    }

    private func move(to value: Double) {
        let value = clamped(value)
        position = value
        choose(Int(value.rounded()))
    }

    private func settle(at value: Double) {
        let mark = clamped(value).rounded()
        // At once, so pressing Start during the slide starts the right length.
        choose(Int(mark))
        withAnimation(Motion.switchModule) { position = mark }
    }

    private func choose(_ mark: Int) {
        guard mark != minutes else { return }
        minutes = mark
        Haptics.tick()
    }

    // MARK: - Scrolling

    /// Takes the notch's scrolling while the pointer is on the ruler.
    private func aimScroll() {
        if isHovered, running == nil {
            RulerScroll.target = scroll
        } else {
            RulerScroll.target = nil
            isSwiping = false
        }
    }

    private func scroll(_ event: NSEvent) -> Bool {
        guard event.hasPreciseScrollingDeltas else {
            let delta = event.scrollingDeltaY != 0 ? event.scrollingDeltaY : -event.scrollingDeltaX
            if delta != 0 { settle(at: Double(minutes) + (delta > 0 ? 1 : -1)) }
            return true
        }
        // A swipe that began elsewhere (one that brought you to this module) isn't for the ruler.
        if event.phase == .began { isSwiping = true }
        guard isSwiping else { return false }
        if event.scrollingDeltaX != 0 {
            move(to: current - Double(event.scrollingDeltaX / TimeRuler.spacing))
        }
        if event.phase == .ended || event.phase == .cancelled || event.momentumPhase == .ended {
            settle(at: current)
        }
        if event.momentumPhase == .ended { isSwiping = false }
        return true
    }
}

/// Where a two-finger swipe on the open notch goes instead of changing the module.
/// Answers whether it used the event.
@MainActor
enum RulerScroll {
    static var target: ((NSEvent) -> Bool)?
}
