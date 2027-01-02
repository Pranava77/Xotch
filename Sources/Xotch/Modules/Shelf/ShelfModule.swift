import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class ShelfModule: NotchModule {
    let id = "shelf"
    let title = "Shelf"
    let symbol = "tray.full"
    func expandedView() -> AnyView { AnyView(ShelfView()) }
    func start() { ShelfService.shared.start() }
    func stop() { ShelfService.shared.stop() }
}

private struct ShelfView: View {
    private var shelf: ShelfService { .shared }
    private var drop: DropService { .shared }
    private var phone: PhoneDrop { .shared }

    var body: some View {
        if phone.isOn { PhoneDropView() } else { shelfBody }
    }

    private var shelfBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SectionLabel(shelf.items.isEmpty ? "Shelf" : "\(shelf.items.count) on the shelf")
                if let transfer = drop.current {
                    TransferStatus(transfer: transfer)
                        .padding(.leading, 8)
                } else if let note = drop.note {
                    Text(note)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.secondaryInk)
                        .lineLimit(1)
                        .padding(.leading, 8)
                } else if !shelf.items.isEmpty {
                    Text("Drag one out to use it, flick it up to remove it")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.tertiaryInk)
                        .padding(.leading, 8)
                }
                Spacer()
                if drop.current == nil {
                    Button { phone.open() } label: { Label("From your phone", systemImage: "qrcode") }
                        .buttonStyle(PillButtonStyle(prominent: false))
                        .help("Scan a code and send photos or files to this Mac")
                        .debugFrame("shelf.phone")
                }
                // A transfer needs the room for its progress.
                if !shelf.items.isEmpty, drop.current == nil {
                    if drop.isConnected, let pc = drop.pcName {
                        Button { shelf.sendToPC(shelf.items) } label: { Label("Send all to \(pc)", systemImage: "pc") }
                            .buttonStyle(PillButtonStyle(prominent: false))
                            .debugFrame("shelf.send")
                    }
                    if shelf.canAirDrop {
                        Button { shelf.airDrop(shelf.items) } label: { Label("AirDrop all", systemImage: "square.and.arrow.up") }
                            .buttonStyle(PillButtonStyle(prominent: false))
                    }
                    Button("Clear") { shelf.removeAll() }
                        .buttonStyle(PillButtonStyle(prominent: false))
                }
            }

            if shelf.items.isEmpty {
                HStack(spacing: 10) {
                    RoundedRectangle(cornerRadius: 18)
                        .strokeBorder(Theme.tertiaryInk, style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                        .overlay {
                            VStack(spacing: 6) {
                                Image(systemName: "tray.and.arrow.down.fill")
                                    .font(.system(size: 26))
                                    .foregroundStyle(Theme.secondaryInk)
                                Text("Drag files onto the notch")
                                    .font(.system(size: 14, weight: .semibold))
                                Text("They wait here until you drag them somewhere else.")
                                    .font(.system(size: 12))
                                    .foregroundStyle(Theme.secondaryInk)
                            }
                        }
                    if let pc = drop.pcName { SendToPCTarget(pc: pc) }
                }
            } else {
                HStack(alignment: .top, spacing: 10) {
                    NotchScroll(axis: .horizontal, clipsContent: false) {
                        HStack(spacing: 10) {
                            ForEach(shelf.items) { ShelfTile(item: $0) }
                            // Where the next file goes.
                            RoundedRectangle(cornerRadius: 14)
                                .strokeBorder(Theme.tertiaryInk.opacity(0.7), style: StrokeStyle(lineWidth: 1.2, dash: [5, 4]))
                                .overlay {
                                    VStack(spacing: 5) {
                                        Image(systemName: "plus")
                                            .font(.system(size: 16, weight: .semibold))
                                        Text("Drop more\non the notch")
                                            .font(.system(size: 10, weight: .medium))
                                            .multilineTextAlignment(.center)
                                    }
                                    .foregroundStyle(Theme.tertiaryInk)
                                }
                                .frame(width: 108, height: 132)
                                .accessibilityHidden(true)
                        }
                        .padding(.vertical, 2)
                    }
                    // Tiles may fly off upwards, but not slide under the PC's box.
                    .mask { Rectangle().padding(.vertical, -400).padding(.leading, -40) }
                    if let pc = drop.pcName { SendToPCTarget(pc: pc).frame(width: 132, height: 132).padding(.top, 2) }
                }
            }
        }
        .onAppear { shelf.removeMissing() }
    }
}

/// The code to scan, and what has arrived since.
private struct PhoneDropView: View {
    private var phone: PhoneDrop { .shared }

    var body: some View {
        HStack(alignment: .center, spacing: 24) {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(.white)
                .overlay {
                    if let code = phone.code {
                        Image(nsImage: code)
                            .resizable()
                            .interpolation(.none)
                            .padding(6)
                    } else {
                        Image(systemName: "wifi.slash")
                            .font(.system(size: 34))
                            .foregroundStyle(.black.opacity(0.35))
                            .opacity(phone.state == .starting ? 0 : 1)
                    }
                }
                .frame(width: 184, height: 184)
                .accessibilityLabel("Code to scan with your phone")

            VStack(alignment: .leading, spacing: 6) {
                SectionLabel("From your phone")
                Text(title)
                    .font(.system(size: 17, weight: .semibold))
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                if let problem = phone.problem {
                    Text(problem)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.warning)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 8) {
                    if let transfer = phone.current {
                        Capsule()
                            .fill(Theme.raisedFill)
                            .frame(width: 120, height: 5)
                            .overlay(alignment: .leading) {
                                Capsule().fill(Color.cyan).frame(width: max(5, 120 * transfer.fraction), height: 5)
                            }
                        Button("Cancel") { phone.cancel() }
                            .buttonStyle(PillButtonStyle(prominent: false))
                    }
                    if phone.state == .noNetwork || phone.state == .failed {
                        Button("Try again") { phone.start() }
                            .buttonStyle(PillButtonStyle(prominent: false))
                    }
                    Button("Done") { withAnimation(Motion.switchModule) { phone.stop() } }
                        .buttonStyle(PillButtonStyle())
                        .debugFrame("phone.done")
                }
                .padding(.top, 8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxHeight: .infinity)
    }

    private var title: String {
        switch phone.state {
        case .noNetwork: return "This Mac isn't on a network"
        case .failed: return "Something blocked the connection"
        default: break
        }
        if let transfer = phone.current { return "Receiving \(transfer.label)" }
        if phone.received > 0 { return phone.received == 1 ? "1 file is in Downloads" : "\(phone.received) files are in Downloads" }
        return phone.hasCaller ? "Pick photos on your phone" : "Scan this with your phone's camera"
    }

    private var detail: String {
        switch phone.state {
        case .noNetwork: "Connect it to the same Wi-Fi as your phone, then try again."
        case .failed: "Another app or a firewall may be in the way."
        default: phone.hasCaller
            ? "They go to Downloads and wait on the Shelf. Press Done when you're finished."
            : "It opens a page where you choose photos or files. Your phone has to be on the same Wi-Fi as this Mac, and needs no app."
        }
    }
}

/// Files dropped here go to the PC instead of the shelf.
private struct SendToPCTarget: View {
    let pc: String
    @State private var isTargeted = false
    @Environment(\.snapshotMode) private var snapshotMode
    private var drop: DropService { .shared }

    var body: some View {
        let highlight = isTargeted && drop.isConnected
        let box = RoundedRectangle(cornerRadius: 18)
            .strokeBorder(highlight ? Color.cyan : Theme.tertiaryInk, style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
            .background(RoundedRectangle(cornerRadius: 18).fill(Color.cyan.opacity(highlight ? 0.15 : 0)))
            .overlay {
                VStack(spacing: 6) {
                    Image(systemName: "pc")
                        .font(.system(size: 24))
                        .foregroundStyle(Theme.secondaryInk)
                    Text(drop.isConnected ? "Drop here to send to \(pc)" : "\(pc) isn't connected")
                        .font(.system(size: 12, weight: .semibold))
                        .multilineTextAlignment(.center)
                        .lineLimit(3)
                }
                .padding(.horizontal, 10)
            }
            .opacity(drop.isConnected ? 1 : 0.55)
            .contentShape(Rectangle())
        // While the PC is away this isn't a target, so files land on the shelf.
        if snapshotMode || !drop.isConnected {
            box
        } else {
            box.dropDestination(for: URL.self) { urls, _ in
                let files = urls.filter(\.isFileURL)
                drop.send(files)
                return !files.isEmpty
            } isTargeted: { targeted in
                withAnimation(Motion.press) { isTargeted = targeted }
            }
        }
    }
}

/// What's on its way, how far it is, and a way to stop it.
private struct TransferStatus: View {
    let transfer: DropTransfer

    var body: some View {
        HStack(spacing: 8) {
            Capsule()
                .fill(Theme.raisedFill)
                .frame(width: 70, height: 5)
                .overlay(alignment: .leading) {
                    Capsule().fill(Color.cyan).frame(width: max(5, 70 * transfer.fraction), height: 5)
                }
            Text("\(transfer.isIncoming ? "Receiving" : "Sending") \(transfer.label), \(Format.bytes(Double(transfer.done))) of \(Format.bytes(Double(transfer.total)))")
                .font(.system(size: 11))
                .foregroundStyle(Theme.secondaryInk)
                .lineLimit(1)
                .truncationMode(.middle)
            Button("Cancel") { DropService.shared.cancel() }
                .buttonStyle(PillButtonStyle(prominent: false))
        }
    }
}

private struct ShelfTile: View {
    let item: ShelfItem
    private var shelf: ShelfService { .shared }

    var body: some View {
        FileTile(name: item.name, handlers: shelf.tileHandlers(for: item)) {
            VStack(spacing: 6) {
                Group {
                    if let image = shelf.thumbnails[item.id] {
                        Image(nsImage: image)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                    } else {
                        Image(systemName: "doc").font(.system(size: 30)).foregroundStyle(Theme.secondaryInk)
                    }
                }
                .frame(width: 92, height: 92)

                Text(item.name)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .frame(width: 108, height: 28, alignment: .top)
            }
        }
        .onAppear { shelf.loadThumbnail(for: item) }
    }
}
