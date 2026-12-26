import Darwin
import Foundation

/// Observations only. Compiled into the copied package, never the application.
public enum ProbeCore {
    public struct Anchor: Codable, Equatable {
        fileprivate let identities: [[UInt64]]
    }

    /// Require the exact generated folder and two real descendants. No path fallback.
    public static func anchor(_ root: URL) throws -> Anchor {
        let flags = O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW
        var descriptor = open(root.path, flags)
        guard descriptor >= 0 else { throw Gap.denied }
        defer { close(descriptor) }
        var ids = [[UInt64]]()
        for component in ["", "Parent", "Child"] {
            if !component.isEmpty {
                let next = openat(descriptor, component, flags)
                guard next >= 0 else { throw Check.unsafe }
                close(descriptor)
                descriptor = next
            }
            var st = stat()
            guard fstat(descriptor, &st) == 0, st.st_uid == getuid(), st.st_uid != 0,
                  ids.isEmpty || UInt64(st.st_dev) == ids.first?.first else { throw Check.unsafe }
            ids.append([UInt64(st.st_dev), UInt64(st.st_ino), UInt64(st.st_uid)])
        }
        return Anchor(identities: ids)
    }

    public static func inspect(_ url: URL, expected: Anchor, stale: Bool,
                               start: () -> Bool, stop: () -> Void) -> Bool {
        guard !stale, start() else { return false }
        defer { stop() }
        return (try? anchor(url)) == expected
    }

    /// Exercise negative decisions without driving the system permission UI.
    public static func exercise(_ root: URL) throws {
        let fm = FileManager.default
        let original = try anchor(root)
        let data = try JSONEncoder().encode(original)
        let saved = try JSONDecoder().decode(Anchor.self, from: data)
        var starts = 0
        var stops = 0
        func check(stale: Bool = false, granted: Bool = true) -> Bool {
            inspect(root, expected: saved, stale: stale, start: {
                starts += 1
                return granted
            }, stop: { stops += 1 })
        }
        guard !check(stale: true), starts == 0, !check(granted: false), stops == 0,
              check(), stops == 1 else { throw Check.unsafe }
        let parent = root.appendingPathComponent("Parent")
        let child = parent.appendingPathComponent("Child")
        let old = parent.appendingPathComponent("Old")
        try fm.moveItem(at: child, to: old)
        guard !check() else { throw Check.unsafe }
        try fm.createDirectory(at: child, withIntermediateDirectories: false)
        guard !check() else { throw Check.unsafe }
        let retired = root.appendingPathComponent("Retired")
        try fm.moveItem(at: parent, to: retired)
        try fm.createDirectory(at: parent, withIntermediateDirectories: false)
        try fm.moveItem(at: retired.appendingPathComponent("Old"), to: child)
        guard !check(), starts == 5, stops == 4 else { throw Check.unsafe }
    }

    public static func observations(_ root: URL, journalRoot: URL) -> String {
        let visible = (try? anchor(root)) != nil
        let child = root.appendingPathComponent("Parent/Child")
        let path = (try? PathSafety.withTarget(child) { _, _ in true }) == true
        let rules = RuleResolver.resolve(leftovers: false, discovery: Discovery(),
                                         home: root, tmp: root, inventory: AppInventory())
        let scoped = rules.visible.contains { $0.url.path.hasPrefix(root.path + "/Library/") }
        let activity = (try? Activity.current()) != nil
        let journal = MoveJournal(directory: journalRoot)
        let recovered: Bool
        do {
            let id = try journal.exclusive { store in
                if let existing = try store.read() { return existing.id }
                let row = Entry(rule: Rule("Fixture", "Tests", child, "Generated"),
                                bytes: 0, files: 0, modified: nil, block: nil, fingerprint: Data(), chain: [])
                var batch = Receipt([row])
                batch.items[0].state = .attempting
                try store.write(batch)
                return batch.id
            }
            let pending = try journal.load()
            recovered = pending?.id == id && pending?.items.first?.state == .uncertain
        } catch { recovered = false }
        return "relative=\(visible) absolute=\(path) catalogPrefix=\(scoped) activityParsed=\(activity) interrupted=\(recovered)"
    }
}
