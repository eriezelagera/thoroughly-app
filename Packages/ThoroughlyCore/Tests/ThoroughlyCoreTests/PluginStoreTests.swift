import CryptoKit
import Foundation
import Testing
@testable import ThoroughlyCore

struct PluginStoreTests {
    @Test func v1StartsCleanWithoutAdoptingDevelopmentState() async throws {
        try await fixture { root, store in
            let legacy = root.appending(path: "Library/Application Support/com.prgrnnr.Thoroughly.Plugins")
            try FileManager.default.createDirectory(at: legacy, withIntermediateDirectories: true)
            let old = legacy.appending(path: "registry")
            let bytes = Data("pre-release state".utf8)
            try bytes.write(to: old)
            let initial = await store.load()
            #expect(!initial.readOnly && !initial.items.isEmpty && initial.items.allSatisfy { $0.source == .builtin })
            let changed = try await store.setEnabled(false, id: "steam-cache", in: initial)
            #expect(await PluginStore(home: root).load() == changed)
            #expect(try Data(contentsOf: old) == bytes)
        }
    }

    @Test func configurationAndClonesUseOnlyReviewedData() async throws {
        try await fixture { _, store in
            let state = await store.load()
            let data = try #require(BuiltinCatalog.resource())
            let catalog = try JSONDecoder().decode(BundledPlugin.Catalog.self, from: data)
            for item in state.items {
                let owner = try #require(catalog.plugins.first { $0.rules[item.id] != nil })
                let json = try item.configurationJSON()
                let actual = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? NSDictionary
                let expected = try JSONSerialization.jsonObject(with: JSONEncoder().encode(owner)) as? NSDictionary
                #expect(actual == expected)
                let clone = try item.personalDraft(in: state)
                #expect(clone.id != item.id && clone.version == "1.0.0")
                #expect(clone.application.bundleID == (owner.detection["bundleID"] ?? ""))
                #expect(clone.mode == .standard && clone.intelligence == nil)
                #expect(Set(clone.rules.map(\.id)) == Set(owner.rules.keys))
                #expect(clone.rules.allSatisfy { $0.root == "userCaches" && $0.components.isEmpty && $0.extensions.isEmpty })
                #expect(throws: (any Error).self) { try clone.json() }
            }
            let stale = try #require(state.items.first)
            var edited = stale
            edited.enabled.toggle()
            #expect(throws: (any Error).self) { try edited.personalDraft(in: state) }
            #expect(await store.load() == state)
        }
    }

    @Test func personalCloneStripsIntelligenceAndNeverReplacesSource() throws {
        let base = PluginDocument.draft(example: true)
        let doc = PluginDocument(schemaVersion: 1, id: base.id, version: "3.1.0", name: base.name,
            minimumOS: "14.0", maximumOS: nil, mode: .hybrid, application: base.application, rules: base.rules,
            intelligence: .init(task: "classify", instructionID: "classify-v1", signals: ["age"], guidance: nil))
        let bytes = try doc.json()
        let revision = PluginStore.Revision(bytes, app: URL(fileURLWithPath: "/Applications/Example.app"))
        let item = PluginStore.Item(source: .personal, id: doc.id, enabled: false, active: revision)
        let state = PluginStore.State(items: [item], readOnly: false, token: Data([1]))
        let json = try item.configurationJSON()
        #expect(try PluginDocument.importing(Data(json.utf8)) == doc)
        let clone = try item.personalDraft(in: state)
        #expect(clone.id != doc.id && clone.version == "1.0.0" && clone.minimumOS == doc.minimumOS)
        #expect(clone.rules == doc.rules && clone.application == doc.application)
        #expect(clone.mode == .standard && clone.intelligence == nil)
        #expect(try PluginDocument.importing(clone.json()) == clone)
        #expect(item.active?.bytes == bytes)
    }

    private func fixture(_ operation: (URL, PluginStore) async throws -> Void) async throws {
        let root = Sandbox().root
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try await operation(root, PluginStore(home: root))
    }

    @Test func v1RegistryKeepsDisabledRulesAndBackupAcrossCatalogMigration() async throws {
        try await fixture { root, store in
            _ = await store.load()
            let registry = store.directory.appendingPathComponent("registry")
            let previous = store.directory.appendingPathComponent("previous")
            let legacy = "b2dcdedccc52170763d1797e51e36c822f8f11e88041e89bbd3a645a4eb03ed2"
            let ids = ["npm-packages", "npx-tools", "brew-downloads", "pip-downloads", "gradle-jars",
                       "steam-cache", "steam-code", "air-downloads", "air-artifacts", "air-code", "air-web",
                       "codex-cache", "codex-js", "uv-packages", "xcode-sdk", "xcode-module", "xcode-stat"]
            func v1(disabled: String?) throws -> Data {
                let items: [[String: Any]] = ids.map { ["id": $0, "source": "builtin", "enabled": $0 != disabled] }
                let body = try JSONSerialization.data(withJSONObject: [
                    "catalog": legacy, "format": 1, "generation": UUID().uuidString, "items": items
                ], options: .sortedKeys)
                return Data(SHA256.hash(data: body)) + body
            }
            let data = try v1(disabled: "steam-cache")
            let backup = try v1(disabled: nil)
            for (url, bytes) in [(registry, data), (previous, backup)] {
                try bytes.write(to: url, options: .withoutOverwriting)
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            }
            let reopened = PluginStore(home: root)
            let disabled = await reopened.load()
            let newIDs = try Set(BuiltinCatalog.reviewed(BuiltinCatalog.resource()).rules.filter(\.additive).map(\.id))
            try #require(!disabled.readOnly && disabled.items.filter { !newIDs.contains($0.id) }.map(\.id) == ids + [BuiltinCatalog.workspaceID])
            #expect(disabled.items.filter { !$0.enabled && !newIDs.contains($0.id) }.map(\.id) == ["steam-cache"])
            #expect(try Data(contentsOf: registry) == data)
            #expect(try Data(contentsOf: previous) == backup)
            let next = try await reopened.setEnabled(false, id: "npm-packages", in: disabled)
            #expect(next.items.filter { !$0.enabled && !newIDs.contains($0.id) }.map(\.id) == ["npm-packages", "steam-cache"])
            #expect(try Data(contentsOf: previous) == data)
            let saved = try Data(contentsOf: registry)
            let envelope = try #require(JSONSerialization.jsonObject(with: saved.dropFirst(32)) as? [String: Any])
            #expect(envelope["catalog"] as? String == legacy)
        }
    }

    @Test func mobileWorkspaceSwitchPreservesFullRegistryAndRecovery() async throws {
        try await fixture { root, store in
            let initial = await store.load()
            let registry = store.directory.appendingPathComponent("registry")
            let previous = store.directory.appendingPathComponent("previous")
            // Fill all persisted slots without a series of writes to the registry.
            let full = try await store.change(initial) { items in
                for number in 0..<47 {
                    let id = "personal.paper\(number)"
                    let data = try paper([("paper-studio", id)])
                    let revision = PluginStore.Revision(data, app: root.appendingPathComponent("Paper.app"))
                    items.append(.init(source: .personal, id: id, enabled: false, active: revision))
                }
            }
            let bytes = try Data(contentsOf: registry)
            let legacy = try #require(JSONSerialization.jsonObject(with: bytes.dropFirst(32)) as? [String: Any])
            #expect((legacy["items"] as? [Any])?.count == 64)
            #expect(legacy["workspaceDisabled"] == nil)
            #expect(await PluginStore(home: root).load() == full)
            #expect(try Data(contentsOf: registry) == bytes)
            let off = try await store.setEnabled(false, id: BuiltinCatalog.workspaceID, in: full)
            #expect(try Data(contentsOf: previous) == bytes)
            let second = try await store.setEnabled(false, id: "steam-cache", in: off)
            #expect(await PluginStore(home: root).load() == second)
            #expect(second.items.first { $0.id == BuiltinCatalog.workspaceID }?.enabled == false)
            #expect(second.items.filter { $0.source == .personal }.count == 47)
            try Data("corrupt".utf8).write(to: registry)
            let recovered = await PluginStore(home: root).load()
            #expect(recovered.readOnly && recovered.items == off.items)
        }
    }

    @Test func relaunchConflictAndDisabledUpdate() async throws {
        try await fixture { root, store in
            let initial = await store.load()
            let other = PluginStore(home: root)
            let app = root.appendingPathComponent("Studio.app")
            let first = try await store.publish(paper(), app: app, replacing: nil, in: initial)
            let id = "paper-studio"
            #expect(await other.load() == first)
            await #expect(throws: (any Error).self) { try await other.setEnabled(false, id: id, in: initial) }
            await #expect(throws: (any Error).self) {
                try await other.publish(paper(), app: app, replacing: nil, in: first)
            }
            let disabled = try await store.setEnabled(false, id: id, in: first)
            let next = try await other.publish(paper([("1.0.0","1.0.1")]), app: app, replacing: id, in: disabled)
            let item = try #require(next.items.first { $0.id == id })
            #expect(!item.enabled)
            #expect(try item.previous?.bytes == paper())
            await #expect(throws: (any Error).self) {
                try await store.publish(paper(), app: app, replacing: id, in: next)
            }
            let cleared = try await store.remove(id, in: next)
            #expect(!cleared.items.contains { $0.id == id })
        }
    }

    @Test func bundledGroupCommitsOnceOrLeavesAllRulesUnchanged() async throws {
        try await fixture { root, store in
            let original = await store.load()
            let bundle = "com.apple.dt.xcode"
            func group(_ state: PluginStore.State) -> [PluginStore.Item] {
                state.items.filter { $0.bundledApplicationID?.lowercased() == bundle }
            }
            let rules = group(original)
            try #require(rules.count == 3)
            let mixed = try await store.setEnabled(false, id: rules[0].id, in: original)
            let off = try await store.setEnabled(false, bundledGroup: group(mixed), in: mixed)
            #expect(group(off).allSatisfy { !$0.enabled })
            let ids = Set(rules.map(\.id))
            #expect(off.items.filter { !ids.contains($0.id) } == original.items.filter { !ids.contains($0.id) })
            #expect(await PluginStore(home: root).load() == off)

            let other = try #require(off.items.first { $0.bundledApplicationID?.lowercased() != bundle })
            for invalid in [Array(group(off).dropLast()), group(off) + [other], rules] {
                await #expect(throws: Check.changed) {
                    try await store.setEnabled(true, bundledGroup: invalid, in: off)
                }
            }
            await #expect(throws: Check.changed) {
                try await store.setEnabled(true, bundledGroup: group(mixed), in: mixed)
            }
            let failing = PluginStore(home: root, beforeReplace: { throw POSIXError(.ENOSPC) })
            await #expect(throws: (any Error).self) {
                try await failing.setEnabled(true, bundledGroup: group(off), in: off)
            }
            #expect(await store.load() == off)
            let on = try await store.setEnabled(true, bundledGroup: group(off), in: off)
            #expect(on.items == original.items)
        }
    }

    @Test func immutableIdentityAndReadOnlyRecovery() async throws {
        try await fixture { root, store in
            let initial = await store.load()
            let id = try #require(initial.items.first?.id)
            let disabled = try await store.setEnabled(false, id: id, in: initial)
            await #expect(throws: (any Error).self) { try await store.remove(id, in: disabled) }
            _ = try await store.setEnabled(true, id: id, in: disabled)
            let file = store.directory.appendingPathComponent("registry")
            for corruption in [Data(), Data("not a registry".utf8), Data(repeating: 1, count: 60)] {
                try corruption.write(to: file)
                let previous = await PluginStore(home: root).load()
                #expect(previous.readOnly)
                #expect(previous.items == disabled.items)
                await #expect(throws: (any Error).self) { try await store.setEnabled(true, id: id, in: previous) }
                #expect(try Data(contentsOf: file) == corruption)
            }
        }
    }

    @Test func lowSpaceInterruptedReplaceAndUnknownVersion() async throws {
        try await fixture { root, store in
            let state = await store.load()
            let id = try #require(state.items.first?.id)
            let first = try await store.setEnabled(false, id: id, in: state)
            for error in [POSIXError(.ENOSPC), POSIXError(.EINTR)] {
                let failing = PluginStore(home: root, beforeReplace: { throw error })
                await #expect(throws: (any Error).self) { try await failing.setEnabled(true, id: id, in: first) }
                #expect(await PluginStore(home: root).load() == first)
            }
            let file = store.directory.appendingPathComponent("registry")
            let bytes = try Data(contentsOf: file)
            let changed = String(decoding: bytes.dropFirst(32), as: UTF8.self)
                .replacingOccurrences(of: #""format":1"#, with: #""format":2"#)
            let payload = Data(changed.utf8)
            try (Data(SHA256.hash(data: payload)) + payload).write(to: file)
            #expect(await store.load().readOnly)
        }
    }
}

extension PluginStoreTests {
    @Test func previewRequiresExactReviewAndRestartKeepsOnlyLockedMatches() async throws {
        try await fixture { root, _ in
            let store = PluginStore(home: root, discovery: .init(inventory: { _ in .init(installations: []) },
                                                                   clock: { PaperStudio.observed }))
            let initial = await store.load()
            let app = root.appendingPathComponent("Studio.app")
            try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents"), withIntermediateDirectories: true)
            let plist = ["CFBundlePackageType": "APPL", "CFBundleIdentifier": "com.paperstudio.mac",
                         "CFBundleShortVersionString": "2.0"]
            try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
                .write(to: app.appendingPathComponent("Contents/Info.plist"))
            let folder = root.appendingPathComponent("Library/Caches/com.paperstudio.mac/Thumbnails")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appendingPathComponent("preview.heic")
            try Data("untouched".utf8).write(to: file)
            try FileManager.default.setAttributes([.modificationDate: PaperStudio.observed], ofItemAtPath: file.path)
            var draft = PluginDocument.draft(example: true)
            let zero = try await store.preview(draft, app: app, in: initial)
            #expect(zero.matches.isEmpty)
            try FileManager.default.setAttributes([.creationDate: Date(timeIntervalSince1970: 1000), .modificationDate: Date(timeIntervalSince1970: 1000)], ofItemAtPath: file.path)
            await #expect(throws: (any Error).self) { try await store.save(draft, reviewed: zero, replacing: nil) }
            let preview = try await store.preview(draft, app: app, in: initial)
            #expect(preview.matches.count == 1)
            let original = draft
            draft.rules[0].minimumAgeDays = 50
            await #expect(throws: (any Error).self) { try await store.save(draft, reviewed: preview, replacing: nil) }
            let saved = try await store.save(original, reviewed: preview, replacing: nil)
            let relaunched = await PluginStore(home: root).load()
            #expect(relaunched == saved)
            let discovery = Discovery()
            let base = RuleResolver(visible: [], constraints: [])
            let result = try relaunched.applying(to: base, request: ScanRequest(now: PaperStudio.observed), home: root, discovery: discovery)
            let snapshot = ScanSnapshot.build(rules: result.visible, activity: inactive, constraints: result.constraints)
            #expect(snapshot.entries.count == 1 && snapshot.entries.allSatisfy { !$0.selectable })
            #expect(snapshot.entries.allSatisfy { !$0.independent && $0.rule.reviewOnly })
            #expect(SelectionState(snapshot).selected.isEmpty)
            let otherApp = root.appendingPathComponent("Other.app")
            try FileManager.default.copyItem(at: app, to: otherApp)
            for (drop, count) in [(app, 1), (otherApp, 0)] {
                let request = ScanRequest(dropped: drop, now: PaperStudio.observed, confirmedInventory: true)
                let resolved = try relaunched.applying(to: base, request: request, home: root, discovery: Discovery())
                let filtered = Review.inventory(request, activity: inactive) { _ in resolved }
                #expect(filtered.entries.count == count)
                #expect(filtered.entries.allSatisfy { !$0.selectable })
            }
            let overlap = Rule("Protected", "Test", folder, "Recovery", reviewOnly: true)
            let protected = try relaunched.applying(to: RuleResolver(visible: [overlap], constraints: []),
                                                     request: ScanRequest(now: PaperStudio.observed), home: root, discovery: Discovery())
            #expect(!EligibilityPolicy.permits(overlap, among: protected.visible + protected.constraints))
            let disabled = try await store.setEnabled(false, id: original.id, in: saved)
            let empty = try disabled.applying(to: base, request: ScanRequest(), home: root, discovery: Discovery())
            #expect(empty.visible.isEmpty)
            #expect(try Data(contentsOf: file) == Data("untouched".utf8))
        }
    }

    @Test func disabledDeclarationStillVetoesAndStalePolicyCannotDispatch() async throws {
        try await fixture { root, store in
            let initial = await store.load()
            let catalog = try BuiltinCatalog.reviewed(BuiltinCatalog.resource())
            let declaration = try #require(catalog.rules.first)
            let rule = declaration.resolve(home: root, version: catalog.version)
            let disabled = try await store.setEnabled(false, id: declaration.id, in: initial)
            let base = RuleResolver(visible: [rule], constraints: [])
            let result = try disabled.applying(to: base, request: ScanRequest(), home: root, discovery: Discovery())
            #expect(result.visible.isEmpty)
            #expect(result.constraints.contains(rule))
            #expect(throws: Check.self) {
                try store.withPolicy { state, _ in
                    try state.require(initial.token)
                }
            }
        }
    }
}

extension PluginStoreTests {
    @Test func lossAfterFirstSaveNeverLooksLikeFreshDefaults() async throws {
        for install in [true, false] {
            try await fixture { root, store in
                let initial = await store.load()
                let firstID = try #require(initial.items.first?.id)
                if install {
                    _ = try await store.publish(paper(), app: root.appendingPathComponent("Studio.app"),
                                                replacing: nil, in: initial)
                } else {
                    _ = try await store.setEnabled(false, id: firstID, in: initial)
                }
                let file = store.directory.appendingPathComponent("registry")
                try FileManager.default.moveItem(at: file, to: root.appendingPathComponent("retained"))
                let reopened = PluginStore(home: root)
                let recovery = await reopened.load()
                #expect(recovery.readOnly)
                #expect(throws: (any Error).self) { try reopened.withPolicy { _, _ in } }
                await #expect(throws: (any Error).self) { try await reopened.setEnabled(false, id: firstID, in: initial) }
                #expect(!FileManager.default.fileExists(atPath: file.path))
            }
        }
    }

    @Test func registryDriftSkipsSecondDispatchKeepingFirstReceipt() throws {
        try Sandbox().run { sandbox in
            let store = PluginStore(home: sandbox.root)
            var calls = [URL]()
            let receipt = try store.withPolicy { _, verify in
                try withoutActuallyEscaping(verify) { check in
                    try TrashCoordinator(journal: sandbox.journal, rules: { _ in sandbox.rules },
                        activity: { inactive }, withCurrentPolicy: check, move: { url in
                            calls.append(url)
                            try Data("broken".utf8).write(to: store.directory.appendingPathComponent("registry"))
                            return sandbox.root.appendingPathComponent("fake-destination")
                        }).run(sandbox.entries())
                }
            }
            #expect(calls.count == 1)
            #expect(receipt.items.map(\.state) == [.moved, .skipped])
            #expect(try sandbox.journal.load()?.items.map(\.state) == [.moved, .skipped])
        }
    }

    @Test func symlinkAndCrossProcessConflictPreserveUnrelatedBytes() async throws {
        try await fixture { root, store in
            let initial = await store.load()
            let id = try #require(initial.items.first?.id)
            let outside = root.appendingPathComponent("unrelated")
            let sentinel = Data("unrelated".utf8)
            try sentinel.write(to: outside)
            let file = store.directory.appendingPathComponent("registry")
            try FileManager.default.createSymbolicLink(at: file, withDestinationURL: outside)
            #expect(await store.load().readOnly)
            await #expect(throws: (any Error).self) { try await store.setEnabled(false, id: id, in: initial) }
            #expect(try Data(contentsOf: outside) == sentinel)
        }
    }
}
