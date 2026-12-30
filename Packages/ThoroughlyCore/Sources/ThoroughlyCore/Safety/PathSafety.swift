import CryptoKit
import Darwin
import Foundation

/// The chain binds the reviewed path to its owners and objects, not to a textual prefix.
struct PathSafety {
    /// Discovery can include shared locations for display. It confers no move authority.
    static func canonical(_ url: URL) -> Bool {
        guard let path = realpath(url.path, nil) else { return false }
        defer { free(path) }
        guard let spelling = String(validatingCString: path) else { return false }
        return spelling.utf8.elementsEqual(url.path.utf8)
    }

    struct Identity: Equatable, Sendable {
        let device: dev_t
        let inode: ino_t
        let owner: uid_t
        let mode: mode_t
        let targetVersion: String?
        init(_ s: stat, target: Bool = false) {
            targetVersion = target ? PathSafety.stamp(s) : nil
            device = s.st_dev
            inode = s.st_ino
            owner = s.st_uid
            mode = s.st_mode
        }
    }

    private(set) var chain: [Identity] = []
    private(set) var bytes: Int64 = 0
    private(set) var files = 0
    private(set) var subdirectories = [String]()
    private(set) var newest = Date.distantPast
    private(set) var restricted = false
    // A shared file is never evidence for manager maintenance, even when
    // the host can still show a conservative read-only inventory.
    private(set) var unsafeForGuidance = false
    private var digest = SHA256()
    var fingerprint: Data { Data(digest.finalize()) }

    /// Reopen every component without following links. An ancestor's siblings can change
    /// during a batch, so only the approved subtree includes timestamps in its digest.
    static func withTarget<T>(_ url: URL, regular: Bool = false, strictAncestors: Bool = false,
                              watchComponent: ((Int32) throws -> Void)? = nil,
                              _ body: (Int32, [Identity]) throws -> T) throws -> T {
        try walk(url, regular: regular, strictAncestors: strictAncestors, source: nil, watchComponent: watchComponent, body)
    }

    /// Only a read-only input to a separately verified private clone. Never
    /// pass this exception to a scan, a launch path or a move.
    struct SharedInputDirectory: Equatable, Sendable {
        let url: URL
        let group: gid_t
    }

    static func withInstallationInput<T>(_ url: URL, regular: Bool, directory: SharedInputDirectory?,
                                 _ body: (Int32, [Identity]) throws -> T) throws -> T {
        try walk(url, regular: regular, strictAncestors: true, source: directory, body)
    }

    private static func walk<T>(_ url: URL, regular: Bool, strictAncestors: Bool, source: SharedInputDirectory?,
                                watchComponent: ((Int32) throws -> Void)? = nil,
                                _ body: (Int32, [Identity]) throws -> T) throws -> T {
        let parts = url.path.split(separator: "/", omittingEmptySubsequences: false)
        guard url.isFileURL, parts.first == "", parts.count > 2, getuid() == geteuid(), getuid() != 0
        else { throw Check.unsafe }
        var fd = open("/", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard fd >= 0 else { throw Check.unsafe }
        defer { close(fd) }
        var chain: [Identity] = []
        for (i, component) in parts.enumerated().dropFirst() {
            guard component != "", component != ".", component != ".." else { throw Check.unsafe }
            let last = i == parts.count - 1
            let child = try openChild(fd, String(component), allowFile: last && regular)
            close(fd)
            fd = child.fd
            let id = Identity(child.info, target: last)
            if let watchComponent {
                try watchComponent(fd)
                var current = stat()
                guard fstat(fd, &current) == 0, Identity(current, target: last) == id else { throw Check.changed }
            }
            if last || chain.last?.owner == getuid() {
                guard id.owner == getuid(), chain.last?.device == id.device else { throw Check.unsafe }
            } else if id.owner != 0 && id.owner != getuid() { throw Check.unsafe }
            if strictAncestors || id.owner == getuid() {
                if id.mode & 0o022 != 0 {
                    guard let source, id.owner == getuid(), child.info.st_gid == source.group,
                          id.mode & S_IFMT == S_IFDIR, id.mode & 0o7777 == 0o775,
                          source.url.path.utf8.elementsEqual(parts.prefix(i + 1).joined(separator: "/").utf8)
                    else { throw Check.unsafe }
                }
                try rejectSharedAccess(fd)
            }
            chain.append(id)
        }
        var path = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard fcntl(fd, F_GETPATH, &path) == 0,
              let physical = String(bytes: path.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, encoding: .utf8),
              physical.utf8.elementsEqual(url.path.utf8) else { throw Check.changed }
        return try body(fd, chain)
    }

    private static func openChild(_ parent: Int32, _ name: String, allowFile: Bool) throws -> (fd: Int32, info: stat) {
        var before = stat(), after = stat()
        guard fstatat(parent, name, &before, AT_SYMLINK_NOFOLLOW) == 0 else { throw Gap.current }
        let directory = before.st_mode & S_IFMT == S_IFDIR
        guard directory || (allowFile && before.st_mode & S_IFMT == S_IFREG) else { throw Check.unsafe }
        let fd = openat(parent, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK | (directory ? O_DIRECTORY : 0))
        guard fd >= 0 else { throw Gap.current }
        guard fstat(fd, &after) == 0, Identity(before) == Identity(after) else {
            close(fd)
            throw Check.changed
        }
        return (fd, after)
    }

    /// A reader without this declaration can forget its boundary only if
    /// the path is absent or consists entirely of ordinary local directories.
    static func plainOrAbsent(home: URL, components: [String]) -> Bool {
        func inspect(_ parent: Int32, _ parts: ArraySlice<String>, _ device: dev_t) throws -> Bool {
            guard let name = parts.first else { return true }
            var info = stat()
            guard fstatat(parent, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { return errno == ENOENT }
            let child = try openChild(parent, name, allowFile: false)
            defer { close(child.fd) }
            try validate(child.info, device: device)
            return try inspect(child.fd, parts.dropFirst(), device)
        }
        return (try? withTarget(home) { fd, chain in
            guard let identity = chain.last else { return false }
            return try inspect(fd, components[...], identity.device)
        }) == true
    }

    private let payload: Rule.Payload
    private let budget: Discovery
    private let capture: (Leaf) -> Void
    private var ancestors = [Identity]()

    init(_ rule: Rule, budget: Discovery = Discovery(), watch: GuidanceWatch? = nil,
         capture: @escaping (Leaf) -> Void = { _ in }) throws {
        payload = rule.payload
        self.budget = budget
        self.capture = capture
        try budget.consume()
        let component: ((Int32) throws -> Void)? = watch.map { monitor in
            { fd in try monitor.add(fd, allowMembershipChanges: true) }
        }
        try Self.withTarget(rule.url, regular: rule.reviewOnly || rule.unit == .independentFile,
                            watchComponent: component) { fd, ids in
            if rule.unit != .wholeFolder, ids.last.map({ $0.mode & S_IFMT }) != S_IFREG { throw Check.unsafe }
            chain = ids
            ancestors = Array(ids.dropLast())
            try visit(fd, rule.url, depth: 0, watch: watch)
        }
    }

    /// Sort actual directory bytes. Invalid names and failed iteration are never omissions.
    static func children(_ fd: Int32, budget: Discovery) throws -> [String] {
        let copy = dup(fd)
        guard copy >= 0 else { throw Check.unsafe }
        guard let dir = fdopendir(copy) else { close(copy); throw Check.unsafe }
        defer { closedir(dir) }
        var names = [String]()
        while true {
            errno = 0
            guard let entry = readdir(dir) else {
                guard errno == 0 else { throw Gap.current }
                return names.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
            }
            let count = Int(entry.pointee.d_namlen)
            let value = withUnsafeBytes(of: entry.pointee.d_name) { String(bytes: $0.prefix(count), encoding: .utf8) }
            guard let name = value, !name.isEmpty else { throw Check.unsafe }
            if name != "." && name != ".." { try budget.consume(); names.append(name) }
        }
    }

    /// Permission bits alone do not describe extended sharing grants on macOS.
    static func rejectSharedAccess(_ fd: Int32) throws {
        guard let acl = acl_get_fd_np(fd, ACL_TYPE_EXTENDED) else {
            guard errno == ENOENT else { throw Check.unsafe }
            return
        }
        defer { acl_free(UnsafeMutableRawPointer(acl)) }
        var entry: acl_entry_t?
        var position: Int32 = 0
        while acl_get_entry(acl, position, &entry) == 0 {
            var tag = ACL_EXTENDED_DENY
            guard let entry, acl_get_tag_type(entry, &tag) == 0, tag == ACL_EXTENDED_DENY else { throw Check.unsafe }
            position = -1
        }
        guard errno == EINVAL else { throw Check.unsafe }
    }

    static func validate(_ s: stat, device: dev_t) throws {
        guard s.st_uid == getuid(), s.st_dev == device, s.st_mode & 0o022 == 0,
              s.st_mode & 0o400 != 0 else { throw Check.unsafe }
    }

    private static func stamp(_ s: stat) -> String {
        "\(s.st_dev):\(s.st_ino):\(s.st_size):\(s.st_mtimespec.tv_sec):\(s.st_mtimespec.tv_nsec):\(s.st_ctimespec.tv_sec):\(s.st_ctimespec.tv_nsec):\(s.st_mode):\(s.st_uid):\(s.st_gid):\(s.st_nlink):\(s.st_flags)"
    }

    private static let protectedExtensions: Set<String> = [
        "xcresult","xctest","xctestrun","xctestproducts","xcactivitylog","xcarchive","dsym","trace",
        "profdata","profraw","sqlite","sqlite-wal","store","ips","crash","log","mp4","mov","app","bundle",
        "photoslibrary","keychain-db","p12","pem","backup","realm","sqlite3","swiftdata","alias"
    ]
    private static let protectedNames: Set<String> = [
        "localhistory","local history","backups","documents","profiles","userdata","user data","plugins","settings",
        "coresimulator","simulators","screenshots","logs","credentials","preferences","application support",
        "cookies","sessions","keychains","backup","testresults","archives","secrets","passwords"
    ]

    // Unknown payloads cannot inherit permission from the name of a cache directory.
    private func recognized(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        let name = url.lastPathComponent.lowercased()
        guard !name.hasPrefix("."), !url.deletingPathExtension().lastPathComponent.contains(".") else { return false }
        switch payload {
        case .cache:
            return name.range(of: #"^[0-9a-f]{32,64}\.cache\z"#, options: .regularExpression) != nil
        case .compiler:
            guard ["pcm", "swiftmodule", "pch", "sdkstatcache"].contains(ext) else { return false }
            let stem = url.deletingPathExtension().lastPathComponent
            return stem.range(of: #"^[A-Za-z0-9_]+-[A-Z0-9]{8,32}\z"#, options: .regularExpression) != nil
        case .contentAddressed:
            return name.range(of: #"^[0-9a-f]{32,128}\z"#, options: .regularExpression) != nil
        case .web:
            return name.range(of: #"^([0-9a-f]{16}_[0-9s]|f_[0-9a-f]{6}|data_[0-3])\z"#,
                              options: .regularExpression) != nil
        }
    }

    // Atomic cleanup requires a known layout all the way down to the leaf.
    private func recognizedDirectory(_ url: URL) -> Bool {
        let name = url.lastPathComponent.lowercased()
        if ["cache", "cache_data", "code cache", "index-dir"].contains(name) { return true }
        switch payload {
        case .web: return ["js", "wasm", "gpucache"].contains(name)
        case .compiler:
            return name.contains(where: \.isNumber) &&
                name.range(of: #"^[a-z0-9]{10,32}\z"#, options: .regularExpression) != nil
        case .contentAddressed:
            return ["content-v2", "sha512", "index-v5"].contains(name) ||
                name.range(of: #"^[0-9a-f]{2}\z"#, options: .regularExpression) != nil
        case .cache: return false
        }
    }

    static func protectedComponent(_ url: URL) -> Bool {
        let name = url.lastPathComponent.lowercased()
        let compact = name.filter { $0.isLetter || $0.isNumber }
        return name.split(whereSeparator: { !$0.isLetter }).contains("log") ||
            protectedExtensions.contains(url.pathExtension.lowercased()) || protectedNames.contains(name) ||
            ["credential", "secret", "backup", "password", "screenshot", "history", "keychain",
             "settings", "testresult", "evidence", "simulator", "plugin", "userdata", "appdata",
             "preference", "document", "profile", "cookie", "session", "applicationsupport",
             "receipt", "diagnostic", "logs", "logfile", "token", "privatekey"].contains(where: compact.contains)
    }

    private mutating func visit(_ fd: Int32, _ url: URL, depth: Int,
                                watch: GuidanceWatch?) throws {
        try watch?.add(fd)
        var s = stat()
        guard depth < 32 else { throw Gap.budget }
        guard fstat(fd, &s) == 0, let target = chain.last else { throw Check.unsafe }
        try Self.validate(s, device: target.device)
        try Self.rejectSharedAccess(fd)
        if depth == 0, Identity(s, target: true) != target { throw Check.changed }
        let directory = s.st_mode & S_IFMT == S_IFDIR
        let flags = try url.resourceValues(forKeys: [.isPackageKey, .isAliasFileKey])
        guard flags.isPackage == false, flags.isAliasFile == false else { throw Check.unsafe }
        if Self.protectedComponent(url) { unsafeForGuidance = true }
        if unsafeForGuidance || (depth > 0 && directory && !recognizedDirectory(url)) {
            restricted = true
        }
        let time = s.st_mtimespec
        newest = max(newest, Date(timeIntervalSince1970: Double(time.tv_sec) + Double(time.tv_nsec) / 1e9))
        digest.update(data: Data("\(url.path.utf8.count)#\(url.path):\(Self.stamp(s));".utf8))
        if directory {
            if depth > 0 { subdirectories.append(url.path) }
            ancestors.append(Identity(s))
            defer { ancestors.removeLast() }
            for name in try Self.children(fd, budget: budget) {
                try budget.checkDeadline()
                let child = try Self.openChild(fd, name, allowFile: true)
                defer { close(child.fd) }
                let item = url.appendingPathComponent(name, isDirectory: false)
                guard item.lastPathComponent.utf8.elementsEqual(name.utf8) else { throw Check.unsafe }
                try visit(child.fd, item, depth: depth + 1, watch: watch)
            }
        } else {
            if s.st_nlink != 1 { unsafeForGuidance = true }
            if s.st_nlink != 1 || !recognized(url) { restricted = true }
            capture(Leaf(id: .init(volume: s.st_dev, file: s.st_ino), url: url,
                         parents: ancestors, fingerprint: Self.stamp(s), allocated: s.st_blocks * 512))
            files += 1
            bytes += s.st_blocks * 512
        }
        var end = stat()
        guard fstat(fd, &end) == 0, Self.stamp(s) == Self.stamp(end) else { throw Check.changed }
    }
}
