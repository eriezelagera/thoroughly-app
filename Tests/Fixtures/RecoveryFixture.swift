import CryptoKit
import Darwin
import Foundation

/// Compiled exclusively into the fixture copy of Core. No user paths or OS Trash calls.
public enum RecoveryFixture {
    public static func scopedReceipt(_ entries: [Entry], moved: Bool, saveFailed: Bool = false) -> Receipt {
        var receipt = Receipt(entries)
        receipt.persistenceFailed = saveFailed
        if moved {
            receipt.items[0].state = .moved
            receipt.items[0].destination = URL(fileURLWithPath: "/Example/.Trash/Preview")
        }
        return receipt
    }

    private static func sample(_ title: String, locked: Bool = false) -> Entry {
        let url = URL(fileURLWithPath: "/Example/Library/Caches/" + title, isDirectory: true)
        var row = Entry(rule: Rule(title, "Tests", url, "Sample", reviewOnly: locked),
                     bytes: 4096, files: 1, modified: nil, block: locked ? "Protected" : nil,
                     fingerprint: Data(), chain: [])
        if locked { row.accessState = .protected }
        return row
    }

    private static let args = CommandLine.arguments

    public static func websiteInventory(_ request: ScanRequest) -> ScanSnapshot {
        ScanSnapshot(request, .complete, entries: safari())
    }

    public static func inspectedInventory(_ request: ScanRequest) -> ScanSnapshot {
        let row = sample("Preview • Covers")
        let leaf = Leaf(id: .init(volume: 1, file: 1), url: row.rule.url.appendingPathComponent("Cover image.webp"),
                        parents: [], fingerprint: "fixture", allocated: row.bytes)
        let finding = Finding(leaf: leaf, app: row.appName, category: row.category, impact: row.rule.note,
                              status: .eligible(.wholeFolder), matches: [row.rule])
        return ScanSnapshot(request, .complete, entries: [row], findings: [finding])
    }

    public static func pathInventory(conflict: Bool = false) -> ScanSnapshot {
        let identifiers = conflict ? ["com.paperstudio.mac", "com.example.other"] : ["com.paperstudio.mac"]
        let rows = identifiers.map { id in
            let folder = URL(fileURLWithPath: "/Example/Cache Files/" + id, isDirectory: true)
            return Entry(rule: Rule("Studio", "Images", folder, "Previews", iconBundleID: id),
                         bytes: 4096, files: 1, modified: nil, block: nil, fingerprint: Data(), chain: [])
        }
        return ScanSnapshot(ScanRequest(), .complete, entries: rows)
    }

    static func safari() -> [Entry] {
        let sizes = [("header-background.webp", 84), ("product-gallery.avif", 56), ("thumbnail-sprite.png", 20)]
        var rows = sizes.map { name, mb in
            let url = URL(fileURLWithPath: "/Example/Safari/Website Cache/Images/" + name)
            return Entry(rule: Rule("Safari • Website Cache", "Website Cache", url,
                                    "Copies of website images. Pages may load more slowly on your next visit.",
                                    unit: .independentFile, payload: .web,
                                    explanation: RuleExplanation(source: "Simulated Safari example", pattern: "Website Cache · Images",
                                        purpose: "Copies of website images.", impact: "Pages may need to download them again.",
                                        disclaimer: "Generated example data."),
                                    iconBundleID: "com.apple.Safari"),
                         bytes: Int64(mb) * 1_000_000, files: 1, modified: Date(timeIntervalSince1970: 1_750_000_000),
                         block: nil, fingerprint: Data(), chain: [])
        }
        let cookies = Rule("Safari • Cookies", "Cookies and Site Data",
                           URL(fileURLWithPath: "/Example/Safari/Cookies"), "Keeps sign-ins.", reviewOnly: true,
                           iconBundleID: "com.apple.Safari")
        var locked = Entry(rule: cookies, bytes: 2_000_000, files: 1, modified: nil,
                           block: "Protected", fingerprint: Data(), chain: [])
        locked.accessState = .protected
        rows.append(locked)
        return rows
    }

    private static var generated: URL {
        journal.directory.deletingLastPathComponent().appendingPathComponent("access-" + journal.directory.lastPathComponent)
    }

    /// Only this process's generated access scenario may change the open review's identity.
    public static func replaceReviewedPreview(_ reviewed: URL) throws {
        guard Bundle.main.bundleIdentifier == "local.thoroughly.EmptyFixture",
              args.contains("--access"), args.contains("--revoke"),
              let index = args.firstIndex(of: "--journal"), args.indices.contains(index + 1),
              let id = UUID(uuidString: args[index + 1]), args[index + 1] == id.uuidString,
              generated.lastPathComponent == "access-recovery-" + id.uuidString,
              reviewed.path.utf8.elementsEqual(generated.appendingPathComponent("Preview").path.utf8)
        else { throw Check.unsafe }
        try replacePreview(in: generated)
    }

    /// Retain the old directory and create a different one at the reviewed spelling.
    /// Neither operation may follow a link or overwrite an existing destination.
    static func replacePreview(in parent: URL) throws {
        try PathSafety.withTarget(parent) { fd, _ in
            func directory(_ name: String) throws -> ino_t {
                var info = stat()
                guard fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0,
                      info.st_mode & S_IFMT == S_IFDIR, info.st_uid == getuid()
                else { throw Check.unsafe }
                return info.st_ino
            }
            let original = try directory("Preview")
            guard renameatx_np(fd, "Preview", fd, "Replaced", UInt32(RENAME_EXCL)) == 0,
                  mkdirat(fd, "Preview", 0o700) == 0,
                  try directory("Replaced") == original, try directory("Preview") != original
            else { throw Check.unsafe }
        }
    }

    public static func accessInventory(_ request: ScanRequest, generated: URL) throws -> ScanSnapshot {
        let fm = FileManager.default
        let path = generated.appendingPathComponent("Preview")
        try fm.createDirectory(at: path, withIntermediateDirectories: true)
        let granted = request.inspection?.accepts(path) == true
        var row = Entry(rule: Rule("Demo • Preview", "Images", path, "Generated previews."),
                        bytes: granted ? 4096 : 0, files: granted ? 1 : 0, modified: nil,
                        block: granted ? nil : "Access needed", fingerprint: Data(), chain: [])
        if !granted {
            row.accessState = .needed
            row.inspectionTarget = InspectionTarget(path)
            return ScanSnapshot(request, .partial([.denied]), entries: [row, sample("Thumbnails")])
        }
        return ScanSnapshot(request, .complete, entries: [row])
    }

    public static func preview(_ request: ScanRequest, busy: Bool) -> ScanSnapshot {
        var row = sample("Preview")
        if busy {
            row = Entry(rule: row.rule, bytes: row.bytes, files: 1, modified: nil,
                        block: "In use", fingerprint: Data(), chain: [])
            row.accessState = .inUse
        }
        return ScanSnapshot(request, .complete, entries: [row])
    }

    static func discoveryInventory(_ request: ScanRequest, store: PluginStore, now: Date) -> ScanSnapshot {
        // This fixture has no leftover rules. Never widen a scoped request.
        guard request.mode != .leftovers, request.dropped == nil, request.inspection == nil,
              !request.confirmedInventory, request.pluginToken == nil else {
            return ScanSnapshot(request, .failed(.unavailable))
        }
        do {
            // Freeze the plugin age cutoff only. The scan belongs to the caller's generation.
            let matchingRequest = ScanRequest(now: now)
            return try store.withPolicy { state, verify in
                let rules = try state.applying(to: RuleResolver(visible: [], constraints: []),
                    request: matchingRequest, home: store.home, discovery: Discovery())
                let result = Review.inventory(request, activity: Activity(files: [], processes: [])) { _ in rules }
                try verify { check in try check() }
                return result
            }
        } catch { return ScanSnapshot(request, .failed(.unavailable)) }
    }

    private static func webInventory(_ request: ScanRequest) -> ScanSnapshot {
        guard let catalog = try? BuiltinCatalog.reviewed(BuiltinCatalog.resource()) else {
            return ScanSnapshot(request, .failed(.catalog))
        }
        var entries = [Entry]()
        var findings = [Finding]()
        for item in catalog.rules where ["codex-cache", "steam-cache"].contains(item.id) {
            let rule = item.resolve(home: URL(fileURLWithPath: "/Example", isDirectory: true), version: catalog.version)
            let prefix = item.id == "steam-cache" ? "Cache_Data/" : ""
            let names = ["index", "index-dir/the-real-index", "0123456789abcdef_0"]
            var row = Entry(rule: rule, bytes: 12288, files: names.count, modified: nil,
                            block: "Protected", fingerprint: Data(), chain: [])
            row.accessState = .protected
            row.subdirectories = [rule.id + "/" + prefix + "index-dir"]
            if !prefix.isEmpty { row.subdirectories.append(rule.id + "/Cache_Data") }
            entries.append(row)
            for name in names {
                let leaf = Leaf(id: .init(volume: 1, file: ino_t(findings.count + 1)),
                                url: rule.url.appendingPathComponent(prefix + name),
                                parents: [], fingerprint: "fixture", allocated: 4096)
                findings.append(Finding(leaf: leaf, app: rule.app, category: rule.category,
                                        impact: rule.note, status: row.status, matches: [rule]))
            }
        }
        return ScanSnapshot(request, .partial([.inventory]), entries: entries, findings: findings)
    }

    /// Exercise the actual evidence projection with generated empty files and injected activity.
    public static func managerScan(_ request: ScanRequest, using coordinator: ScanCoordinator,
                                   activityKnown: Bool) async -> ScanSnapshot {
        let policy = await plugins.load()
        return await coordinator.scan(request) { invocation in
            var pinned = invocation
            pinned.pluginToken = policy.token
            do {
                let catalog = try BuiltinCatalog.reviewed(BuiltinCatalog.resource())
                let rules = catalog.rules.filter { ["brew-downloads", "uv-packages"].contains($0.id) }
                    .map { $0.resolve(home: pluginRoot, version: catalog.version) }
                for rule in rules {
                    let names = rule.packageManager == .homebrew
                        ? [String(repeating: "a", count: 64) + "--tool.tar.gz"]
                        : ["CACHEDIR.TAG", "wheels-v8/sample.whl"]
                    for name in names {
                        let url = rule.url.appendingPathComponent(name)
                        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                               withIntermediateDirectories: true)
                        try Data().write(to: url, options: .atomic)
                    }
                }
                let activity = activityKnown ? Activity(files: [], processes: ["uvx"]) : nil
                return Review.inventory(pinned, activity: activity) { discovery in
                    let base = RuleResolver(visible: rules, constraints: [])
                    do {
                        return try policy.applying(to: base, request: pinned, home: pluginRoot, discovery: discovery)
                    } catch {
                        discovery.record(.registry)
                        return RuleResolver(visible: [], constraints: [])
                    }
                }
            } catch { return ScanSnapshot(invocation, .failed(.unsafe)) }
        }
    }

    public static func managerInventory(_ request: ScanRequest) -> ScanSnapshot {
        guard let catalog = try? BuiltinCatalog.reviewed(BuiltinCatalog.resource()) else {
            return ScanSnapshot(request, .failed(.catalog))
        }
        var entries = [Entry]()
        var findings = [Finding]()
        // The unhosted clipboard test uses the same private registry and token
        // as the review model. The window-only example has no copy authority.
        let example = args.contains("--manager-guides")
        let root = example ? URL(fileURLWithPath: "/Example", isDirectory: true) : pluginRoot
        let samples = [
            "brew-downloads": [String(repeating: "a", count: 64) + "--tool.tar.gz"],
            "uv-packages": ["CACHEDIR.TAG", "wheels-v8/sample.whl"],
            "xcode-module": [".tombstone", "tombstone"]
        ]
        if !example {
            do {
                var pinned = request
                let state = try plugins.withPolicy { state, _ in state }
                pinned.pluginToken = state.token
                var rules = [Rule]()
                for item in catalog.rules {
                    guard let names = samples[item.id] else { continue }
                    let rule = item.resolve(home: root, version: catalog.version)
                    rules.append(rule)
                    for name in names {
                        let file = rule.url.appending(path: name)
                        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                                                                withIntermediateDirectories: true)
                        try Data().write(to: file)
                    }
                }
                return Review.inventory(pinned, activity: Activity(files: [], processes: [])) { discovery in
                    do {
                        return try state.applying(to: RuleResolver(visible: rules, constraints: []),
                                                  request: pinned, home: root, discovery: discovery)
                    } catch {
                        discovery.record(.registry)
                        return RuleResolver(visible: [], constraints: [])
                    }
                }
            } catch { return ScanSnapshot(request, .failed(.unsafe)) }
        }
        for item in catalog.rules {
            guard let names = samples[item.id] else { continue }
            let rule = item.resolve(home: root, version: catalog.version)
            var row = Entry(rule: rule, bytes: Int64(names.count * 4096), files: names.count, modified: nil,
                            block: "Protected", fingerprint: Data(), chain: [])
            row.accessState = .protected
            // Model the complete, idle inventory for the window-only example.
            // Empty identity, fingerprint and token cannot authorize publication.
            row.permitsGuidance = rule.packageManager != nil
            if item.id == "uv-packages" { row.subdirectories = [rule.id + "/wheels-v8"] }
            entries.append(row)
            for name in names {
                let leaf = Leaf(id: .init(volume: 1, file: ino_t(findings.count + 1)),
                                url: rule.url.appendingPathComponent(name), parents: [], fingerprint: "fixture", allocated: 4096)
                findings.append(Finding(leaf: leaf, app: rule.app, category: rule.category,
                                        impact: rule.note, status: row.status, matches: [rule]))
            }
        }
        return ScanSnapshot(request, .complete, entries: entries, findings: findings)
    }

    public static func inventory(_ request: ScanRequest, partial: Bool = false) -> ScanSnapshot {
        if args.contains("--manager-guides") { return managerInventory(request) }
        if args.contains("--web-confidence") { return webInventory(request) }
        if args.contains("--combined") {
            guard request.mode == .combined, request.inspection == nil, request.dropped == nil else {
                return ScanSnapshot(request, .failed(.denied))
            }
            let rule = Rule("Old Studio", "Leftovers", URL(fileURLWithPath: "/Example/Library/Caches/org.example.old"),
                            "No matching app found.", finding: "Possible leftover")
            let old = Entry(rule: rule, bytes: 4096, files: 1, modified: nil, block: nil, fingerprint: Data(), chain: [])
            return ScanSnapshot(request, .complete, entries: [sample("Preview"), old])
        }
        if args.contains("--discovery") {
            return discoveryInventory(request, store: plugins, now: paper.now)
        }
        if args.contains("--catalog") {
            guard let catalog = try? BuiltinCatalog.reviewed(BuiltinCatalog.resource()),
                  let item = catalog.rules.first(where: { $0.manager == .uv }) else {
                return ScanSnapshot(request, .failed(.catalog))
            }
            let rule = item.resolve(home: URL(fileURLWithPath: "/Example", isDirectory: true), version: catalog.version)
            let entry = Entry(rule: rule, bytes: 4096, files: 1, modified: nil, block: rule.note,
                              fingerprint: Data(), chain: [])
            return ScanSnapshot(request, .complete, entries: [entry])
        }
        if args.contains("--observation") {
            let url = URL(fileURLWithPath: "/Example/Studio/Images/preview.webp")
            let rule = Rule("Studio", "Previews", url, "Example observation", reviewOnly: true, unit: .observation)
            let file = Entry(rule: rule, bytes: 4096, files: 1, modified: nil, block: "Review only",
                             fingerprint: Data(), chain: [])
            return ScanSnapshot(request, .complete, entries: [file])
        }
        if args.contains("--inspected-file") { return inspectedInventory(request) }
        if args.contains("--safari") { return websiteInventory(request) }
        if args.contains("--access") {
            if args.contains("--revoke"), request.inspection == nil {
                // Refuse to adopt any pre-existing sample, including one from a previous launch.
                do {
                    try FileManager.default.createDirectory(at: generated, withIntermediateDirectories: false,
                                                            attributes: [.posixPermissions: 0o700])
                } catch { return ScanSnapshot(request, .failed(.unavailable)) }
            }
            return (try? accessInventory(request, generated: generated)) ?? ScanSnapshot(request, .failed(.unavailable))
        }
        if args.contains("--busy") {
            let marker = generated.appendingPathExtension("seen")
            let busy = !FileManager.default.fileExists(atPath: marker.path)
            if busy { try? Data().write(to: marker, options: .withoutOverwriting) }
            return preview(request, busy: busy)
        }
        if CommandLine.arguments.contains("--rows") {
            return ScanSnapshot(request, .complete, entries: [
                sample("Preview"), sample("Thumbnails"), sample("Protected settings", locked: true)
            ])
        }
        return ScanSnapshot(request, partial || args.contains("--partial") ? .partial([.denied]) : .complete)
    }

    private static var journal: MoveJournal {
        let args = CommandLine.arguments
        let value = args.firstIndex(of: "--journal").flatMap { args.dropFirst($0 + 1).first }
        let name = value.flatMap(UUID.init(uuidString:))?.uuidString ?? "manual"
        return MoveJournal(directory: Bundle.main.bundleURL.deletingLastPathComponent()
            .appendingPathComponent("recovery-" + name, isDirectory: true))
    }

    public static func simulate(_ entries: [Entry]) throws -> Receipt {
        if args.contains("--safari") || args.contains("--access") {
            let whitelist = args.contains("--safari") ? Set(safari().prefix(3).map(\.id)) :
                [generated.appendingPathComponent("Preview").path]
            guard !entries.isEmpty, Set(entries.map(\.id)).isSubset(of: whitelist),
                  entries.allSatisfy(\.selectable) else { throw Check.unsafe }
            return try simulatedBatch(entries, journal: journal, replaced: args.contains("--replaced"),
                                      revoked: args.contains("--loss")) { _ in }
        }
        guard CommandLine.arguments.contains("--rows"),
              entries.map(\.id) == [sample("Preview").id, sample("Thumbnails").id] else { throw Check.unsafe }
        return try writePartial(in: journal)
    }

    static func simulatedBatch(_ entries: [Entry], journal: MoveJournal, replaced: Bool,
                               revoked: Bool, adapter: (String) -> Void) throws -> Receipt {
        try journal.exclusive { store in
            guard try store.read() == nil else { throw Check.journal }
            var result = Receipt(entries)
            for (i, entry) in entries.enumerated() {
                if revoked || (replaced && i == 0) {
                    result.items[i].state = .skipped
                    result.items[i].reason = .changed
                } else {
                    adapter(entry.id)
                    result.items[i].state = .moved
                    result.items[i].destination = URL(fileURLWithPath: "/Example/.Trash/" + entry.rule.url.lastPathComponent)
                }
            }
            try store.write(result)
            return result
        }
    }

    static func writePartial(in journal: MoveJournal) throws -> Receipt {
        let entries = [sample("Preview"), sample("Thumbnails")]
        return try journal.exclusive { store in
            guard try store.read() == nil else { throw Check.journal }
            var record = Receipt(entries)
            record.items[0].state = .moved
            record.items[0].destination = URL(fileURLWithPath: "/Example/.Trash/Preview 2")
            record.items[1].state = .skipped
            record.items[1].reason = .changed
            try store.write(record)
            return record
        }
    }

    public static func recover() throws -> Receipt? {
        try recover(in: journal, seed: CommandLine.arguments.contains("--seed-recovery"))
    }

    static func recover(in journal: MoveJournal, seed: Bool) throws -> Receipt? {
        if seed {
            try journal.exclusive { store in
                guard try store.read() == nil else { return }
                let rows = ["Preview", "Images", "Thumbnails"].map { sample($0) }
                var record = Receipt(rows)
                record.items[0].state = .moved
                record.items[0].destination = URL(fileURLWithPath: "/Example/.Trash/Preview 2")
                record.items[1].state = .attempting
                try store.write(record)
            }
        }
        return try journal.load()
    }

    public static func dismiss(_ receipt: Receipt) throws { try journal.dismiss(receipt.id) }
}

extension RecoveryFixture {
    private static let pluginRoot: URL = {
        if Bundle.main.bundleIdentifier != "local.thoroughly.EmptyFixture" {
            guard let path = realpath(FileManager.default.temporaryDirectory.path, nil) else { fatalError() }
            defer { free(path) }
            return URL(fileURLWithPath: String(cString: path), isDirectory: true)
                .appendingPathComponent("plugins-" + UUID().uuidString)
        }
        let name = journal.directory.lastPathComponent.dropFirst("recovery-".count)
        return Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("plugins-" + name)
    }()

    private static let agedFiles = DiscoveryCoordinator(inventory: { _ in .init(installations: []) },
                                                       clock: { PaperStudio.observed })
    public static let plugins: PluginStore = {
        try? FileManager.default.createDirectory(at: pluginRoot, withIntermediateDirectories: false)
        if args.contains("--discovery") {
            return PluginStore(home: pluginRoot, discovery: .init(inventory: { _ in
                .init(installations: [paper.app])
            }, clock: { paper.now }))
        }
        if args.contains("--community"), args.contains("--plugins"),
           Bundle.main.bundleIdentifier == "local.thoroughly.EmptyFixture",
           UUID(uuidString: String(pluginRoot.lastPathComponent.dropFirst(8))) != nil {
            return PluginStore(home: pluginRoot, discovery: agedFiles, client: try? fixtureCatalog())
        }
        return PluginStore(home: pluginRoot, discovery: agedFiles, guidanceRules: { budget, home in
            RuleResolver.resolve(mode: .caches, discovery: budget, home: home,
                                 tmp: home.appending(path: "tmp"), inventory: AppInventory())
        }, guidanceActivity: { Activity(files: [], processes: []) })
    }()

    private static let paper = PaperStudio(root: pluginRoot)

    /// Fresh, unhosted binding fixture. Never share a registry with the P5 tests.
    public static func discoveryBinding(withFolders: Bool = true) throws -> (URL, PluginStore) {
        guard Bundle.main.bundleIdentifier != "local.thoroughly.EmptyFixture" else { throw Check.unsafe }
        let sample = PaperStudio(root: pluginRoot.appendingPathComponent(UUID().uuidString))
        try sample.prepare(withFolders: withFolders)
        return (sample.app, PluginStore(home: sample.root, discovery: .init(inventory: { _ in
            .init(installations: [sample.app])
        }, clock: { sample.now })))
    }

    public static func reopenDiscovery(_ store: PluginStore) -> ScanSnapshot {
        discoveryInventory(ScanRequest(), store: PluginStore(home: store.home), now: paper.now)
    }

    public static func discoveryApp() throws -> URL {
        guard Bundle.main.bundleIdentifier == "local.thoroughly.EmptyFixture", args.contains("--discovery"),
              UUID(uuidString: String(pluginRoot.lastPathComponent.dropFirst(8))) != nil else { throw Check.unsafe }
        _ = plugins
        try PathSafety.withTarget(pluginRoot) { _, _ in }
        if !FileManager.default.fileExists(atPath: paper.plist.path) { try paper.prepare() }
        return paper.app
    }

    /// Create the fixture once. A relaunch must retain the original file unchanged.
    public static func pluginExample() throws -> (URL, String) {
        // The discovery fixture already owns the generated Paper Studio installation.
        if args.contains("--discovery") { return (try discoveryApp(), paper.id) }
        guard Bundle.main.bundleIdentifier != "local.thoroughly.EmptyFixture" || args.contains("--plugins"),
              UUID(uuidString: String(pluginRoot.lastPathComponent.dropFirst(8))) != nil else { throw Check.unsafe }
        _ = plugins
        try PathSafety.withTarget(pluginRoot) { _, _ in }
        let app = pluginRoot.appendingPathComponent("Paper Studio.app")
        let folder = pluginRoot.appendingPathComponent("Library/Caches/com.paperstudio.mac/Thumbnails")
        let file = folder.appendingPathComponent("page.heic")
        let fm = FileManager.default
        if !fm.fileExists(atPath: file.path) {
            try fm.createDirectory(at: app.appendingPathComponent("Contents"), withIntermediateDirectories: true)
            let info = ["CFBundlePackageType": "APPL", "CFBundleIdentifier": "com.paperstudio.mac",
                        "CFBundleShortVersionString": "1.0"]
            try PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0)
                .write(to: app.appendingPathComponent("Contents/Info.plist"), options: .withoutOverwriting)
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("generated preview".utf8).write(to: file, options: .withoutOverwriting)
            try fm.setAttributes([.creationDate: Date(timeIntervalSince1970: 1000), .modificationDate: Date(timeIntervalSince1970: 1000)], ofItemAtPath: file.path)
        }
        return (app, "com.paperstudio.mac")
    }
}

extension RecoveryFixture {
    public static func catalogBinding() throws -> PluginStore {
        guard Bundle.main.bundleIdentifier != "local.thoroughly.EmptyFixture" else { throw Check.unsafe }
        _ = plugins
        let root = pluginRoot.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        return PluginStore(home: root, discovery: agedFiles, client: try fixtureCatalog(root))
    }

    /// Keep only the generated public key across the offline relaunch.
    private static func fixtureCatalog(_ directory: URL = pluginRoot) throws -> CatalogClient {
        try PathSafety.withTarget(directory) { _, _ in }
        let publicKey = directory.appendingPathComponent("fixture-public")
        if args.contains("--offline") {
            let bytes = try Data(contentsOf: publicKey)
            return CatalogClient(verifier: CatalogVerifier(keys: [1: bytes])) { _ in throw URLError(.notConnectedToInternet) }
        }
        let key = Curve25519.Signing.PrivateKey()
        try key.publicKey.rawRepresentation.write(to: publicKey, options: .withoutOverwriting)
        let example = try Contribution.redacted(.draft(example: true))
        let first = String(decoding: example, as: UTF8.self).replacingOccurrences(of: "community.example", with: "community.paper")
        let second = first.replacingOccurrences(of: "1.0.0", with: "2.0.0")
            .replacingOccurrences(of: "\"heic\"", with: "\"heic\",\"png\"")
            .replacingOccurrences(of: "small previews", with: "small and large previews")
        let assets = [Data(first.utf8), Data(second.utf8)]
        var releases = [CatalogRelease](), indexes = [Data]()
        for (i, asset) in assets.enumerated() {
            let value = try Contribution.validate(asset)
            releases.append(.init(id: value.document.id, version: value.document.version,
                commit: String(repeating: String(i + 1), count: 40), digest: CatalogRelease.digest(asset)))
            let bytes = try CatalogJSON.encode(CatalogManifest(schema: 1, sequence: i + 1, releases: releases, revoked: []))
            indexes.append(try CatalogJSON.encode(SignedCatalog(epoch: 1, manifest: bytes, signature: key.signature(for: bytes))))
        }
        let feed = SampleFeed(indexes, assets)
        return CatalogClient(verifier: CatalogVerifier(keys: [1: key.publicKey.rawRepresentation])) { url in
            await feed.fetch(url)
        }
    }

    private actor SampleFeed {
        let indexes, assets: [Data]
        var count = 0
        init(_ indexes: [Data], _ assets: [Data]) { self.indexes = indexes; self.assets = assets }
        func fetch(_ url: URL) -> Data {
            if url == CatalogClient.index {
                defer { count += 1 }
                return indexes[min(count, 1)]
            }
            return assets[min(max(0, count - 1), 1)]
        }
    }
}

// Legacy regression fixtures identify the two original reviewed installations by
// their supported action sets. No shipping code refers to fixture aliases.
extension PackageManager {
    public static var homebrew: Self { PackageInspection.Action.allCases.first { $0.manager.inspection?.actions.count == 1 }!.manager }
    public static var uv: Self { PackageInspection.Action.allCases.first { $0.role == .preview }!.manager }
}
