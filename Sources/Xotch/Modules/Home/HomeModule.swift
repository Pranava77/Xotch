import AppKit
import SwiftUI

@MainActor
final class HomeModule: NotchModule {
    let id = "home"
    let title = "Home"
    let symbol = "house"
    /// As wide as the parts it shows: a module hidden in Settings takes its part with it.
    var openSize: CGSize {
        CGSize(width: HomeParts(hidden: AppSettings.hiddenModules).width, height: Layout.openSize.height)
    }
    func expandedView() -> AnyView { AnyView(HomeView()) }
}

/// Which parts Home shows, and how much fits in each.
struct HomeParts: Equatable {
    static let height: CGFloat = 190
    static let gap: CGFloat = 10
    static let clockWidth: CGFloat = 182
    static let dayWidth: CGFloat = 336
    static let liveWidth: CGFloat = 240
    static let sideWidth: CGFloat = 176
    static let eventRow: CGFloat = 34
    static let todoRow: CGFloat = 24

    private let hidden: Set<String>

    init(hidden: String) {
        self.hidden = Set(hidden.split(separator: ",").map(String.init))
    }

    func shows(_ id: String) -> Bool { !hidden.contains(id) }
    var day: Bool { shows("calendar") || shows("todos") }
    var live: Bool { shows("media") || shows("timers") || shows("claude") }
    var side: Bool { switches || shows("favourites") }
    var switches: Bool { shows("controls") || shows("capture") }

    var width: CGFloat {
        var width = 44 + Self.clockWidth
        if day { width += Self.gap * 2 + Self.dayWidth }
        if live { width += Self.gap + Self.liveWidth }
        if side { width += Self.gap + Self.sideWidth }
        return max(Layout.openSize.width, width)
    }

    /// How many meetings and to-dos fit in the day: two meetings come first,
    /// then to-dos, and more meetings if that leaves room.
    func rows(events: Int, todos: Int) -> (events: Int, todos: Int) {
        var room: CGFloat = 150
        if shows("todos") { room -= Self.todoRow }  // The field to add one.
        if shows("todos"), shows("calendar") { room -= 9 }  // The line between them.
        let first = min(events, 2)
        // With no meetings a line says so.
        let used = first > 0 ? CGFloat(first) * Self.eventRow : shows("calendar") ? Self.todoRow : 0
        let todoCount = min(todos, Int((room - used) / Self.todoRow))
        let eventCount = min(events, Int((room - CGFloat(todoCount) * Self.todoRow) / Self.eventRow))
        return (eventCount, todoCount)
    }
}

/// Your day at a glance. From the left: the time and the weather, today's
/// meetings and to-dos, what's live (music, the focus timer, Claude), and
/// switches with your favourite apps.
private struct HomeView: View {
    private var media: MediaService { .shared }
    private var calendar: CalendarService { .shared }
    private var claude: ClaudeLiveService { .shared }
    @AppStorage(SettingsKey.hiddenModules) private var hiddenModules = ""
    @Environment(\.snapshotMode) private var snapshotMode

    var body: some View {
        let parts = HomeParts(hidden: hiddenModules)
        HStack(alignment: .top, spacing: HomeParts.gap) {
            ClockColumn(opensCalendar: parts.shows("calendar"))
                .frame(width: HomeParts.clockWidth, height: HomeParts.height)
                .padding(.trailing, HomeParts.gap)
            if parts.day {
                DayTile(parts: parts)
                    .frame(maxWidth: .infinity)
            }
            if parts.live {
                live(parts)
                    .frame(width: parts.day ? HomeParts.liveWidth : nil)
                    .frame(maxWidth: parts.day ? nil : .infinity)
            }
            if parts.side {
                let both = parts.switches && parts.shows("favourites")
                let height = both ? (HomeParts.height - HomeParts.gap) / 2 : HomeParts.height
                VStack(spacing: HomeParts.gap) {
                    if parts.switches { SwitchesTile(parts: parts, height: height) }
                    if parts.shows("favourites") { FavouritesTile(height: height, rows: both ? 2 : 4) }
                }
                .frame(width: HomeParts.sideWidth)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task { if !snapshotMode { calendar.refresh() } }
    }

    // MARK: What's live

    /// The song while there is one, with the focus timer small below it.
    /// Otherwise the focus timer has the room.
    @ViewBuilder private func live(_ parts: HomeParts) -> some View {
        let playing = parts.shows("media") ? media.nowPlaying : nil
        let hasTop = playing != nil || parts.shows("timers") || parts.shows("media")
        let hasBottom = parts.shows("claude") || (playing != nil && parts.shows("timers"))
        let top = hasBottom ? 116 : HomeParts.height
        let bottom = hasTop ? HomeParts.height - HomeParts.gap - 116 : HomeParts.height
        VStack(spacing: HomeParts.gap) {
            if let playing {
                mediaTile(playing, height: top)
                HStack(spacing: HomeParts.gap) {
                    if parts.shows("timers") { TimerPill(height: bottom) }
                    if parts.shows("claude") { claudeTile(height: bottom, detailed: !parts.shows("timers")) }
                }
            } else {
                if parts.shows("timers") {
                    TimerTile(height: top)
                } else if parts.shows("media") {
                    quietTile(height: top)
                }
                if parts.shows("claude") { claudeTile(height: bottom, detailed: true) }
            }
        }
    }

    private func mediaTile(_ playing: NowPlaying, height: CGFloat) -> some View {
        HomeTile(moduleID: "media", height: height) {
            VStack(spacing: 0) {
                HStack(spacing: 11) {
                    Artwork(image: media.artwork, tint: media.tint, size: 42)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(playing.title)
                            .font(.system(size: 13, weight: .semibold))
                        Text(playing.artist)
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.secondaryInk)
                    }
                    .lineLimit(1)
                    Spacer(minLength: 0)
                }
                Spacer(minLength: 0)
                // Ticks only while the song plays, so a paused track costs nothing.
                TimelineView(.animation(minimumInterval: 1, paused: !playing.isPlaying)) { context in
                    ProgressLine(fraction: playing.duration > 0 ? playing.position(at: context.date) / playing.duration : 0,
                                 tint: Theme.ink)
                }
                Spacer(minLength: 0)
                HStack(spacing: 26) {
                    Button { media.previous() } label: { Image(systemName: "backward.fill") }
                        .accessibilityLabel("Previous")
                    Button { media.togglePlayPause() } label: {
                        Image(systemName: playing.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 18, weight: .semibold))
                            .frame(width: 20)
                    }
                    .accessibilityLabel(playing.isPlaying ? "Pause" : "Play")
                    .debugFrame("home.playpause")
                    Button { media.next() } label: { Image(systemName: "forward.fill") }
                        .accessibilityLabel("Next")
                        .debugFrame("home.next")
                }
                .font(.system(size: 14, weight: .semibold))
                .buttonStyle(.plain)
                .frame(height: 20)
            }
        }
    }

    /// Music's place while nothing plays and the focus timer is hidden.
    private func quietTile(height: CGFloat) -> some View {
        HomeTile(moduleID: "media", height: height) {
            VStack(alignment: .leading, spacing: 0) {
                SectionLabel("Music")
                Spacer(minLength: 0)
                Text("Nothing playing")
                    .font(.system(size: 13, weight: .semibold))
            }
        }
    }

    private func claudeTile(height: CGFloat, detailed: Bool) -> some View {
        let session = claude.sessions.first
        return HomeTile(moduleID: "claude", height: height) {
            let isWaiting = session.map { if case .waiting = $0.state { true } else { false } } ?? false
            HStack(spacing: 9) {
                Image(systemName: "sparkle")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(ClaudeLiveService.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text(session?.stateLabel ?? (detailed ? "Claude Code" : "Claude"))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(isWaiting ? ClaudeLiveService.tint : Theme.ink)
                    if detailed {
                        Text(detail(session))
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.secondaryInk)
                    }
                }
                .lineLimit(1)
                Spacer(minLength: 0)
            }
            .frame(maxHeight: .infinity, alignment: .leading)
        }
        .help(session.map { "Claude Code in \($0.project): \($0.stateLabel.lowercased())" } ?? "Claude Code")
    }

    private func detail(_ session: ClaudeSession?) -> String {
        guard let session else { return claude.hookInstalled ? "No live sessions" : "Usage and streak" }
        return claude.sessions.count > 1 ? "\(session.project), \(claude.sessions.count) sessions" : session.project
    }
}

// MARK: - The time, the weather, the mascot and the mirror

private struct ClockColumn: View {
    /// A hidden calendar can't be opened; the clock is then only a clock.
    let opensCalendar: Bool
    @AppStorage(SettingsKey.homeMascot) private var homeMascot = true
    @AppStorage(SettingsKey.homeMirror) private var homeMirror = true
    @AppStorage(SettingsKey.mascotCharacter) private var mascotCharacter = "fox"
    @State private var looking = false
    @Environment(\.snapshotDate) private var snapshotDate

    var body: some View {
        if looking, homeMirror {
            MirrorTile { withAnimation(Motion.activity) { looking = false } }
                .transition(.opacity)
                // Turned off in Settings while looking: turning it on again mustn't start the camera.
                .onDisappear { looking = false }
        } else {
            let hasCompany = homeMascot || homeMirror
            VStack(alignment: .leading, spacing: 0) {
                if let weather = WeatherService.shared.now {
                    HStack(spacing: 9) {
                        WeatherLabel(weather: weather, size: 12, detailed: true)
                        if let rain = weather.rain {
                            HStack(spacing: 3) {
                                Image(systemName: "umbrella.fill").font(.system(size: 9))
                                Text("\(rain)%").monospacedDigit()
                            }
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .foregroundStyle(Theme.tertiaryInk)
                            .fixedSize()
                            .help("\(rain)% chance of rain today")
                            .accessibilityLabel("\(rain)% chance of rain")
                        }
                    }
                    .frame(height: 16)
                }
                if !hasCompany { Spacer(minLength: 0) }
                clock
                if hasCompany {
                    Spacer(minLength: 0)
                    HStack(alignment: .bottom, spacing: 0) {
                        if homeMascot { mascot }
                        if homeMascot { Spacer(minLength: 0) }
                        if homeMirror { mirrorButton }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .transition(.opacity)
        }
    }

    /// The time as the Mac writes it, without AM or PM. Asking the format to
    /// leave those out also gives the hour a zero in front.
    private func time(_ date: Date) -> String {
        let text = date.formatted(.dateTime.hour().minute().attributed)
        return text.runs
            .filter { $0[AttributeScopes.FoundationAttributes.DateFieldAttribute.self] != .amPM }
            .map { String(text[$0.range].characters) }
            .joined()
            .trimmingCharacters(in: .whitespaces)
    }

    private var clock: some View {
        Button { ScreenManager.shared.show(moduleID: "calendar") } label: {
            TimelineView(.everyMinute) { context in
                let date = snapshotDate ?? context.date
                VStack(alignment: .leading, spacing: 0) {
                    Text(time(date))
                        .font(.system(size: 52, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .minimumScaleFactor(0.6)
                    Text(date, format: .dateTime.weekday(.wide).month(.wide).day())
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.secondaryInk)
                        .minimumScaleFactor(0.8)
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
        .allowsHitTesting(opensCalendar)
        .help(opensCalendar ? "Open the calendar" : "")
        .accessibilityRemoveTraits(opensCalendar ? [] : .isButton)
    }

    /// It watches the pointer, and a click boops it.
    private var mascot: some View {
        let character = MascotCharacter.all.first { $0.id == mascotCharacter } ?? MascotCharacter.all[0]
        return Button { MascotTracker.shared.boop("home") } label: {
            MascotView(anchor: "home", size: 92, character: character)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.leading, -8)
        .help("Boop \(character.name)")
        .debugFrame("home.mascot")
    }

    private var mirrorButton: some View {
        Button { withAnimation(Motion.activity) { looking = true } } label: {
            HStack(spacing: 5) {
                Image(systemName: "person.crop.square")
                    .font(.system(size: 12, weight: .semibold))
                Text("Mirror")
                    .font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(Theme.secondaryInk)
            .padding(.horizontal, 11)
            .frame(height: 28)
            .background(Theme.fill, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help("Look in the mirror")
        .accessibilityLabel("Mirror. Turn the camera on")
        .debugFrame("home.mirror")
    }
}

/// The camera, flipped, in place of the clock. It's here only after a click on
/// Mirror, and goes when you click it, leave Home or close the notch, so the
/// camera light never comes on just from opening the notch.
private struct MirrorTile: View {
    let close: () -> Void
    @Environment(\.snapshotMode) private var snapshotMode
    private var camera: MirrorCamera { .shared }
    private static let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)

    var body: some View {
        Button {
            if camera.state == .denied {
                PrivacyPane.camera.open()
            } else {
                close()
            }
        } label: {
            ZStack {
                if camera.state == .running {
                    // The layer rounds its own corners.
                    MirrorPreview(layer: camera.previewLayer)
                } else {
                    VStack(spacing: 8) {
                        if isBlocked {
                            Image(systemName: "video.slash")
                                .font(.system(size: 28, weight: .light))
                                .foregroundStyle(Theme.secondaryInk)
                        } else {
                            ProgressView().controlSize(.small)
                        }
                        Text(caption)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Theme.tertiaryInk)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 12)
                    }
                    .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.fill, in: Self.shape)
            .contentShape(Self.shape)
            .animation(Motion.activity, value: camera.state)
        }
        .buttonStyle(.plain)
        .overlay(alignment: .topTrailing) {
            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 20, height: 20)
                    .background(Circle().fill(.black.opacity(0.45)))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .padding(8)
            .help("Turn the camera off")
            .accessibilityLabel("Turn the camera off")
            .debugFrame("home.mirror.close")
        }
        .help(camera.state == .denied ? "Open Settings" : "Turn the camera off")
        .accessibilityLabel(camera.state == .denied ? "Allow the camera in Settings" : "Mirror on. Turn the camera off")
        .task {
            guard !snapshotMode else { return }
            await camera.whileVisible()
        }
    }

    private var isBlocked: Bool {
        if case .unavailable = camera.state { return true }
        return camera.state == .denied
    }

    private var caption: String {
        switch camera.state {
        case .denied: "Click to allow the camera in Settings"
        case .unavailable(let message): message
        default: "Starting the camera…"
        }
    }
}

// MARK: - Today

/// The next meetings, what's left to do today, and a field to add to it.
private struct DayTile: View {
    let parts: HomeParts
    @State private var typed = ""
    @FocusState private var focused: Bool
    @Environment(\.snapshotMode) private var snapshotMode
    @Environment(\.snapshotDate) private var snapshotDate
    private var calendar: CalendarService { .shared }
    private var todos: TodoService { .shared }

    var body: some View {
        // Once a minute, so a meeting that ended makes room.
        TimelineView(.everyMinute) { _ in
            let now = snapshotDate ?? Date()
            let events = parts.shows("calendar") ? calendar.events.filter { !$0.isAllDay && $0.end > now } : []
            let list = parts.shows("todos") ? todos.todos(on: TodoService.today) : []
            let rows = parts.rows(events: events.count, todos: list.count)
            VStack(alignment: .leading, spacing: 0) {
                header(meetings: events.filter { Calendar.current.isDate($0.start, inSameDayAs: now) || $0.start < now }.count)
                    .frame(height: 14)
                    .padding(.bottom, 6)
                if parts.shows("calendar") {
                    if events.isEmpty {
                        nothingPlanned
                    } else {
                        ForEach(Array(events.prefix(rows.events).enumerated()), id: \.element.id) { index, event in
                            EventRow(event: event, now: now, isNext: index == 0)
                        }
                    }
                }
                if parts.shows("calendar"), parts.shows("todos") {
                    Rectangle().fill(Theme.hairline)
                        .frame(height: 1)
                        .padding(.vertical, 4)
                }
                if parts.shows("todos") {
                    ForEach(list.prefix(rows.todos)) { todo in
                        TodoRow(todo: todo, height: HomeParts.todoRow)
                            .padding(.horizontal, -6)
                    }
                    addField
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .frame(height: HomeParts.height)
            .background(Theme.fill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .onAppear { if !snapshotMode { todos.rolloverIfNeeded() } }
    }

    private func header(meetings: Int) -> some View {
        HStack(spacing: 10) {
            SectionLabel("Today")
            Spacer(minLength: 0)
            if parts.shows("calendar"), meetings > 0 {
                link(meetings == 1 ? "1 meeting" : "\(meetings) meetings", to: "calendar")
            }
            if parts.shows("todos") {
                let open = todos.openToday
                link(open == 0 ? "Nothing to do" : open == 1 ? "1 to-do" : "\(open) to-dos", to: "todos")
            }
        }
    }

    private func link(_ text: String, to module: String) -> some View {
        Button { ScreenManager.shared.show(moduleID: module) } label: {
            Text(text)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Theme.secondaryInk)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var nothingPlanned: some View {
        Button { ScreenManager.shared.show(moduleID: "calendar") } label: {
            Text(calendar.needsAccess ? "Connect your calendar" : "No meetings this week")
                .font(.system(size: 13, weight: calendar.needsAccess ? .semibold : .regular))
                .foregroundStyle(calendar.needsAccess ? Theme.accent : Theme.secondaryInk)
                .frame(maxWidth: .infinity, minHeight: HomeParts.todoRow, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var addField: some View {
        HStack(spacing: 8) {
            Image(systemName: "plus")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(focused ? Theme.accent : Theme.tertiaryInk)
                .frame(width: 16)
            if snapshotMode {
                Text("Add a to-do")
                    .foregroundStyle(Theme.tertiaryInk)
            } else {
                TextField("Add a to-do", text: $typed)
                    .textFieldStyle(.plain)
                    .focused($focused)
                    .onSubmit {
                        todos.add(typed)
                        typed = ""
                    }
            }
            Spacer(minLength: 0)
        }
        .font(.system(size: 13))
        .frame(height: HomeParts.todoRow)
        .contentShape(Rectangle())
        .onTapGesture { focused = true }
        .debugFrame("home.add")
    }
}

private struct EventRow: View {
    let event: AgendaEvent
    let now: Date
    let isNext: Bool

    var body: some View {
        HStack(spacing: 10) {
            Button { ScreenManager.shared.show(moduleID: "calendar") } label: {
                HStack(spacing: 10) {
                    Capsule().fill(event.calendarColor.color)
                        .frame(width: 3.5, height: 27)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(event.title)
                            .font(.system(size: 13, weight: .semibold))
                        Text(when)
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.secondaryInk)
                    }
                    .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if let url = event.joinURL {
                Button { NSWorkspace.shared.open(url) } label: {
                    Text("Join")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(RGBA(Theme.positive).onColor)
                        .padding(.horizontal, 12)
                        .frame(height: 22)
                        .background(Capsule().fill(Theme.positive))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Join \(event.title)")
            }
        }
        .frame(height: HomeParts.eventRow)
    }

    private var when: String {
        func time(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }
        if event.start <= now { return "Now, until \(time(event.end))" }
        let calendar = Calendar.current
        if calendar.isDate(event.start, inSameDayAs: now) {
            guard isNext else { return time(event.start) }
            return "\(time(event.start)), \(RelativeDateTimeFormatter().localizedString(for: event.start, relativeTo: now))"
        }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(event.start, inSameDayAs: tomorrow) { return "Tomorrow, \(time(event.start))" }
        return "\(event.start.formatted(.dateTime.weekday(.wide))), \(time(event.start))"
    }
}

// MARK: - The focus timer

/// What the timer shows and what its button does, large or small.
@MainActor
private struct TimerFace {
    private var timers: TimerService { .shared }
    var kind: TimerKind { timers.kind ?? timers.nextPomodoro }
    /// A paused stopwatch stays until it's reset, like a paused timer.
    var isStopwatch: Bool { !timers.isActive && (timers.isStopwatchRunning || timers.stopwatchBanked > 0) }
    var isTicking: Bool { isStopwatch ? timers.isStopwatchRunning : timers.isRunning }
    var symbol: String { isStopwatch ? "stopwatch.fill" : kind.symbol }
    var title: String { isStopwatch ? "Stopwatch" : kind.title }
    var tint: Color { isStopwatch ? TimerKind.countdown.tint : kind.tint }
    var idleMinutes: Int { Int(timers.nextMinutes) }
    var isIdle: Bool { !timers.isActive && !isStopwatch }

    func clock(at date: Date) -> String {
        if timers.isActive { return Format.clock(timers.remaining(at: date)) }
        return isStopwatch ? Format.clock(timers.stopwatchElapsed(at: date)) : "\(idleMinutes):00"
    }

    var button: (symbol: String, name: String) {
        if isTicking { return ("pause.fill", "Pause the \(title.lowercased())") }
        return ("play.fill", timers.isActive || isStopwatch ? "Carry on" : "Start \(kind.title.lowercased())")
    }

    func press() {
        if timers.isRunning {
            timers.pause()
        } else if timers.isActive {
            timers.resume()
        } else if isStopwatch {
            timers.toggleStopwatch()
        } else {
            timers.startPomodoro()
        }
    }

    /// Four rounds of focus, then the long break.
    var round: String? {
        kind == .focus && !isStopwatch ? "Session \(timers.focusSessionsDone % 4 + 1) of 4" : nil
    }
}

private struct TimerButton: View {
    let face: TimerFace
    let size: CGFloat

    var body: some View {
        Button { face.press() } label: {
            Image(systemName: face.button.symbol)
                .font(.system(size: size * 0.4, weight: .bold))
                .foregroundStyle(RGBA(face.tint).onColor)
                .frame(width: size, height: size)
                .background(Circle().fill(face.tint))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(face.button.name)
        .accessibilityLabel(face.button.name)
        .debugFrame("home.timer")
    }
}

private struct TimerTile: View {
    let height: CGFloat
    private var timers: TimerService { .shared }

    var body: some View {
        let face = TimerFace()
        HomeTile(moduleID: "timers", height: height) {
            // Ticks only while something is counting; an idle tile stays still.
            TimelineView(.animation(minimumInterval: 1, paused: !face.isTicking)) { context in
                VStack(spacing: 0) {
                    HStack(spacing: 5) {
                        Image(systemName: face.symbol)
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(face.tint)
                        SectionLabel(face.title)
                        Spacer(minLength: 0)
                        if let round = face.round {
                            Text(round)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(Theme.secondaryInk)
                        }
                    }
                    .frame(height: 14)
                    Spacer(minLength: 0)
                    HStack(spacing: 8) {
                        Text(face.clock(at: context.date))
                            .font(.system(size: 36, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(face.isIdle ? Theme.ink : face.tint)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        Spacer(minLength: 0)
                        if timers.isActive {
                            Button { timers.reset() } label: { Image(systemName: "xmark") }
                                .buttonStyle(IconButtonStyle(size: 26))
                                .help("Cancel the \(face.title.lowercased())")
                                .accessibilityLabel("Cancel the \(face.title.lowercased())")
                        }
                        TimerButton(face: face, size: 36)
                    }
                    Spacer(minLength: 0)
                    ProgressLine(fraction: timers.progress(at: context.date), tint: face.tint)
                }
            }
        }
    }
}

private struct TimerPill: View {
    let height: CGFloat

    var body: some View {
        let face = TimerFace()
        HomeTile(moduleID: "timers", height: height) {
            TimelineView(.animation(minimumInterval: 1, paused: !face.isTicking)) { context in
                HStack(spacing: 6) {
                    Text(face.isIdle ? "\(face.idleMinutes) min" : face.clock(at: context.date))
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(face.isIdle ? Theme.ink : face.tint)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Spacer(minLength: 0)
                    TimerButton(face: face, size: 26)
                }
                .frame(maxHeight: .infinity)
            }
        }
        .help(face.title)
    }
}

// MARK: - Switches and favourite apps

/// The microphone, staying awake, the speakers and a screenshot. The label
/// says what the one under the pointer does; with the room of the favourites,
/// each has its name beside it.
private struct SwitchesTile: View {
    let parts: HomeParts
    let height: CGFloat
    @State private var hint: String?
    private var microphones: Microphones { .shared }
    private var awake: StayAwake { .shared }
    private var speakers: Speakers { .shared }

    var body: some View {
        let isTall = height > 120
        let row = isTall ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(spacing: 5))
        VStack(alignment: .leading, spacing: 0) {
            if !isTall {
                SectionLabel(hint ?? "Switches")
                    .lineLimit(1)
                    .frame(height: 14)
                Spacer(minLength: 0)
            }
            row {
                if parts.shows("controls") {
                    RoundSwitch(symbol: microphones.isMuted ? "mic.slash.fill" : "mic.fill",
                                name: !microphones.canMute ? "No microphone" : microphones.isMuted ? "Microphone off" : "Mute microphone",
                                isOn: microphones.isMuted, tint: Theme.negative, hint: $hint) { microphones.toggle() }
                        .disabled(!microphones.canMute)
                        .debugFrame("home.mic")
                    RoundSwitch(symbol: awake.isOn ? "cup.and.saucer.fill" : "cup.and.saucer",
                                name: awake.isOn ? "Staying awake" : "Stay awake",
                                isOn: awake.isOn, tint: Theme.accent, hint: $hint) { awake.toggle() }
                        .debugFrame("home.awake")
                    RoundSwitch(symbol: speakers.current?.symbol ?? "speaker.wave.2.fill",
                                name: speakers.current?.name ?? "Speakers",
                                isOn: false, tint: Theme.accent, hint: $hint) {
                        speakerMenu().popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
                    }
                    .accessibilityHint("Chooses where the sound plays")
                }
                if parts.shows("capture") {
                    RoundSwitch(symbol: "camera.viewfinder", name: "Screenshot",
                                isOn: false, tint: Theme.accent, hint: $hint) { CaptureService.shared.takeScreenshot(.area) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .environment(\.showsSwitchNames, isTall)
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: height, maxHeight: height, alignment: .top)
        .background(Theme.fill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func speakerMenu() -> NSMenu {
        let menu = NSMenu()
        for output in speakers.outputs {
            let item = ClosureMenuItem(output.name) { speakers.use(output) }
            item.state = output.id == speakers.currentID ? .on : .off
            menu.addItem(item)
        }
        if speakers.outputs.isEmpty {
            menu.addItem(NSMenuItem(title: "Nothing to play sound on", action: nil, keyEquivalent: ""))
        }
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem("Volume of Each App…") { ScreenManager.shared.show(moduleID: "controls") })
        return menu
    }
}

private struct ShowsSwitchNames: EnvironmentKey {
    static let defaultValue = false
}

private extension EnvironmentValues {
    var showsSwitchNames: Bool {
        get { self[ShowsSwitchNames.self] }
        set { self[ShowsSwitchNames.self] = newValue }
    }
}

private struct RoundSwitch: View {
    let symbol: String
    let name: String
    let isOn: Bool
    let tint: Color
    @Binding var hint: String?
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.showsSwitchNames) private var showsName

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(isOn ? RGBA(tint).onColor : Theme.ink)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(isOn ? tint : hovering ? Theme.selection : Theme.raisedFill))
                if showsName {
                    Text(name)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                }
            }
            .contentShape(Rectangle())
            .opacity(isEnabled ? 1 : 0.4)
        }
        .buttonStyle(.plain)
        .onHover { inside in
            hovering = inside
            if inside { hint = name } else if hint == name { hint = nil }
        }
        .onChange(of: name) { _, new in if hovering { hint = new } }
        .animation(Motion.press, value: isOn)
        .help(name)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

private struct FavouritesTile: View {
    let height: CGFloat
    let rows: Int
    private var favourites: FavouritesService { .shared }

    var body: some View {
        let items = favourites.items, room = rows * 4
        Group {
            if items.isEmpty {
                empty
            } else {
                let shown = items.count > room ? Array(items.prefix(room - 1)) : items
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(32), spacing: 8), count: 4), alignment: .leading, spacing: 8) {
                    ForEach(shown) { FavouriteIcon(item: $0) }
                    if items.count > room {
                        slot("ellipsis", name: "All favourites") { ScreenManager.shared.show(moduleID: "favourites") }
                    } else if items.count < room {
                        slot("plus", name: "Add a favourite") { favourites.choose() }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .frame(maxHeight: .infinity, alignment: .top)
            }
        }
        .frame(maxWidth: .infinity, minHeight: height, maxHeight: height)
        .background(Theme.fill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var empty: some View {
        Button { favourites.choose() } label: {
            HStack(spacing: 10) {
                Image(systemName: "plus")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.secondaryInk)
                    .frame(width: 32, height: 32)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(Theme.tertiaryInk, style: StrokeStyle(lineWidth: 1.2, dash: [4, 3])))
                Text("Add favourite apps")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.secondaryInk)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func slot(_ symbol: String, name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.secondaryInk)
                .frame(width: 30, height: 30)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Theme.tertiaryInk, style: StrokeStyle(lineWidth: 1.2, dash: [4, 3])))
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel(name)
    }
}

private struct FavouriteIcon: View {
    let item: Favourite
    @State private var icon: NSImage?
    @State private var isMissing = false
    @State private var hovering = false
    @Environment(\.snapshotMode) private var snapshotMode
    private var favourites: FavouritesService { .shared }

    var body: some View {
        Button { favourites.open(item) } label: {
            Group {
                if let icon = snapshotMode ? favourites.icon(of: item) : icon {
                    Image(nsImage: icon).resizable()
                } else if isMissing {
                    Image(systemName: "questionmark.app.dashed")
                        .font(.system(size: 22))
                        .foregroundStyle(Theme.tertiaryInk)
                } else {
                    RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.fill).padding(2)
                }
            }
            .frame(width: 32, height: 32)
            .scaleEffect(hovering ? 1.1 : 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in withAnimation(Motion.press) { hovering = inside } }
        .help("Open \(item.name)")
        .accessibilityLabel("Open \(item.name)")
        .contextMenu { FavouriteMenu(item: item) }
        .task(id: item.id) {
            guard !snapshotMode else { return }
            icon = await favourites.loadIcon(of: item)
            isMissing = icon == nil
        }
    }
}

// MARK: - Shared

private struct ProgressLine: View {
    let fraction: Double
    let tint: Color

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.raisedFill)
                Capsule().fill(tint)
                    .frame(width: geo.size.width * min(max(fraction, 0), 1))
            }
        }
        .frame(height: 4)
    }
}

/// A rounded tile that opens its module when clicked.
private struct HomeTile<Content: View>: View {
    let moduleID: String
    let height: CGFloat
    @ViewBuilder var content: Content

    var body: some View {
        Button { ScreenManager.shared.show(moduleID: moduleID) } label: {
            content
                .padding(12)
                .frame(maxWidth: .infinity, minHeight: height, maxHeight: height, alignment: .topLeading)
                .background(Theme.fill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}
