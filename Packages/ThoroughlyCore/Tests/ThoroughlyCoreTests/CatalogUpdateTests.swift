import Foundation
import Testing
@testable import ThoroughlyCore

extension SignedSample {
    func store(_ home: URL, sequence: Int = 1, versions: Int = 1, revoked: [String] = [],
               badAsset: Bool = false, offline: Bool = false,
               beforeReplace: @escaping @Sendable () throws -> Void = {}) throws -> PluginStore {
        let index = try sign((1...versions).map(release), sequence: sequence, revoked: revoked)
        let asset = try asset(versions)
        let expected = CatalogClient.repository + commit(versions) + "/Plugins/community/community.paper.json"
        let client = CatalogClient(verifier: trust) { url in
            if offline { throw URLError(.notConnectedToInternet) }
            if url == CatalogClient.index { return index }
            guard url.absoluteString == expected else { throw URLError(.badURL) }
            return badAsset ? Data([1]) : asset
        }
        let discovery = DiscoveryCoordinator(inventory: { _ in .init(installations: []) }, clock: { PaperStudio.observed })
        return PluginStore(home: home, discovery: discovery, client: client, beforeReplace: beforeReplace)
    }
}

// Revocation fixtures wait synchronously for async work under a held policy lease.
// Keep those waits from competing for the same worker pool across cases.
@Suite(.serialized)
struct CatalogUpdateTests {
    private let sample = SignedSample()
    private func fixture(_ test: (URL, URL, PluginStore) async throws -> Void) async throws {
        let root = Sandbox().root
        let app = root.appendingPathComponent("Paper Studio.app")
        let folder = root.appendingPathComponent("Library/Caches/com.paperstudio.mac/Thumbnails")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let info = ["CFBundleIdentifier": "com.paperstudio.mac", "CFBundlePackageType": "APPL",
                    "CFBundleShortVersionString": "2.1"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0)
            .write(to: app.appendingPathComponent("Contents/Info.plist"))
        for type in ["png", "heic"] {
            let file = folder.appendingPathComponent("sample." + type)
            try Data("fixture".utf8).write(to: file)
            try FileManager.default.setAttributes([.creationDate: Date(timeIntervalSince1970: 1000), .modificationDate: Date(timeIntervalSince1970: 1000)], ofItemAtPath: file.path)
        }
        try await test(root, app, sample.store(root))
    }

    @Test func explicitScopeReviewStaleUpdateAndOfflineRollback() async throws {
        try await fixture { root, app, store in
            let state = try await store.refreshCatalog()
            let offer = try #require(state.offers.first)
            #expect(!state.items.contains { $0.source == .community })
            let add = try await store.review(offer, app: app, in: state)
            #expect(add.matches == 1)
            let one = try await store.approve(add)
            let first = try #require(one.items.last)
            #expect(first.source == .community)
            let base = RuleResolver(visible: [], constraints: [])
            let inventory = try one.applying(to: base, request: ScanRequest(now: PaperStudio.observed), home: root, discovery: Discovery())
            #expect(inventory.visible.count == 1 && inventory.visible.allSatisfy(\.reviewOnly))
            #expect(inventory.visible[0].explanation.source.contains("Community"))
            let update = try sample.store(root, sequence: 2, versions: 2)
            let staged = try await update.refreshCatalog()
            #expect(staged.items == one.items)
            let two = try #require(staged.offers.first)
            let review = try await update.review(two, app: app, in: staged)
            #expect(review.matches == 2)
            let disabled = try await update.setEnabled(false, id: first.id, in: staged)
            await #expect(throws: (any Error).self) { try await update.approve(review) }
            let next = try await update.approve(update.review(two, app: app, in: disabled))
            #expect(next.items.last?.enabled == false)
            let offline = try sample.store(root, offline: true)
            await #expect(throws: (any Error).self) { try await offline.refreshCatalog() }
            #expect(await offline.load() == next)
            let rollback = try #require(next.rollback(for: first.id))
            let restored = try await offline.approve(offline.review(rollback, app: app, in: next))
            #expect(restored.items.last?.active == first.active)
            #expect(restored.sequence == 2)
            await #expect(throws: (any Error).self) { try await store.refreshCatalog() }
            #expect(await offline.load() == restored)
        }
    }

    @Test func interruptedAssetPreservesRevocationAndPriorApproval() async throws {
        try await fixture { root, app, store in
            let state = try await store.refreshCatalog()
            let first = try await store.approve(store.review(state.offers[0], app: app, in: state))
            let id = try #require(first.items.last?.id)
            let breaking = try sample.store(root, sequence: 2, versions: 2, badAsset: true)
            await #expect(throws: (any Error).self) { try await breaking.refreshCatalog() }
            let pending = await store.load()
            #expect(pending.items == first.items && pending.offers.isEmpty && pending.sequence == 2)
            #expect(pending.savedCatalog.map(\.document.version) == ["1.0.0"])
            let retry = try sample.store(root, sequence: 2, versions: 2)
            let fetched = try await retry.client!.fetch()
            #expect(try retry.client!.verifier.open(fetched) == pending.index?.manifest)
            let staged = try await retry.refreshCatalog()
            let review = try await retry.review(staged.offers[0], app: app, in: staged)
            let failing = try sample.store(root, beforeReplace: { throw POSIXError(.ENOSPC) })
            await #expect(throws: (any Error).self) { try await failing.approve(review) }
            #expect(await store.load() == staged)
            let second = try await retry.approve(review)
            let old = try #require(second.rollback(for: id))
            let stale = try await retry.review(old, app: app, in: second)
            let revoke = try sample.store(root, sequence: 3, versions: 3,
                revoked: [sample.release().digest, sample.release(2).digest], badAsset: true)
            await #expect(throws: (any Error).self) { try await revoke.refreshCatalog() }
            let safe = await store.load()
            #expect(safe.sequence == 3 && safe.revoked(id) && safe.items.last?.enabled == false)
            #expect(safe.rollback(for: id) == nil && safe.savedCatalog.isEmpty)
            await #expect(throws: (any Error).self) { try await retry.approve(stale) }
            await #expect(throws: (any Error).self) { try await retry.setEnabled(true, id: id, in: safe) }
            await #expect(throws: (any Error).self) { try await retry.refreshCatalog() }
            #expect(await store.load() == safe)
        }
    }

    @Test func cancellationAndUnconfiguredTransport() async throws {
        let root = Sandbox().root
        let unconfigured = PluginStore(home: root)
        #expect(!unconfigured.catalogAvailable)
        await #expect(throws: (any Error).self) { try await unconfigured.refreshCatalog() }
        let signed = try sample.sign([sample.release()])
        let client = CatalogClient(verifier: sample.trust) { _ in
            withUnsafeCurrentTask { $0?.cancel() }
            return signed
        }
        let cancelled = PluginStore(home: root, client: client)
        let task = Task { try await cancelled.refreshCatalog() }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(!FileManager.default.fileExists(atPath: root.path))
    }
}

extension CatalogUpdateTests {
    @Test func freshRevocationStopsNextTargetAndPreservesFirstOutcome() throws {
        try Sandbox().run { sandbox in
            let store = try sample.store(sandbox.root)
            let revoked = try sample.store(sandbox.root, sequence: 2, revoked: [sample.release().digest])
            var calls = [URL]()
            let receipt = try store.withPolicy { state, verify in
                try withoutActuallyEscaping(verify) { check in
                    var journal = sandbox.journal
                    journal.beforeWrite = { receipt in
                        guard receipt.items.map(\.state) == [.moved, .pending] else { return }
                        let gate = DispatchSemaphore(value: 0)
                        Task.detached(priority: .userInitiated) {
                            defer { gate.signal() }
                            do {
                                _ = try await store.setEnabled(false, id: state.items[0].id, in: state)
                                Issue.record("Publication entered a confirmed operation")
                            } catch {}
                            do {
                                let updated = try await revoked.refreshCatalog()
                                #expect(updated.sequence == 2 && updated.offers.isEmpty)
                            } catch { Issue.record("Revocation did not publish") }
                        }
                        guard gate.wait(timeout: .now() + 5) == .success else { throw Check.changed }
                    }
                    var firstChecks = 0
                    func requireExclusivePolicy() {
                        #expect(throws: Check.self) {
                            try RegistryFiles.withLock(home: sandbox.root, directory: store.directory) { _ in }
                        }
                    }
                    let result = try TrashCoordinator(journal: journal, rules: { _ in sandbox.rules },
                        activity: { inactive }, withCurrentPolicy: check, permitsRemoval: { url in
                            if url == sandbox.rules[0].url {
                                firstChecks += 1
                                // After both activity probes, immediately before adapter dispatch.
                                if firstChecks == 3 { requireExclusivePolicy() }
                            }
                            return true
                        }, move: { url in
                            requireExclusivePolicy()
                            calls.append(url)
                            return sandbox.root.appendingPathComponent("fake-destination")
                        }).run(sandbox.entries())
                    #expect(firstChecks == 3)
                    return result
                }
            }
            #expect(calls == [sandbox.rules[0].url])
            #expect(receipt.items.map(\.state) == [.moved, .skipped])
            #expect(try sandbox.journal.load()?.items.map(\.state) == [.moved, .skipped])
        }
    }

    @Test func personalCopyAndPriorSettingsSurviveWithoutCommunityAuthority() async throws {
        try await fixture { root, app, store in
            let legacy = PluginStore(home: root)
            let prior = await legacy.load()
            let one = try await legacy.setEnabled(false, id: prior.items[0].id, in: prior)
            #expect(await store.load() == one)
            let state = try await store.refreshCatalog()
            let installed = try await store.approve(store.review(state.offers[0], app: app, in: state))
            var copy = state.offers[0].value.document
            let sameID = try copy.json()
            #expect(try !PluginValidator.personal(sameID).community)
            await #expect(throws: (any Error).self) {
                try await store.publish(sameID, app: app, replacing: nil, in: installed)
            }
            copy.id = "personal.copy"
            let result = try await store.publish(copy.json(), app: app, replacing: nil, in: installed)
            let revoke = try sample.store(root, sequence: 2, revoked: [sample.release().digest])
            let final = try await revoke.refreshCatalog()
            #expect(final.items.last == result.items.last)
            #expect(final.items[0].enabled == false && final.items.last?.source == .personal)
            #expect(final.revoked("community.paper"))
            let transfer = try await revoke.remove("personal.copy", in: final)
            let policies = try transfer.applying(to: RuleResolver(visible: [], constraints: []),
                request: ScanRequest(now: PaperStudio.observed), home: root, discovery: Discovery())
            #expect(policies.visible.isEmpty)
            #expect(policies.constraints.contains { $0.url.lastPathComponent == "Thumbnails" })
            #expect(await legacy.load().readOnly)
            await #expect(throws: (any Error).self) { try await store.refreshCatalog() }
        }
    }
}

extension CatalogUpdateTests {
    @Test(arguments: [true, false], [true, false])
    func signedRevocationAtDispatchSurvivesRestart(beforeAdapter: Bool, diskFull: Bool) throws {
        try Sandbox().run { sandbox in
            let store = try sample.store(sandbox.root)
            let first = try sample.release()
            let feed = try sample.store(sandbox.root, sequence: 2, revoked: [first.digest])
            let revoked = PluginStore(home: sandbox.root, client: feed.client, admissionFault: { phase in
                if diskFull && phase == .head { throw POSIXError(.ENOSPC) }
            })
            var calls = [URL]()
            let receipt = try store.withPolicy { _, underPolicy in
                try withoutActuallyEscaping(underPolicy) { dispatch in
                    func admitWhileLocked() {
                        let gate = DispatchSemaphore(value: 0)
                        Task.detached(priority: .userInitiated) {
                            defer { gate.signal() }
                            // Publication is interrupted by disk pressure or the held registry.
                            await #expect(throws: (any Error).self) { try await revoked.refreshCatalog() }
                        }
                        #expect(gate.wait(timeout: .now() + 5) == .success)
                    }
                    var checks = 0
                    return try TrashCoordinator(journal: sandbox.journal, rules: { _ in sandbox.rules },
                        activity: { inactive }, withCurrentPolicy: dispatch, permitsRemoval: { _ in
                            checks += 1
                            if beforeAdapter && checks == 3 { admitWhileLocked() }
                            return true
                        }, move: { url in
                            calls.append(url)
                            if !beforeAdapter && calls.count == 1 { admitWhileLocked() }
                            return sandbox.root.appendingPathComponent("fake-destination")
                        }).run(sandbox.entries())
                }
            }
            let expected: [Outcome.State] = beforeAdapter ? [.skipped, .skipped] : [.moved, .skipped]
            #expect(calls == (beforeAdapter ? [] : [sandbox.rules[0].url]))
            #expect(receipt.items.map(\.state) == expected)
            #expect(try sandbox.journal.load()?.items.map(\.state) == expected)
            #expect(throws: (any Error).self) { try store.withPolicy { _, _ in } }
            let offline = try sample.store(sandbox.root, offline: true)
            let gate = DispatchSemaphore(value: 0)
            Task.detached(priority: .userInitiated) {
                defer { gate.signal() }
                let recovered = await offline.load()
                #expect(!recovered.readOnly && recovered.sequence == 2)
                #expect(recovered.index?.manifest.revoked == [first.digest])
                await #expect(throws: (any Error).self) { try await store.refreshCatalog() }
                #expect(await offline.load() == recovered)
            }
            #expect(gate.wait(timeout: .now() + 5) == .success)
        }
    }
}

extension CatalogUpdateTests {
    @Test func interruptionBeforeHeadPublicationPreservesOnlyVerifiedHistory() async throws {
        try await fixture { root, app, store in
            let first = try await store.refreshCatalog()
            let installed = try await store.approve(store.review(first.offers[0], app: app, in: first))
            let revoked = try sample.release().digest
            let next = try sample.store(root, sequence: 2, revoked: [revoked])
            let before = PluginStore(home: root, client: next.client, admissionFault: { phase in
                if phase == .intent { throw POSIXError(.ENOSPC) }
            })
            await #expect(throws: POSIXError.self) { try await before.refreshCatalog() }
            #expect(await store.load() == installed)
            let interruption = PluginStore(home: root, client: next.client, admissionFault: { phase in
                if phase == .head { throw POSIXError(.ENOSPC) }
            })
            await #expect(throws: POSIXError.self) { try await interruption.refreshCatalog() }
            #expect(throws: (any Error).self) { try store.withPolicy { _, _ in } }
            let offline = try sample.store(root, offline: true)
            let recovered = await offline.load()
            #expect(!recovered.readOnly && recovered.sequence == 2)
            #expect(recovered.revoked("community.paper") && recovered.items.last?.enabled == false)
            await #expect(throws: (any Error).self) { try await store.refreshCatalog() }
            #expect(await store.load() == recovered)
            let unknown = SignedSample()
            let invalid = try unknown.sign([sample.release()], sequence: 3)
            let hostile = PluginStore(home: root, client: .init(verifier: sample.trust) { _ in invalid })
            await #expect(throws: (any Error).self) { try await hostile.refreshCatalog() }
            #expect(await offline.load() == recovered)
            let completed = try await next.refreshCatalog()
            #expect(completed.revoked("community.paper") && !completed.downloadsPending)
            #expect(try offline.withPolicy { state, _ in state.sequence } == 2)
        }
    }
}
