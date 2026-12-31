import Foundation
import Darwin
import CryptoKit

/// A receipt is evidence only. Its paths are never accepted as move or restore instructions.
public struct Receipt: Codable, Sendable, Identifiable {
    public let id: UUID
    public internal(set) var items: [Outcome]
    public internal(set) var persistenceFailed = false
    /// Only set on a recovered in-memory copy. A blocked stage cannot hide prior results.
    public internal(set) var stagingBlocked: Bool?

    init(_ rows: [Entry]) {
        id = UUID()
        items = rows.map { Outcome(id: $0.id) }
    }

    /// A crash after attempting was persisted can occur on either side of the OS call.
    mutating func recover() {
        for i in items.indices where items[i].state == .attempting { items[i].state = .uncertain }
    }
}

public struct Outcome: Codable, Sendable, Identifiable {
    public enum State: String, Codable, Sendable { case pending, attempting, moved, skipped, uncertain }
    public let id: String
    public internal(set) var state: State = .pending
    public internal(set) var destination: URL?
    var reason: Check?

    public var message: String {
        switch state {
        case .pending: String(localized: "Not started")
        case .attempting, .uncertain: String(localized: "Move unconfirmed. Check the original folder and Trash.")
        case .moved: String(localized: "Moved to Trash")
        case .skipped: String(localized: "Skipped — \(reason?.localizedDescription ?? Check.unsafe.localizedDescription)")
        }
    }
}

/// One outstanding batch across launches and app instances. The directory lock survives
/// atomic file replacement. Never delete a receipt merely because it was displayed.
struct MoveJournal {
    let directory: URL
    var beforeWrite: (Receipt) throws -> Void = { _ in }

    static var local: Self {
        Self(directory: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".thoroughly"))
    }

    func load() throws -> Receipt? {
        try withLock { store in
            do { try store.discardInterruptedWrite() }
            catch {
                guard var committed = try store.read() else { throw Check.staging }
                committed.stagingBlocked = true
                return committed
            }
            return try store.read()
        }
    }

    func dismiss(_ id: UUID) throws {
        try exclusive { store in
            guard try store.read()?.id == id else { throw Check.changed }
            try store.remove()
        }
    }

    func exclusive<T>(_ body: (Store) throws -> T) throws -> T {
        try withLock { store in
            do { try store.discardInterruptedWrite() }
            catch { throw Check.staging }
            return try body(store)
        }
    }

    /// Take the same lease as Trash without creating storage or recovering a write.
    func withInspectionLock<T>(watch: GuidanceWatch? = nil, _ body: (Store) throws -> T) throws -> T {
        try PathSafety.withTarget(directory) { fd, chain in
            guard let identity = chain.last, identity.mode & 0o777 == 0o700,
                  flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw Check.journal }
            let store = Store(fd: fd, directory: directory, identity: identity, hook: beforeWrite)
            try watch?.add(fd)
            try store.requireIdle()
            return try body(store)
        }
    }

    func withLock<T>(_ body: (Store) throws -> T) throws -> T {
        let parent = directory.deletingLastPathComponent()
        return try PathSafety.withTarget(parent) { fd, chain in
            guard chain.last?.owner == getuid() else { throw Check.journal }
            let leaf = directory.lastPathComponent
            guard mkdirat(fd, leaf, 0o700) == 0 || errno == EEXIST else { throw Check.journal }
            let lock = openat(fd, leaf, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard lock >= 0 else { throw Check.journal }
            defer { close(lock) }
            var st = stat()
            guard fstat(lock, &st) == 0, st.st_uid == getuid(), st.st_mode & 0o777 == 0o700,
                  st.st_dev == chain.last?.device, flock(lock, LOCK_EX | LOCK_NB) == 0 else { throw Check.journal }
            let store = Store(fd: lock, directory: directory, identity: PathSafety.Identity(st), hook: beforeWrite)
            try store.verify()
            return try body(store)
        }
    }

    /// This descriptor is borrowed only while the caller owns the directory lock.
    final class Store {
        let fd: Int32
        let directory: URL
        let identity: PathSafety.Identity
        let hook: (Receipt) throws -> Void
        private struct Version: Equatable {
            let identity: PathSafety.Identity
            let data: Data
        }
        private var expected: Version?

        init(fd: Int32, directory: URL, identity: PathSafety.Identity, hook: @escaping (Receipt) throws -> Void) {
            self.fd = fd
            self.directory = directory
            self.identity = identity
            self.hook = hook
        }

        private let name = "receipt-v1"
        private let scratch = "receipt-v1.writing"
        private let marker = "com.prgrnnr.Thoroughly.journal"
        private let limit = 8 * 1024 * 1024

        func requireIdle() throws {
            try verify()
            var info = stat()
            for file in [name, scratch] {
                guard fstatat(fd, file, &info, AT_SYMLINK_NOFOLLOW) == -1, errno == ENOENT
                else { throw Check.journal }
            }
        }

        func verify() throws {
            try PathSafety.withTarget(directory) { _, chain in
                guard let current = chain.last, current.device == identity.device,
                      current.inode == identity.inode, current.owner == identity.owner,
                      current.mode == identity.mode else { throw Check.journal }
            }
        }

        /// A crash never runs defer. Only this reserved, marked file belongs to the writer.
        /// Unrecognized contents or links must block recovery, never cause a broader cleanup.
        func discardInterruptedWrite() throws {
            var info = stat()
            if fstatat(fd, scratch, &info, AT_SYMLINK_NOFOLLOW) != 0 {
                guard errno == ENOENT else { throw Check.journal }
                return
            }
            guard info.st_mode & S_IFMT == S_IFREG else { throw Check.journal }
            let file = openat(fd, scratch, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            guard file >= 0 else { throw Check.journal }
            defer { close(file) }
            try verifyScratch(file)
            // A complete record may be the only evidence of an earlier move. A marker
            // can survive a crash just after rename. Never infer abandonment from it alone.
            guard info.st_size <= limit else { throw Check.staging }
            let data = try FileHandle(fileDescriptor: file, closeOnDealloc: false).readToEnd() ?? Data()
            guard data.count == info.st_size,
                  data.count <= 32 || !data.prefix(32).elementsEqual(SHA256.hash(data: data.dropFirst(32)))
            else { throw Check.staging }
            try removeScratch(boundTo: file)
        }

        private func removeScratch(boundTo file: Int32) throws {
            try verifyScratch(file)
            guard unlinkat(fd, scratch, 0) == 0, fsync(fd) == 0 else { throw Check.journal }
        }

        private func verifyScratch(_ file: Int32) throws {
            try verify()
            try PathSafety.rejectSharedAccess(file)
            var opened = stat(), named = stat()
            var version: UInt8 = 0
            guard fgetxattr(file, marker, &version, 1, 0, 0) == 1, version == 1,
                  fstat(file, &opened) == 0, opened.st_uid == getuid(), opened.st_dev == identity.device,
                  opened.st_mode & S_IFMT == S_IFREG, opened.st_mode & 0o777 == 0o600, opened.st_nlink == 1,
                  fstatat(fd, scratch, &named, AT_SYMLINK_NOFOLLOW) == 0,
                  PathSafety.Identity(opened, target: true) == PathSafety.Identity(named, target: true)
            else { throw Check.journal }
        }

        /// Verify the named file still denotes the private bytes we read or installed.
        /// An advisory lock alone cannot prevent changes by a non-participating process.
        private func currentVersion() throws -> Version? {
            try verify()
            let file = openat(fd, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
            if file < 0 && errno == ENOENT { return nil }
            guard file >= 0 else { throw Check.journal }
            defer { close(file) }
            try PathSafety.rejectSharedAccess(file)
            var st = stat()
            guard fstat(file, &st) == 0, st.st_uid == getuid(), st.st_mode & S_IFMT == S_IFREG,
                  st.st_mode & 0o777 == 0o600, st.st_nlink == 1, st.st_size > 32, st.st_size <= limit,
                  let data = try FileHandle(fileDescriptor: file, closeOnDealloc: false).readToEnd(),
                  data.count == st.st_size, data.prefix(32).elementsEqual(SHA256.hash(data: data.dropFirst(32)))
            else { throw Check.journal }
            var named = stat()
            let identity = PathSafety.Identity(st, target: true)
            guard fstatat(fd, name, &named, AT_SYMLINK_NOFOLLOW) == 0,
                  identity == PathSafety.Identity(named, target: true) else { throw Check.journal }
            return Version(identity: identity, data: data)
        }

        func verifyAttempt() throws {
            guard let expected, try currentVersion() == expected else { throw Check.journal }
        }

        func read() throws -> Receipt? {
            guard let version = try currentVersion() else { return nil }
            var receipt = try JSONDecoder().decode(Receipt.self, from: version.data.dropFirst(32))
            guard !receipt.items.isEmpty, !receipt.persistenceFailed, receipt.stagingBlocked == nil,
                  Set(receipt.items.map(\.id)).count == receipt.items.count,
                  receipt.items.allSatisfy({ $0.id.hasPrefix("/") && ($0.state == .moved) == ($0.destination != nil)
                      && ($0.state == .skipped) == ($0.reason != nil) }) else { throw Check.journal }
            expected = version
            receipt.recover()
            return receipt
        }

        /// Write and flush an owner-only file, then replace the previous version in one rename.
        func write(_ receipt: Receipt) throws {
            guard receipt.stagingBlocked == nil else { throw Check.staging }
            try hook(receipt)
            try verify()
            let encoded = try JSONEncoder().encode(receipt)
            let data = Data(SHA256.hash(data: encoded)) + encoded
            guard data.count <= limit else { throw Check.journal }
            let file = openat(fd, scratch, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
            guard file >= 0 else { throw Check.journal }
            defer { close(file) }
            var committed = false
            defer { if !committed { try? removeScratch(boundTo: file) } }
            var version: UInt8 = 1
            guard fsetxattr(file, marker, &version, 1, 0, XATTR_CREATE) == 0 else { throw Check.staging }
            try verifyScratch(file)
            try FileHandle(fileDescriptor: file, closeOnDealloc: false).write(contentsOf: data)
            guard fsync(file) == 0 else { throw Check.journal }
            try verifyScratch(file)
            guard try currentVersion() == expected else { throw Check.journal }
            let flags = expected == nil ? UInt32(RENAME_EXCL) : 0
            guard renameatx_np(fd, scratch, fd, name, flags) == 0 else { throw Check.journal }
            committed = true
            var installed = stat()
            guard fremovexattr(file, marker, 0) == 0, fsync(file) == 0,
                  fsync(fd) == 0, fstat(file, &installed) == 0 else { throw Check.journal }
            expected = Version(identity: PathSafety.Identity(installed, target: true), data: data)
            try verifyAttempt()
        }

        func remove() throws {
            try verifyAttempt()
            guard unlinkat(fd, name, 0) == 0, fsync(fd) == 0 else { throw Check.journal }
        }
    }
}
