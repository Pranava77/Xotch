import SwiftUI

@MainActor
final class TimersModule: NotchModule {
    let id = "timers"
    let title = "Timers"
    let symbol = "timer"
    func expandedView() -> AnyView { AnyView(TimersView()) }

    #if DEBUG
    /// The mode snapshots open on, by its name ("Timer").
    static var debugTab: String?
    #endif
}

private enum TimerTab: String, CaseIterable {
    case focus = "Focus"
    case timer = "Timer"
    case stopwatch = "Stopwatch"

    var symbol: String {
        switch self {
        case .focus: "brain.head.profile"
        case .timer: "timer"
        case .stopwatch: "stopwatch"
        }
    }
}

/// The modes along the top, then the time with its controls, then a ruler that
/// slides under a fixed pointer. Everything sits in the same place whichever
/// mode is showing.
private struct TimersView: View {
    @State private var tab = Self.firstTab
    @Namespace private var segment
    private var timers: TimerService { .shared }

    private static var firstTab: TimerTab {
        #if DEBUG
        if let tab = TimersModule.debugTab.flatMap(TimerTab.init(rawValue:)) { return tab }
        #endif
        let timers = TimerService.shared
        if timers.kind == .countdown { return .timer }
        return timers.isStopwatchRunning && !timers.isActive ? .stopwatch : .focus
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                HStack(spacing: 2) {
                    ForEach(TimerTab.allCases, id: \.self) { item in
                        modeButton(item)
                    }
                }
                .padding(3)
                .background(Capsule().fill(Theme.fill))
                Spacer(minLength: 0)
                if tab == .focus { SessionPips() }
            }
            Group {
                switch tab {
                case .focus: FocusPane()
                case .timer: CountdownPane()
                case .stopwatch: StopwatchPane()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func isLive(_ item: TimerTab) -> Bool {
        switch item {
        case .focus: timers.isActive && timers.kind != .countdown
        case .timer: timers.kind == .countdown
        case .stopwatch: timers.isStopwatchRunning
        }
    }

    private func modeButton(_ item: TimerTab) -> some View {
        let isOn = tab == item
        return Button {
            withAnimation(Motion.switchModule) { tab = item }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: item.symbol)
                    .font(.system(size: 11, weight: .semibold))
                Text(item.rawValue)
                    .font(.system(size: 12, weight: .semibold))
                // Something is counting in this mode while you look at another.
                if isLive(item), !isOn {
                    Circle()
                        .fill(item == .focus ? (timers.kind?.tint ?? Theme.accent) : TimerKind.countdown.tint)
                        .frame(width: 6, height: 6)
                }
            }
            .foregroundStyle(isOn ? Theme.ink : Theme.secondaryInk)
            .padding(.horizontal, 11)
            .frame(height: 24)
            .background {
                if isOn {
                    Capsule()
                        .fill(Theme.selection)
                        .matchedGeometryEffect(id: "mode", in: segment)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .debugFrame("timers.\(item.rawValue.lowercased())")
    }
}

/// The big time with a note beside it, the controls on the right, and the ruler below.
private struct PaneLayout<Controls: View, Ruler: View>: View {
    let time: String
    let note: String
    @ViewBuilder var controls: Controls
    @ViewBuilder var ruler: Ruler

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            HStack(spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    Text(time)
                        .font(.system(size: 50, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .lineLimit(1)
                        .fixedSize()
                    Text(note)
                        .font(.system(size: 12.5))
                        .foregroundStyle(Theme.secondaryInk)
                        .lineLimit(1)
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 0)
                controls
            }
            .frame(height: 58)
            Spacer(minLength: 0)
            ruler
        }
    }
}

/// How far this round of four focus sessions is.
private struct SessionPips: View {
    private var timers: TimerService { .shared }

    var body: some View {
        let isPomodoro = timers.kind != nil && timers.kind != .countdown
        let kind = isPomodoro ? timers.kind! : timers.nextPomodoro
        let done = timers.focusSessionsDone
        // Sessions finished in this round of four. After the fourth, the long
        // break still shows the round full; the next focus starts a new one.
        let filled = kind != .focus && done > 0 && done % 4 == 0 ? 4 : done % 4
        HStack(spacing: 4) {
            ForEach(0..<4, id: \.self) { index in
                Capsule()
                    .fill(index < filled ? Theme.accent : Theme.raisedFill)
                    .frame(width: 26, height: 5)
            }
            Text(kind == .focus ? "Session \(filled + 1) of 4" : kind.title)
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.secondaryInk)
                .padding(.leading, 5)
        }
        .help("\(done) focus sessions done")
        .accessibilityElement(children: .combine)
    }
}

/// The big round start / pause button.
private struct PlayButton: View {
    let isRunning: Bool
    let tint: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: isRunning ? "pause.fill" : "play.fill")
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(RGBA(tint).onColor)
                .frame(width: 44, height: 44)
                .background(Circle().fill(tint))
                .shadow(color: tint.opacity(0.45), radius: 8, y: 2)
                .contentShape(Circle())
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel(isRunning ? "Pause" : "Start")
    }
}

private struct PressScaleStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .animation(Motion.press, value: configuration.isPressed)
    }
}

/// "Ends at 3:42 PM", which is what you actually want to know about a timer.
private func endsAt(_ remaining: TimeInterval, at date: Date) -> String {
    "Ends at " + date.addingTimeInterval(remaining).formatted(date: .omitted, time: .shortened)
}

private struct FocusPane: View {
    private var timers: TimerService { .shared }

    var body: some View {
        let isPomodoro = timers.kind != nil && timers.kind != .countdown
        let kind = isPomodoro ? timers.kind! : timers.nextPomodoro
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let total = isPomodoro ? timers.total : defaultSeconds(kind)
            let remaining = isPomodoro ? timers.remaining(at: context.date) : total
            PaneLayout(time: Format.clock(remaining),
                       note: note(kind, isPomodoro: isPomodoro, remaining: remaining, at: context.date)) {
                if kind != .focus {
                    Button { withAnimation(Motion.switchModule) { timers.skipBreak() } } label: { Image(systemName: "forward.end.fill") }
                        .buttonStyle(IconButtonStyle(size: 32))
                        .help("Skip the break")
                        .accessibilityLabel("Skip break")
                }
                if isPomodoro {
                    Button { withAnimation(Motion.switchModule) { timers.reset() } } label: { Image(systemName: "arrow.counterclockwise") }
                        .buttonStyle(IconButtonStyle(size: 32))
                        .accessibilityLabel("Reset")
                }
                PlayButton(isRunning: isPomodoro && timers.isRunning, tint: kind.tint) {
                    if !isPomodoro { timers.startPomodoro() }
                    else if timers.isRunning { timers.pause() }
                    else { timers.resume() }
                }
            } ruler: {
                TimeRuler(value: remaining / 60, last: Int((total / 60).rounded(.up)), tint: kind.tint)
                    .accessibilityHidden(true)
            }
        }
    }

    private func defaultSeconds(_ kind: TimerKind) -> TimeInterval {
        switch kind {
        case .focus: TimerService.focusMinutes * 60
        case .shortBreak: TimerService.shortBreakMinutes * 60
        default: TimerService.longBreakMinutes * 60
        }
    }

    private func note(_ kind: TimerKind, isPomodoro: Bool, remaining: TimeInterval, at date: Date) -> String {
        if isPomodoro {
            return timers.isRunning ? endsAt(remaining, at: date) : "Paused"
        }
        switch kind {
        case .focus: return "then a 5-minute break"
        case .shortBreak: return "Stand up, look away"
        case .longBreak: return "You've earned it"
        case .countdown: return ""
        }
    }
}

private struct CountdownPane: View {
    @AppStorage("countdownMinutes") private var minutes = 10
    private var timers: TimerService { .shared }

    var body: some View {
        let isCountdown = timers.kind == .countdown
        let tint = TimerKind.countdown.tint
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let remaining = isCountdown ? timers.remaining(at: context.date) : Double(minutes * 60)
            PaneLayout(time: Format.clock(remaining),
                       note: !isCountdown ? "Drag the ruler to set"
                           : timers.isRunning ? endsAt(remaining, at: context.date) : "Paused") {
                if isCountdown {
                    Button { withAnimation(Motion.switchModule) { timers.reset() } } label: { Image(systemName: "xmark") }
                        .buttonStyle(IconButtonStyle(size: 32))
                        .accessibilityLabel("Cancel timer")
                        .debugFrame("timers.cancel")
                }
                PlayButton(isRunning: isCountdown && timers.isRunning, tint: tint) {
                    if !isCountdown { timers.start(.countdown, seconds: Double(minutes * 60)) }
                    else if timers.isRunning { timers.pause() }
                    else { timers.resume() }
                }
                .debugFrame("timers.play")
            } ruler: {
                SettableRuler(minutes: $minutes, tint: tint,
                              running: isCountdown ? remaining / 60 : nil)
                    .debugFrame("timers.ruler")
            }
        }
    }
}

private struct StopwatchPane: View {
    private var timers: TimerService { .shared }

    var body: some View {
        let tint = TimerKind.countdown.tint
        HStack(alignment: .bottom, spacing: 18) {
            TimelineView(.animation(minimumInterval: 0.05, paused: !timers.isStopwatchRunning)) { context in
                let elapsed = timers.stopwatchElapsed(at: context.date)
                PaneLayout(time: stopwatchText(elapsed),
                           note: timers.isStopwatchRunning && timers.laps.isEmpty ? "Press the flag for a lap" : "") {
                    if elapsed > 0 {
                        Button { timers.resetStopwatch() } label: { Image(systemName: "arrow.counterclockwise") }
                            .buttonStyle(IconButtonStyle(size: 32))
                            .accessibilityLabel("Reset")
                        Button { timers.lap() } label: { Image(systemName: "flag.fill") }
                            .buttonStyle(IconButtonStyle(size: 32))
                            .disabled(!timers.isStopwatchRunning)
                            .accessibilityLabel("Lap")
                    }
                    PlayButton(isRunning: timers.isStopwatchRunning, tint: tint) { timers.toggleStopwatch() }
                } ruler: {
                    TimeRuler(value: elapsed, last: nil, tint: tint, flags: timers.laps) {
                        $0 < 60 ? "\($0)" : Format.clock(Double($0))
                    }
                    .accessibilityHidden(true)
                }
            }
            if !timers.laps.isEmpty {
                laps.frame(width: 170)
            }
        }
    }

    private var laps: some View {
        let splits = lapDurations
        let fastest = splits.count >= 3 ? splits.min() : nil
        let slowest = splits.count >= 3 ? splits.max() : nil
        return VStack(alignment: .leading, spacing: 6) {
            SectionLabel("Laps")
            NotchScroll {
                VStack(spacing: 4) {
                    ForEach(Array(splits.enumerated()), id: \.offset) { index, split in
                        HStack {
                            Text("Lap \(splits.count - index)")
                                .foregroundStyle(Theme.secondaryInk)
                            Spacer()
                            Text(stopwatchText(split))
                                .foregroundStyle(split == fastest ? Theme.positive
                                                 : split == slowest ? Theme.negative : Theme.ink)
                        }
                        .font(.system(size: 12, weight: .medium).monospacedDigit())
                    }
                }
            }
        }
        .padding(.top, 14)
    }

    /// Each lap's own time. `laps` holds the running total at each press, newest first.
    private var lapDurations: [TimeInterval] {
        let laps = timers.laps
        return laps.indices.map { index in
            laps[index] - (index + 1 < laps.count ? laps[index + 1] : 0)
        }
    }

    private func stopwatchText(_ elapsed: TimeInterval) -> String {
        guard elapsed.isFinite else { return "0:00.00" }
        let hundredths = Int((elapsed * 100).truncatingRemainder(dividingBy: 100))
        return Format.clock(floor(elapsed)) + String(format: ".%02ld", hundredths)
    }
}
