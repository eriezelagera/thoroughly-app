import Foundation
import os
import Testing
@testable import ThoroughlyCore

private extension PluginStore {
    @MainActor func copyGuidance(for row: Entry, role: ManagerStrategy.Role = .cleanup,
                                 _ copy: @MainActor () -> Bool) async -> Bool {
        await copyGuidance(for: row, role: role, underExclusions: { try $0() }, current: { true }, copy)
    }
}

struct ManagerCapabilityTests {
    typealias Document = BundledPlugin.Catalog

    private func sample(_ substitutions: [(String, String)] = [], grant: Bool = false) throws -> Document {
        let bytes = try #require(BuiltinCatalog.resource())
        let base = try PluginValidator.decode(Document.self, bytes: bytes, bundled: true)
        var text = try String(contentsOf: plugins.appending(path: "fixtures/v3/manager.json"), encoding: .utf8)
        for (key, value) in substitutions {
            try #require(text.contains(key))
            text = text.replacingOccurrences(of: key, with: value)
        }
        let plugin = try JSONDecoder().decode(BundledPlugin.self, from: Data(text.utf8))
        let approval = BundledPlugin.Approval(id: plugin.id, digest: try BundledPlugin.fingerprint(plugin),
                                              inspection: grant ? base.approvals.compactMap(\.inspection).first : nil)
        return Document(schemaVersion: 3, version: base.version, plugins: base.plugins + [plugin],
                        approvals: base.approvals + [approval])
    }

    @Test func persistedLocationsSurviveCatalogFailureAndRepair() throws {
        let suite = "isolated-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let keys = [".gradle", ".npm", "Library/Developer", "Library/Caches"]
        defaults.set(keys + ["damaged"], forKey: "excludedScanLocations")
        #expect(throws: (any Error).self) { try BuiltinCatalog.reviewed(nil) }
        let prior = ReviewExclusions(defaults)
        try #require(prior.needsRepair && prior.locations.map(\.rawValue).sorted() == keys.sorted())
        var repaired = prior
        repaired.resetUnreadable()
        try repaired.saveChanges(from: prior, in: defaults)
        #expect(defaults.stringArray(forKey: "excludedScanLocations") == keys.sorted())
        #expect(!ReviewExclusions(defaults).needsRepair)
        #expect(throws: Gap.budget) { try Discovery(deadline: .now).consume() }
    }

    @Test func genericOwnerAndOptionalPreview() throws {
        for name in ["sample", "other"] {
            let input = try sample([("sample", name)])
            let rules = try BundledPlugin.declarations(in: input)
            let extra = try #require(rules.last)
            #expect(extra.additive && extra.reviewOnly && extra.manager?.inspection == nil)
            #expect(extra.components == ["Library", name, "store", "v1"])
            #expect(extra.manager?.id == "thoroughly." + name)
            let owner = try #require(input.plugins.last)
            let bytes = try JSONEncoder().encode(owner)
            #expect(throws: PluginIssue.self) { try PluginValidator.personal(bytes) }
            #expect(throws: PluginIssue.self) { try BuiltinCatalog.reviewed(bytes) }
            let baseline = Document(schemaVersion: 3, version: input.version, plugins: Array(input.plugins.dropLast()),
                                    approvals: Array(input.approvals.dropLast()))
            #expect(try BundledPlugin.declarations(in: baseline).map(\.id) == rules.dropLast().map(\.id))
        }
        #expect(PackageInspection.Action.allCases.count == 3)
    }

    @Test func repinnedDocumentCannotAcquireNativeAuthority() throws {
        // Recompute the document digest to exercise semantics independently of the outer seal.
        for (key, value) in [("manager.prune", "manager.resolve-directory"), ("manager.prune", "manager.unknown"),
                             ("\"review\"", "\"legacyFolder\""), ("\"prune\"", "\"path\""),
                             ("operationVersion\": 1", "operationVersion\": 2"), ("\"path\"", "\"path;exit\""),
                             ("\"path\"", "\"$(id)\""), ("\"path\"", "\"path test\""),
                             ("\"locate\":", "\"missing\":"), ("\"inventory\"", "\"measurement\""),
                             ("\"Library\"", "\"..\""), ("\"unavailable\"", "\"trash\""),
                             ("\"objects\": {", "\"unknownShapes\": {"), ("\"nameHex\": 30", "\"nameHex\": 0"),
                             ("\"shardHex\": 2", "\"shardHex\": 9"), ("\".info\"", "\"*.info\""),
                             ("\"manager-maintained\"", "\"installation\""), ("\"buckets\"", "\"unchecked\"")] {
            let input = try sample([(key, value)])
            #expect(throws: PluginIssue.self) { try BundledPlugin.declarations(in: input) }
        }
        let promoted = try sample(grant: true)
        #expect(throws: PluginIssue.self) { try BundledPlugin.declarations(in: promoted) }
        let reordered = Document(schemaVersion: 3, version: promoted.version,
                                 plugins: promoted.plugins.reversed(), approvals: promoted.approvals.reversed())
        #expect(throws: PluginIssue.self) { try BundledPlugin.declarations(in: reordered) }
    }

    @MainActor @Test func unavailableRowsRetainOnlyLegacyDiagnostics() async throws {
        let root = Sandbox().root
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let store = PluginStore(home: root, guidanceActivity: { throw Check.activity })
        let state = await store.load()
        let catalog = try BuiltinCatalog.reviewed(BuiltinCatalog.resource())
        for declaration in catalog.rules where !declaration.additive && declaration.manager != nil {
            let rule = declaration.resolve(home: root, version: catalog.version)
            try fm.createDirectory(at: rule.url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data([1]).write(to: rule.url)
            var request = ScanRequest()
            request.pluginToken = state.token
            let snapshot = ScanSnapshot.build(rules: [rule], activity: inactive, request: request,
                                              home: root, packageRules: [rule])
            let row = try #require(SelectionState(snapshot).visible.first)
            try #require(row.packageLayout == nil && row.pluginToken == state.token)
            #expect(await store.copyGuidance(for: row, role: .locate) { true })
            let registry = store.directory.appending(path: "registry")
            try #require(!fm.fileExists(atPath: registry.path))
            var calls = 0
            var published = false
            let created = await store.copyGuidance(for: row, role: .locate, underExclusions: { try $0() },
                                                  current: {
                calls += 1
                if calls == 2 { try? Data([1]).write(to: registry, options: .withoutOverwriting) }
                return true
            }) { published = true; return true }
            #expect(!created && !published && calls == 2)
            try fm.removeItem(at: registry)
            #expect(await store.copyGuidance(for: row, role: .preview) { true })
            #expect(await store.copyGuidance(for: row, role: .cleanup) { true } == false)
        }
    }

    /// Exercise every bundled extension through the same registry, inventory and clipboard path.
    @MainActor @Test func optInInventoryAndStaleGuidance() async throws {
        let catalog = try BuiltinCatalog.reviewed(BuiltinCatalog.resource())
        let cases = try JSONDecoder().decode([Fixture].self, from: Data(contentsOf: plugins.appending(path: "fixtures/v3/acceptance.json")))
        try #require(cases.map(\.id) == catalog.rules.filter(\.additive).map(\.id))
        for item in cases {
            let root = Sandbox().root
            let fm = FileManager.default
            try fm.createDirectory(at: root, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: root) }
            let resolve: @Sendable (Discovery, URL) -> RuleResolver = { budget, home in
                RuleResolver.resolve(mode: .caches, discovery: budget, home: home,
                                     tmp: home.appending(path: "tmp"), inventory: AppInventory())
            }
            let store = PluginStore(home: root, guidanceRules: resolve, guidanceActivity: { inactive })
            let initial = await store.load()
            let declaration = try #require(catalog.rules.first { $0.id == item.id })
            let rule = declaration.resolve(home: root, version: catalog.version)
            let manager = try #require(rule.packageManager)
            let strategy = try ManagerStrategy(manager)
            #expect(rule.reviewOnly && rule.url.path == root.path + "/" + item.path)
            #expect(strategy.manual(.locate) == item.locate)
            #expect(strategy.manual(.preview) == item.preview)
            #expect(strategy.manual(.cleanup) == item.cleanup)
            for role in [ManagerStrategy.Role.locate, .preview, .cleanup] {
                #expect(throws: Check.changed) { try strategy.inspection(role) }
            }
            #expect(throws: Check.unsafe) { try InspectionTool.resolve(manager, home: root, pinned: nil) }
            let original = try #require(initial.items.first { $0.id == item.id })
            #expect(!original.enabled && !initial.readOnly)
            let json = try original.configurationJSON()
            #expect(json.contains(manager.id))
            #expect(throws: PluginIssue.self) { try PluginValidator.personal(Data(json.utf8)) }
            let clone = try original.personalDraft(in: initial)
            #expect(clone.schemaVersion == 1 && clone.application.bundleID.isEmpty)
            let base = RuleResolver.resolve(mode: .caches, discovery: Discovery(), home: root,
                                            tmp: root.appending(path: "tmp"), inventory: AppInventory())
            try #require(base.visible.contains(rule))
            let off = try initial.applying(to: base, request: ScanRequest(), home: root, discovery: Discovery())
            #expect(!off.visible.contains(rule) && off.constraints.contains(rule.disabledBoundary()))
            let independent = Rule("Independent", "Test", root.appending(path: "unrelated"), "")
            try fm.createDirectory(at: independent.url, withIntermediateDirectories: true)
            try fm.createDirectory(at: rule.url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.createSymbolicLink(at: rule.url, withDestinationURL: rule.url)
            for dispatch in [false, true] {
                let state = try initial.applying(to: base, request: ScanRequest(), home: root,
                                                 discovery: Discovery(), dispatch: dispatch)
                let boundaries = EligibilityPolicy.Boundaries([independent] + state.constraints)
                #expect(boundaries.permits(independent))
                #expect(!boundaries.permits(rule))
            }
            #expect(!EligibilityPolicy.Boundaries([independent, rule]).permits(independent))
            try fm.removeItem(at: rule.url)
            try fm.createSymbolicLink(at: rule.url, withDestinationURL: independent.url)
            #expect(!EligibilityPolicy.Boundaries([independent] + off.constraints).permits(independent))
            let parent = rule.url.deletingLastPathComponent()
            try fm.setAttributes([.posixPermissions: 0o000], ofItemAtPath: parent.path)
            do {
                defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: parent.path) }
                for dispatch in [false, true] {
                    let state = try initial.applying(to: base, request: ScanRequest(), home: root,
                                                     discovery: Discovery(), dispatch: dispatch)
                    let boundaries = EligibilityPolicy.Boundaries([independent] + state.constraints)
                    #expect(boundaries.unresolved != nil && !boundaries.permits(independent))
                }
            }
            try fm.removeItem(at: rule.url)
            let otherManager = try #require(catalog.rules.first { !$0.additive && $0.manager != nil })
            let withVeto = try await store.setEnabled(false, id: otherManager.id, in: initial)
            let enabled = try await store.setEnabled(true, id: item.id, in: withVeto)
            #expect(await PluginStore(home: root).load() == enabled)
            var request = ScanRequest()
            request.pluginToken = enabled.token
            let on = try enabled.applying(to: base, request: request, home: root, discovery: Discovery())
            try #require(on.visible.contains(rule) && on.packageRules.contains(rule))
            func add(_ path: String) throws {
                let file = rule.url.appending(path: path)
                try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data("sample".utf8).write(to: file)
            }
            func scan(_ activity: Activity?) throws -> Entry {
                let snapshot = Review.inventory(request, activity: activity) { discovery in
                    let resolved = RuleResolver.resolve(mode: request.mode, discovery: discovery, home: root,
                                                        tmp: root.appending(path: "tmp"), inventory: AppInventory())
                    do { return try enabled.applying(to: resolved, request: request, home: root, discovery: discovery) }
                    catch {
                        Issue.record("Could not project enabled registry")
                        return RuleResolver(visible: [], constraints: [])
                    }
                }
                let selection = SelectionState(snapshot)
                return try #require(selection.visible.first { $0.rule == rule })
            }
            let buckets = try #require(manager.layout.directories)
            for bucket in buckets {
                try fm.createDirectory(at: rule.url.appending(path: bucket), withIntermediateDirectories: true)
            }
            // Both required directories exist. A loose file and otherwise
            // empty buckets cannot establish a recognized store.
            for file in item.invalidFiles {
                try add(file)
                let unfamiliar = try scan(inactive)
                #expect(unfamiliar.packageLayout == nil && !unfamiliar.selectable)
                #expect(await store.copyGuidance(for: unfamiliar) { true } == false)
                try fm.removeItem(at: rule.url.appending(path: file))
            }
            try add(try #require(item.files.first))
            if buckets.count > 1 {
                let missing = try scan(inactive)
                #expect(missing.packageLayout == nil)
            }
            for file in item.files.dropFirst() { try add(file) }
            for file in item.invalidFiles {
                try add(file)
                let mixed = try scan(inactive)
                #expect(mixed.packageLayout == nil)
                #expect(await store.copyGuidance(for: mixed) { true } == false)
                try fm.removeItem(at: rule.url.appending(path: file))
            }
            // A combining mark after the path separator belongs to the bucket name.
            let bucket = try #require(buckets.first)
            let originalBucket = rule.url.appending(path: bucket)
            let disguised = rule.url.appending(path: "\u{0301}" + bucket)
            try fm.moveItem(at: originalBucket, to: disguised)
            let spoof = try scan(inactive)
            #expect(spoof.packageLayout == nil && !spoof.selectable)
            #expect(await store.copyGuidance(for: spoof) { true } == false)
            try fm.moveItem(at: disguised, to: originalBucket)
            let row = try scan(inactive)
            #expect(row.packageLayout == manager && !row.selectable)
            #expect(throws: (any Error).self) { try Review.authorize(row, activity: inactive) }
            #expect(await store.copyGuidance(for: row) { true })
            let registry = store.directory.appending(path: "registry")
            let originalBytes = try Data(contentsOf: registry)
            for replace in [false, true] {
                var calls = 0
                var published = false
                let stale = await store.copyGuidance(for: row, role: .cleanup, underExclusions: { try $0() },
                                                     current: {
                    calls += 1
                    if calls == 2 {
                        if replace {
                            try? fm.moveItem(at: registry, to: root.appending(path: "saved"))
                        } else {
                            try? Data([1]).write(to: registry)
                        }
                    }
                    return true
                }) { published = true; return true }
                #expect(!stale && !published && calls == 2)
                if replace {
                    try fm.moveItem(at: root.appending(path: "saved"), to: registry)
                } else {
                    #expect(try Data(contentsOf: registry) == Data([1]))
                    try originalBytes.write(to: registry)
                }
                #expect(await store.copyGuidance(for: row) { true })
            }
            var large = row
            large.subdirectories = Array(repeating: "shard", count: Entry.guidanceWatchLimit)
            #expect(large.exceedsGuidanceLimit)
            #expect(!manager.supportsGuidance(for: large, role: .cleanup))
            #expect(!manager.supportsGuidance(for: large, role: .locate))
            let legacy = try #require(catalog.rules.first {
                !$0.additive && $0.manager != nil && $0.id != otherManager.id
            }).resolve(home: root, version: catalog.version)
            var diagnostic = Entry(rule: legacy, bytes: 0, files: 0, modified: nil, block: "Unknown",
                                   fingerprint: Data(), chain: [])
            diagnostic.pluginToken = enabled.token
            let reviewing = OSAllocatedUnfairLock(initialState: false)
            let startsDuringReview = PluginStore(home: root, guidanceRules: resolve, guidanceActivity: {
                reviewing.withLock { $0 } ? Activity(files: [], processes: Set(rule.processes)) : inactive
            })
            var publishedAfterStart = false
            let startedCopy = await startsDuringReview.copyGuidance(for: row, role: .cleanup,
                underExclusions: { try $0() }, current: {
                    reviewing.withLock { $0 = true }
                    return true
                }) { publishedAfterStart = true; return true }
            #expect(reviewing.withLock { $0 } && !startedCopy && !publishedAfterStart)
            for stallWalk in [false, true] {
                for cancel in [false, true] {
                    let release = DispatchSemaphore(value: 0)
                    defer { release.signal() }
                    let (started, signal) = AsyncStream<Bool>.makeStream()
                    let (drain, done) = AsyncStream<Bool>.makeStream()
                    let stalled = PluginStore(home: root, guidanceTimeout: .milliseconds(800), guidanceRules: resolve,
                        duringGuidanceWalk: { visit in
                            if stallWalk && visit == 1 {
                                signal.yield(true)
                                _ = release.wait(timeout: .now() + 4)
                            }
                        }, guidanceActivity: {
                            if !stallWalk {
                                signal.yield(true)
                                _ = release.wait(timeout: .now() + 4)
                                done.finish()
                                throw Check.activity
                            }
                            return inactive
                        })
                    let began = ContinuousClock.now
                    var copied = false
                    let task = Task { @MainActor in
                        defer { signal.finish() }
                        return await stalled.copyGuidance(for: row, role: .cleanup, underExclusions: { work in
                            defer { done.finish() }
                            try work()
                        }, current: { true }) { copied = true; return true }
                    }
                    var events = started.makeAsyncIterator()
                    try #require(await events.next() == true)
                    if cancel { task.cancel() }
                    #expect(await task.value == false)
                    #expect(ContinuousClock.now - began < .seconds(2))
                    #expect(await stalled.copyGuidance(for: row) { true } == false)
                    if !stallWalk {
                        #expect(await stalled.copyGuidance(for: diagnostic, role: .locate) { true })
                        #expect(await stalled.copyGuidance(for: diagnostic, role: .preview) { true })
                    }
                    release.signal()
                    for await _ in drain {}
                    #expect(!copied)
                }
            }
            let broken = Rule("Later", "Test", root.appending(path: "zz"), "")
            try Data([1]).write(to: broken.url)
            let partial = ScanSnapshot.build(rules: [rule, broken], activity: inactive, request: request,
                                             home: root, packageRules: [rule])
            try #require(partial.coverage != .complete)
            let early = try #require(SelectionState(partial).visible.first { $0.rule == rule })
            #expect(early.packageLayout == manager && !early.permitsGuidance)
            #expect(await store.copyGuidance(for: early) { true } == false)
            let busy = try scan(Activity(files: [], processes: Set(rule.processes)))
            #expect(await store.copyGuidance(for: busy) { true } == false)
            let unknown = try scan(nil)
            #expect(await store.copyGuidance(for: unknown) { true } == false)
            let active = PluginStore(home: root, guidanceActivity: { Activity(files: [], processes: Set(rule.processes)) })
            #expect(await active.copyGuidance(for: row) { true } == false)
            let denied = PluginStore(home: root, guidanceActivity: { throw Check.activity })
            #expect(await denied.copyGuidance(for: row) { true } == false)
            let nested = rule.url.appending(path: try #require(item.files.first)).deletingLastPathComponent()
            let alias = otherManager.resolve(home: root, version: catalog.version).url
            try fm.createDirectory(at: alias.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.createSymbolicLink(at: alias, withDestinationURL: rule.url)
            #expect(await store.copyGuidance(for: row) { true } == false)
            try fm.removeItem(at: alias)
            #expect(await store.copyGuidance(for: row) { true })
            let lateAlias = root.appending(path: "Library/Caches/com.example.newalias")
            let unrelated = root.appending(path: "Library/Other/stable")
            try fm.createDirectory(at: unrelated, withIntermediateDirectories: true)
            for sibling in [lateAlias, alias] {
                let target = sibling == lateAlias ? "../Other/stable" : unrelated.path
                try fm.createSymbolicLink(atPath: sibling.path, withDestinationPath: target)
                #expect(await store.copyGuidance(for: row) { true })
                var checks = 0
                var leaked = false
                let retargeted = await store.copyGuidance(for: row, role: .cleanup, underExclusions: { try $0() },
                                                          current: {
                    checks += 1
                    if checks == 2 {
                        try? fm.removeItem(at: sibling)
                        try? fm.createSymbolicLink(at: sibling, withDestinationURL: rule.url)
                    }
                    return true
                }) { leaked = true; return true }
                #expect(!retargeted && !leaked && checks == 2)
                #expect(try fm.destinationOfSymbolicLink(atPath: sibling.path) == rule.url.path)
                try fm.removeItem(at: sibling)
            }
            let changingRules = PluginStore(home: root, guidanceRules: { budget, home in
                let base = resolve(budget, home)
                try? FileManager.default.createSymbolicLink(at: lateAlias, withDestinationURL: rule.url)
                return base
            }, guidanceActivity: { inactive })
            #expect(await changingRules.copyGuidance(for: row) { true } == false)
            try fm.removeItem(at: lateAlias)
            #expect(await store.copyGuidance(for: row) { true })
            for sibling in [lateAlias, alias] {
                let racing = PluginStore(home: root, guidanceRules: resolve, duringGuidanceWalk: { _ in
                    try? FileManager.default.createSymbolicLink(at: sibling, withDestinationURL: rule.url)
                }, guidanceActivity: { inactive })
                var copied = false
                let accepted = await racing.copyGuidance(for: row) {
                    copied = true
                    return true
                }
                #expect(!accepted && !copied)
                try #require(fm.fileExists(atPath: sibling.path))
                try fm.removeItem(at: sibling)
                #expect(await store.copyGuidance(for: row) { true })
            }
            for sibling in [lateAlias, alias] {
                var reviews = 0
                var copied = false
                let accepted = await store.copyGuidance(for: row, role: .cleanup, underExclusions: { try $0() },
                                                       current: {
                    reviews += 1
                    if reviews == 2 { try? fm.createSymbolicLink(at: sibling, withDestinationURL: rule.url) }
                    return true
                }) { copied = true; return true }
                #expect(!accepted && !copied && reviews == 2)
                try #require(fm.fileExists(atPath: sibling.path))
                try fm.removeItem(at: sibling)
                #expect(await store.copyGuidance(for: row) { true })
            }
            let protected = nested.appending(path: "password.txt")
            let last = item.files.count
            let nestedRace = PluginStore(home: root, guidanceRules: resolve, duringGuidanceWalk: { visit in
                if visit == last { try? Data([1]).write(to: protected, options: .withoutOverwriting) }
            }, guidanceActivity: { inactive })
            var published = false
            let result = await nestedRace.copyGuidance(for: row) { published = true; return true }
            #expect(!published && !result)
            try #require(fm.fileExists(atPath: protected.path))
            try fm.removeItem(at: protected)
            let rescanned = try scan(inactive)
            #expect(await store.copyGuidance(for: rescanned) { true })
            let changing = PluginStore(home: root, guidanceRules: resolve, guidanceActivity: {
                try Data("synthetic".utf8).write(to: protected)
                return inactive
            })
            #expect(await changing.copyGuidance(for: rescanned) { true } == false)
            try #require(fm.fileExists(atPath: protected.path))
            #expect(await store.copyGuidance(for: row) { true } == false)
            let unsafe = try scan(inactive)
            #expect(await store.copyGuidance(for: unsafe) { true } == false)
            try fm.removeItem(at: protected)
            let restored = try scan(inactive)
            #expect(await store.copyGuidance(for: restored) { true })
            let moved = root.appending(path: "retired")
            try fm.moveItem(at: rule.url, to: moved)
            try fm.createDirectory(at: rule.url, withIntermediateDirectories: false)
            #expect(await store.copyGuidance(for: restored) { true } == false)
            try fm.removeItem(at: rule.url)
            try fm.moveItem(at: moved, to: rule.url)
            let first = rule.url.appending(path: try #require(item.files.first))
            let link = root.appending(path: "shared")
            try fm.linkItem(at: first, to: link)
            let shared = try scan(inactive)
            #expect(await store.copyGuidance(for: shared) { true } == false)
            try add("unexpected/file")
            let changed = try scan(inactive)
            #expect(changed.packageLayout == nil && !changed.selectable)
            try fm.removeItem(at: link)
            try fm.removeItem(at: rule.url.appending(path: "unexpected"))
            let latest = try scan(inactive)
            #expect(await store.copyGuidance(for: latest) { true })
            let disabled = try await store.setEnabled(false, id: item.id, in: enabled)
            #expect(await store.copyGuidance(for: latest) { true } == false)
            for name in ["registry", "previous"] {
                let bytes = try Data(contentsOf: store.directory.appending(path: name))
                let envelope = try #require(JSONSerialization.jsonObject(with: bytes.dropFirst(32)) as? [String: Any])
                #expect(envelope["optIns"] == nil)
                #expect(!String(decoding: bytes.dropFirst(32), as: UTF8.self).contains(item.id))
            }
            let reopened = PluginStore(home: root)
            let prior = await reopened.load()
            try #require(prior == disabled)
            let legacyID = try #require(catalog.rules.first { !$0.additive }).id
            let saved = try await reopened.setEnabled(false, id: legacyID, in: prior)
            #expect(saved.items.first { $0.id == legacyID }?.enabled == false)
            let again = try await reopened.setEnabled(true, id: item.id, in: saved)
            try fm.moveItem(at: rule.url, to: moved)
            try fm.createSymbolicLink(at: rule.url, withDestinationURL: independent.url)
            let guarded = try await reopened.setEnabled(false, id: item.id, in: again)
            try #require(!guarded.readOnly && guarded.items.first { $0.id == item.id }?.enabled == false)
            for name in ["registry", "previous"] {
                let bytes = try Data(contentsOf: store.directory.appending(path: name))
                let body = try #require(JSONSerialization.jsonObject(with: bytes.dropFirst(32)) as? [String: Any])
                #expect(body["optIns"] == nil)
                #expect((body["requiredBoundaries"] as? [String: String])?[item.id] == manager.revision)
            }
            try fm.removeItem(at: rule.url)
            let compatible = try await reopened.setEnabled(true, id: legacyID, in: guarded)
            #expect(await reopened.load() == compatible)
            for name in ["registry", "previous"] {
                let bytes = try Data(contentsOf: store.directory.appending(path: name))
                let body = try #require(JSONSerialization.jsonObject(with: bytes.dropFirst(32)) as? [String: Any])
                #expect(body["requiredBoundaries"] == nil)
            }
        }
    }

    struct Fixture: Decodable {
        let id, path, locate, preview, cleanup: String
        let files, invalidFiles: [String]
    }
}
