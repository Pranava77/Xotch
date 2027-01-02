import AppKit
import Network
import Observation
import SwiftUI

/// Files to and from a Windows PC that runs WinNotch. The PC finds this Mac
/// with Bonjour and connects; files travel both ways over that connection.
/// Nothing listens until a PC is paired or "Connect a PC" is pressed, so
/// launching Xotch asks for no permission.
@MainActor
@Observable
final class DropService {
    static let shared = DropService()
    static let port: UInt16 = 48620

    enum Pairing: Equatable {
        case none
        /// Waiting for the PC to call.
        case open
        case compare(code: String, name: String)
        case waitingForPC(code: String)
    }

    /// What drop.json holds.
    private struct Saved: Codable {
        var myID = UUID().uuidString
        var peer: DropPeer?
        /// Copied text goes to this PC and comes from it. It belongs to the
        /// pairing, so a new PC starts with it off.
        var shareClipboard: Bool?
    }

    private(set) var pcName: String?
    private(set) var isConnected = false
    private(set) var sharesClipboard = false
    /// What the PC said about sharing its clipboard; nil from a version that doesn't know it.
    private(set) var pcSharesClipboard: Bool?
    /// The transfer to show: the one that has been going the longest.
    private(set) var current: DropTransfer?
    /// How the last transfer went, for a few seconds.
    private(set) var note: String?
    private(set) var pairing: Pairing = .none
    private(set) var pairingProblem: String?
    /// The port in use, for typing the address on the PC. Nil while not listening.
    private(set) var listeningPort: UInt16?

    @ObservationIgnored private var saved: Saved
    @ObservationIgnored private var listener: NWListener?
    @ObservationIgnored private var session: DropSession?
    @ObservationIgnored private var attempt: DropPairing?
    @ObservationIgnored private var pairingLimit: Task<Void, Never>?
    @ObservationIgnored private var restart: Task<Void, Never>?
    @ObservationIgnored private var noteTask: Task<Void, Never>?
    @ObservationIgnored private var queue: [[URL]] = []
    @ObservationIgnored private var sender: Task<Void, Never>?
    @ObservationIgnored private var handshakes = 0
    @ObservationIgnored private var awake: (any NSObjectProtocol)?
    @ObservationIgnored private var iConfirmed = false
    @ObservationIgnored private var theyConfirmed = false

    private static let staging = Storage.directory.appendingPathComponent("Incoming", isDirectory: true)
    /// Where received files go.
    static var folder: URL {
        #if DEBUG
        if let path = ProcessInfo.processInfo.environment["XOTCH_DOWNLOADS"] { return URL(fileURLWithPath: path) }
        #endif
        return FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
    }

    private init() {
        saved = Storage.load(Saved.self, from: "drop.json") ?? Saved()
        pcName = saved.peer?.name
        sharesClipboard = saved.peer != nil && saved.shareClipboard == true
    }

    static var macName: String { Host.current().localizedName ?? "Mac" }

    func start() {
        try? FileManager.default.removeItem(at: Self.staging)
        listenIfNeeded()
        ClipboardService.shared.sharingChanged()
    }

    // MARK: - Listening

    private var shouldListen: Bool { saved.peer != nil || pairing != .none }

    private func listenIfNeeded(anyPort: Bool = false) {
        guard shouldListen else {
            listener?.cancel()
            listener = nil
            listeningPort = nil
            return
        }
        guard listener == nil else { return }
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        // macOS checks quiet connections itself, so a PC that went to sleep is
        // noticed without waking Xotch.
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 30
        tcp.keepaliveInterval = 5
        tcp.keepaliveCount = 4
        let parameters = NWParameters(tls: nil, tcp: tcp)
        parameters.allowLocalEndpointReuse = true
        guard let port = NWEndpoint.Port(rawValue: anyPort ? 0 : Self.port),
              let new = try? NWListener(using: parameters, on: port) else { return }
        new.service = NWListener.Service(name: Self.macName, type: "_notchdrop._tcp", txtRecord: NWTXTRecord(["id": saved.myID]))
        new.newConnectionHandler = { connection in
            Task { @MainActor in DropService.shared.answer(connection) }
        }
        new.stateUpdateHandler = { [weak new] state in
            Task { @MainActor in
                guard let new else { return }
                DropService.shared.listenerChanged(new, state, anyPort: anyPort)
            }
        }
        listener = new
        new.start(queue: .global(qos: .userInitiated))
    }

    private func listenerChanged(_ changed: NWListener, _ state: NWListener.State, anyPort: Bool) {
        guard changed === listener else { return }
        switch state {
        case .ready:
            listeningPort = changed.port?.rawValue
        case .failed(let error):
            changed.cancel()
            listener = nil
            listeningPort = nil
            if case .posix(.EADDRINUSE) = error, !anyPort { return listenIfNeeded(anyPort: true) }
            // The network service restarted, or something as rare. Try again soon.
            restart?.cancel()
            restart = Task { [weak self] in
                try? await Task.sleep(for: .seconds(10))
                if !Task.isCancelled { self?.listenIfNeeded() }
            }
        default: break
        }
    }

    private func answer(_ connection: NWConnection) {
        // Anyone on the network can call. Keep strangers few and brief.
        guard handshakes < 8 else { return connection.cancel() }
        handshakes += 1
        connection.start(queue: .global(qos: .userInitiated))
        let limit = Task {
            try? await Task.sleep(for: .seconds(10))
            if !Task.isCancelled { connection.cancel() }
        }
        Task {
            let answer = try? await DropHandshake.accept(connection, myID: saved.myID, myName: Self.macName,
                                                         peer: saved.peer, isPairing: pairing == .open)
            limit.cancel()
            handshakes -= 1
            switch answer {
            case .session(let channel): await run(channel)
            case .pairing(let new): await compare(new)
            case .refused, nil: connection.cancel()
            }
        }
    }

    // MARK: - The session

    private func run(_ channel: DropChannel) async {
        let new = DropSession(channel: channel, folder: Self.folder, stagingFolder: Self.staging)
        let running = Task { await new.run(myName: Self.macName) }
        // Only the paired PC can say hello. Until then this could be anyone.
        let limit = Task {
            try? await Task.sleep(for: .seconds(10))
            if !Task.isCancelled { channel.close() }
        }
        for await event in new.events {
            switch event {
            case .named(let name):
                limit.cancel()
                guard let peer = saved.peer else { channel.close(); continue }
                if session !== new {
                    // An older one is left over from before the PC slept.
                    session?.channel.close()
                    session = new
                    pcSharesClipboard = nil
                    PCControl.shared.connected(channel)
                    await new.say(sharesClipboard: sharesClipboard)
                }
                isConnected = true
                if peer.name != name {
                    saved.peer?.name = name
                    save()
                }
                pcName = name
            case .transfer(let transfer):
                show(transfer)
            case .forgotten:
                if session === new { remove() }
            case .control(let message):
                if session === new { PCControl.shared.received(message) }
            case .sharesClipboard(let on):
                if session === new { pcSharesClipboard = on }
            case .copied(let text):
                if session === new, sharesClipboard { ClipboardService.shared.receive(text) }
            }
        }
        limit.cancel()
        await running.value
        if session === new {
            session = nil
            isConnected = false
            pcSharesClipboard = nil
            PCControl.shared.disconnected()
        }
    }

    // MARK: - The clipboard

    /// Turns sharing copied text with the PC on or off, and tells the PC.
    func setSharesClipboard(_ on: Bool) {
        guard saved.peer != nil, on != sharesClipboard else { return }
        sharesClipboard = on
        saved.shareClipboard = on
        save()
        ClipboardService.shared.sharingChanged()
        guard let session else { return }
        Task { await session.say(sharesClipboard: on) }
    }

    /// Text was copied on this Mac.
    func share(_ text: String) {
        guard sharesClipboard, pcSharesClipboard == true, let session, text.utf16.count <= DropSession.clipLimit else { return }
        Task { await session.share(text) }
    }

    /// Sends files and folders, after any that are already being sent.
    func send(_ urls: [URL]) {
        guard isConnected, !urls.isEmpty else { return }
        queue.append(urls)
        guard sender == nil else { return }
        sender = Task {
            while !queue.isEmpty {
                let next = queue.removeFirst()
                guard let session else { queue = []; break }
                await session.send(next)
            }
            sender = nil
        }
    }

    func cancel() {
        guard let current, let session else { return }
        Task { await session.cancel(current.id) }
    }

    private func show(_ transfer: DropTransfer) {
        let symbol = transfer.isIncoming ? "arrow.down" : "arrow.up"
        guard transfer.isOver else {
            // While files go both ways, keep showing the one that was there first.
            if current == nil || current?.id == transfer.id { current = transfer }
            guard let current else { return }
            let label = current.state == .waiting ? "…" : "\(Int(current.fraction * 100))%"
            ActivityCenter.shared.setOngoing(
                LiveActivity(moduleID: "shelf", symbol: current.isIncoming ? "arrow.down" : "arrow.up", content: .text(label),
                             tint: .cyan, progress: .fraction(current.fraction)),
                for: "shelf")
            // Don't let the Mac fall asleep halfway.
            if awake == nil {
                awake = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Files are on their way")
            }
            return
        }

        if current == nil || current?.id == transfer.id {
            current = nil
            ActivityCenter.shared.setOngoing(nil, for: "shelf")
            if let awake { ProcessInfo.processInfo.endActivity(awake) }
            awake = nil
        }
        let name = pcName ?? "the PC"
        switch transfer.state {
        case .finished where transfer.isIncoming:
            ShelfService.shared.add(transfer.saved, quietly: true)
            say("\(transfer.label) is in Downloads")
            banner(symbol, "From \(name)", Theme.positive)
        case .finished:
            say("Sent \(transfer.label) to \(name)")
            banner(symbol, "Sent", Theme.positive)
        case .failed:
            say(transfer.problem ?? "Something went wrong.")
            banner("exclamationmark.triangle.fill", transfer.isIncoming ? "Not received" : "Not sent", .orange)
        default:
            say("Cancelled")
        }
    }

    private func banner(_ symbol: String, _ text: String, _ tint: Color) {
        ActivityCenter.shared.post(LiveActivity(moduleID: "shelf", symbol: symbol, content: .text(text), tint: tint, duration: .seconds(3)))
    }

    private func say(_ text: String) {
        note = text
        noteTask?.cancel()
        noteTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled { self?.note = nil }
        }
    }

    // MARK: - Pairing

    /// Lets a PC pair for the next few minutes.
    func openPairing() {
        endPairing()
        pairing = .open
        listenIfNeeded()
        pairingLimit = Task { [weak self] in
            try? await Task.sleep(for: .seconds(300))
            if !Task.isCancelled { self?.endPairing(problem: "No PC connected. Try again.") }
        }
    }

    func cancelPairing() {
        if let attempt {
            Task {
                try? await attempt.channel.send(DropMessage(t: "no"))
                attempt.channel.close()
            }
        }
        endPairing()
    }

    func confirmPairing() {
        guard case .compare(let code, _) = pairing, let attempt else { return }
        pairing = .waitingForPC(code: code)
        Task {
            do { try await attempt.channel.send(DropMessage(t: "confirm")) } catch { return }
            iConfirmed = true
            finishPairing(attempt)
        }
    }

    private func compare(_ new: DropPairing) async {
        guard pairing == .open else { return new.channel.close() }
        attempt = new
        (iConfirmed, theyConfirmed) = (false, false)
        pairing = .compare(code: "\(new.code.prefix(3)) \(new.code.suffix(3))", name: new.peer.name)
        let answer = try? await new.channel.receive()
        guard attempt?.channel === new.channel else { return }
        let message = answer.flatMap { try? JSONDecoder().decode(DropMessage.self, from: $0.body) }
        guard message?.t == "confirm" else {
            new.channel.close()
            return endPairing(problem: answer == nil ? "The PC closed the connection. Try again." : "It was cancelled on the PC.")
        }
        theyConfirmed = true
        finishPairing(new)
    }

    private func finishPairing(_ done: DropPairing) {
        guard iConfirmed, theyConfirmed, attempt?.channel === done.channel else { return }
        session?.channel.close()
        // The same PC pairing again keeps its choice.
        if saved.peer?.id != done.peer.id { stopSharingClipboard() }
        saved.peer = done.peer
        pcName = done.peer.name
        save()
        endPairing()
        // The PC closes this connection and starts a session. Clean up after it.
        Task {
            try? await Task.sleep(for: .seconds(3))
            done.channel.close()
        }
    }

    private func endPairing(problem: String? = nil) {
        pairingLimit?.cancel()
        attempt = nil
        pairing = .none
        pairingProblem = problem
        listenIfNeeded()
    }

    /// Forgets the PC, and tells it so when it's connected.
    func forget() {
        guard let session else { return remove() }
        Task {
            await session.forget()
            remove()
        }
    }

    private func stopSharingClipboard() {
        sharesClipboard = false
        saved.shareClipboard = nil
        ClipboardService.shared.sharingChanged()
    }

    private func remove() {
        stopSharingClipboard()
        pcSharesClipboard = nil
        saved.peer = nil
        pcName = nil
        isConnected = false
        save()
        session?.channel.close()
        session = nil
        PCControl.shared.disconnected()
        listenIfNeeded()
    }

    /// The key is in a file only this account can read, not the Keychain:
    /// an ad hoc signed app would ask for the Keychain password after every
    /// update, at launch. The key lets someone on the same network put files
    /// in Downloads. It doesn't let them control the PC: for that they would
    /// have to take this Mac's place on the network as well, and the PC's
    /// owner must have allowed it.
    private func save() {
        Storage.save(saved, to: "drop.json")
        try? FileManager.default.setAttributes([.posixPermissions: 0o600],
                                               ofItemAtPath: Storage.directory.appendingPathComponent("drop.json").path)
    }

    /// This Mac's addresses on the network, for typing on the PC.
    static var addresses: [String] {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return [] }
        defer { freeifaddrs(list) }
        var result: [String] = []
        for item in sequence(first: list, next: { $0?.pointee.ifa_next }) {
            guard let entry = item?.pointee, let address = entry.ifa_addr, address.pointee.sa_family == UInt8(AF_INET),
                  String(cString: entry.ifa_name).hasPrefix("en") else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let text = String(decoding: host.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
            if !text.hasPrefix("169.254.") { result.append(text) }
        }
        return result
    }

    #if DEBUG
    var debugStatus: String {
        "drop: pc=\(pcName ?? "-") connected=\(isConnected) port=\(listeningPort.map(String.init) ?? "-") pairing=\(pairing) current=\(current?.label ?? "-") note=\(note ?? "-") clipboard=\(sharesClipboard)/\(pcSharesClipboard.map(String.init) ?? "-")"
    }

    /// For snapshots: a made-up PC, and a transfer when there's one to show.
    func withSample(transfer: Bool, _ body: () -> Void) {
        let before = (pcName, isConnected, current, note)
        (pcName, isConnected, note) = ("Desk PC", true, nil)
        current = nil
        if transfer {
            var sample = DropTransfer(isIncoming: false, files: [DropFile(path: "Launch film.mov", size: 480_000_000)])
            (sample.done, sample.state) = (200_000_000, .moving)
            current = sample
        }
        body()
        (pcName, isConnected, current, note) = before
    }
    #endif
}
