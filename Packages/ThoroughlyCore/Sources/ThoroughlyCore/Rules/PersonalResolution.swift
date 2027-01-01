import Darwin
import Foundation

public extension PluginStore {
    /// Presentation only. The scanner still verifies the confirmed installation independently.
    enum ApplicationIssue: Sendable { case missing, denied, changed, unverified }

    func applicationIssues(in state: State) -> [String: ApplicationIssue] {
        var issues = [String: ApplicationIssue]()
        for item in state.items where item.source != .builtin {
            if Task.isCancelled { break }
            issues[item.id] = item.applicationIssue
        }
        return issues
    }
}

extension PluginStore.Item {
    var applicationIssue: PluginStore.ApplicationIssue? {
        guard let active, let revision = try? active.validate(id: id, origin: source) else { return .unverified }
        // A missing Info.plist is not evidence that the app itself is gone.
        let fd = open(active.app.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW_ANY | O_NONBLOCK)
        guard fd >= 0 else {
            if errno == ENOENT { return .missing }
            return Gap.current == .denied ? .denied : .unverified
        }
        defer { close(fd) }
        do {
            let app = try RuleResolver.Installation(active.app)
            return app.bundleID == revision.document.application.bundleID ? nil : .changed
        } catch Gap.denied { return .denied }
        catch { return .unverified }
    }
}

extension stat {
    // Copies can preserve both creation and modification dates. A recent inode change vetoes a match.
    var pluginCreatedOrChanged: Date? {
        guard st_birthtimespec.tv_sec > 0, st_ctimespec.tv_sec > 0 else { return nil }
        let birth = Double(st_birthtimespec.tv_sec) + Double(st_birthtimespec.tv_nsec) / 1e9
        let change = Double(st_ctimespec.tv_sec) + Double(st_ctimespec.tv_nsec) / 1e9
        return Date(timeIntervalSince1970: max(birth, change))
    }
}

/// Read-only evidence. A match cannot be submitted to SelectionPlan or TrashCoordinator.
struct PersonalMatch {
    let ruleID: String
    let url: URL
    let length: Int64
    let modified: Date
    let status: Eligibility
    let explanation: RuleExplanation
}

extension RuleResolver {
    /// The host supplies the selected installation and home, never the JSON.
    /// Resolve all patterns or throw away the intermediate results.
    static func preview(_ revision: PersonalRevision, confirmedApp: URL?, home: URL, now: Date,
                        constraints: [Rule] = [], budget: Discovery = Discovery()) throws -> [PersonalMatch] {
        guard revision.active else { throw PluginIssue("mode", "Unsupported task for this plugin mode.") }
        let doc = revision.document
        let installation = try Installation(confirmedApp, expected: doc.application.bundleID)
        let system = ProcessInfo.processInfo.operatingSystemVersion
        try supported([system.majorVersion, system.minorVersion, system.patchVersion],
                      doc.minimumOS, doc.maximumOS, "OS")
        let version = installation.version.flatMap(PluginValidator.version)
        let community = revision.community
        if community && version == nil { throw PluginIssue("App version") }
        if let version {
            try supported(version, doc.application.minimumVersion, doc.application.maximumVersion, "application.version")
        }
        let boundaries = EligibilityPolicy.Boundaries(constraints)
        guard boundaries.unresolved == nil else { throw Check.unsafe }
        var matches = [PersonalMatch]()
        var visited = Set<Leaf.ID>()
        for rule in doc.rules {
            try Task.checkCancellation()
            let parts = ["Library", "Caches", doc.application.bundleID] + rule.components
            let location = parts.reduce(home) { $0.appending(component: $1, directoryHint: .isDirectory) }
            guard budget.permits(location) else { throw Gap.denied }
            let restricted = parts.dropFirst(2).contains { part in
                protected(home.appending(component: part, directoryHint: .notDirectory))
            }
            try PathSafety.withTarget(location) { fd, chain in
                guard let parent = chain.last,
                      visited.insert(.init(volume: parent.device, file: parent.inode)).inserted
                else { throw Check.unsafe }
                var seen = Set<String>()
                for name in try PathSafety.children(fd, budget: budget) {
                    try Task.checkCancellation()
                    guard seen.insert(PluginValidator.folded(name)).inserted else { throw Check.unsafe }
                    let url = location.appending(component: name, directoryHint: .notDirectory)
                    guard rule.extensions.contains(url.pathExtension) else { continue }
                    var before = stat()
                    guard budget.permits(url), fstatat(fd, name, &before, AT_SYMLINK_NOFOLLOW) == 0 else { throw Gap.denied }
                    if before.st_mode & S_IFMT == S_IFDIR { continue }
                    guard before.st_mode & S_IFMT == S_IFREG, before.st_nlink == 1 else { throw Check.unsafe }
                    try PathSafety.validate(before, device: parent.device)
                    let modified = Date(timeIntervalSince1970: Double(before.st_mtimespec.tv_sec)
                                        + Double(before.st_mtimespec.tv_nsec) / 1e9)
                    guard DiscoveryScope.File.matchesAge(createdOrChanged: before.pluginCreatedOrChanged, modified: modified,
                                                         days: rule.minimumAgeDays, at: now) else { continue }
                    try PathSafety.withTarget(url, regular: true) { _, fileChain in
                        guard fileChain.last == PathSafety.Identity(before, target: true),
                              fileChain.dropLast().last == PathSafety.Identity(try directoryStat(fd)),
                              fileChain.dropLast(2).elementsEqual(chain.dropLast()) else { throw Check.changed }
                    }
                    let locked = restricted || protected(url) || !boundaries.matches(url.path).isEmpty
                    let reason = version == nil ? String(localized: "App version unknown. Review only.") :
                        community ? String(localized: "Community scan rule. Review only.") :
                        String(localized: "Personal scan rule. Review only.")
                    matches.append(PersonalMatch(ruleID: doc.id + "." + rule.id, url: url, length: before.st_size,
                                                 modified: modified, status: locked ? .protected("Protected") : .reviewOnly(reason),
                                                 explanation: revision.explanation(for: rule)))
                }
                guard PathSafety.Identity(try directoryStat(fd), target: true) == parent else { throw Check.changed }
            }
        }
        try Task.checkCancellation()
        guard try Installation(confirmedApp, expected: doc.application.bundleID) == installation else { throw Check.changed }
        return matches
    }

    private static func directoryStat(_ fd: Int32) throws -> stat {
        var value = stat()
        guard fstat(fd, &value) == 0 else { throw Check.changed }
        return value
    }

    static func protected(_ url: URL) -> Bool {
        let name = url.lastPathComponent.lowercased()
        return PathSafety.protectedComponent(url) || name.hasPrefix(".") ||
            ["recovery", "autosave", "draft", "staging"].contains(where: name.contains)
    }

    private static func supported(_ actual: [Int], _ minimum: String?, _ maximum: String?, _ field: String) throws {
        if let minimum, let lower = PluginValidator.version(minimum), actual.lexicographicallyPrecedes(lower) {
            throw PluginIssue(field, "Version below supported range")
        }
        if let maximum, let upper = PluginValidator.version(maximum), upper.lexicographicallyPrecedes(actual) {
            throw PluginIssue(field, "Version above supported range")
        }
    }

    /// Read fresh, bounded metadata, including for root-owned /Applications bundles.
    /// No launch, cached Bundle lookup, fuzzy matching or symlink traversal.
    struct Installation: Equatable, Sendable {
        let bundleID: String
        let identity: PathSafety.Identity
        let version: String?

        init(_ app: URL?, expected: String? = nil) throws {
            let failure = PluginIssue("application.bundleID", "Confirm the matching local app")
            guard let app, app.isFileURL, app.pathExtension == "app" else { throw failure }
            let url = app.appending(path: "Contents/Info.plist", directoryHint: .notDirectory)
            let fd = open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW_ANY | O_NONBLOCK)
            if fd < 0 && Gap.current == .denied { throw Gap.denied }
            guard fd >= 0 else { throw failure }
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
            defer { close(fd) }
            var info = stat()
            guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
                  info.st_uid == 0 || info.st_uid == getuid(), info.st_nlink == 1,
                  (1...2_097_152).contains(info.st_size), PathSafety.canonical(url),
                  let data = try handle.read(upToCount: Int(info.st_size)), data.count == info.st_size,
                  let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  plist["CFBundlePackageType"] as? String == "APPL",
                  let identifier = plist["CFBundleIdentifier"] as? String,
                  expected == nil || identifier == expected else { throw failure }
            bundleID = identifier
            identity = PathSafety.Identity(info, target: true)
            version = plist["CFBundleShortVersionString"] as? String
        }
    }
}
