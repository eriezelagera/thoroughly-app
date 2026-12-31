import Foundation
import os
import Testing
@testable import ThoroughlyCore

// These fixtures deliberately hold worker queues and journal leases across deadlines.
// Run them one at a time while the other Core suites continue in parallel.
@Suite(.serialized)
struct PackageInspectionTests {
    typealias Action = PackageInspection.Action
    typealias Failure = PackageInspection.Failure

    /// Never call Process.run. The same pipes and termination callbacks as the
    /// native worker receive only synthetic bytes, even for activity probes.
    private final class Fixture: Sendable {
        let sandbox = Sandbox()
        let store: PluginStore
        let selection: SelectionState
        let cache: URL
        let launches = OSAllocatedUnfairLock(initialState: [String]())
        let direct = OSAllocatedUnfairLock(initialState: true)
        let current = OSAllocatedUnfairLock(initialState: true)
        let version = OSAllocatedUnfairLock(initialState: "test")
        let processName = OSAllocatedUnfairLock(initialState: "idle")
        let handles = OSAllocatedUnfairLock(initialState: "p1\0\nf3\0tREG\0n/example\0\n")
        let duringVerification = OSAllocatedUnfairLock<@Sendable () -> Void>(initialState: {})
        let duringPreferences = OSAllocatedUnfairLock<@Sendable () -> Void>(initialState: {})
        let afterExit = OSAllocatedUnfairLock<(@Sendable (URL) -> Void)?>(initialState: nil)
        let hook = OSAllocatedUnfairLock<@Sendable (String) throws -> Void>(initialState: { _ in })
        let answer = OSAllocatedUnfairLock(initialState: (Data(), Data(), Int32?.some(0)))

        init(_ action: Action) async throws {
            let root = sandbox.root
            store = PluginStore(home: root)
            let brew = action == .brewLocation
            let catalog = try BuiltinCatalog.reviewed(BuiltinCatalog.resource())
            let declaration = try #require(catalog.rules.first { $0.id == (brew ? "brew-downloads" : "uv-packages") })
            let rule = declaration.resolve(home: root, version: catalog.version)
            cache = brew ? rule.url.deletingLastPathComponent() : rule.url
            try FileManager.default.createDirectory(at: sandbox.journal.directory, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            for name in brew ? [String(repeating: "a", count: 64) + "--example.zip"] :
                               ["CACHEDIR.TAG", "wheels-v8/pypi/example.whl"] {
                let url = rule.url.appendingPathComponent(name)
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data("test".utf8).write(to: url)
            }
            var request = ScanRequest()
            request.pluginToken = await store.load().token
            selection = SelectionState(.build(rules: [rule], activity: inactive, request: request, home: root))
            let response = action == .uvSize ? "1234\n" : cache.path + "\n"
            answer.withLock { $0.0 = Data(response.utf8) }
        }

        deinit { try? FileManager.default.removeItem(at: sandbox.root) }

        func scan(_ coordinator: ScanCoordinator, activity: Activity?, constraints: [Rule] = [],
                  gap: Gap? = nil, request: ScanRequest? = nil) async throws -> ScanSnapshot {
            let policy = await store.load()
            let rule = try #require(selection.visible.first).rule
            let root = sandbox.root
            return await coordinator.scan(request ?? selection.snapshot.request) { invocation in
                var pinned = invocation
                pinned.pluginToken = policy.token
                return Review.inventory(pinned, activity: activity) { discovery in
                    if let gap { discovery.record(gap) }
                    let base = RuleResolver(visible: [rule], constraints: constraints)
                    do {
                        return try policy.applying(to: base, request: pinned, home: root, discovery: discovery)
                    } catch {
                        discovery.record(.registry)
                        return RuleResolver(visible: [], constraints: [])
                    }
                }
            }
        }

        func runner(timeout: DispatchTimeInterval = .seconds(5),
                    layout: InspectionTool.Layout? = nil) -> PackageInspection {
            let runner = PackageInspection(host: .init(
                store: store, journalDirectory: sandbox.journal.directory,
                direct: { self.direct.withLock { $0 } },
                preferences: { exclusions in
                    self.duringPreferences.withLock { $0 }()
                    guard self.current.withLock({ $0 }) && exclusions == ReviewExclusions() else { throw Check.changed }
                },
                resolve: { manager, home, pinned in
                    if let layout { return try layout.resolve(manager, home: home, pinned: pinned) }
                    if pinned == nil { self.duringVerification.withLock { $0 }() }
                    return InspectionTool(executable: home.appendingPathComponent(manager == .homebrew ? "brew" : "uv"),
                                          version: self.version.withLock { $0 }, identities: [])
                }, spawn: { try self.simulate($0, $1) }, timeout: timeout))
            runner.accept(selection.snapshot.request.inspectionID)
            return runner
        }

        func simulate(_ process: Process, _ exit: @escaping @Sendable (Int32?) -> Void) throws {
            let name = try #require(process.executableURL?.lastPathComponent)
            let stdout = try #require(process.standardOutput as? Pipe)
            let stderr = try #require(process.standardError as? Pipe)
            let input = try #require(process.standardInput as? FileHandle)
            var info = stat()
            #expect(fstat(input.fileDescriptor, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR)
            #expect(process.currentDirectoryURL?.path == "/")
            var environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LC_ALL": "C"]
            let response: (Data, Data, Int32?)
            switch name {
            case "lsof":
                #expect(process.executableURL?.path == "/usr/sbin/lsof")
                #expect(process.arguments == ["-nP", "-u", String(getuid()), "-F0pftn"])
                response = (Data(handles.withLock { $0 }.utf8), Data(), 0)
            case "ps":
                #expect(process.executableURL?.path == "/bin/ps")
                response = (Data((processName.withLock { $0 } + "\n").utf8), Data(), 0)
            default:
                environment["HOME"] = sandbox.root.path
                environment["NO_COLOR"] = "1"
                if name == "brew" {
                    environment["HOMEBREW_NO_AUTO_UPDATE"] = "1"
                    environment["HOMEBREW_NO_ANALYTICS"] = "1"
                    #expect(process.arguments == ["--cache"])
                } else {
                    #expect(name == "uv")
                    environment["UV_OFFLINE"] = "1"
                    if process.arguments?.contains("size") == true {
                        environment["UV_CACHE_DIR"] = cache.path
                        #expect(process.arguments == ["cache", "size", "--offline", "--no-config",
                                                      "--preview-features", "cache-size", "--output-format", "machine"])
                    } else { #expect(process.arguments == ["cache", "dir", "--offline", "--no-config"]) }
                }
                response = answer.withLock { $0 }
            }
            #expect(process.environment == environment)
            launches.withLock { $0.append(name) }
            try hook.withLock { $0 }(name)
            let early = ["brew", "uv"].contains(name) ? afterExit.withLock { $0 } : nil
            let url = try #require(process.executableURL)
            DispatchQueue.global().async {
                if let early {
                    exit(response.2)
                    early(url)
                }
                try? stderr.fileHandleForWriting.write(contentsOf: response.1)
                try? stderr.fileHandleForWriting.close()
                try? stdout.fileHandleForWriting.write(contentsOf: response.0)
                try? stdout.fileHandleForWriting.close()
                if early == nil { exit(response.2) }
            }
        }
    }

    @Test(arguments: Action.allCases)
    func revokedHandlesLeaveOnlyScannedFacts(_ action: Action) async throws {
        let f = try await Fixture(action)
        let coordinator = ScanCoordinator()
        let activity = try? Activity.parse(handles: "p1\0\nfcwd\0tDIR\0n/fixture\0\nf4\0n(revoked)\0\n",
                                           commands: "uv\n")
        let snapshot = try await f.scan(coordinator, activity: activity)
        let policy = ReviewExclusions()
        var selection = try #require(policy.project(snapshot))
        let row = try #require(selection.visible.first)
        let result = await coordinator.packageEvidence(for: action.manager, in: selection,
                                                       exclusions: policy, plugins: f.store.load())
        let facts = try #require(result)
        let folder = action == .brewLocation ? f.cache.appendingPathComponent("downloads") : f.cache
        #expect(facts.manager == action.manager && facts.scannedFolder.path == folder.path)
        #expect(facts.allocatedBytes == row.bytes && facts.fileCount == row.files)
        #expect(facts.generation == snapshot.request.generation && facts.scannedAt == snapshot.request.timestamp)
        #expect(facts.activity == .unavailable && facts.isPartial && !facts.managerVerified)
        #expect(snapshot.coverage == .partial([.activity]) && snapshot.request.inspectionUnits.isEmpty)
        #expect(!row.selectable && row.admittedBy == nil && selection.eligibleBytes == 0)
        selection.toggle(row)
        selection.selectAllVisible()
        #expect(selection.selected.isEmpty)
        #expect(selection.freeze() == nil)

        // Even simulating an accepted invocation must not turn this evidence into a confirmation.
        let runner = f.runner()
        runner.accept(snapshot.request.inspectionID)
        await #expect(throws: Failure.unavailable) {
            try await runner.prepare(action, in: selection, exclusions: policy)
        }
        #expect(f.launches.withLock { $0.isEmpty })
    }

    @Test(arguments: [Action.brewLocation, .uvLocation])
    func observedUseAndMeasuredZero(_ action: Action) async throws {
        let f = try await Fixture(action)
        let coordinator = ScanCoordinator()
        let plugins = await f.store.load()
        let row = try #require(f.selection.visible.first)
        for file in f.selection.children(of: row) { try Data().write(to: file.url) }
        let names = action == .brewLocation ? ["brew", "ruby"] : ["uv", "uvx"]
        for activity in [inactive, Activity(files: [row.id + "/open"], processes: [])] +
            names.map({ Activity(files: [], processes: [$0]) }) {
            let snapshot = try await f.scan(coordinator, activity: activity)
            let selection = try #require(ReviewExclusions().project(snapshot))
            let result = await coordinator.packageEvidence(for: action.manager, in: selection,
                                                           exclusions: .init(), plugins: plugins)
            let facts = try #require(result)
            let idle = activity.files.isEmpty && activity.processes.isEmpty
            #expect(facts.activity == (idle ? .noUseObserved : .inUse))
            #expect(!facts.isPartial && !facts.managerVerified && facts.allocatedBytes == 0)
        }
    }

    @Test func evidenceRequiresCurrentVisibleProjection() async throws {
        let f = try await Fixture(.uvLocation)
        let coordinator = ScanCoordinator()
        let plugins = await f.store.load()
        func evidence(_ state: SelectionState, _ exclusions: ReviewExclusions = .init()) async -> PackageScanEvidence? {
            await coordinator.packageEvidence(for: .uv, in: state, exclusions: exclusions, plugins: plugins)
        }
        let snapshot = try await f.scan(coordinator, activity: nil)
        let original = try #require(ReviewExclusions().project(snapshot))
        #expect(await evidence(original) != nil)
        #expect(await evidence(SelectionState(snapshot)) == nil)
        var filtered = original
        filtered.query = "example.whl"
        #expect(filtered.visible.count == 1)
        #expect(await evidence(filtered) == nil)
        filtered.filter = .available
        #expect(await evidence(filtered) == nil)
        var exclusions = ReviewExclusions()
        exclusions.rules = [.init(.filename, "example.whl")]
        var excluded = try #require(exclusions.project(snapshot))
        excluded.filter = .excluded
        #expect(excluded.visible.count == 1)
        #expect(await evidence(excluded, exclusions) == nil)
        #expect(await evidence(original, exclusions) == nil)

        let next = try await f.scan(coordinator, activity: inactive)
        let current = try #require(ReviewExclusions().project(next))
        #expect(await coordinator.packageEvidence(for: .uv, in: current, exclusions: .init(), store: f.store) != nil)
        #expect(snapshot.request.generation == next.request.generation)
        #expect(await evidence(original) == nil)
        #expect(await evidence(current) != nil)
        let changed = try await f.store.setEnabled(false, id: "uv-packages", in: plugins)
        #expect(await coordinator.packageEvidence(for: .uv, in: current, exclusions: .init(), store: f.store) == nil)
        #expect(await coordinator.packageEvidence(for: .uv, in: current, exclusions: .init(), plugins: changed) == nil)
        coordinator.inspections.invalidateReview()
        #expect(await evidence(current) == nil)
        let disabled = try await f.scan(coordinator, activity: inactive)
        #expect(disabled.entries.isEmpty)
    }

    @Test func cancelledReviewAndUnpinnedScanCannotSupplyEvidence() async throws {
        let f = try await Fixture(.brewLocation)
        let coordinator = ScanCoordinator()
        let plugins = await f.store.load()
        let snapshot = try await f.scan(coordinator, activity: nil)
        let state = try #require(ReviewExclusions().project(snapshot))
        let cancelled = await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await coordinator.packageEvidence(for: .homebrew, in: state, exclusions: .init(), plugins: plugins)
        }.value
        #expect(cancelled == nil)
        // Reusing a reviewed request cannot carry its provenance into a scan without plugin resolution.
        let rule = try #require(state.visible.first).rule
        let unpinned = await coordinator.scan(snapshot.request) {
            .build(rules: [rule], activity: inactive, request: $0, home: f.sandbox.root)
        }
        let next = try #require(ReviewExclusions().project(unpinned))
        #expect(next.visible.first?.packageLayout == .homebrew)
        #expect(await coordinator.packageEvidence(for: .homebrew, in: next, exclusions: .init(), plugins: plugins) == nil)
    }

    @Test func evidenceRejectsAmbiguityEvenWhenActivityMasksMissingInventory() async throws {
        let f = try await Fixture(.uvLocation)
        let coordinator = ScanCoordinator()
        let plugins = await f.store.load()
        func deny(_ snapshot: ScanSnapshot) async throws {
            let selection = try #require(ReviewExclusions().project(snapshot))
            #expect(await coordinator.packageEvidence(for: .uv, in: selection, exclusions: .init(), plugins: plugins) == nil)
        }
        let nested = f.cache.appendingPathComponent("wheels-v8")
        let conflict = Rule("Other", "Fixtures", nested, "Review only", reviewOnly: true)
        for constraint in [conflict, .incompleteLocation(nested, gap: .inventory)] {
            let snapshot = try await f.scan(coordinator, activity: nil, constraints: [constraint])
            #expect(snapshot.coverage == .partial([.activity]))
            #expect(SelectionState(snapshot).visible.first?.packageLayout == .uv)
            try await deny(snapshot)
        }
        for gap in [Gap.inventory, .registry, .plugin, .denied, .unsafe, .budget, .catalog, .unavailable] {
            try await deny(f.scan(coordinator, activity: nil, gap: gap))
        }
        try await deny(f.scan(coordinator, activity: inactive, request: ScanRequest(mode: .leftovers)))
        try await deny(f.scan(coordinator, activity: inactive, request: ScanRequest(dropped: f.cache, confirmedInventory: true)))
        try Data().write(to: f.cache.appendingPathComponent("unexpected"))
        try await deny(f.scan(coordinator, activity: nil))
    }

    @Test
    func standaloneReplacementCannotChangeLaunchBytes() async throws {
        let action = try #require(Action.allCases.first {
            $0.manager.inspection?.alias == .versioned && $0.role == .locate
        })
        let f = try await Fixture(action)
        let input = try #require(action.manager.inspection?.files.first)
        let prefix = f.sandbox.root.appending(path: "prefix", directoryHint: .isDirectory)
        let source = prefix.appending(path: input, directoryHint: .notDirectory)
        let fm = FileManager.default
        try fm.createDirectory(at: source.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("abc".utf8).write(to: source)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: source.path)
        let layout = InspectionTool.Layout(arm: prefix, intel: f.sandbox.root.appending(path: "secondary"),
                                           scripts: [(input, BrewFixture.digest)])
        let runner = f.runner(layout: layout)
        let plan = try await runner.prepare(action, in: f.selection, exclusions: .init())
        #expect(plan.installation == source && plan.executable != source)
        let replaced = OSAllocatedUnfairLock(initialState: false)
        f.hook.withLock { hook in
            hook = { name in
                guard name == source.lastPathComponent else { return }
                try Data("replaced".utf8).write(to: source, options: .atomic)
                #expect(try Data(contentsOf: plan.executable) == Data("abc".utf8))
                replaced.withLock { $0 = true }
            }
        }
        await #expect(throws: (any Error).self) { try await runner.confirm(plan, in: f.selection) }
        #expect(replaced.withLock { $0 })
        #expect(!fm.fileExists(atPath: plan.executable.path))
    }

    @Test(arguments: Action.allCases)
    func confirmedLaunchUsesCopyThroughEOF(_ action: Action) async throws {
        let f = try await Fixture(action)
        let source = try BrewFixture(f.sandbox.root, action.manager)
        let runner = f.runner(layout: source.layout)
        let plan = try await runner.prepare(action, in: f.selection, exclusions: .init())
        #expect(plan.installation == source.target)
        #expect(plan.executable != plan.installation)
        #expect(!FileManager.default.fileExists(atPath: plan.executable.path))
        let (events, signal) = AsyncStream.makeStream(of: URL.self)
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        f.afterExit.withLock { hook in
            hook = { url in
                signal.yield(url)
                _ = release.wait(timeout: .now() + 8)
            }
        }
        let task = Task {
            defer { signal.finish() }
            return try await runner.confirm(plan, in: f.selection)
        }
        var iterator = events.makeAsyncIterator()
        let actual = try #require(await iterator.next())
        #expect(actual == plan.executable)
        #expect(try Data(contentsOf: actual) == Data("abc".utf8))
        if action == .uvSize { runner.invalidateReview() }
        release.signal()
        if action == .uvSize {
            await #expect(throws: Failure.cancelled) { try await task.value }
        } else {
            #expect(try await task.value == .defaultLocationMatches)
        }
        #expect(!FileManager.default.fileExists(atPath: actual.path))
        #expect(try Data(contentsOf: source.target) == Data("abc".utf8))
    }

    @Test(arguments: Action.allCases)
    func onlyFixedInspections(_ action: Action) async throws {
        let f = try await Fixture(action)
        let runner = f.runner()
        let plan = try await runner.prepare(action, in: f.selection, exclusions: .init())
        #expect(f.launches.withLock { $0.isEmpty })
        #expect(plan.cache == f.cache)
        let result = try await runner.confirm(plan, in: f.selection)
        #expect(result == (action == .uvSize ? .estimatedBytes(1234) : .defaultLocationMatches))
        await #expect(throws: Failure.unavailable) { try await runner.confirm(plan, in: f.selection) }
        #expect(f.launches.withLock { $0 } == ["lsof", "ps", action == .brewLocation ? "brew" : "uv"])
        #expect(f.selection.eligibleBytes == 0 && f.selection.chosen.isEmpty)
    }

    @Test(arguments: ["cancel", "timeout"])
    func stalledPreparation(_ reason: String) async throws {
        let f = try await Fixture(.uvSize)
        let runner = f.runner(timeout: .seconds(2))
        let (started, signal) = AsyncStream.makeStream(of: Bool.self)
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        f.duringPreferences.withLock { hook in
            hook = {
                signal.yield(true)
                _ = release.wait(timeout: .now() + 8)
            }
        }
        let task = Task {
            defer { signal.finish() }
            return try await runner.prepare(.uvSize, in: f.selection, exclusions: .init())
        }
        var events = started.makeAsyncIterator()
        try #require(await events.next() == true)
        if reason == "cancel" { task.cancel() }
        let expected: Failure = reason == "cancel" ? .cancelled : .timeout
        await #expect(throws: expected) { try await task.value }
        #expect(throws: Check.journal) { try f.sandbox.journal.withLock { _ in } }
        #expect(runner.beginScan() == nil)
        #expect(f.launches.withLock { $0.isEmpty })
    }

    @Test(arguments: ["cancel", "timeout"])
    func stalledLaunch(_ reason: String) async throws {
        let f = try await Fixture(.uvSize)
        let runner = f.runner(timeout: .seconds(2))
        let plan = try await runner.prepare(.uvSize, in: f.selection, exclusions: .init())
        let (started, signal) = AsyncStream.makeStream(of: Bool.self)
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        f.hook.withLock { hook in
            hook = { name in
                if name == "uv" {
                    signal.yield(true)
                    _ = release.wait(timeout: .now() + 8)
                }
            }
        }
        let task = Task {
            defer { signal.finish() }
            return try await runner.confirm(plan, in: f.selection)
        }
        var events = started.makeAsyncIterator()
        try #require(await events.next() == true)
        await #expect(throws: Failure.unavailable) { try await runner.confirm(plan, in: f.selection) }
        if reason == "cancel" { task.cancel() }
        let expected: Failure = reason == "cancel" ? .cancelled : .timeout
        await #expect(throws: expected) { try await task.value }
        #expect(throws: Check.journal) { try f.sandbox.journal.withLock { _ in } }
        #expect(runner.beginScan() == nil)
        #expect(f.launches.withLock { $0 } == ["lsof", "ps", "uv"])
    }

    @Test func requestReuseCannotReviveAnOldSnapshot() async throws {
        let f = try await Fixture(.uvSize)
        let coordinator = ScanCoordinator()
        let request = f.selection.snapshot.request
        let row = try #require(f.selection.visible.first)
        func scan(_ activity: Activity) async -> SelectionState {
            SelectionState(await coordinator.scan(request) {
                .build(rules: [row.rule], activity: activity, request: $0, home: f.sandbox.root)
            })
        }
        let prior = await scan(inactive)
        let latest = await scan(Activity(files: [row.id], processes: []))
        #expect(prior.snapshot.request.generation == latest.snapshot.request.generation)
        #expect(prior.snapshot.request.inspectionID != latest.snapshot.request.inspectionID)
        let runner = f.runner()
        runner.accept(latest.snapshot.request.inspectionID)
        for selection in [prior, latest] {
            await #expect(throws: Failure.unavailable) {
                try await runner.prepare(.uvSize, in: selection, exclusions: .init())
            }
        }
        #expect(f.launches.withLock { $0.isEmpty })
    }

    @Test(arguments: Action.allCases)
    func incompleteHandlesBlockManagerLaunch(_ action: Action) async throws {
        let f = try await Fixture(action)
        let runner = f.runner()
        let plan = try await runner.prepare(action, in: f.selection, exclusions: .init())
        f.handles.withLock { $0 += "f4\0n(revoked)\0\n" }
        await #expect(throws: Failure.unavailable) { try await runner.confirm(plan, in: f.selection) }
        #expect(f.launches.withLock { $0 } == ["lsof", "ps"])
    }

    @Test func registryReplacementDuringProbe() async throws {
        let f = try await Fixture(.uvSize)
        let runner = f.runner()
        let plan = try await runner.prepare(.uvSize, in: f.selection, exclusions: .init())
        let registry = f.store.directory
        let old = f.sandbox.root.appendingPathComponent("original")
        f.hook.withLock { hook in
            hook = { name in
                guard name == "ps" else { return }
                try FileManager.default.moveItem(at: registry, to: old)
                try FileManager.default.createDirectory(at: registry, withIntermediateDirectories: false,
                                                        attributes: [.posixPermissions: 0o700])
            }
        }
        await #expect(throws: Failure.unavailable) { try await runner.confirm(plan, in: f.selection) }
        #expect(FileManager.default.fileExists(atPath: old.path))
        #expect(f.launches.withLock { $0 } == ["lsof", "ps"])
    }

    @Test(arguments: ["ps", "uv"])
    func revokeAtHandoff(_ stage: String) async throws {
        let f = try await Fixture(.uvSize)
        let runner = f.runner()
        let plan = try await runner.prepare(.uvSize, in: f.selection, exclusions: .init())
        f.hook.withLock { hook in
            hook = { [weak runner] name in
                if name == stage { runner?.invalidateReview() }
            }
        }
        await #expect(throws: Failure.cancelled) { try await runner.confirm(plan, in: f.selection) }
        #expect(f.launches.withLock { $0 } == (stage == "ps" ? ["lsof", "ps"] : ["lsof", "ps", "uv"]))
    }

    @Test(arguments: ["nested edit", "expired activity"])
    func changedDuringProbes(_ change: String) async throws {
        let f = try await Fixture(.uvSize)
        let runner = f.runner()
        let plan = try await runner.prepare(.uvSize, in: f.selection, exclusions: .init())
        let leaf = f.cache.appendingPathComponent("wheels-v8/pypi/example.whl")
        f.hook.withLock { hook in
            hook = { name in
                guard name == "ps" else { return }
                if change == "nested edit" {
                    let file = try FileHandle(forWritingTo: leaf)
                    defer { try? file.close() }
                    try file.write(contentsOf: Data("changed during probe".utf8))
                } else {
                    Thread.sleep(forTimeInterval: 2.1)
                }
            }
        }
        await #expect(throws: Failure.unavailable) { try await runner.confirm(plan, in: f.selection) }
        #expect(f.launches.withLock { $0 } == ["lsof", "ps"])
    }

    @Test func activityDuringVerification() async throws {
        let f = try await Fixture(.uvSize)
        let runner = f.runner()
        let plan = try await runner.prepare(.uvSize, in: f.selection, exclusions: .init())
        f.duringVerification.withLock { hook in
            hook = { [weak f] in f?.processName.withLock { $0 = "uv" } }
        }
        await #expect(throws: Failure.unavailable) { try await runner.confirm(plan, in: f.selection) }
        #expect(f.launches.withLock { $0 } == ["lsof", "ps"])
    }

    @Test func cancelBeforeHandoff() async throws {
        let f = try await Fixture(.brewLocation)
        let runner = f.runner()
        let plan = try await runner.prepare(.brewLocation, in: f.selection, exclusions: .init())
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await runner.confirm(plan, in: f.selection)
        }
        await #expect(throws: Failure.cancelled) { try await task.value }
        #expect(f.launches.withLock { $0.isEmpty })
    }

    @Test(arguments: ["local/etc/homebrew", "local/Homebrew/etc/homebrew", "etc/homebrew", ".homebrew"])
    func brewConfiguration(_ directory: String) throws {
        try Sandbox().run { s in
            let repository = s.root.appendingPathComponent("local/Homebrew", isDirectory: true)
            func check() throws {
                try InspectionTool.requireAbsent(try #require(PackageManager.homebrew.inspection), repository: repository, home: s.root,
                                                       systemEtc: s.root.path + "/etc")
            }
            let config = s.root.appendingPathComponent(directory, isDirectory: true)
            try FileManager.default.createDirectory(at: config, withIntermediateDirectories: true)
            try check()
            try Data().write(to: config.appendingPathComponent("brew.env"))
            #expect(throws: Check.unsafe) { try check() }
        }
    }

    @Test func fileTrust() throws {
        try Sandbox().run { s in
            let tool = s.root.appendingPathComponent("synthetic")
            let other = s.root.appendingPathComponent("other")
            // Inert fixture, never executed.
            try Data("abc".utf8).write(to: tool)
            let digest = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
            func verify() throws -> [PathSafety.Identity] {
                try InspectionTool.verify(tool, digest: digest, executable: true)
            }
            #expect(throws: Check.unsafe) { try verify() }
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: tool.path)
            let proof = try verify()
            try FileManager.default.createSymbolicLink(at: other, withDestinationURL: tool)
            #expect(throws: Check.self) { try InspectionTool.verify(other, digest: digest, executable: true) }
            try Data("abc".utf8).write(to: tool, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: tool.path)
            #expect(try verify() != proof)
            try Data("xyz".utf8).write(to: tool)
            #expect(throws: Check.changed) { try verify() }
            try FileManager.default.setAttributes([.posixPermissions: 0o777], ofItemAtPath: tool.path)
            #expect(throws: Check.unsafe) { try verify() }
        }
    }

    @Test func noCreatingStorage() throws {
        try Sandbox().run { s in
            let store = PluginStore(home: s.root)
            #expect(throws: (any Error).self) { try store.withInspectionPolicy { _, _ in } }
            #expect(throws: (any Error).self) { try s.journal.withInspectionLock { _ in } }
            #expect(!FileManager.default.fileExists(atPath: s.journal.directory.path))
            #expect(!FileManager.default.fileExists(atPath: store.directory.path))
        }
    }

    @Test func strictOutput() throws {
        let root = URL(fileURLWithPath: "/synthetic/uv")
        for text in ["", "-1\n", "001\n", "+2\n", "1.2\n", "2 GB\n", "1\n2\n", "2", "9223372036854775808\n"] {
            #expect(throws: Failure.invalidOutput) { try Action.uvSize.parse(Data(text.utf8), cache: root) }
        }
        for text in ["/synthetic\n", "/synthetic/uv/../uv\n", "/synthetic/uv\n\n", "/synthetic/uv\r\n"] {
            #expect(throws: Failure.invalidOutput) { try Action.uvLocation.parse(Data(text.utf8), cache: root) }
        }
    }

    @Test func closedAdmission() async throws {
        let f = try await Fixture(.uvLocation)
        let runner = f.runner()
        func deny(_ selection: SelectionState) async {
            await #expect(throws: Failure.unavailable) {
                try await runner.prepare(.uvLocation, in: selection, exclusions: .init())
            }
        }
        var child = f.selection
        child.query = "example.whl"
        #expect(child.visible.count == 1)
        await deny(child)
        await deny(SelectionState(ScanSnapshot(f.selection.snapshot.request, .partial([.budget]))))
        let row = try #require(f.selection.visible.first)
        // A nested boundary vetoes the whole unit without duplicating its captured leaves.
        let conflict = Rule("Other", "Fixtures", row.rule.url.appendingPathComponent("wheels-v8"),
                            "Review only", reviewOnly: true)
        let overlap = ScanSnapshot.build(rules: [row.rule], activity: inactive, constraints: [conflict],
                                         request: f.selection.snapshot.request, home: f.sandbox.root)
        #expect(overlap.canSelectAll && SelectionState(overlap).visible.first?.packageLayout == .uv)
        await deny(SelectionState(overlap))
        let active = ScanSnapshot.build(rules: [row.rule], activity: Activity(files: [row.id], processes: []),
                                        request: f.selection.snapshot.request, home: f.sandbox.root)
        await deny(SelectionState(active))
        await deny(SelectionState(f.selection.snapshot, exclusions: [.init(.app, row.appName)]))
        await #expect(throws: Failure.unavailable) {
            try await runner.prepare(.brewLocation, in: f.selection, exclusions: .init())
        }
        f.direct.withLock { $0 = false }
        await deny(f.selection)
        f.direct.withLock { $0 = true }
        let state = await f.store.load()
        _ = try await f.store.setEnabled(false, id: "uv-packages", in: state)
        await deny(f.selection)
        #expect(f.launches.withLock { $0.isEmpty })
    }

    @Test(arguments: ["tool", "scope", "exclusion", "activity", "tree", "scan", "channel", "receipt-v1", "receipt-v1.writing"])
    func staleProof(_ change: String) async throws {
        let f = try await Fixture(.uvSize)
        let runner = f.runner()
        let plan = try await runner.prepare(.uvSize, in: f.selection, exclusions: .init())
        switch change {
        case "tool": f.version.withLock { $0 = "changed" }
        case "scope": f.hook.withLock { $0 = { [weak runner] name in if name == "ps" { runner?.invalidateReview() } } }
        case "exclusion": f.current.withLock { $0 = false }
        case "activity": f.processName.withLock { $0 = "/example/uvx" }
        case "tree": try Data("changed".utf8).write(to: f.cache.appendingPathComponent("CACHEDIR.TAG"))
        case "scan": _ = runner.beginScan()
        case "channel": f.direct.withLock { $0 = false }
        default: try Data("pending".utf8).write(to: f.sandbox.journal.directory.appendingPathComponent(change))
        }
        await #expect(throws: Failure.self) { try await runner.confirm(plan, in: f.selection) }
        #expect(!f.launches.withLock { $0.contains("uv") })
        if change.hasPrefix("receipt") {
            #expect(try Data(contentsOf: f.sandbox.journal.directory.appendingPathComponent(change)) == Data("pending".utf8))
        }
    }

    @Test(arguments: ["stderr", "overflow", "signal", "exit", "launch", "utf8"])
    func failsClosed(_ fault: String) async throws {
        let f = try await Fixture(.uvLocation)
        let runner = f.runner()
        let plan = try await runner.prepare(.uvLocation, in: f.selection, exclusions: .init())
        let failure: Failure
        switch fault {
        case "stderr": f.answer.withLock { $0.1 = Data(repeating: 65, count: 128000) }; failure = .invalidOutput
        case "overflow": f.answer.withLock { $0.0 = Data(repeating: 65, count: 128000) }; failure = .invalidOutput
        case "signal": f.answer.withLock { $0.2 = nil }; failure = .interrupted
        case "exit": f.answer.withLock { $0.2 = 1 }; failure = .nonzero
        case "launch": f.hook.withLock { $0 = { _ in throw Check.unsafe } }; failure = .launch
        default: f.answer.withLock { $0.0 = Data([0xff]) }; failure = .invalidOutput
        }
        await #expect(throws: failure) { try await runner.confirm(plan, in: f.selection) }
        await #expect(throws: Failure.unavailable) {
            try await runner.prepare(.uvLocation, in: f.selection, exclusions: .init())
        }
    }
}

// Legacy regression fixtures identify the two original reviewed installations by
// their supported action sets. No shipping code refers to fixture aliases.
extension PackageManager {
    public static var homebrew: Self { PackageInspection.Action.allCases.first { $0.manager.inspection?.actions.count == 1 }!.manager }
    public static var uv: Self { PackageInspection.Action.allCases.first { $0.role == .preview }!.manager }
}

extension PackageInspection.Action {
    static var brewLocation: Self { .init(manager: .homebrew, role: .locate) }
    static var uvLocation: Self { .init(manager: .uv, role: .locate) }
    static var uvSize: Self { .init(manager: .uv, role: .preview) }
}
