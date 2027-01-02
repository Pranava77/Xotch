import CryptoKit
import Foundation
import Network

// Sends files to and from WinNotch on a Windows PC. The format is described in
// WinNotch's src/WinNotch.Core/Drop/PROTOCOL.md; change both apps together.

enum DropError: Error, Equatable {
    /// The other computer said something this version doesn't accept.
    case badMessage(String)
    case disconnected
}

/// The other computer. `key` is the 32 bytes both saved when they were paired.
struct DropPeer: Codable, Equatable, Sendable {
    var id: String
    var name: String
    var key: Data
}

/// Every field a handshake frame can have. Byte strings travel as base64.
struct DropHello: Codable {
    var v: Int?
    var mode: String?
    var id: String?
    var name: String?
    var commit: Data?
    var pk: Data?
    var n: Data?
    var error: String?
}

struct DropFile: Codable, Equatable, Sendable {
    var path: String
    var size: Int64
}

/// Every field a message can have.
struct DropMessage: Codable, Sendable {
    var t: String
    var id: UInt32?
    var name: String?
    var files: [DropFile]?
    var reason: String?
    /// What a "control" message says; see `PCControl`.
    var state: String?
    var at: Double?
    /// Copied text, in a "clip" message.
    var text: String?
}

/// Length-prefixed frames on a connection.
enum DropFrame {
    static let max = 4 * 1024 * 1024
    static let handshakeMax = 4096

    static func send(_ body: Data, on connection: NWConnection) async throws {
        var frame = Data(capacity: body.count + 4)
        withUnsafeBytes(of: UInt32(body.count).bigEndian) { frame.append(contentsOf: $0) }
        frame.append(body)
        try await write(frame, on: connection)
    }

    /// Waits until the network has taken the bytes, so a fast disk can't fill the memory.
    static func write(_ frame: Data, on connection: NWConnection) async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, any Error>) in
            connection.send(content: frame, completion: .contentProcessed { error in
                if error == nil { done.resume() } else { done.resume(throwing: DropError.disconnected) }
            })
        }
    }

    static func receive(max: Int, on connection: NWConnection) async throws -> Data {
        let head = try await read(4, on: connection)
        let length = head.reduce(0) { $0 << 8 | Int($1) }
        guard length > 0, length <= max else { throw DropError.badMessage("frame length") }
        return try await read(length, on: connection)
    }

    private static func read(_ count: Int, on connection: NWConnection) async throws -> Data {
        try await withCheckedThrowingContinuation { done in
            connection.receive(minimumIncompleteLength: count, maximumLength: count) { data, _, _, _ in
                if let data, data.count == count {
                    done.resume(returning: data)
                } else {
                    done.resume(throwing: DropError.disconnected)
                }
            }
        }
    }
}

/// An encrypted connection. Sends from different tasks may interleave whole
/// frames; only one task may receive.
actor DropChannel {
    static let message: UInt8 = 1
    static let data: UInt8 = 2
    static let input: UInt8 = 3

    private nonisolated let connection: NWConnection
    private let sendKey: SymmetricKey
    private let receiveKey: SymmetricKey
    private var sent: UInt64 = 0
    private var received: UInt64 = 0

    init(connection: NWConnection, sendKey: SymmetricKey, receiveKey: SymmetricKey) {
        self.connection = connection
        self.sendKey = sendKey
        self.receiveKey = receiveKey
    }

    func send(_ kind: UInt8, _ body: Data) async throws {
        var plain = Data(capacity: body.count + 1)
        plain.append(kind)
        plain.append(body)
        let box = try AES.GCM.seal(plain, using: sendKey, nonce: Self.nonce(sent))
        sent += 1
        // No suspension between counting and handing the frame to the
        // connection, which keeps the order, so the counters stay in step.
        try await DropFrame.send(box.ciphertext + box.tag, on: connection)
    }

    func send(_ message: DropMessage) async throws {
        try await send(Self.message, JSONEncoder().encode(message))
    }

    func receive() async throws -> (kind: UInt8, body: Data) {
        let frame = try await DropFrame.receive(max: DropFrame.max, on: connection)
        guard frame.count > 16 else { throw DropError.badMessage("frame too short") }
        let box = try AES.GCM.SealedBox(nonce: Self.nonce(received), ciphertext: frame.dropLast(16), tag: frame.suffix(16))
        received += 1
        let plain = try AES.GCM.open(box, using: receiveKey)
        return (plain[plain.startIndex], plain.dropFirst())
    }

    nonisolated func close() {
        connection.cancel()
    }

    private static func nonce(_ counter: UInt64) throws -> AES.GCM.Nonce {
        var bytes = Data(count: 4)
        withUnsafeBytes(of: counter.bigEndian) { bytes.append(contentsOf: $0) }
        return try AES.GCM.Nonce(data: bytes)
    }
}

/// Both screens show `code`. The pairing counts once both people said it matches.
struct DropPairing: Sendable {
    let peer: DropPeer
    let code: String
    let channel: DropChannel
}

/// The Mac's side of connecting: the PC always calls, the Mac answers.
enum DropHandshake {
    enum Answer: Sendable {
        case session(DropChannel)
        case pairing(DropPairing)
        case refused
    }

    static func accept(_ connection: NWConnection, myID: String, myName: String,
                       peer: DropPeer?, isPairing: Bool) async throws -> Answer {
        let key = P256.KeyAgreement.PrivateKey()
        let nonce = Data((0..<32).map { _ in UInt8.random(in: .min ... .max) })
        var transcript = SHA256()

        func say(_ hello: DropHello) async throws {
            let frame = try JSONEncoder().encode(hello)
            transcript.update(data: frame)
            try await DropFrame.send(frame, on: connection)
        }
        func hear() async throws -> DropHello {
            let frame = try await DropFrame.receive(max: DropFrame.handshakeMax, on: connection)
            transcript.update(data: frame)
            guard let hello = try? JSONDecoder().decode(DropHello.self, from: frame) else {
                throw DropError.badMessage("not a handshake")
            }
            return hello
        }
        /// Checks that the point is on the curve.
        func shared(with hello: DropHello) throws -> Data {
            guard let pk = hello.pk, pk.count == 65, hello.n?.count == 32 else { throw DropError.badMessage("key") }
            let secret = try key.sharedSecretFromKeyAgreement(with: P256.KeyAgreement.PublicKey(x963Representation: pk))
            return secret.withUnsafeBytes { Data($0) }
        }

        let first = try await hear()
        if first.mode == "session" {
            guard let peer, peer.id == first.id else {
                try await say(DropHello(error: "unpaired"))
                return .refused
            }
            let secret = try shared(with: first)
            try await say(DropHello(pk: key.publicKey.x963Representation, n: nonce))
            let keys = sessionKeys(shared: secret, pairingKey: peer.key, transcript: Data(transcript.finalize()))
            return .session(DropChannel(connection: connection, sendKey: SymmetricKey(data: keys.mac),
                                        receiveKey: SymmetricKey(data: keys.pc)))
        }

        guard isPairing, first.mode == "pair", let id = first.id, (1...64).contains(id.count) else {
            try await say(DropHello(error: "not-pairing"))
            return .refused
        }
        try await say(DropHello(id: myID, name: myName, pk: key.publicKey.x963Representation, n: nonce))
        let second = try await hear()
        let secret = try shared(with: second)
        // The PC promised these before it saw our key, so nobody in the middle
        // can pick keys that make the codes agree.
        guard let pk = second.pk, let n = second.n, Data(SHA256.hash(data: pk + n)) == first.commit else {
            throw DropError.badMessage("the keys changed")
        }
        let keys = pairingKeys(shared: secret, transcript: Data(transcript.finalize()))
        let channel = DropChannel(connection: connection, sendKey: SymmetricKey(data: keys.mac),
                                  receiveKey: SymmetricKey(data: keys.pc))
        return .pairing(DropPairing(peer: DropPeer(id: id, name: cleanName(first.name), key: keys.key),
                                    code: keys.code, channel: channel))
    }

    static func sessionKeys(shared: Data, pairingKey: Data, transcript: Data) -> (pc: Data, mac: Data) {
        let bytes = derive(shared + pairingKey, transcript, "notch-drop session", 64)
        return (Data(bytes[0..<32]), Data(bytes[32..<64]))
    }

    static func pairingKeys(shared: Data, transcript: Data) -> (key: Data, pc: Data, mac: Data, code: String) {
        let bytes = derive(shared, transcript, "notch-drop pair", 100)
        let number = bytes[96..<100].reduce(UInt32(0)) { $0 << 8 | UInt32($1) } % 1_000_000
        return (Data(bytes[0..<32]), Data(bytes[32..<64]), Data(bytes[64..<96]), String(format: "%06u", number))
    }

    private static func derive(_ secret: Data, _ salt: Data, _ info: String, _ count: Int) -> [UInt8] {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: secret), salt: salt,
                               info: Data(info.utf8), outputByteCount: count)
            .withUnsafeBytes { [UInt8]($0) }
    }

    /// A name from the network, made safe to show: one short line without
    /// control or direction characters.
    static func cleanName(_ name: String?) -> String {
        let scalars = (name ?? "").unicodeScalars.filter {
            ![.control, .format, .lineSeparator, .paragraphSeparator].contains($0.properties.generalCategory)
        }
        let clean = String(String.UnicodeScalarView(scalars)).trimmingCharacters(in: .whitespaces)
        return clean.isEmpty ? "PC" : String(clean.prefix(40))
    }
}
