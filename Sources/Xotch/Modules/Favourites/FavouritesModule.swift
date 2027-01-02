import AppKit
import Observation
import SwiftUI

/// Apps, files and folders to open from the notch.
@MainActor
final class FavouritesModule: NotchModule {
    let id = "favourites"
    let title = "Favourites"
    let symbol = "star"
    func expandedView() -> AnyView { AnyView(FavouritesView()) }
}

struct Favourite: Codable, Identifiable, Equatable {
    var id = UUID()
    /// Bookmark, so it follows the app or file when it's moved or renamed.
    var bookmark: Data
    var name: String
}

@MainActor
@Observable
final class FavouritesService {
    static let shared = FavouritesService()
    static let limit = 24

    private(set) var items: [Favourite]
    @ObservationIgnored private var icons: [UUID: NSImage] = [:]

    private init() {
        items = Array((Storage.load([Favourite].self, from: "favourites.json") ?? []).prefix(Self.limit))
    }

    var isFull: Bool { items.count >= Self.limit }

    func url(of item: Favourite) -> URL? {
        var stale = false
        return try? URL(resolvingBookmarkData: item.bookmark, options: .withoutUI, relativeTo: nil, bookmarkDataIsStale: &stale)
    }

    func icon(of item: Favourite) -> NSImage? {
        if let icon = icons[item.id] { return icon }
        guard let url = url(of: item) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icons[item.id] = icon
        return icon
    }

    /// The icon, without the notch waiting for it: macOS can take a while the first time.
    func loadIcon(of item: Favourite) async -> NSImage? {
        if let icon = icons[item.id] { return icon }
        struct Loaded: @unchecked Sendable { let image: NSImage? }
        let bookmark = item.bookmark
        let loaded = await Task.detached(priority: .userInitiated) {
            var stale = false
            let url = try? URL(resolvingBookmarkData: bookmark, options: .withoutUI, relativeTo: nil, bookmarkDataIsStale: &stale)
            return Loaded(image: url.map { NSWorkspace.shared.icon(forFile: $0.path) })
        }.value
        if let image = loaded.image { icons[item.id] = image }
        return loaded.image
    }

    func add(_ urls: [URL]) {
        let known = Set(items.compactMap { url(of: $0)?.standardizedFileURL.path })
        for url in urls where url.isFileURL && !isFull && !known.contains(url.standardizedFileURL.path) {
            guard let bookmark = try? url.bookmarkData() else { continue }
            var name = FileManager.default.displayName(atPath: url.path)
            if name.hasSuffix(".app") { name.removeLast(4) }
            withAnimation(Motion.switchModule) { items.append(Favourite(bookmark: bookmark, name: name)) }
        }
        save()
    }

    func remove(_ item: Favourite) {
        withAnimation(Motion.switchModule) { items.removeAll { $0.id == item.id } }
        icons[item.id] = nil
        save()
    }

    /// Opens it and closes the notch, which would be in the way.
    func open(_ item: Favourite) {
        guard let url = url(of: item), NSWorkspace.shared.open(url) else {
            ActivityCenter.shared.showHUD(LiveActivity(moduleID: "favourites", symbol: "questionmark.folder.fill",
                                                       content: .text("Not found"), tint: .orange), for: .seconds(2))
            ScreenManager.shared.closeAll()
            return
        }
        ScreenManager.shared.closeAll()
    }

    func choose() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.treatsFilePackagesAsDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.prompt = "Add"
        panel.message = "Choose apps, files or folders to keep in the notch."
        guard panel.runModal() == .OK else { return }
        add(panel.urls)
        ScreenManager.shared.openPrimary(moduleID: "favourites")
    }

    private func save() { Storage.save(items, to: "favourites.json") }

    #if DEBUG
    func withSample(_ body: () -> Void) {
        let before = (items, icons)
        (items, icons) = ([], [:])
        for name in ["Safari", "Mail", "Calendar", "Notes", "Music", "Photos", "Maps", "System Settings", "Preview", "FaceTime"] {
            let url = URL(fileURLWithPath: "/System/Applications/\(name).app")
            let other = URL(fileURLWithPath: "/Applications/\(name).app")
            guard let found = [url, other].first(where: { FileManager.default.fileExists(atPath: $0.path) }),
                  let bookmark = try? found.bookmarkData() else { continue }
            items.append(Favourite(bookmark: bookmark, name: name))
        }
        body()
        (items, icons) = before
    }
    #endif
}

private struct FavouritesView: View {
    private var favourites: FavouritesService { .shared }
    @State private var isTargeted = false
    @Environment(\.snapshotMode) private var snapshotMode

    var body: some View {
        // Files dropped here become favourites instead of landing on the Shelf.
        if snapshotMode {
            page
        } else {
            page
                .contentShape(Rectangle())
                .dropDestination(for: URL.self) { urls, _ in
                    let files = urls.filter(\.isFileURL)
                    favourites.add(files)
                    return !files.isEmpty && !favourites.isFull
                } isTargeted: { targeted in
                    withAnimation(Motion.press) { isTargeted = targeted }
                }
        }
    }

    @ViewBuilder private var page: some View {
        if favourites.items.isEmpty {
            EmptyStateView(symbol: "star",
                           title: "Your favourite apps, one click away",
                           message: "Add up to \(FavouritesService.limit) apps, files or folders. With the notch pinned open you can also drag them here.",
                           buttonTitle: "Add") { favourites.choose() }
        } else {
            NotchScroll {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 8), spacing: 6) {
                    ForEach(favourites.items) { FavouriteTile(item: $0) }
                    if !favourites.isFull {
                        Button { favourites.choose() } label: {
                            TileContent(name: "Add") {
                                Image(systemName: "plus")
                                    .font(.system(size: 17, weight: .semibold))
                                    .foregroundStyle(Theme.secondaryInk)
                                    .frame(width: 42, height: 42)
                                    .background(RoundedRectangle(cornerRadius: 11, style: .continuous)
                                        .strokeBorder(isTargeted ? Theme.accent : Theme.tertiaryInk, style: StrokeStyle(lineWidth: 1.2, dash: [4, 3])))
                            }
                        }
                        .buttonStyle(HoverButtonStyle())
                        .debugFrame("favourites.add")
                    }
                }
                .padding(.bottom, 4)
            }
        }
    }
}

private struct FavouriteTile: View {
    let item: Favourite
    private var favourites: FavouritesService { .shared }

    var body: some View {
        Button { favourites.open(item) } label: {
            TileContent(name: item.name) {
                if let icon = favourites.icon(of: item) {
                    Image(nsImage: icon)
                        .resizable()
                        .frame(width: 46, height: 46)
                } else {
                    Image(systemName: "questionmark.app.dashed")
                        .font(.system(size: 30))
                        .foregroundStyle(Theme.tertiaryInk)
                }
            }
        }
        .buttonStyle(HoverButtonStyle())
        .help("Open \(item.name). Right-click to remove it")
        .contextMenu { FavouriteMenu(item: item) }
        .debugFrame("favourites.\(item.name)")
    }
}

/// Right-click a favourite, here or on Home.
struct FavouriteMenu: View {
    let item: Favourite
    private var favourites: FavouritesService { .shared }

    var body: some View {
        Button("Open") { favourites.open(item) }
        Button("Show in Finder") {
            if let url = favourites.url(of: item) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        }
        Divider()
        Button("Remove from Favourites") { favourites.remove(item) }
    }
}

private struct TileContent<Icon: View>: View {
    let name: String
    @ViewBuilder var icon: Icon

    var body: some View {
        VStack(spacing: 5) {
            icon.frame(height: 46)
            Text(name)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Theme.secondaryInk)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.horizontal, 3)
        .frame(maxWidth: .infinity)
        .frame(height: 78)
    }
}
