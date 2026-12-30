import CryptoKit
import Darwin
import Foundation

/// A release pin is independent of the installation being inspected. No version probes.
struct InspectionTool: Equatable, Sendable {
    let executable: URL
    let version: String
    let identities: [[PathSafety.Identity]]

    var inputs: [InspectionCopy.Input] = []
    var alias: URL?

    static func resolve(_ manager: PackageManager, home: URL, pinned: Self?) throws -> Self {
        try Layout().resolve(manager, home: home, pinned: pinned)
    }

    /// Internal fixture seam. The Direct host always uses the compiled layout.
    struct Layout {
        var arm: URL?
        var intel: URL?
        var group: gid_t = 80
        var scripts: [(String, String)]?
        var linkedPins: Set<String>?
        var systemEtc = "/private/etc"

        func resolve(_ manager: PackageManager, home: URL, pinned: InspectionTool?) throws -> InspectionTool {
            guard let profile = manager.inspection, let name = profile.files.first else { throw Check.unsafe }
            let arm = arm ?? URL(fileURLWithPath: profile.prefix, isDirectory: true)
            let intel = intel ?? URL(fileURLWithPath: profile.secondary, isDirectory: true)
            let paired = profile.alias == .paired
            let extra = (paired ? intel : home).appending(path: profile.additional)
            let armPath = arm.appending(path: name), intelPath = intel.appending(path: name)
            let aliasPins = linkedPins ?? Set(profile.aliasPins[InspectionProfile.architecture] ?? [])
            let entries = try [armPath, intelPath, extra].compactMap { url in
                try Self.kind(url).map { (url, $0) }
            }
            guard let (entry, kind) = entries.first else { throw Check.unsafe }
            let link = kind == S_IFLNK
            // A single Intel installation may have two spellings. The exact
            // link and its target must both be present and independently bound.
            let intelPair = paired && link && entry == intelPath && entries.map({ $0.0 }) == [intelPath, extra]
            guard entries.count == 1 || intelPair else { throw Check.unsafe }
            let prefix = entry == armPath ? arm : intel
            let bin = PathSafety.SharedInputDirectory(url: prefix.appending(path: "bin"), group: group)
            let sharedRoot = String(profile.target.prefix { $0 != "/" })
            let linkedDirectory = PathSafety.SharedInputDirectory(url: prefix.appending(path: sharedRoot), group: group)
            let target: URL
            var aliasProof = [[PathSafety.Identity]]()
            if link {
                guard intelPair || (!paired && entry == armPath && !aliasPins.isEmpty) else { throw Check.unsafe }
                let relative = profile.target
                target = prefix.appending(path: relative)
                aliasProof = [try Self.bind(entry, in: bin, to: ["../" + relative, target.path])]
            } else {
                target = entry
            }

            let root = target.deletingLastPathComponent().deletingLastPathComponent()
            if !profile.absence.isEmpty {
                guard realpathIsSystemEtc() else { throw Check.unsafe }
                try requireAbsent(profile, repository: root, home: home, systemEtc: systemEtc)
            }
            var chains = [[PathSafety.Identity]](), copies = [InspectionCopy.Input]()
            let digests = profile.pins["all"] ?? profile.pins[InspectionProfile.architecture] ?? []
            let files = (paired || !link ? scripts : nil) ?? Array(zip(profile.files, digests))
            guard files.map({ $0.0 }) == profile.files else { throw Check.unsafe }
            for (path, digest) in files {
                let file = root.appending(path: path, directoryHint: .notDirectory)
                let pins = !paired && link ? aliasPins : [digest]
                let shared = paired && file == armPath ? bin : (!paired && link ? linkedDirectory : nil)
                let chain = try InspectionTool.check(file, pins: pins, executable: path == name,
                                                     directory: shared, full: pinned == nil)
                chains.append(chain)
                // A regular installation can also be replaced after the final source check.
                copies.append(.init(source: file, path: path, pins: pins, directory: shared, chain: chain))
            }
            let result = InspectionTool(executable: target, version: profile.version,
                                        identities: chains + aliasProof, inputs: copies, alias: link ? entry : nil)
            if let pinned, pinned != result { throw Check.changed }
            return result
        }

        /// Inspect the directory entry itself. A dangling link still competes.
        private static func kind(_ url: URL) throws -> mode_t? {
            let parent = open(url.deletingLastPathComponent().path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
            if parent < 0 {
                guard errno == ENOENT else { throw Check.unsafe }
                return nil
            }
            defer { close(parent) }
            var info = stat()
            if fstatat(parent, url.lastPathComponent, &info, AT_SYMLINK_NOFOLLOW) != 0 {
                guard errno == ENOENT else { throw Check.unsafe }
                return nil
            }
            return info.st_mode & S_IFMT
        }

        private static func bind(_ url: URL, in bin: PathSafety.SharedInputDirectory,
                                 to spellings: [String]) throws -> [PathSafety.Identity] {
            try PathSafety.withInstallationInput(bin.url, regular: false, directory: bin) { fd, chain in
                var before = stat(), after = stat()
                let leaf = url.lastPathComponent
                guard fstatat(fd, leaf, &before, AT_SYMLINK_NOFOLLOW) == 0,
                      before.st_mode & S_IFMT == S_IFLNK, before.st_uid == getuid(),
                      before.st_nlink == 1 else { throw Check.unsafe }
                var bytes = [UInt8](repeating: 0, count: Int(MAXPATHLEN))
                let count = readlinkat(fd, leaf, &bytes, bytes.count)
                let identity = PathSafety.Identity(before, target: true)
                guard count > 0, count < bytes.count,
                      spellings.contains(where: { $0.utf8.elementsEqual(bytes.prefix(count)) }),
                      fstatat(fd, leaf, &after, AT_SYMLINK_NOFOLLOW) == 0,
                      identity == PathSafety.Identity(after, target: true) else { throw Check.changed }
                return chain + [identity]
            }
        }
    }

    static func requireAbsent(_ profile: InspectionProfile, repository: URL, home: URL, systemEtc: String) throws {
        let name = profile.target.split(separator: "/").first
        let prefix = repository.lastPathComponent == name.map(String.init) ? repository.deletingLastPathComponent() : repository
        let roots = ["home": home.path, "system": systemEtc, "repository": repository.path, "prefix": prefix.path]
        for item in profile.absence {
            let parts = item.split(separator: "/", maxSplits: 1)
            guard parts.count == 2, let root = roots[String(parts[0])],
                  try !present(root + "/" + parts[1]) else { throw Check.unsafe }
        }
    }

    private static func realpathIsSystemEtc() -> Bool {
        guard let path = realpath("/etc", nil) else { return false }
        defer { free(path) }
        return String(validatingCString: path) == "/private/etc"
    }

    /// A configuration link or inaccessible directory is ambiguous, even if dangling.
    private static func present(_ path: String) throws -> Bool {
        let fd = open(path, O_EVTONLY | O_NOFOLLOW_ANY | O_CLOEXEC | O_NONBLOCK)
        if fd >= 0 { close(fd); return true }
        guard errno == ENOENT else { throw Check.unsafe }
        return false
    }

    static func verify(_ url: URL, digest: String, executable: Bool) throws -> [PathSafety.Identity] {
        try check(url, pins: [digest], executable: executable, directory: nil, full: true)
    }

    static func check(_ url: URL, pins: Set<String>, executable: Bool,
                      directory: PathSafety.SharedInputDirectory?, full: Bool) throws -> [PathSafety.Identity] {
        try PathSafety.withInstallationInput(url, regular: true, directory: directory) { fd, chain in
            var info = stat()
            guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
                  info.st_nlink == 1, info.st_mode & 0o6000 == 0,
                  info.st_flags & UInt32(UF_IMMUTABLE | SF_IMMUTABLE | UF_APPEND | SF_APPEND) == 0,
                  fgetxattr(fd, "com.apple.quarantine", nil, 0, 0, 0) == -1, errno == ENOATTR,
                  !executable || info.st_mode & 0o100 != 0,
                  (1...64 * 1024 * 1024).contains(info.st_size) else { throw Check.unsafe }
            if !full { return chain }
            var hash = SHA256()
            let file = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
            var remaining = Int(info.st_size)
            while remaining > 0 {
                guard let chunk = try file.read(upToCount: min(remaining, 65536)), !chunk.isEmpty
                else { throw Check.changed }
                hash.update(data: chunk)
                remaining -= chunk.count
            }
            guard pins.contains(hash.finalize().map({ String(format: "%02x", $0) }).joined()),
                  fstat(fd, &info) == 0, PathSafety.Identity(info, target: true) == chain.last
            else { throw Check.changed }
            return chain
        }
    }
}
