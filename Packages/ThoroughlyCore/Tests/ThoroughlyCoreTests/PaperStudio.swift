import Foundation

/// Lengths are sparse, decimal MB. The oracle does not assume a block size.
struct PaperStudio {
    let root: URL
    // Inode change time cannot be backdated. Observe generated files from a simulated later date.
    static let observed = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down) + 400 * 86400)
    let now = Self.observed
    let id = "com.paperstudio.mac"
    var app: URL { root.appendingPathComponent("Paper Studio.app") }
    var cache: URL { root.appendingPathComponent("Library/Caches/" + id) }
    var plist: URL { app.appendingPathComponent("Contents/Info.plist") }
    func prepare(withFolders: Bool = true) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: plist.deletingLastPathComponent(), withIntermediateDirectories: true)
        let info = ["CFBundlePackageType": "APPL", "CFBundleIdentifier": id, "CFBundleShortVersionString": "1.0"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0)
            .write(to: plist, options: .withoutOverwriting)
        guard withFolders else { return }
        func folder(_ url: URL, _ ext: String, _ files: [(Int, Int)]) throws {
            try fm.createDirectory(at: url, withIntermediateDirectories: true)
            for (index, pair) in files.enumerated() {
                let file = url.appendingPathComponent("page\(index).\(ext)")
                try Data().write(to: file, options: .withoutOverwriting)
                let handle = try FileHandle(forWritingTo: file)
                try handle.truncate(atOffset: UInt64(pair.0 * 1_000_000))
                try handle.close()
                let date = now.addingTimeInterval(Double(-pair.1 * 86400))
                try fm.setAttributes([.creationDate: date, .modificationDate: date], ofItemAtPath: file.path)
            }
        }
        try folder(cache.appendingPathComponent("RenderPreviews"), "render", [(260,54),(210,56),(190,56),(120,88)])
        try folder(cache.appendingPathComponent("Thumbnails"), "heic", [(12,39),(20,41),(14,68)])
        try folder(cache.appendingPathComponent("Staging"), "dat", [(40,122),(20,143)])
        try folder(root.appendingPathComponent("Library/Application Support/\(id)/Recovery"), "autosave", [(112,2),(102,8)])
    }
}
