import Foundation
import Network

/// A small web page for the phone that scanned the code, which sends files to
/// this Mac over the local network. It only exists while it's wanted. The
/// address holds a random key, and without it the server says nothing but "not
/// found". It can receive and nothing else: there is no way to list, read or
/// overwrite anything on this Mac.
actor PhoneServer {
    enum Event: Sendable {
        /// Ready to be called on this port.
        case listening(UInt16)
        case failed
        /// The phone opened the page.
        case opened
        case transfer(DropTransfer)
    }

    static let port: UInt16 = 48621
    private static let maxHead = 16 * 1024
    private static let maxConnections = 16

    nonisolated let key: String
    nonisolated let events: AsyncStream<Event>
    private let report: AsyncStream<Event>.Continuation
    private let computer: String
    private let folder: URL
    private let stagingFolder: URL
    private var listener: NWListener?
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    /// One file is saved at a time; the rest wait here.
    private var isSaving = false
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var receiving: NWConnection?
    private var wasCancelled = false
    private var isStopped = false

    init(computer: String, folder: URL, stagingFolder: URL) {
        self.computer = computer
        self.folder = folder
        self.stagingFolder = stagingFolder
        // SystemRandomNumberGenerator is macOS's secure random source.
        key = (0..<16).map { _ in String(format: "%02x", UInt8.random(in: .min ... .max)) }.joined()
        (events, report) = AsyncStream.makeStream()
    }

    func start(anyPort: Bool = false) {
        guard !isStopped else { return }
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        guard let port = NWEndpoint.Port(rawValue: anyPort ? 0 : Self.port),
              let new = try? NWListener(using: parameters, on: port) else {
            report.yield(.failed)
            return
        }
        new.newConnectionHandler = { [weak self] connection in
            Task { await self?.answer(connection) }
        }
        new.stateUpdateHandler = { [weak self, weak new] state in
            Task {
                guard let self, let new else { return }
                await self.changed(new, state, anyPort: anyPort)
            }
        }
        listener = new
        new.start(queue: .global(qos: .userInitiated))
    }

    func stop() {
        isStopped = true
        listener?.cancel()
        listener = nil
        connections.values.forEach { $0.cancel() }
        report.finish()
    }

    /// Stops the file that is arriving.
    func cancel() {
        wasCancelled = true
        receiving?.cancel()
    }

    private func changed(_ changed: NWListener, _ state: NWListener.State, anyPort: Bool) {
        guard changed === listener else { return }
        switch state {
        case .ready:
            if let port = changed.port?.rawValue { report.yield(.listening(port)) }
        case .failed:
            changed.cancel()
            listener = nil
            // Another program has the port.
            if anyPort { report.yield(.failed) } else { start(anyPort: true) }
        default: break
        }
    }

    // MARK: - A request

    private func answer(_ connection: NWConnection) async {
        guard !isStopped, connections.count < Self.maxConnections else { return connection.cancel() }
        connections[ObjectIdentifier(connection)] = connection
        connection.start(queue: .global(qos: .userInitiated))
        await talk(connection)
        connections[ObjectIdentifier(connection)] = nil
        connection.cancel()
    }

    private func talk(_ connection: NWConnection) async {
        let limit = Self.closes(connection, after: 10)
        defer { limit.cancel() }
        var data = Data()
        let separator = Data("\r\n\r\n".utf8)
        var end: Range<Data.Index>?
        while end == nil {
            guard data.count < Self.maxHead else { return await say("431 Request Header Fields Too Large", on: connection) }
            guard let more = await Self.read(from: connection, max: Self.maxHead) else { return }
            data.append(more)
            end = data.range(of: separator)
        }
        guard let end else { return }
        limit.cancel()

        let lines = String(decoding: data[..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        let first = lines[0].split(separator: " ", omittingEmptySubsequences: false)
        guard first.count == 3 else { return await say("400 Bad Request", on: connection) }
        let target = first[1].split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        let parts = target[0].split(separator: "/").map(String.init)
        guard let asked = parts.first, Self.isSame(asked, key) else { return await say("404 Not Found", on: connection) }

        if first[0] == "GET", parts.count == 1 {
            await say("200 OK", PhonePage.html(computer: computer, key: key), type: "text/html; charset=utf-8", on: connection)
            report.yield(.opened)
        } else if first[0] == "POST", parts.count == 2, parts[1] == "file", target.count == 2 {
            let length = lines.dropFirst().first { $0.lowercased().hasPrefix("content-length:") }?
                .dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces)
            guard let size = length.flatMap({ Int64($0) }), size >= 0 else { return await say("411 Length Required", on: connection) }
            let name = target[1].split(separator: "&").first { $0.hasPrefix("name=") }?.dropFirst("name=".count) ?? ""
            await receive(name.removingPercentEncoding ?? "", size: size, start: data[end.upperBound...], on: connection)
        } else {
            await say("404 Not Found", on: connection)
        }
    }

    private func receive(_ asked: String, size: Int64, start: Data, on connection: NWConnection) async {
        // A slash in a name would be a folder, and a phone only sends single files.
        let flat = asked.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "\\", with: "_")
        guard let name = DropFiles.safe(flat)?.first else { return await say("400 Bad Request", on: connection) }

        if isSaving {
            await withCheckedContinuation { waiting.append($0) }
        } else {
            isSaving = true
        }
        defer {
            // The next one takes the turn over, so it stays taken.
            if waiting.isEmpty { isSaving = false } else { waiting.removeFirst().resume() }
        }
        guard !isStopped else { return }

        receiving = connection
        wasCancelled = false
        var transfer = DropTransfer(isIncoming: true, files: [DropFile(path: name, size: size)])
        let staging = stagingFolder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        var answer = "500 Internal Server Error"
        do {
            let files = FileManager.default
            try files.createDirectory(at: staging, withIntermediateDirectories: true)
            let free = try staging.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
            if let free, free - 100_000_000 < size {
                answer = "507 Insufficient Storage"
                throw DropFiles.Problem("There isn't enough free space.")
            }
            transfer.state = .moving
            report.yield(.transfer(transfer))

            let part = staging.appendingPathComponent(name)
            guard files.createFile(atPath: part.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
            let handle = try FileHandle(forWritingTo: part)
            defer { try? handle.close() }
            let early = start.prefix(Int(min(Int64(start.count), size)))
            try handle.write(contentsOf: early)
            transfer.done = Int64(early.count)
            var shown = ContinuousClock.now
            while transfer.done < size {
                // A phone that went quiet doesn't keep the others waiting.
                let quiet = Self.closes(connection, after: 30)
                let bytes = await Self.read(from: connection, max: Int(min(256 * 1024, size - transfer.done)))
                quiet.cancel()
                guard let bytes else { throw DropFiles.Problem("The phone stopped sending.") }
                try handle.write(contentsOf: bytes)
                transfer.done += Int64(bytes.count)
                if ContinuousClock.now - shown > .milliseconds(250) {
                    shown = .now
                    report.yield(.transfer(transfer))
                }
            }
            try handle.close()
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            let to = DropFiles.unused(folder.appendingPathComponent(name))
            try files.moveItem(at: part, to: to)
            transfer.saved = [to]
            transfer.state = .finished
            answer = "200 OK"
        } catch {
            transfer.state = wasCancelled ? .cancelled : .failed
            transfer.problem = wasCancelled ? nil : error.localizedDescription
        }
        try? FileManager.default.removeItem(at: staging)
        receiving = nil
        report.yield(.transfer(transfer))
        await say(answer, on: connection)
    }

    private func say(_ status: String, _ body: String = "", type: String = "text/plain", on connection: NWConnection) async {
        let bytes = Data(body.utf8)
        let head = "HTTP/1.1 \(status)\r\nContent-Type: \(type)\r\nContent-Length: \(bytes.count)\r\nConnection: close\r\nCache-Control: no-store\r\n"
            + "Referrer-Policy: no-referrer\r\nX-Content-Type-Options: nosniff\r\nX-Frame-Options: DENY\r\n\r\n"
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            connection.send(content: Data(head.utf8) + bytes, contentContext: .finalMessage, isComplete: true,
                            completion: .contentProcessed { _ in done.resume() })
        }
        // Cancelling at once could cut the answer off; the phone closes when it has it.
        let limit = Self.closes(connection, after: 2)
        while await Self.read(from: connection, max: 4096) != nil {}
        limit.cancel()
    }

    // MARK: - Helpers

    private static func closes(_ connection: NWConnection, after seconds: Int) -> Task<Void, Never> {
        Task.detached {
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled { connection.cancel() }
        }
    }

    /// What arrived, or nil once the connection is over.
    private static func read(from connection: NWConnection, max: Int) async -> Data? {
        await withCheckedContinuation { done in
            connection.receive(minimumIncompleteLength: 1, maximumLength: max) { data, _, _, _ in
                done.resume(returning: data.flatMap { $0.isEmpty ? nil : $0 })
            }
        }
    }

    /// Takes as long for a wrong key as for a right one, so the time it takes tells nothing.
    private static func isSame(_ one: String, _ other: String) -> Bool {
        let (a, b) = (Array(one.utf8), Array(other.utf8))
        guard a.count == b.count else { return false }
        return zip(a, b).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }
}
