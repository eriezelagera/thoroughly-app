import Darwin
import Foundation

/// Borrow the verified private directory only for the duration of a transaction.
/// Interrupted scratch files are never interpreted, promoted or removed by recovery.
struct RegistryFiles {
    private let fd: Int32
    private let directory: URL
    private let identity: PathSafety.Identity
    private let limit = 16 * 1024 * 1024

    static func withLock<T>(home: URL, directory: URL, _ operation: (Self) throws -> T) throws -> T {
        var parent = home
        for component in ["Library", "Application Support", directory.lastPathComponent] {
            try PathSafety.withTarget(parent) { fd, _ in
                guard mkdirat(fd, component, 0o700) == 0 || errno == EEXIST else { throw Check.unsafe }
            }
            parent.append(component: component, directoryHint: .isDirectory)
        }
        return try withExistingLock(directory: directory, operation)
    }

    static func withExistingLock<T>(directory: URL, watch: GuidanceWatch? = nil,
                                    _ operation: (Self) throws -> T) throws -> T {
        return try PathSafety.withTarget(directory) { fd, chain in
            guard let id = chain.last, id.mode & 0o777 == 0o700, flock(fd, LOCK_EX | LOCK_NB) == 0
            else { throw Check.unsafe }
            try watch?.add(fd)
            return try operation(Self(fd: fd, directory: directory, identity: id))
        }
    }

    func verify() throws {
        try PathSafety.withTarget(directory) { _, chain in
            guard let live = chain.last, live.device == identity.device, live.inode == identity.inode,
                  live.mode == identity.mode else { throw Check.changed }
        }
    }

    /// A temporary report may use defaults only while the original locked directory stays pristine.
    var unchanged: Bool {
        var info = stat()
        return fstat(fd, &info) == 0 && PathSafety.Identity(info, target: true) == identity
    }

    func requirePristine() throws {
        // Reopen for a fresh enumeration cursor. Even a single scratch or unknown entry vetoes defaults.
        try PathSafety.withTarget(directory) { fresh, chain in
            guard chain.last == identity, identity.mode & 0o7777 == 0o700,
                  try PathSafety.children(fresh, budget: Discovery(limit: 1)).isEmpty,
                  unchanged else { throw Check.changed }
        }
    }

    func read(_ name: String) throws -> Data? {
        try verify()
        var before = stat()
        if fstatat(fd, name, &before, AT_SYMLINK_NOFOLLOW) != 0 {
            if errno == ENOENT { return nil }
            throw Check.unsafe
        }
        guard before.st_mode & S_IFMT == S_IFREG, before.st_mode & 0o777 == 0o600,
              before.st_uid == getuid(), before.st_nlink == 1, before.st_size <= limit else { throw Check.unsafe }
        let file = openat(fd, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard file >= 0 else { throw Check.unsafe }
        defer { close(file) }
        try PathSafety.rejectSharedAccess(file)
        var opened = stat(), after = stat()
        let id = PathSafety.Identity(before, target: true)
        guard fstat(file, &opened) == 0, PathSafety.Identity(opened, target: true) == id,
              let bytes = try FileHandle(fileDescriptor: file, closeOnDealloc: false).read(upToCount: limit + 1),
              bytes.count == before.st_size, fstatat(fd, name, &after, AT_SYMLINK_NOFOLLOW) == 0,
              PathSafety.Identity(after, target: true) == id else { throw Check.changed }
        return bytes
    }

    func replace(_ name: String, expected: Data?, data: Data, validate: (Data) throws -> Void) throws {
        guard data.count <= limit else { throw Check.unsafe }
        let staging = "writing-" + UUID().uuidString
        let file = openat(fd, staging, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard file >= 0 else { throw Check.unsafe }
        defer { close(file) }
        try PathSafety.rejectSharedAccess(file)
        try FileHandle(fileDescriptor: file, closeOnDealloc: false).write(contentsOf: data)
        guard fsync(file) == 0, let written = try read(staging), written == data else { throw Check.changed }
        try validate(written)
        guard try read(name) == expected, try read(staging) == written,
              renameatx_np(fd, staging, fd, name, expected == nil ? UInt32(RENAME_EXCL) : 0) == 0,
              fsync(fd) == 0, try read(name) == data else { throw Check.changed }
    }
}
