import Darwin
import Foundation

/// Never execute from a shared installation directory. Only confirmed work creates
/// these files, and the worker owns their lifetime through exit and both EOFs.
struct InspectionCopy: Sendable {
    struct Input: Equatable, Sendable {
        let source: URL
        let path: String
        let pins: Set<String>
        let directory: PathSafety.SharedInputDirectory?
        let chain: [PathSafety.Identity]
    }

    private let parentChain: [PathSafety.Identity]
    private let inputs: [Input]
    let root: URL
    var executable: URL { root.appending(path: inputs[0].path, directoryHint: .notDirectory) }

    static func prepare(_ tool: InspectionTool) throws -> Self? {
        guard !tool.inputs.isEmpty else { return nil }
        let paths = tool.inputs.map(\.path)
        let catalog = try BuiltinCatalog.reviewed(BuiltinCatalog.resource())
        guard catalog.rules.contains(where: { $0.manager?.inspection?.files == paths })
        else { throw Check.unsafe }
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        let size = confstr(_CS_DARWIN_USER_TEMP_DIR, &buffer, buffer.count)
        guard size > 1, size <= buffer.count,
              let path = String(bytes: buffer.prefix(size - 1).map { UInt8(bitPattern: $0) }, encoding: .utf8),
              path.hasPrefix("/var/folders/") || path.hasPrefix("/private/var/folders/") else { throw Check.unsafe }
        let base = URL(fileURLWithPath: path.hasPrefix("/var/") ? "/private" + path : path, isDirectory: true)
        let chain = try PathSafety.withTarget(base, strictAncestors: true) { _, chain in
            guard let id = chain.last, id.mode & 0o777 == 0o700 else { throw Check.unsafe }
            return chain
        }
        let root = base.appending(component: "Thoroughly-" + UUID().uuidString, directoryHint: .isDirectory)
        return Self(parentChain: chain, inputs: tool.inputs, root: root)
    }

    func withFiles<T>(_ body: (() throws -> Void) throws -> T) throws -> T {
        var owned = [(URL, PathSafety.Identity)]()
        defer {
            // Never recurse, follow links, remove pre-existing files or sweep a
            // previous invocation. Unknown entries keep their directory intact.
            for (url, id) in owned.reversed() {
                try? PathSafety.withTarget(url.deletingLastPathComponent(), strictAncestors: true) { fd, _ in
                    var current = stat()
                    let directory = id.mode & S_IFMT == S_IFDIR
                    if fstatat(fd, url.lastPathComponent, &current, AT_SYMLINK_NOFOLLOW) == 0,
                       PathSafety.Identity(current, target: !directory) == id {
                        _ = unlinkat(fd, url.lastPathComponent, directory ? AT_REMOVEDIR : 0)
                    }
                }
            }
        }
        func create(_ url: URL, source: Int32? = nil) throws {
            try PathSafety.withTarget(url.deletingLastPathComponent(), strictAncestors: true) { fd, chain in
                let name = url.lastPathComponent
                if url == root {
                    guard let id = chain.last, chain.dropLast() == parentChain.dropLast(),
                          id.inode == parentChain.last?.inode,
                          id.device == parentChain.last?.device, id.mode & 0o777 == 0o700
                    else { throw Check.changed }
                }
                if let source {
                    guard fclonefileat(source, fd, name, 0) == 0 else { throw Check.unsafe }
                } else {
                    guard mkdirat(fd, name, 0o700) == 0 else { throw Check.unsafe }
                }
                var info = stat()
                guard fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { throw Check.changed }
                owned.append((url, PathSafety.Identity(info, target: source != nil)))
            }
        }
        try create(root)
        var directories = Set<URL>()
        var checks = [(Input, URL, [PathSafety.Identity])]()
        for (index, input) in inputs.enumerated() {
            let destination = root.appending(path: input.path, directoryHint: .notDirectory)
            var directory = root
            for component in input.path.split(separator: "/").dropLast() {
                directory.append(component: String(component), directoryHint: .isDirectory)
                if directories.insert(directory).inserted { try create(directory) }
            }
            try PathSafety.withInstallationInput(input.source, regular: true, directory: input.directory) { fd, chain in
                guard chain == input.chain else { throw Check.changed }
                try create(destination, source: fd)
            }
            let ids = try InspectionTool.check(destination, pins: input.pins, executable: index == 0,
                                               directory: nil, full: true)
            checks.append((input, destination, ids))
        }
        return try body {
            var config = stat()
            guard lstat(root.path + "/etc", &config) == -1, errno == ENOENT else { throw Check.changed }
            for (index, item) in checks.enumerated() {
                let ids = try InspectionTool.check(item.1, pins: item.0.pins, executable: index == 0,
                                                   directory: nil, full: false)
                guard ids == item.2 else { throw Check.changed }
            }
        }
    }
}
