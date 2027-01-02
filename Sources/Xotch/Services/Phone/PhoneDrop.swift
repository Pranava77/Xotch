import AppKit
import CoreImage.CIFilterBuiltins
import Observation
import SwiftUI

/// Files from a phone: the Shelf shows a code, the phone's camera opens a page,
/// and what's picked there lands in Downloads and on the Shelf. Nothing listens
/// until the code is asked for, and it stops with Done or after five quiet minutes.
@MainActor
@Observable
final class PhoneDrop {
    static let shared = PhoneDrop()

    enum State: Equatable {
        case off, starting
        /// The code can be scanned.
        case ready(address: String)
        case noNetwork, failed
    }

    private(set) var state: State = .off
    private(set) var code: NSImage?
    /// The phone has opened the page.
    private(set) var hasCaller = false
    private(set) var current: DropTransfer?
    private(set) var received = 0
    private(set) var problem: String?

    @ObservationIgnored private var server: PhoneServer?
    @ObservationIgnored private var idle: Task<Void, Never>?
    @ObservationIgnored private var summary: Task<Void, Never>?
    @ObservationIgnored private var arrived = 0
    @ObservationIgnored private var awake: (any NSObjectProtocol)?
    /// Xotch's own folder, apart from the one for the PC, which is emptied at launch.
    private static let staging = Storage.directory.appendingPathComponent("FromPhone", isDirectory: true)

    var isOn: Bool { state != .off }

    /// Shows the code in the Shelf, in a notch that stays open.
    func open() {
        start()
        ScreenManager.shared.openPrimary(moduleID: "shelf")
    }

    func start() {
        guard state != .starting else { return }
        if case .ready = state { return }
        stop()
        guard let address = DropService.addresses.first else {
            state = .noNetwork
            return
        }
        state = .starting
        try? FileManager.default.removeItem(at: Self.staging)
        let new = PhoneServer(computer: DropService.macName, folder: DropService.folder, stagingFolder: Self.staging)
        server = new
        Task {
            await new.start()
            for await event in new.events {
                guard server === new else { break }
                switch event {
                case .listening(let port):
                    let url = "http://\(address):\(port)/\(new.key)"
                    code = Self.code(for: url)
                    state = .ready(address: url)
                case .failed:
                    state = .failed
                case .opened:
                    hasCaller = true
                case .transfer(let transfer):
                    show(transfer)
                }
                waitForMore()
            }
        }
    }

    func stop() {
        idle?.cancel()
        if let server { Task { await server.stop() } }
        server = nil
        (state, code, hasCaller, received, problem) = (.off, nil, false, 0, nil)
        finish()
    }

    /// Stops the file that is arriving.
    func cancel() {
        guard let server else { return }
        Task { await server.cancel() }
    }

    private func waitForMore() {
        idle?.cancel()
        guard current == nil else { return }
        idle = Task { [weak self] in
            try? await Task.sleep(for: .seconds(300))
            if !Task.isCancelled { self?.stop() }
        }
    }

    private func show(_ transfer: DropTransfer) {
        guard transfer.isOver else {
            current = transfer
            ActivityCenter.shared.setOngoing(
                LiveActivity(moduleID: "phone", symbol: "iphone", content: .text("\(Int(transfer.fraction * 100))%"),
                             tint: .cyan, progress: .fraction(transfer.fraction)),
                for: "phone")
            if awake == nil {
                awake = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Files are on their way")
            }
            return
        }
        finish()
        switch transfer.state {
        case .finished:
            ShelfService.shared.add(transfer.saved, quietly: true)
            received += 1
            problem = nil
            announce()
        case .failed:
            problem = "\(transfer.label) didn't arrive. \(transfer.problem ?? "")"
        default: break
        }
    }

    private func finish() {
        current = nil
        ActivityCenter.shared.setOngoing(nil, for: "phone")
        if let awake { ProcessInfo.processInfo.endActivity(awake) }
        awake = nil
    }

    /// Says it once for all the photos that came together, not once for each.
    private func announce() {
        arrived += 1
        summary?.cancel()
        summary = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.2))
            guard let self, !Task.isCancelled, self.current == nil else { return }
            let label = self.arrived == 1 ? "1 file" : "\(self.arrived) files"
            self.arrived = 0
            ActivityCenter.shared.post(LiveActivity(moduleID: "shelf", symbol: "iphone", content: .text(label),
                                                    tint: Theme.positive, duration: .seconds(3)))
        }
    }

    /// The address as a QR code, with the white edge that cameras need.
    static func code(for text: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        // Whole pixels, so it stays sharp at any size.
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 12, y: 12)),
              let image = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return NSImage(cgImage: image, size: output.extent.size)
    }

    #if DEBUG
    var debugStatus: String {
        let address = if case .ready(let address) = state { address } else { "\(state)" }
        return "phone: \(address) caller=\(hasCaller) received=\(received) problem=\(problem ?? "-")"
    }

    /// For snapshots: a made-up address, with a photo on its way when asked.
    func withSample(receiving: Bool, _ body: () -> Void) {
        let before = (state, code, hasCaller, current, received)
        let address = "http://192.168.1.20:48621/0123456789abcdef0123456789abcdef"
        (state, code, hasCaller, received) = (.ready(address: address), Self.code(for: address), receiving, receiving ? 3 : 0)
        if receiving {
            var sample = DropTransfer(isIncoming: true, files: [DropFile(path: "IMG_2041.heic", size: 4_200_000)])
            (sample.done, sample.state) = (1_900_000, .moving)
            current = sample
        }
        body()
        (state, code, hasCaller, current, received) = before
    }
    #endif
}
