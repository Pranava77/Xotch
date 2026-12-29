import Foundation

/// Which files to send, and where received ones may go.
enum DropFiles {
    static let maxFiles = 20_000

    struct Problem: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    /// Lists the files to send, looking inside folders. Links in folders are
    /// skipped, because they can lead anywhere, even in circles.
    static func list(_ urls: [URL]) throws -> [(source: URL, file: DropFile)] {
        var all: [(source: URL, file: DropFile)] = []
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey]

        func add(_ url: URL, as name: String) throws {
            let values = try url.resourceValues(forKeys: keys)
            if values.isDirectory == true {
                for child in try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: Array(keys)) {
                    if try child.resourceValues(forKeys: keys).isSymbolicLink == true { continue }
                    if child.lastPathComponent == ".DS_Store" { continue }
                    try add(child, as: name + "/" + child.lastPathComponent)
                }
            } else if values.isRegularFile == true {
                // Windows expects composed accents (é as one character).
                all.append((url, DropFile(path: name.precomposedStringWithCanonicalMapping, size: Int64(values.fileSize ?? 0))))
            }
            if all.count > maxFiles {
                throw Problem("That's more than \(maxFiles.formatted()) files. Zip the folder and send the zip.")
            }
        }

        for url in urls {
            guard FileManager.default.fileExists(atPath: url.path) else {
                throw Problem("\(url.lastPathComponent) is no longer there.")
            }
            try add(url.resolvingSymlinksInPath(), as: url.lastPathComponent)
        }
        return all
    }

    /// The parts of a path from the other computer, made safe, or nil when it
    /// isn't acceptable.
    static func safe(_ path: String) -> [String]? {
        guard path.utf8.count <= 4096 else { return nil }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count <= 64 else { return nil }
        var result: [String] = []
        for part in parts {
            if part.isEmpty || part == "." || part == ".." { return nil }
            var name = String(String.UnicodeScalarView(part.unicodeScalars.map {
                $0.value < 32 || $0.value == 127 || $0 == ":" ? "_" : $0
            }))
            // The Mac's limit is 255 bytes; this leaves room for " (2)".
            if name.utf8.count > 200 {
                var ending = (name as NSString).pathExtension
                ending = ending.isEmpty || ending.utf8.count > 20 ? "" : "." + ending
                var stem = name
                while stem.utf8.count > 200 - ending.utf8.count { stem.removeLast() }
                name = stem + ending
            }
            result.append(name)
        }
        return result
    }

    /// The URL itself, or with (2), (3) and so on when something is there.
    static func unused(_ url: URL) -> URL {
        let files = FileManager.default
        guard files.fileExists(atPath: url.path) else { return url }
        var isFolder: ObjCBool = false
        files.fileExists(atPath: url.path, isDirectory: &isFolder)
        let ending = isFolder.boolValue ? "" : url.pathExtension
        let stem = ending.isEmpty ? url.lastPathComponent : url.deletingPathExtension().lastPathComponent
        for number in 2... {
            let name = "\(stem) (\(number))" + (ending.isEmpty ? "" : "." + ending)
            let next = url.deletingLastPathComponent().appendingPathComponent(name)
            if !files.fileExists(atPath: next.path) { return next }
        }
        return url
    }
}
