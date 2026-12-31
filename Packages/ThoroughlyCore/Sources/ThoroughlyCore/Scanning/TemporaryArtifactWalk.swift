import Darwin
import Foundation

/// A short-lived walk. Only directory descriptors are enumerated. Never follow a candidate link.
final class TemporaryArtifactWalk {
    typealias Inspector = TemporaryArtifactInspector
    typealias Sample = Inspector.Sample
    typealias Coverage = Inspector.Coverage
    struct Observation {
        let time: Date
        var pass = Inspector.Pass()
        var root: Inspector.Binding?
        var items = [Leaf.ID: Sample]()
        var rows = [Leaf.ID: Inspector.Item]()
    }

    private enum Stop: Error { case excluded, limit, notPrivate }

    private func skip(_ error: Error, in pass: inout Inspector.Pass) {
        pass.coverage = .partial
        let reason: Inspector.SkipReason
        switch error {
        case Stop.excluded: pass.policyFiltered = true; return
        case Stop.notPrivate: reason = .notPrivate
        case Gap.unavailable, Gap.denied: reason = .inaccessible
        default: reason = .safety
        }
        pass.skipped[reason, default: 0] += 1
    }

    /// Only successful branches are checked again. Never enumerate siblings on the second check.
    struct Branch: Sendable {
        let name: String
        let binding: Inspector.Binding
        let version: PathSafety.Identity
        let children: [Branch]
    }
    private var collecting = false
    private var retained = [Branch]()

    private var watch: GuidanceWatch?
    private let source: Inspector
    private let families: Set<Inspector.Family>
    private let check: () throws -> Void
    private let excluded: [(String) -> Bool]
    private var remaining: Int
    private var deadline: ContinuousClock.Instant

    init(_ source: Inspector, _ families: Set<Inspector.Family>, _ rules: [ResultExclusion],
         _ check: @escaping () throws -> Void) {
        self.source = source
        self.families = families
        self.check = check
        remaining = source.operationLimit
        deadline = source.clock()
        excluded = rules.compactMap { rule in
            switch rule.kind {
            case .app: return nil
            case .filename:
                let matches = rule.patternMatcher()
                return { matches(String($0.split(separator: "/").last ?? "")) }
            case .path:
                let matches = rule.patternMatcher()
                return { path in
                    matches(path) || ((path.hasPrefix("/private/var/") || path.hasPrefix("/private/tmp"))
                        && matches(String(path.dropFirst("/private".count))))
                }
            case .folder:
                let folder = Self.components(rule.value)
                return { path in
                    let parts = Self.components(path)
                    return folder.contains(".") || folder.contains("..")
                        || parts.starts(with: folder) || folder.starts(with: parts)
                }
            }
        }
    }

    private static func components(_ path: String) -> [Substring] {
        var parts = path.folding(options: .caseInsensitive, locale: nil).split(separator: "/")
        if parts.first == "var" || parts.first == "tmp" { parts.insert("private", at: 0) }
        return parts
    }

    private func tick() throws {
        try check()
        guard source.clock() < deadline else { throw Stop.limit }
    }

    func permits(_ path: String) -> Bool { !excluded.contains(where: { $0(path) }) }

    private func admit(_ path: String, _ flags: Int32) throws {
        try tick()
        guard permits(path) else { throw Stop.excluded }
        guard remaining > 0 else { throw Stop.limit }
        remaining -= 1
        source.beforeProbe(path, flags)
    }

    private func names(_ fd: Int32, limit: Int, privateRoot: stat? = nil,
                       visit: (String, ino_t) throws -> Void) throws {
        let copy = dup(fd)
        guard copy >= 0 else { throw Gap.unavailable }
        guard let dir = fdopendir(copy) else { close(copy); throw Gap.unavailable }
        defer { closedir(dir) }
        var count = 0
        while true {
            try tick()
            errno = 0
            guard let entry = readdir(dir) else {
                guard errno == 0 else { throw Gap.unavailable }
                return
            }
            let length = Int(entry.pointee.d_namlen)
            let name = withUnsafeBytes(of: entry.pointee.d_name) { String(bytes: $0.prefix(length), encoding: .utf8) }
            guard let name, !name.isEmpty else { throw Check.unsafe }
            if name == "." || name == ".." { continue }
            guard count < limit else { throw Stop.limit }
            count += 1
            if let privateRoot {
                // Stop admitting siblings when membership changes. Only recheck known branches.
                var current = stat()
                guard fstat(fd, &current) == 0 else { throw Gap.unavailable }
                if current.st_mtimespec.tv_sec != privateRoot.st_mtimespec.tv_sec ||
                    current.st_mtimespec.tv_nsec != privateRoot.st_mtimespec.tv_nsec { return }
            }
            try visit(name, entry.pointee.d_ino)
        }
    }

    private func local(_ fd: Int32) throws -> stat {
        var fs = statfs(), info = stat()
        guard fstatfs(fd, &fs) == 0, fs.f_flags & UInt32(MNT_LOCAL) != 0,
              fstat(fd, &info) == 0 else { throw Gap.unavailable }
        return info
    }

    /// Recheck both the held descriptor and its original binding before committing a branch.
    private func verify(_ fd: Int32, _ path: String, _ info: stat) throws {
        var actual = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        var end = stat()
        guard fstat(fd, &end) == 0, PathSafety.Identity(info, target: true) == .init(end, target: true),
              fcntl(fd, F_GETPATH, &actual) == 0,
              actual.prefix(while: { $0 != 0 }).elementsEqual(path.utf8, by: { UInt8(bitPattern: $0) == $1 })
        else { throw Check.changed }
    }

    private func node(_ parent: Int32, _ base: String, _ device: dev_t, _ name: String,
                      enumerated: ino_t? = nil,
                      file: Bool = false, optional: Bool = false, _ body: (Int32, String, stat) throws -> Void) throws {
        let path = base + "/" + name
        let flags = O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK | (file ? O_EVTONLY : O_RDONLY | O_DIRECTORY)
        try admit(path, flags)
        var info = stat()
        guard fstatat(parent, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else {
            if errno == ENOENT && optional { return }
            if errno == ENOENT { throw Check.changed }
            throw Gap.unavailable
        }
        if let enumerated, enumerated == 0 || enumerated != info.st_ino { throw Check.changed }
        try PathSafety.validate(info, device: device)
        guard info.st_mode & S_IFMT == (file ? S_IFREG : S_IFDIR), !file || info.st_nlink == 1
        else { throw Check.unsafe }
        let fd = openat(parent, name, flags)
        guard fd >= 0 else { throw Gap.unavailable }
        defer { close(fd) }
        try verify(fd, path, info)
        try PathSafety.rejectSharedAccess(fd)
        try watch?.add(fd)
        let start = retained.count
        source.afterOpen(path)
        try body(fd, path, info)
        try tick()
        try verify(fd, path, info)
        var bound = stat()
        guard fstatat(parent, name, &bound, AT_SYMLINK_NOFOLLOW) == 0,
              PathSafety.Identity(info, target: true) == .init(bound, target: true) else { throw Check.changed }
        if collecting {
            let children = Array(retained[start...])
            retained.removeSubrange(start...)
            retained.append(Branch(name: name, binding: try .init(path, info),
                                   version: .init(info, target: true), children: children))
        }
    }

    private func recheck(_ branches: [Branch], under fd: Int32, path: String, device: dev_t) throws {
        for branch in branches {
            let file = branch.version.mode & S_IFMT == S_IFREG
            try node(fd, path, device, branch.name, file: file) { child, name, info in
                guard try Inspector.Binding(name, info) == branch.binding,
                      PathSafety.Identity(info, target: true) == branch.version else { throw Check.changed }
                try recheck(branch.children, under: child, path: name, device: device)
            }
        }
    }

    private static func codex(_ name: String, hidden: Bool) -> Bool {
        let prefix = hidden ? ".com.openai.codex." : "com.openai.codex."
        return name.utf8.starts(with: prefix.utf8) && name.utf8.count == prefix.utf8.count + 6
            && name.utf8.suffix(6).allSatisfy { (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) }
    }

    private func candidate(_ parent: Int32, _ base: String, _ device: dev_t, _ name: String,
                           _ inode: ino_t) throws -> [Sample] {
        var samples = [Sample]()
        if families.contains(.codex), Self.codex(name, hidden: name.hasPrefix(".")) {
            let file = name.hasPrefix(".")
            try node(parent, base, device, name, enumerated: inode, file: file) { _, path, info in
                guard info.st_mode & 0o077 == 0 else { throw Stop.notPrivate }
                samples.append(try Sample(file ? .codexFilePattern : .codexDirectoryPattern, path, info))
            }
        } else if families.contains(.thoroughlyFixtures), name.hasPrefix("plugins-"),
                  UUID(uuidString: String(name.dropFirst(8))) != nil {
            try node(parent, base, device, name, enumerated: inode) { fd, path, info in
                var found = try fixture(fd, path, device, into: &samples)
                try names(fd, limit: source.childLimit) { child, childID in
                    guard UUID(uuidString: child) != nil else { return }
                    try node(fd, path, device, child, enumerated: childID) { next, childPath, _ in
                        if try fixture(next, childPath, device, into: &samples) { found = true }
                    }
                }
                if found { samples.append(try Sample(.likelyFixtureRoot, path, info)) }
            }
        }
        return samples
    }

    private func marker(_ fd: Int32, _ path: String, _ device: dev_t, _ parts: ArraySlice<String>,
                        _ body: (Int32, String) throws -> Void = { _, _ in }) throws -> Bool {
        guard let next = parts.first else { try body(fd, path); return true }
        var found = false
        try node(fd, path, device, next, optional: true) { child, base, _ in
            found = try marker(child, base, device, parts.dropFirst(), body)
        }
        return found
    }

    /// All three markers must coexist at one level. No access to application or recovery contents.
    private func fixture(_ fd: Int32, _ path: String, _ device: dev_t, into samples: inout [Sample]) throws -> Bool {
        let registry: ArraySlice = ["Library", "Application Support", "com.prgrnnr.Thoroughly.Plugins"]
        guard try marker(fd, path, device, registry),
              try marker(fd, path, device, ["Paper Studio.app"]) else { return false }
        return try marker(fd, path, device, ["Library", "Caches", "com.paperstudio.mac"]) { root, folder in
            try measure(root, folder, device, into: &samples)
        }
    }

    private func measure(_ fd: Int32, _ path: String, _ device: dev_t, into samples: inout [Sample]) throws {
        let layouts = [("RenderPreviews", "render", [260, 210, 190, 120]),
                       ("Thumbnails", "heic", [12, 20, 14]), ("Staging", "dat", [40, 20])]
        for (directory, ext, lengths) in layouts {
            try node(fd, path, device, directory, optional: true) { folder, base, _ in
                for (index, mb) in lengths.enumerated() {
                    try node(folder, base, device, "page\(index).\(ext)", file: true, optional: true) { _, file, info in
                        if info.st_size == Int64(mb * 1_000_000) {
                            samples.append(try Sample(.matchingSample, file, info))
                        }
                    }
                }
            }
        }
    }

    func observe() throws -> Observation {
        var result = Observation(time: source.now())
        defer { watch = nil; collecting = false; retained.removeAll() }
        try check()
        guard !families.isEmpty else { result.pass.coverage = .excluded; return result }
        deadline = source.clock() + .seconds(8)
        guard let path = source.userRoot() else { result.pass.coverage = .unavailable; return result }
        let url = URL(fileURLWithPath: path, isDirectory: true)
        do {
            try admit(path, O_DIRECTORY)
            let monitor = try GuidanceWatch(limit: source.watchLimit)
            try PathSafety.withTarget(url, strictAncestors: true, watchComponent: {
                try monitor.add($0, allowMembershipChanges: true)
            }) { fd, chain in
                let info = try local(fd)
                guard info.st_mode & 0o7777 == 0o700 else { throw Check.unsafe }
                let root = try Inspector.Binding(path, info)
                collecting = true
                try names(fd, limit: source.topLimit, privateRoot: info) { name, inode in
                    let start = retained.count
                    do {
                        let items = try candidate(fd, path, info.st_dev, name, inode)
                        if items.isEmpty { retained.removeSubrange(start...); return }
                        for item in items {
                            try tick()
                            guard result.items[item.id] == nil else { throw Check.changed }
                            guard retained.count == start + 1 else { throw Check.changed }
                            result.rows[item.id] = Inspector.Item(root: root, chain: Array(chain.dropLast()),
                                branch: retained[start], binding: item.binding, allocatedBytes: item.identity.mode & S_IFMT == S_IFREG ? item.allocated : nil)
                            result.items[item.id] = item
                        }
                    } catch is CancellationError { throw CancellationError() }
                    catch Stop.limit { throw Stop.limit }
                    catch Check.changed { throw Check.changed }
                    catch {
                        retained.removeSubrange(start...)
                        skip(error, in: &result.pass)
                    }
                }
                collecting = false
                let bracket = try local(fd)
                watch = monitor
                try monitor.add(fd)
                try recheck(retained, under: fd, path: path, device: info.st_dev)
                try tick()
                try PathSafety.withTarget(url, strictAncestors: true) { reopened, end in
                    let last = try local(reopened)
                    guard try Inspector.Binding(path, last) == root,
                          chain.dropLast() == end.dropLast(), PathSafety.Identity(info) == .init(last),
                          info.st_gid == last.st_gid, info.st_flags == last.st_flags,
                          end.last == PathSafety.Identity(last, target: true) else { throw Check.changed }
                    try verify(fd, path, bracket)
                    guard PathSafety.Identity(bracket, target: true) == end.last else { throw Check.changed }
                    if chain != end {
                        // A directory entry changed. Retain only the exact rechecked observations.
                        guard info.st_mtimespec.tv_sec != last.st_mtimespec.tv_sec ||
                                info.st_mtimespec.tv_nsec != last.st_mtimespec.tv_nsec else { throw Check.changed }
                        result.pass.contentsChanged = true
                        result.pass.coverage = .partial
                    }
                    result.root = root
                }
                source.beforeCommit()
                try monitor.requireStable()
            }
        } catch is CancellationError { throw CancellationError() }
        catch { return Observation(time: result.time, pass: .init(coverage: coverage(error))) }
        return result
    }

    private func coverage(_ error: Error) -> Coverage {
        switch error {
        case Stop.excluded: .excluded
        case Stop.limit, Gap.budget: .limited
        case Check.changed: .changed
        default: .unavailable
        }
    }

    /// Shared names can be spoofed. Count only private, user-owned prefix matches without descent.
    func shared() throws -> (Inspector.Pass, [Inspector.Item]?) {
        try check()
        guard families.contains(.codex) else { return (.init(coverage: .excluded), nil) }
        deadline = source.clock() + .seconds(8)
        let path = source.sharedRoot
        do {
            let flags = O_DIRECTORY | O_RDONLY | O_NOFOLLOW_ANY | O_CLOEXEC
            try admit(path, flags)
            let fd = open(path, flags)
            guard fd >= 0 else { throw Gap.unavailable }
            defer { close(fd) }
            let monitor = try GuidanceWatch(limit: source.watchLimit)
            try monitor.add(fd)
            let info = try local(fd)
            guard info.st_uid == source.sharedOwner, info.st_mode & S_ISVTX != 0 else { throw Check.unsafe }
            try PathSafety.rejectSharedAccess(fd)
            try verify(fd, path, info)
            collecting = true
            defer { watch = nil; collecting = false; retained.removeAll() }
            let root = try Inspector.Binding(path, info)
            var status = Inspector.Pass()
            try names(fd, limit: source.topLimit) { name, inode in
                guard name.hasPrefix("codex-"), !name.hasPrefix("codex-rc-"), name.utf8.count > 6,
                      name.dropFirst(6).allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") })
                else { return }
                do {
                    try node(fd, path, info.st_dev, name, enumerated: inode) { _, _, child in
                        guard child.st_mode & 0o077 == 0 else { throw Stop.notPrivate }
                    }
                } catch is CancellationError { throw CancellationError() }
                catch Stop.limit { throw Stop.limit }
                catch Check.changed { throw Check.changed }
                catch { skip(error, in: &status) }
            }
            collecting = false
            watch = monitor
            try recheck(retained, under: fd, path: path, device: info.st_dev)
            try tick()
            try verify(fd, path, info)
            source.beforeCommit()
            try monitor.requireStable()
            return (status, retained.map {
                Inspector.Item(root: root, chain: nil, branch: $0, binding: $0.binding, allocatedBytes: nil)
            })
        } catch is CancellationError { throw CancellationError() }
        catch { return (.init(coverage: coverage(error)), nil) }
    }

    /// Reopen just the recorded branch. No sibling discovery or shared directory descent.
    func withVerifiedBranch(_ item: Inspector.Item, perform: (() throws -> Void) throws -> Void) throws {
        deadline = source.clock() + .seconds(8)
        let path = item.root.path
        let monitor = try GuidanceWatch(limit: source.watchLimit)
        watch = monitor
        defer { watch = nil }
        func validate(_ fd: Int32) throws {
            try monitor.add(fd)
            let info = try local(fd)
            guard try Inspector.Binding(path, info) == item.root else { throw Check.changed }
            if item.chain == nil {
                guard info.st_uid == source.sharedOwner, info.st_mode & S_ISVTX != 0,
                      item.branch.children.isEmpty else { throw Check.unsafe }
            } else {
                guard info.st_mode & 0o7777 == 0o700 else { throw Check.unsafe }
            }
            try PathSafety.rejectSharedAccess(fd)
            try recheck([item.branch], under: fd, path: path, device: info.st_dev)
            try verify(fd, path, info)
            try tick()
            // Time spent waiting for the main actor counts against the same deadline.
            try perform {
                try tick()
                try monitor.requireStable()
            }
        }
        if let ancestors = item.chain {
            guard source.userRoot()?.utf8.elementsEqual(path.utf8) == true else { throw Check.changed }
            try admit(path, O_DIRECTORY)
            try PathSafety.withTarget(URL(fileURLWithPath: path, isDirectory: true), strictAncestors: true,
                                      watchComponent: { try monitor.add($0, allowMembershipChanges: true) }) { fd, chain in
                guard chain.dropLast().elementsEqual(ancestors) else { throw Check.changed }
                try validate(fd)
            }
        } else {
            guard source.sharedRoot.utf8.elementsEqual(path.utf8) else { throw Check.changed }
            let flags = O_DIRECTORY | O_RDONLY | O_NOFOLLOW_ANY | O_CLOEXEC
            try admit(path, flags)
            let fd = open(path, flags)
            guard fd >= 0 else { throw Gap.unavailable }
            defer { close(fd) }
            try validate(fd)
        }
    }
}
