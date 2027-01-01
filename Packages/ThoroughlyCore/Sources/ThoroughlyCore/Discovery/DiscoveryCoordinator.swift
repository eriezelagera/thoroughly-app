import AppKit
import Darwin
import Foundation

/// Limit inventory to the selected bundle registration and running app identifiers.
/// NSWorkspace supplies identity hints only. No launch or general inventory traversal.
struct DiscoveryCoordinator: Sendable {
    struct Inventory: Sendable {
        let installations: [URL]
        var running: [String] = []
        var complete = true
    }

    static let local = Self(inventory: { id in
        let workspace = NSWorkspace.shared
        var result = Inventory(installations: workspace.urlsForApplications(withBundleIdentifier: id))
        for application in workspace.runningApplications {
            if let identifier = application.bundleIdentifier { result.running.append(identifier) }
            else if application.bundleURL != nil { result.complete = false }
        }
        return result
    })

    let inventory: @Sendable (String) -> Inventory
    var clock: @Sendable () -> Date = { Date() }
    var limit = 4096
    var permits: @Sendable (URL) -> Bool = { _ in true }

    func inspect(_ app: URL, home: URL, state: PluginStore.State, generation: UUID) throws -> DiscoveryScope {
        do {
            try Task.checkCancellation()
            guard !state.readOnly else { throw DiscoveryIssue.unavailable }
            let (installation, appIdentity) = try identify(app)
            let id = installation.bundleID
            guard Rule.family(id) == nil, try !state.items.contains(where: { item in
                try item.active?.validate(id: item.id, origin: item.source).document.application.bundleID.lowercased() == id.lowercased()
            }) else { throw DiscoveryIssue.supported }
            let budget = Discovery(limit: limit, permits: permits)
            let caches = home.appending(path: "Library/Caches", directoryHint: .isDirectory)
                .appending(component: id, directoryHint: .isDirectory)
            let recovery = home.appending(path: "Library/Application Support", directoryHint: .isDirectory)
                .appending(component: id, directoryHint: .isDirectory)
                .appending(component: "Recovery", directoryHint: .isDirectory)
            var folders = [DiscoveryScope.Folder]()
            var root = [PathSafety.Identity]()
            if try present(caches) {
                try PathSafety.withTarget(caches) { fd, chain in
                    guard let parent = chain.last else { throw Check.unsafe }
                    root = chain
                    for name in try names(fd, budget) {
                        let url = caches.appending(component: name, directoryHint: .isDirectory)
                        let info = try metadata(fd, name, url: url, device: parent.device)
                        guard info.st_mode & S_IFMT == S_IFDIR else { continue }
                        let folder = try readFolder(url, generation: generation, budget: budget, recovery: false)
                        guard folder.chain.last == PathSafety.Identity(info, target: true) else { throw Check.changed }
                        folders.append(folder)
                    }
                    try verify(fd, chain)
                }
            }
            if try present(recovery) {
                folders.append(try readFolder(recovery, generation: generation, budget: budget, recovery: true))
            }
            try Task.checkCancellation()
            let fresh = try identify(app)
            guard fresh.0 == installation, fresh.1 == appIdentity else { throw DiscoveryIssue.changed }
            return DiscoveryScope(app: app, observed: clock(), folders: folders, generation: generation,
                                  installation: installation, appIdentity: appIdentity, root: root, state: state)
        } catch let issue as DiscoveryIssue { throw issue }
        catch is CancellationError { throw CancellationError() }
        catch Gap.denied { throw DiscoveryIssue.denied }
        catch Gap.budget { throw DiscoveryIssue.limit }
        catch { throw DiscoveryIssue.unavailable }
    }

    private func identify(_ app: URL) throws -> (RuleResolver.Installation, PathSafety.Identity) {
        var info = stat()
        guard getuid() != 0, getuid() == geteuid(), app.isFileURL, (app.host() ?? "").isEmpty,
              app.pathExtension == "app", !app.pathComponents.contains(".."), !app.pathComponents.contains("."),
              !app.path.utf8.contains(0) else { throw DiscoveryIssue.identity }
        guard permits(app) else { throw DiscoveryIssue.denied }
        let fd = open(app.path, O_DIRECTORY | O_RDONLY | O_CLOEXEC | O_NOFOLLOW_ANY)
        guard fd >= 0 else { throw Gap.current == .denied ? DiscoveryIssue.denied : .identity }
        defer { close(fd) }
        guard fstat(fd, &info) == 0, info.st_uid == 0 || info.st_uid == getuid() else { throw DiscoveryIssue.identity }
        let installation: RuleResolver.Installation
        do { installation = try RuleResolver.Installation(app) }
        catch Gap.denied { throw DiscoveryIssue.denied }
        catch { throw DiscoveryIssue.identity }
        guard installation.version.flatMap(PluginValidator.version) != nil else { throw DiscoveryIssue.identity }
        let id = installation.bundleID
        guard id.utf8.count <= 255,
              PluginValidator.matches(id, #"[A-Za-z0-9][A-Za-z0-9-]*(?:\.[A-Za-z0-9][A-Za-z0-9-]*)+"#)
        else { throw DiscoveryIssue.identity }
        let observed = inventory(id)
        guard observed.complete, !observed.installations.isEmpty else { throw DiscoveryIssue.inventory }
        let key = id.lowercased()
        guard observed.installations.count == 1,
              observed.installations[0].path.utf8.elementsEqual(app.path.utf8),
              !observed.running.contains(where: { $0.lowercased().hasPrefix(key + ".") ||
                  key.hasPrefix($0.lowercased() + ".") }) else { throw DiscoveryIssue.conflict }
        guard !observed.running.contains(where: { $0.lowercased() == key }) else { throw DiscoveryIssue.inUse }
        return (installation, PathSafety.Identity(info, target: true))
    }

    /// Only ENOENT in the exact location means an absent optional folder.
    private func present(_ url: URL) throws -> Bool {
        guard permits(url) else { throw Gap.denied }
        let fd = open(url.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        if fd < 0 {
            if errno == ENOENT { return false }
            throw Gap.current
        }
        close(fd)
        return true
    }

    private func names(_ fd: Int32, _ budget: Discovery) throws -> [String] {
        let names = try PathSafety.children(fd, budget: budget)
        guard Set(names.map(PluginValidator.folded)).count == names.count else { throw Check.unsafe }
        return names
    }

    private func metadata(_ fd: Int32, _ name: String, url: URL, device: dev_t) throws -> stat {
        try Task.checkCancellation()
        guard permits(url) else { throw Gap.denied }
        var info = stat()
        guard fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { throw Gap.current }
        try PathSafety.validate(info, device: device)
        guard info.st_mode & S_IFMT == S_IFDIR || (info.st_mode & S_IFMT == S_IFREG && info.st_nlink == 1)
        else { throw Check.unsafe }
        return info
    }

    private func verify(_ fd: Int32, _ chain: [PathSafety.Identity]) throws {
        var info = stat()
        guard fstat(fd, &info) == 0, PathSafety.Identity(info, target: true) == chain.last else { throw Check.changed }
    }

    /// Read stat metadata for direct children only, including Recovery. Never open their contents.
    private func readFolder(_ url: URL, generation: UUID, budget: Discovery,
                            recovery: Bool) throws -> DiscoveryScope.Folder {
        try PathSafety.withTarget(url) { fd, chain in
            guard let parent = chain.last else { throw Check.unsafe }
            var files = [DiscoveryScope.File]()
            var nested = 0
            var locked = recovery || (url.lastPathComponent != "Staging" && RuleResolver.protected(url))
                || RuleResolver.protected(url.deletingLastPathComponent())
            for name in try names(fd, budget) {
                let file = url.appending(component: name, directoryHint: .notDirectory)
                let info = try metadata(fd, name, url: file, device: parent.device)
                if RuleResolver.protected(file) { locked = true }
                if info.st_mode & S_IFMT == S_IFDIR { nested += 1; continue }
                guard (0...Int64.max / 8192).contains(info.st_size),
                      (0...Int64.max / 8192 / 512).contains(info.st_blocks) else { throw Gap.budget }
                let time = Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1e9
                files.append(.init(url: file, length: info.st_size, allocated: info.st_blocks * 512,
                                   modified: Date(timeIntervalSince1970: time), createdOrChanged: info.pluginCreatedOrChanged,
                                   identity: PathSafety.Identity(info, target: true)))
            }
            try verify(fd, chain)
            let ext = ["Thumbnails": "heic", "RenderPreviews": "render"][url.lastPathComponent]
            let recognized = ext != nil && !files.isEmpty && nested == 0 &&
                files.allSatisfy { $0.url.pathExtension == ext && !$0.url.deletingPathExtension().lastPathComponent.contains(".") }
            return .init(id: .init(generation: generation, url: url), files: files,
                         reason: locked ? .protected : recognized ? .pattern : .unknown,
                         nestedCount: nested, chain: chain)
        }
    }
}

extension PluginStore {
    /// The store serializes discovery with plugin edits. Keep its cross-process lock short.
    public func discover(_ app: URL) throws -> DiscoveryScope {
        discoveryGeneration = nil
        let state = load()
        let result = try discovery.inspect(app, home: home, state: state, generation: UUID())
        guard state == load() else { throw DiscoveryIssue.changed }
        discoveryGeneration = result.generation
        return result
    }
}
