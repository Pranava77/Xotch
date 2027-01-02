import Foundation

/// One group of files on its way in or out, as it was at one moment.
struct DropTransfer: Identifiable, Equatable, Sendable {
    enum State: Sendable { case waiting, moving, finished, cancelled, failed }

    let id = UUID()
    let isIncoming: Bool
    let label: String
    let total: Int64
    var done: Int64 = 0
    var state: State = .waiting
    /// Why it failed, in words for the person.
    var problem: String?
    /// Where received files ended up.
    var saved: [URL] = []

    init(isIncoming: Bool, files: [DropFile]) {
        self.isIncoming = isIncoming
        total = files.reduce(0) { $0 + $1.size }
        // Everything inside one folder counts as that folder.
        let top = Set(files.map { $0.path.split(separator: "/").first.map(String.init) ?? $0.path })
        label = top.count == 1 ? top.first! : "\(top.count) items"
    }

    var fraction: Double { total == 0 ? 0 : Double(done) / Double(total) }
    var isOver: Bool { state != .waiting && state != .moving }
}

/// Sends and receives files over a connection that is already secure. An actor,
/// so file work and encryption stay off the main thread and nothing is shared.
actor DropSession {
    enum Event: Sendable {
        /// The other side proved who it is and says what it's called.
        case named(String)
        case transfer(DropTransfer)
        /// The person removed this pairing on the other computer.
        case forgotten
        /// What the PC says about being controlled by this Mac.
        case control(DropMessage)
        /// Whether the PC's person wants to share the clipboard.
        case sharesClipboard(Bool)
        /// Text that was copied on the PC.
        case copied(String)
    }

    /// The longest text that is shared, in UTF-16 units, as Windows counts.
    static let clipLimit = 200_000

    private final class Outgoing {
        let id: UInt32
        var transfer: DropTransfer
        var isAccepted = false
        var isDone = false
        /// Set when either side stopped it: "cancelled" or the receiver's reason.
        var stopped: String?
        var waiter: CheckedContinuation<Void, Never>?
        init(id: UInt32, transfer: DropTransfer) { self.id = id; self.transfer = transfer }

        func wake() {
            waiter?.resume()
            waiter = nil
        }
    }

    private final class Incoming {
        let id: UInt32
        var transfer: DropTransfer
        let files: [(parts: [String], size: Int64)]
        let staging: URL
        var index = -1
        var left: Int64 = 0
        var handle: FileHandle?
        init(id: UInt32, transfer: DropTransfer, files: [(parts: [String], size: Int64)], staging: URL) {
            self.id = id
            self.transfer = transfer
            self.files = files
            self.staging = staging
        }
    }

    private struct Stopped: Error {}
    private static let chunk = 128 * 1024

    nonisolated let channel: DropChannel
    nonisolated let events: AsyncStream<Event>
    private let report: AsyncStream<Event>.Continuation
    private let folder: URL
    private let stagingFolder: URL
    private var outgoing: Outgoing?
    private var incoming: Incoming?
    private var isOver = false
    private var lastID: UInt32 = 0
    private var lastShown: [UUID: ContinuousClock.Instant] = [:]

    init(channel: DropChannel, folder: URL, stagingFolder: URL) {
        self.channel = channel
        self.folder = folder
        self.stagingFolder = stagingFolder
        (events, report) = AsyncStream.makeStream()
    }

    /// Handles everything the other side sends until the connection ends.
    func run(myName: String) async {
        do {
            try await channel.send(DropMessage(t: "hello", name: myName))
            while true {
                let (kind, body) = try await channel.receive()
                if kind == DropChannel.data {
                    try received(body)
                } else if kind == DropChannel.message {
                    guard let message = try? JSONDecoder().decode(DropMessage.self, from: body) else {
                        throw DropError.badMessage("not a message")
                    }
                    try handle(message)
                }
                // Other kinds are for later versions.
            }
        } catch {}
        isOver = true
        channel.close()
        outgoing?.wake()
        if let incoming { end(incoming, .failed, "The connection was lost.") }
        // A send that is still running reports its failure first.
        while outgoing != nil { await Task.yield() }
        report.finish()
    }

    func say(sharesClipboard: Bool) async {
        try? await channel.send(DropMessage(t: "clipboard", state: sharesClipboard ? "on" : "off"))
    }

    func share(_ text: String) async {
        try? await channel.send(DropMessage(t: "clip", text: text))
    }

    func forget() async {
        try? await channel.send(DropMessage(t: "forget"))
    }

    // MARK: - Sending

    /// Sends files and folders. Returns when it's over, however it ended. Call
    /// it again only after that.
    func send(_ urls: [URL]) async {
        guard outgoing == nil, !isOver else { return }
        var out: Outgoing?
        do {
            let files = try DropFiles.list(urls)
            guard !files.isEmpty else { throw DropFiles.Problem("That folder is empty.") }
            lastID += 1
            let offer = try JSONEncoder().encode(DropMessage(t: "offer", id: lastID, files: files.map(\.file)))
            guard offer.count < DropFrame.max - 64 else {
                throw DropFiles.Problem("Too many files. Zip the folder and send the zip.")
            }
            let o = Outgoing(id: lastID, transfer: DropTransfer(isIncoming: false, files: files.map(\.file)))
            (out, outgoing) = (o, o)
            show(o.transfer)
            try await channel.send(DropChannel.message, offer)
            while !o.isAccepted { try await wait(o) }
            o.transfer.state = .moving
            try await sendContents(files, o)
            while !o.isDone { try await wait(o) }
            o.transfer.state = .finished
            show(o.transfer)
        } catch {
            var transfer = out?.transfer ?? DropTransfer(isIncoming: false, files: urls.map { DropFile(path: $0.lastPathComponent, size: 0) })
            let lost = isOver || error as? DropError == .disconnected
            if let out, !lost { post(DropMessage(t: "cancel", id: out.id)) }
            if !lost, error is Stopped, out?.stopped == "cancelled" {
                transfer.state = .cancelled
            } else {
                transfer.state = .failed
                transfer.problem = if lost { "The connection was lost." }
                    else if out?.stopped == "space" { "The PC doesn't have enough free space." }
                    else if error is Stopped { "The PC couldn't save it." }
                    else { error.localizedDescription }
            }
            show(transfer)
        }
        outgoing = nil
    }

    private func check(_ o: Outgoing) throws {
        if isOver { throw DropError.disconnected }
        if o.stopped != nil { throw Stopped() }
    }

    private func wait(_ o: Outgoing) async throws {
        try check(o)
        await withCheckedContinuation { o.waiter = $0 }
        try check(o)
    }

    private func sendContents(_ files: [(source: URL, file: DropFile)], _ o: Outgoing) async throws {
        let id = withUnsafeBytes(of: o.id.bigEndian) { Data($0) }
        for (source, file) in files where file.size > 0 {
            let handle = try FileHandle(forReadingFrom: source)
            defer { try? handle.close() }
            var left = file.size
            while left > 0 {
                let bytes = try autoreleasepool { try handle.read(upToCount: Int(min(Int64(Self.chunk), left))) }
                guard let bytes, !bytes.isEmpty else {
                    throw DropFiles.Problem("\(source.lastPathComponent) changed while it was being sent.")
                }
                try await channel.send(DropChannel.data, id + bytes)
                try check(o)
                left -= Int64(bytes.count)
                o.transfer.done += Int64(bytes.count)
                show(o.transfer)
            }
        }
    }

    /// Stops a transfer in either direction. It may still finish if it was almost done.
    func cancel(_ id: UUID) {
        if let incoming, incoming.transfer.id == id {
            // The sender answers with "cancel", and that ends it here.
            post(DropMessage(t: "stop", id: incoming.id, reason: "cancelled"))
        } else if let outgoing, outgoing.transfer.id == id {
            outgoing.stopped = "cancelled"
            outgoing.wake()
        }
    }

    /// The receiving loop must never wait for a send: if both computers did
    /// that at once, neither would read and both would hang.
    private func post(_ message: DropMessage) {
        let channel = channel
        Task { try? await channel.send(message) }
    }

    // MARK: - Receiving

    private func handle(_ message: DropMessage) throws {
        let forOutgoing = outgoing?.id == message.id ? outgoing : nil
        switch message.t {
        case "hello": report.yield(.named(DropHandshake.cleanName(message.name)))
        case "forget": report.yield(.forgotten)
        case "control": report.yield(.control(message))
        case "clipboard": report.yield(.sharesClipboard(message.state == "on"))
        case "clip":
            if let text = message.text, !text.isEmpty, text.utf16.count <= Self.clipLimit { report.yield(.copied(text)) }
        case "offer": try offered(message)
        case "cancel":
            if let incoming, incoming.id == message.id { end(incoming, .cancelled) }
        case "accept":
            forOutgoing?.isAccepted = true
            forOutgoing?.wake()
        case "done":
            if let o = forOutgoing, o.transfer.done == o.transfer.total {
                o.isDone = true
                o.wake()
            }
        case "stop":
            forOutgoing?.stopped = message.reason ?? "failed"
            forOutgoing?.wake()
        default: break
        }
    }

    private func offered(_ message: DropMessage) throws {
        guard let id = message.id, let files = message.files, (1...DropFiles.maxFiles).contains(files.count) else {
            throw DropError.badMessage("offer")
        }
        func refuse(_ reason: String) { post(DropMessage(t: "stop", id: id, reason: reason)) }
        guard incoming == nil else { return refuse("busy") }

        var safe: [(parts: [String], size: Int64)] = []
        var total: Int64 = 0
        for file in files {
            let (sum, overflow) = total.addingReportingOverflow(file.size)
            guard file.size >= 0, !overflow, let parts = DropFiles.safe(file.path) else { return refuse("invalid") }
            total = sum
            safe.append((parts, file.size))
        }
        var transfer = DropTransfer(isIncoming: true, files: safe.map { DropFile(path: $0.parts.joined(separator: "/"), size: $0.size) })
        let staging = stagingFolder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
            transfer.state = .moving
            let new = Incoming(id: id, transfer: transfer, files: safe, staging: staging)
            incoming = new
            // Leave a little, because a full disk causes trouble everywhere.
            let free = try staging.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
            if let free, free - 100_000_000 < total {
                end(new, .failed, "There isn't enough free space.")
                return refuse("space")
            }
            show(transfer)
            post(DropMessage(t: "accept", id: id))
            try advance(new) // there may be nothing but empty files
        } catch {
            if let incoming { fail(incoming, error) } else { refuse("failed") }
        }
    }

    private func received(_ body: Data) throws {
        guard body.count >= 4 else { throw DropError.badMessage("data") }
        let id = body.prefix(4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        // Data for a transfer that was just stopped can still be on its way.
        guard let i = incoming, i.id == id else { return }
        var rest = body.dropFirst(4)
        while !rest.isEmpty {
            guard let handle = i.handle else { throw DropError.badMessage("more data than was offered") }
            let part = rest.prefix(Int(min(Int64(rest.count), i.left)))
            do {
                try handle.write(contentsOf: part)
                rest = rest.dropFirst(part.count)
                i.left -= Int64(part.count)
                i.transfer.done += Int64(part.count)
                if i.left == 0 { try advance(i) }
            } catch {
                return fail(i, error)
            }
        }
        if incoming === i { show(i.transfer) }
    }

    /// Closes the finished file and opens the next one that has contents.
    /// After the last, moves everything into place.
    private func advance(_ i: Incoming) throws {
        let files = FileManager.default
        while true {
            try i.handle?.close()
            i.handle = nil
            i.index += 1
            guard i.index < i.files.count else { break }
            let file = i.files[i.index]
            let url = DropFiles.unused(file.parts.reduce(i.staging) { $0.appendingPathComponent($1) })
            try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard files.createFile(atPath: url.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
            i.handle = try FileHandle(forWritingTo: url)
            i.left = file.size
            if file.size > 0 { return }
        }
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        for item in try files.contentsOfDirectory(at: i.staging, includingPropertiesForKeys: nil) {
            let target = DropFiles.unused(folder.appendingPathComponent(item.lastPathComponent))
            try files.moveItem(at: item, to: target)
            i.transfer.saved.append(target)
        }
        end(i, .finished)
        post(DropMessage(t: "done", id: i.id))
    }

    private func fail(_ i: Incoming, _ error: any Error) {
        end(i, .failed, error.localizedDescription)
        post(DropMessage(t: "stop", id: i.id, reason: "failed"))
    }

    private func end(_ i: Incoming, _ state: DropTransfer.State, _ problem: String? = nil) {
        incoming = nil
        try? i.handle?.close()
        i.handle = nil
        try? FileManager.default.removeItem(at: i.staging)
        i.transfer.state = state
        i.transfer.problem = problem
        show(i.transfer)
    }

    /// Reports a transfer, but progress at most four times a second.
    private func show(_ transfer: DropTransfer) {
        let now = ContinuousClock.now
        if transfer.state == .moving, transfer.done > 0, let last = lastShown[transfer.id], now - last < .milliseconds(250) { return }
        lastShown[transfer.id] = transfer.isOver ? nil : now
        report.yield(.transfer(transfer))
    }
}
