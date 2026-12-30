import Darwin
import Foundation

/// Observations explain locks. Even an empty list conveys no move authority.
public enum AccessDecision: String, Sendable {
    case protected = "Protected"
    case inUse = "In use"
    case needed = "Access needed"

    static func reasons(protected: Bool, active: Bool, denied: Bool) -> [Self] {
        var result = [Self]()
        if protected { result.append(.protected) }
        if active { result.append(.inUse) }
        if denied { result.append(.needed) }
        return result
    }

    static func canRemove(_ url: URL) -> Bool {
        access(url.deletingLastPathComponent().path, W_OK | X_OK) == 0
    }
}

enum Gap: String, Error, Sendable {
    case catalog = "Built-in catalog unavailable. Reinstall the app."
    case plugin = "Plugin unavailable. Check Cleaning Plugins."
    case registry = "Plugin settings changed or unavailable. Check Cleaning Plugins and scan again."
    case denied = "Access needed"
    case unavailable = "Location unavailable"
    case inventory = "App inventory incomplete"
    case budget = "Scan limit reached"
    case activity = "Activity unavailable"
    case unsafe = "Protected or unverifiable location"

    static var current: Self {
        errno == EPERM || errno == EACCES ? .denied : .unavailable
    }
}

/// Owned by a single synchronous traversal, including rule discovery and inspection.
final class Discovery {
    private(set) var gaps = Set<Gap>()
    private(set) var vetoes = [Rule]()
    private(set) var aliasFailure: Gap?
    private var unavailable = [String: Gap]()
    private var remaining: Int
    let permits: (URL) -> Bool

    // In-memory only. Bind both present and absent discovery inputs over
    // the actor handoff. A new child changes the enumerated directory stamp.
    enum Input: Sendable {
        case location(URL, PathSafety.Identity?)
        case alias(URL, String)

        func verify() throws {
            switch self {
            case let .location(url, expected):
                var info = stat()
                if lstat(url.path, &info) != 0 {
                    guard expected == nil, errno == ENOENT else { throw Check.changed }
                    return
                }
                guard PathSafety.Identity(info, target: true) == expected, PathSafety.canonical(url)
                else { throw Check.changed }
            case let .alias(url, expected):
                guard let raw = realpath(url.path, nil) else { throw Check.changed }
                defer { free(raw) }
                guard let path = String(validatingCString: raw), path.utf8.elementsEqual(expected.utf8)
                else { throw Check.changed }
            }
        }
    }

    private(set) var inputs = [Input]()
    private let trackInputs: Bool
    private let deadline: ContinuousClock.Instant?

    init(limit: Int = 100_000, deadline: ContinuousClock.Instant? = nil, trackInputs: Bool = false,
         permits: @escaping (URL) -> Bool = { _ in true }) {
        self.trackInputs = trackInputs
        self.deadline = deadline
        remaining = limit
        self.permits = permits
    }

    func record(_ gap: Gap) { gaps.insert(gap) }

    /// Preserve restrictions for a known layout even when its markers cannot nominate a target.
    func veto(_ url: URL) {
        vetoes.append(Rule("Unverified workspace", "Xcode", url, "Workspace unavailable for cleanup.", reviewOnly: true))
    }

    func vetoProtectedOwner(_ url: URL) {
        vetoes.append(Rule("Protected owner", "Leftovers", url, "Excluded app data.", reviewOnly: true))
    }

    func loseAliasCoverage(_ gap: Gap) {
        if aliasFailure == nil || gap == .denied { aliasFailure = gap }
        record(gap)
    }

    var exhausted: Bool { remaining <= 0 }

    func checkDeadline() throws {
        try Task.checkCancellation()
        if let deadline, ContinuousClock.now >= deadline { throw Gap.budget }
    }

    func consume() throws {
        try checkDeadline()
        guard !exhausted else { throw Gap.budget }
        remaining -= 1
    }

    /// ENOENT is expected for optional, uninstalled tools. Other failures are observable.
    private func check(_ url: URL, required: Bool) throws -> Bool {
        if let gap = unavailableReason(url) { throw gap }
        guard permits(url) else { throw Gap.denied }
        var s = stat()
        guard lstat(url.path, &s) == 0 else {
            if !required && errno == ENOENT {
                if trackInputs { inputs.append(.location(url, nil)) }
                return false
            }
            throw Gap.current
        }
        guard s.st_mode & S_IFMT != S_IFLNK, PathSafety.canonical(url) else { throw Gap.unsafe }
        if trackInputs { inputs.append(.location(url, PathSafety.Identity(s, target: true))) }
        return true
    }

    func unavailableReason(_ url: URL) -> Gap? {
        unavailable.first { url.path == $0.key || url.path.hasPrefix($0.key + "/") }?.value
    }

    func exists(_ url: URL, required: Bool = false) -> Bool {
        do { return try check(url, required: required) }
        catch {
            let gap = error as? Gap ?? .unavailable
            if required { loseAliasCoverage(gap) } else { record(gap) }
            return false
        }
    }

    /// A workspace marker must be a current, readable object of the expected kind.
    func workspaceMarker(_ url: URL, directory: Bool, tracksAliases: Bool = false) -> Bool {
        do {
            guard try check(url, required: false) else { return false }
            try consume()
            try PathSafety.withTarget(url, regular: !directory) { fd, chain in
                var st = stat()
                guard fstat(fd, &st) == 0, let id = chain.last,
                      st.st_mode & S_IFMT == (directory ? S_IFDIR : S_IFREG),
                      directory || st.st_nlink == 1 else { throw Gap.unsafe }
                try PathSafety.validate(st, device: id.device)
            }
            return true
        } catch {
            let gap = error as? Gap ?? .unsafe
            if tracksAliases { loseAliasCoverage(gap) } else { record(gap) }
            return false
        }
    }

    func children(_ url: URL, required: Bool = false, trackAliases: Bool = false, workspaceOwner: uid_t? = nil,
                  applicationInventory: Bool = false, hiddenOwner: (URL) -> Void = { _ in }) -> [URL] {
        do {
            try Task.checkCancellation()
            guard !gaps.contains(.budget) else { throw Gap.budget }
            guard try check(url, required: required) else { return [] }
            let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_DIRECTORY | O_CLOEXEC)
            guard fd >= 0 else { throw Gap.current }
            defer { close(fd) }
            return try PathSafety.children(fd, budget: self).compactMap { name in
                try Task.checkCancellation()
                var info = stat()
                guard fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else {
                    throw Gap.current
                }
                // Never invent child paths inside another account's private build.
                // Check the entry itself, including links, before resolving any
                // descendants. Owned links and denied owned roots retain vetoes.
                if let workspaceOwner {
                    let type = info.st_mode & S_IFMT
                    guard info.st_uid == workspaceOwner, type == S_IFDIR || type == S_IFLNK else { return nil }
                }
                if trackAliases, info.st_mode & S_IFMT == S_IFLNK {
                    let alias = url.appendingPathComponent(name, isDirectory: false)
                    guard let target = realpath(alias.path, nil) else {
                        // A dangling sibling must not hide a later alias to a live target.
                        let gap: Gap = errno == ENOENT ? .unavailable : .unsafe
                        if gap == .unsafe { loseAliasCoverage(gap) } else { record(gap) }
                        vetoes.append(Rule("Unresolved link", "Protected", url, gap.rawValue, reviewOnly: true))
                        return nil
                    }
                    defer { free(target) }
                    guard let path = String(validatingCString: target) else { throw Gap.unsafe }
                    if trackInputs { inputs.append(.alias(alias, path)) }
                    vetoes.append(Rule("Linked location", "Protected", URL(fileURLWithPath: path, isDirectory: false),
                                       "Linked cache", reviewOnly: true))
                    return nil
                }
                // Application discovery must see hidden or linked owners as
                // uncertainty, without traversing them or nominating a target.
                if applicationInventory && info.st_mode & S_IFMT == S_IFLNK {
                    record(.inventory)
                    return nil
                }
                guard applicationInventory || !name.hasPrefix(".") else { return nil }
                let child = url.appendingPathComponent(name, isDirectory: info.st_mode & S_IFMT == S_IFDIR)
                // Keep the former native hidden-file exclusion for positive matches.
                // A hidden link still vetoes its destination in the branch above.
                if trackAliases {
                    let hidden = try child.resourceValues(forKeys: [.isHiddenKey]).isHidden
                    if hidden != false || info.st_flags & UInt32(UF_HIDDEN) != 0 {
                        vetoes.append(Rule("Hidden location", "Protected", child, "Hidden item", reviewOnly: true))
                        if child.hasDirectoryPath { hiddenOwner(child) }
                        return nil
                    }
                }
                return child
            }
        } catch {
            let gap = error as? Gap ?? .unavailable
            loseAliasCoverage(gap)
            unavailable[url.path] = gap
            vetoes.append(.incompleteLocation(url, gap: gap))
            return []
        }
    }
}
