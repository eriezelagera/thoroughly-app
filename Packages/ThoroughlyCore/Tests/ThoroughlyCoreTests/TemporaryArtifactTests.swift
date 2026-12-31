import Darwin
import Foundation
import Testing
@testable import ThoroughlyCore

struct TemporaryArtifactTests {
    typealias Inspector = TemporaryArtifactInspector
    typealias Request = Inspector.Request
    private let hidden = ".com.openai.codex.a1B2z9"

    private func request(_ families: Set<Inspector.Family> = [.codex, .thoroughlyFixtures],
                         _ rules: [ResultExclusion]? = [], locations: Set<ScanLocation> = [],
                         disabled: String? = nil, readOnly: Bool = false, token: Data = Data([1]),
                         knownUse: Set<Inspector.Family> = []) -> Request {
        var policy = ReviewExclusions()
        policy.rules = rules
        policy.locations = locations
        let items = ["codex-cache", "codex-js"].map {
            PluginStore.Item(source: .builtin, id: $0, enabled: $0 != disabled)
        }
        return Request(families: families, plugins: .init(items: items, readOnly: readOnly, token: token),
                       exclusions: policy, knownUse: knownUse)
    }

    private func folder(_ url: URL, _ mode: mode_t = 0o700) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try #require(chmod(url.path, mode) == 0)
    }

    private func file(_ url: URL, _ mode: mode_t = 0o600) throws {
        try Data().write(to: url, options: .withoutOverwriting)
        try #require(chmod(url.path, mode) == 0)
    }

    private func isolated(_ body: (inout Inspector, URL, URL) throws -> Void) throws {
        try Sandbox().run { s in
            let user = s.root.appendingPathComponent("T")
            let shared = s.root.appendingPathComponent("shared")
            try folder(user)
            try folder(shared, 0o1700)
            var inspector = Inspector()
            inspector.userRoot = { user.path }
            inspector.sharedRoot = shared.path
            inspector.sharedOwner = getuid()
            inspector.now = { PaperStudio.observed.addingTimeInterval(2 * 86400) }
            try body(&inspector, user, shared)
        }
    }

    @Test func exactNamesAndSharedScope() throws {
        try isolated { scanner, user, shared in
            for name in [hidden, hidden + "1", hidden + ".png", ".com.openai.codex.a1B2é9",
                         ".com.openai.codex.a1B2-9", ".com.openai.codex2.a1B2z9", "codex-image.png"] {
                try file(user.appendingPathComponent(name))
            }
            try folder(user.appendingPathComponent("com.openai.codex.a1B2z9"))
            try folder(user.appendingPathComponent("TemporaryDirectory.a1B2z9"))
            try folder(shared.appendingPathComponent("codex-example/secret"))
            try folder(shared.appendingPathComponent("codex-example"))
            try folder(shared.appendingPathComponent("codex-rc-test"))
            var probes = [String]()
            scanner.beforeProbe = { path, flags in
                probes.append(path)
                if path.hasSuffix(hidden) { #expect(flags & O_EVTONLY != 0) }
            }
            let policy = request(knownUse: [.codex])
            let report = try scanner.inspect(policy, compare: true) { policy }
            #expect(report.userCoverage == .complete && report.sharedCoverage == .complete)
            #expect(report.unattributedSharedDirectories == 1)
            #expect(report.userGroups.map(\.evidence) == [.codexFilePattern, .codexDirectoryPattern])
            #expect(report.userGroups.allSatisfy { $0.count == 1 && $0.olderThanOneDay == 1 &&
                $0.unchangedMetadata == 1 && $0.activity == .knownUse })
            #expect(report.userGroups.first?.logicalBytes == 0)
            #expect(report.userGroups.last?.allocatedBytes == nil)
            #expect(!probes.contains { $0.contains("secret") || $0.contains("rc-test") || $0.contains(".png") })
            #expect(!String(reflecting: report).contains(user.path))
        }
    }

    private func harness(_ root: URL) throws -> PaperStudio {
        let paper = PaperStudio(root: root)
        try paper.prepare()
        try folder(PluginStore(home: root).directory)
        return paper
    }

    @Test func corroboratedLayoutsAndSparseAllocation() throws {
        try isolated { scanner, user, _ in
            let first = user.appendingPathComponent("plugins-" + UUID().uuidString)
            let second = user.appendingPathComponent("plugins-" + UUID().uuidString)
            let direct = try harness(first)
            let nested = try harness(second.appendingPathComponent(UUID().uuidString))
            let unknown = user.appendingPathComponent("plugins-" + UUID().uuidString)
            try folder(PluginStore(home: unknown).directory)
            try PaperStudio(root: unknown.appendingPathComponent(UUID().uuidString)).prepare()
            _ = try harness(user.appendingPathComponent("plugins-invalid"))
            try Data([1]).write(to: direct.cache.appendingPathComponent("Staging/page1.dat"))
            var expected: Int64 = 0
            for sample in [direct, nested] {
                for folder in ["RenderPreviews", "Thumbnails", "Staging"] {
                    let files = try FileManager.default.contentsOfDirectory(at: sample.cache.appendingPathComponent(folder),
                                                                          includingPropertiesForKeys: nil)
                    for file in files {
                        var info = stat()
                        try #require(lstat(file.path, &info) == 0)
                        if info.st_size > 1 { expected += info.st_blocks * 512 }
                    }
                }
            }
            scanner.beforeProbe = { path, flags in
                #expect(!path.contains("Recovery") && !path.contains("Info.plist") && !path.contains("plugins-invalid"))
                if path.contains("/page") { #expect(flags & O_EVTONLY != 0) }
            }
            let policy = request([.thoroughlyFixtures])
            let report = try scanner.inspect(policy) { policy }
            #expect(report.userCoverage == .complete && report.sharedCoverage == .excluded)
            #expect(report.userGroups.map(\.evidence) == [.likelyFixtureRoot, .matchingSample])
            #expect(report.userGroups.first?.count == 2 && report.userGroups.first?.allocatedBytes == nil)
            let samples = try #require(report.userGroups.last)
            #expect(samples.count == 17 && samples.logicalBytes == 1_752_000_000)
            #expect(samples.allocatedBytes == expected && expected < 1_752_000_000)
            #expect(samples.activity == .unknown && samples.unchangedMetadata == nil)
        }
    }

    @Test func policySuppressesObservationBeforeRootProbe() throws {
        try isolated { scanner, user, _ in
            var probes = 0
            scanner.beforeProbe = { _, _ in probes += 1 }
            for policy in [request([]), request(token: Data()), request(readOnly: true), request([.codex], nil),
                           request([.codex], [.init(.filename, "")]), request([.codex], disabled: "codex-cache"),
                           request([.codex], disabled: "codex-js"), request([.codex], [.init(.app, "CODEX")]),
                           request([.thoroughlyFixtures], [.init(.app, "Paper Studio")]),
                           request([.thoroughlyFixtures], locations: [.developer]), request(locations: [.caches])] {
                let report = try scanner.inspect(policy) { policy }
                #expect(report.admitted.isEmpty && report.userCoverage == .excluded && report.sharedCoverage == .excluded)
            }
            for value in ["/", user.deletingLastPathComponent().path + "//", user.path + "/child",
                          user.path + "/", "/somewhere/../else"] {
                let policy = request([.thoroughlyFixtures], [.init(.folder, value)])
                #expect(try scanner.inspect(policy) { policy }.userCoverage == .excluded)
            }
            #expect(probes == 0)
            let other = request([.thoroughlyFixtures], [.init(.folder, user.path + "2")])
            #expect(try scanner.inspect(other) { other }.userCoverage == .complete)
            #expect(probes == 1)
        }
    }

    @Test func patternsSkipChildrenAndTheirCandidate() throws {
        try isolated { scanner, user, shared in
            _ = try harness(user.appendingPathComponent("plugins-" + UUID().uuidString))
            try file(user.appendingPathComponent(hidden))
            try folder(shared.appendingPathComponent("codex-hidden"))
            scanner.beforeProbe = { path, _ in
                #expect(!path.hasSuffix(hidden) && !path.hasSuffix("codex-hidden") && !path.hasSuffix(".render"))
            }
            let policy = request([.codex, .thoroughlyFixtures], [
                .init(.path, "*/T/" + hidden), .init(.filename, "codex-*"), .init(.filename, "*.render")
            ])
            let report = try scanner.inspect(policy) { policy }
            #expect(report.userGroups.isEmpty && report.userCoverage == .partial)
            #expect(report.unattributedSharedDirectories == 0 && report.sharedCoverage == .partial)
            #expect(report.latestPass.policyFiltered && report.sharedPass.policyFiltered)
            #expect(report.latestPass.skipped.isEmpty && report.sharedPass.skipped.isEmpty)
        }
    }

    @Test func unsafeAndAmbiguousCandidatesNeverContribute() throws {
        try isolated { scanner, user, _ in
            let target = user.appendingPathComponent("unrelated")
            try file(target)
            let hard = user.appendingPathComponent(hidden)
            try FileManager.default.linkItem(at: target, to: hard)
            let link = user.appendingPathComponent(".com.openai.codex.abc123")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
            try file(user.appendingPathComponent(".com.openai.codex.abc124"), 0o644)
            try file(user.appendingPathComponent(".com.openai.codex.abc125"), 0o000)
            let fifo = user.appendingPathComponent(".com.openai.codex.abc126")
            try #require(mkfifo(fifo.path, 0o600) == 0)
            let plugin = user.appendingPathComponent("plugins-" + UUID().uuidString)
            try folder(plugin)
            try FileManager.default.createSymbolicLink(at: plugin.appendingPathComponent("Library"),
                                                       withDestinationURL: user)
            let policy = request()
            let report = try scanner.inspect(policy) { policy }
            #expect(report.userGroups.isEmpty && report.userCoverage == .partial)
            #expect(try Data(contentsOf: target).isEmpty)
        }
    }

    @Test func changedBindingAndStaleResultsAreDiscarded() throws {
        try isolated { scanner, user, _ in
            let name = user.appendingPathComponent(hidden)
            try file(name)
            let policy = request()
            var current: Request? = policy
            scanner.afterOpen = { _ in current = nil }
            #expect(throws: CancellationError.self) { try scanner.inspect(policy) { current } }
            current = request()
            #expect(throws: CancellationError.self) { try scanner.inspect(policy) { current } }
            scanner.afterOpen = { _ in
                let moved = user.appendingPathComponent("moved")
                #expect(rename(name.path, moved.path) == 0)
                #expect(symlink(moved.path, name.path) == 0)
            }
            let report = try scanner.inspect(policy) { policy }
            #expect(report.userCoverage == .changed && report.userGroups.isEmpty)
        }
    }

    @Test func scopeValidationAndLimits() throws {
        #expect(Inspector.privatePath("/var/folders/ab/random/T/") == "/private/var/folders/ab/random/T")
        for invalid in ["/tmp", "/private/var/folders", "/var/folders/ab/../T", "/var/folders/a/b/C",
                        "/var/folders/a/b/T/extra", "/var/folders/a//T"] {
            #expect(Inspector.privatePath(invalid) == nil)
        }
        try isolated { scanner, user, shared in
            try file(user.appendingPathComponent(hidden))
            let policy = request()
            try folder(shared)
            scanner.topLimit = 0
            let limited = try scanner.inspect(policy) { policy }
            #expect(limited.userCoverage == .limited && limited.userGroups.isEmpty)
            #expect(limited.sharedCoverage == .unavailable && limited.unattributedSharedDirectories == nil)
            scanner.topLimit = 10
            scanner.operationLimit = 1
            #expect(try scanner.inspect(policy) { policy }.userCoverage == .limited)
            scanner.operationLimit = 100
            var instant = ContinuousClock.now
            scanner.clock = { instant += .seconds(9); return instant }
            #expect(try scanner.inspect(policy) { policy }.userCoverage == .limited)
            scanner.clock = { ContinuousClock.now }
            try folder(user, 0o755)
            #expect(try scanner.inspect(policy) { policy }.userCoverage == .unavailable)
            scanner.userRoot = { nil }
            #expect(try scanner.inspect(policy) { policy }.userCoverage == .unavailable)
        }
    }

    @Test func cancellationFromWithinTraversal() async throws {
        let task = Task {
            try isolated { scanner, user, _ in
                try file(user.appendingPathComponent(hidden))
                let policy = request()
                scanner.afterOpen = { _ in withUnsafeCurrentTask { $0?.cancel() } }
                #expect(throws: CancellationError.self) { try scanner.inspect(policy) { policy } }
                #expect(Task.isCancelled)
            }
        }
        try await task.value
    }

    @Test func noSelectionOrMoveAuthority() throws {
        try Sandbox().run { sandbox in
            let user = sandbox.root.appendingPathComponent("T")
            try folder(user)
            let paper = try harness(user.appendingPathComponent("plugins-" + UUID().uuidString))
            let policy = request([.thoroughlyFixtures])
            var scanner = Inspector()
            scanner.userRoot = { user.path }
            func state() -> SelectionState {
                SelectionState(.build(rules: sandbox.rules, activity: inactive))
            }
            var before = state()
            before.selectAllVisible()
            before.freeze()
            let original = try #require(before.plan)
            let report = try scanner.inspect(policy) { policy }
            #expect(report.userGroups.last?.count == 9)
            var after = state()
            after.selectAllVisible()
            after.freeze()
            let plan = try #require(after.plan)
            #expect(after.eligibleBytes == before.eligibleBytes && after.selected == before.selected)
            #expect(plan.entries.map(\.id) == original.entries.map(\.id))
            #expect(SelectionPlan(after.snapshot, selecting: [paper.cache.path]) == nil)
            #expect(!FileManager.default.fileExists(atPath: sandbox.journal.directory.path))
        }
    }

    @Test func deniedACLAndIncompleteLayout() throws {
        try isolated { scanner, user, _ in
            let target = user.appendingPathComponent(hidden)
            try file(target)
            // An extra allow entry is uncertain even when mode bits alone look private.
            let entry = "!#acl 1\ngroup:ABCDEFAB-CDEF-ABCD-EFAB-CDEF0000000C:::allow:readattr\n"
            let acl = try #require(acl_from_text(entry))
            defer { acl_free(UnsafeMutableRawPointer(acl)) }
            try #require(acl_set_file(target.path, ACL_TYPE_EXTENDED, acl) == 0)
            let policy = request()
            let report = try scanner.inspect(policy) { policy }
            #expect(report.userGroups.isEmpty && report.userCoverage == .partial)
            scanner.childLimit = 0
            _ = try harness(user.appendingPathComponent("plugins-" + UUID().uuidString))
            let truncated = try scanner.inspect(policy) { policy }
            #expect(truncated.userGroups.isEmpty && truncated.userCoverage == .limited)
        }
    }

    @Test func aliasesAndAmbiguousFoldersAreRejectedBeforeOpening() {
        for rules in [[ResultExclusion(.folder, "/var/folders/"), .init(.folder, "/tmp/")],
                      [.init(.path, "/var/folders/*/T"), .init(.path, "/tmp")],
                      [.init(.folder, "/var/../else")]] {
            let policy = TemporaryArtifactWalk(Inspector(), [.codex], rules, {})
            #expect(!policy.permits("/private/var/folders/aa/synthetic/T"))
            #expect(!policy.permits("/private/tmp"))
        }
    }

    private func local(_ body: (inout Inspector, PluginStore, MoveJournal, UserDefaults) throws -> Void) throws {
        try isolated { scanner, user, _ in
            let home = user.deletingLastPathComponent()
            let store = PluginStore(home: home)
            let journal = MoveJournal(directory: home.appendingPathComponent("journal"))
            let domain = "local.thoroughly.artifacts." + UUID().uuidString
            let defaults = try #require(UserDefaults(suiteName: domain))
            defer { defaults.removePersistentDomain(forName: domain) }
            try folder(store.directory)
            try folder(journal.directory)
            try file(user.appendingPathComponent(hidden))
            scanner.localPolicy = { (store, journal, defaults) }
            try body(&scanner, store, journal, defaults)
        }
    }

    private func report(_ scanner: Inspector) throws -> Inspector.Report {
        try scanner.inspectLocal(families: [.codex, .thoroughlyFixtures], knownUse: [], isCurrent: { true })
    }

    @Test func verifiedFirstRunDoesNotPersistDefaults() throws {
        try local { scanner, store, journal, defaults in
            let initial = try report(scanner)
            #expect(initial.usedVerifiedDefaults && initial.admitted == [.codex, .thoroughlyFixtures])
            #expect(initial.userGroups.map(\.evidence) == [.codexFilePattern])
            let raw = try store.withInspectionPolicy { state, _ in state }
            #expect(raw.token.isEmpty)
            let snapshot = Request(families: [.codex], plugins: raw, exclusions: ReviewExclusions(), knownUse: [])
            #expect(try scanner.inspect(snapshot) { snapshot }.admitted.isEmpty)
            var exclusions = ReviewExclusions(defaults)
            let prior = exclusions
            exclusions.rules = [.init(.app, "Codex")]
            try exclusions.saveChanges(from: prior, in: defaults)
            let filtered = try report(scanner)
            #expect(filtered.admitted == [.thoroughlyFixtures] && filtered.userGroups.isEmpty)
            for directory in [store.directory, journal.directory] {
                #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
            }
        }
    }

    @Test(arguments: ["missing", "registry", "previous", "writing-abandoned", "unknown", "denied",
                      "linked", "linkedDirectory", "unreadable", "registryBusy", "journalBusy", "receipt", "exclusions"])
    func uncertainDefaultsCannotProbe(_ reason: String) throws {
        try local { scanner, store, journal, defaults in
            let root = store.directory
            let fm = FileManager.default
            var probes = 0
            scanner.beforeProbe = { _, _ in probes += 1 }
            func blocked() {
                #expect(throws: (any Error).self) { try report(scanner) }
            }
            switch reason {
            case "registryBusy":
                try store.withInspectionPolicy { _, _ in blocked() }
            case "journalBusy":
                try journal.withInspectionLock { _ in blocked() }
            default:
                switch reason {
                case "missing": try fm.removeItem(at: root)
                case "linked":
                    try fm.createSymbolicLink(at: root.appendingPathComponent("registry"),
                                              withDestinationURL: root.appendingPathComponent("absent"))
                case "linkedDirectory":
                    let other = root.deletingLastPathComponent().appendingPathComponent("other")
                    try fm.moveItem(at: root, to: other)
                    try fm.createSymbolicLink(at: root, withDestinationURL: other)
                case "unreadable": try file(root.appendingPathComponent("registry"), 0o000)
                case "denied": try folder(root, 0o755)
                case "receipt": try file(journal.directory.appendingPathComponent("receipt-v1"))
                case "exclusions": defaults.set("invalid", forKey: "resultExclusions")
                default: try file(root.appendingPathComponent(reason))
                }
                blocked()
                if reason == "missing" { #expect(!fm.fileExists(atPath: root.path)) }
            }
            #expect(probes == 0)
        }
    }

    @Test(arguments: ["appeared", "transient", "replaced", "exclusions", "superseded"])
    func policyDriftDiscardsFirstRun(_ reason: String) throws {
        try local { scanner, store, _, defaults in
            var valid = true
            var changed = false
            scanner.afterOpen = { _ in
                guard !changed else { return }
                changed = true
                let root = store.directory
                let file = root.appendingPathComponent("writing-test")
                switch reason {
                case "superseded": valid = false
                case "exclusions": defaults.set(UUID().uuidString, forKey: "exclusionRevision")
                case "replaced":
                    #expect(rename(root.path, root.path + ".old") == 0)
                    #expect(mkdir(root.path, 0o700) == 0)
                default:
                    #expect(FileManager.default.createFile(atPath: file.path, contents: Data()))
                    if reason == "transient" { #expect(unlink(file.path) == 0) }
                }
            }
            #expect(throws: (any Error).self) {
                try scanner.inspectLocal(families: [.codex], knownUse: [], isCurrent: { valid })
            }
            #expect(changed)
        }
    }

    @Test func savedDisabledPolicyOverridesDefaultsAndLossStaysBlocked() async throws {
        let home = Sandbox().root
        let store = PluginStore(home: home)
        try folder(home)
        defer { try? FileManager.default.removeItem(at: home) }
        let original = await store.load()
        _ = try await store.setEnabled(false, id: "codex-js", in: original)
        try local { scanner, _, journal, defaults in
            scanner.localPolicy = { (store, journal, defaults) }
            let saved = try report(scanner)
            #expect(!saved.usedVerifiedDefaults && saved.admitted == [.thoroughlyFixtures])
            #expect(saved.sharedCoverage == .excluded && saved.userGroups.isEmpty)
            try FileManager.default.removeItem(at: store.directory.appendingPathComponent("registry"))
            scanner.beforeProbe = { _, _ in Issue.record("Unexpected probe after registry loss") }
            #expect(throws: (any Error).self) { try report(scanner) }
        }
    }

    @Test func localCancellationDiscardsReportAndReleasesLeases() async throws {
        let task = Task {
            try local { scanner, store, journal, _ in
                #expect(throws: CancellationError.self) {
                    try scanner.inspectLocal(families: [.codex], knownUse: [], isCurrent: { false })
                }
                scanner.afterOpen = { _ in withUnsafeCurrentTask { $0?.cancel() } }
                #expect(throws: CancellationError.self) { try report(scanner) }
                #expect(Task.isCancelled)
                try store.withInspectionPolicy { _, _ in
                    try journal.withInspectionLock { _ in }
                }
            }
        }
        try await task.value
    }

    @Test func sharedSkipsAndParentChurnAreIndependentOfStableItems() throws {
        try isolated { scanner, user, shared in
            try file(user.appendingPathComponent(hidden))
            try folder(shared.appendingPathComponent("codex-private"))
            try folder(shared.appendingPathComponent("codex-visible"), 0o755)
            var added = false
            scanner.afterOpen = { path in
                if !added && path.hasSuffix(hidden) {
                    added = mkdir(user.appendingPathComponent("unrelated").path, 0o700) == 0
                }
            }
            let policy = request()
            let result = try scanner.inspect(policy, compare: true) { policy }
            #expect(added && result.firstPass?.contentsChanged == true && result.firstPass?.coverage == .partial)
            #expect(result.userCoverage == .complete && result.comparison == .available)
            #expect(result.sharedCoverage == .partial && result.unattributedSharedDirectories == 1)
            #expect(result.sharedPass.skipped == [.notPrivate: 1])
            #expect(result.userGroups.first?.unchangedMetadata == 1 && result.userGroups.first?.changedMetadata == 0)
        }
    }

    @Test func changedAndUnmatchedAreSeparate() throws {
        try isolated { scanner, user, _ in
            let original = user.appendingPathComponent(hidden)
            try file(original)
            var calls = 0
            scanner.userRoot = {
                calls += 1
                if calls == 2 {
                    let fd = open(original.path, O_WRONLY | O_NOFOLLOW)
                    #expect(fd >= 0 && ftruncate(fd, 3000) == 0)
                    close(fd)
                    #expect(mkdir(user.appendingPathComponent("com.openai.codex.abc123").path, 0o700) == 0)
                }
                return user.path
            }
            let policy = request()
            let result = try scanner.inspect(policy, compare: true) { policy }
            #expect(result.userGroups.count == 2 && result.comparison == .available)
            #expect(result.userGroups.first?.changedMetadata == 1 && result.userGroups.first?.unmatched == 0)
            #expect(result.userGroups.last?.unmatched == 1 && result.userGroups.last?.changedMetadata == 0)
        }
    }

    @Test func lateCandidateWriteDiscardsEvidence() throws {
        try isolated { scanner, user, _ in
            let original = user.appendingPathComponent(hidden)
            try file(original)
            var visits = 0
            scanner.beforeProbe = { path, _ in
                guard path.hasSuffix(hidden) else { return }
                visits += 1
                if visits == 2 {
                    let fd = open(original.path, O_WRONLY | O_NOFOLLOW)
                    #expect(fd >= 0 && ftruncate(fd, 100) == 0)
                    close(fd)
                }
            }
            let policy = request()
            let result = try scanner.inspect(policy) { policy }
            #expect(visits == 2 && result.userCoverage == .changed && result.userGroups.isEmpty)
        }
    }

    @Test func unavailableOrDifferentRootDoesNotImplyChanges() throws {
        try isolated { scanner, user, _ in
            try file(user.appendingPathComponent(hidden))
            let other = user.deletingLastPathComponent().appendingPathComponent("another")
            try folder(other)
            try file(other.appendingPathComponent(hidden))
            for first in [nil, other.path] {
                var calls = 0
                scanner.userRoot = { calls += 1; return calls == 1 ? first : user.path }
                let policy = request()
                let result = try scanner.inspect(policy, compare: true) { policy }
                #expect(result.comparison == (first == nil ? .unavailable : .differentRoot))
                #expect(result.userGroups.first?.unchangedMetadata == nil && result.userGroups.first?.unmatched == 1)
            }
        }
    }

    @Test func sharedRecheckRefusesPermissionDrift() throws {
        try isolated { scanner, _, shared in
            let directory = shared.appendingPathComponent("codex-verified")
            try folder(directory)
            var visits = 0
            scanner.beforeProbe = { path, _ in
                guard path == directory.path else { return }
                visits += 1
                if visits == 2 { #expect(chmod(path, 0o755) == 0) }
            }
            let policy = request()
            let result = try scanner.inspect(policy) { policy }
            #expect(visits == 2 && result.sharedCoverage == .changed)
            #expect(result.unattributedSharedDirectories == nil)
        }
    }

    @Test(arguments: ["rename", "write", "sharedMode"])
    func earlierSiblingChangesDuringFinalCheck(_ change: String) throws {
        try isolated { scanner, user, shared in
            let sharedCase = change == "sharedMode"
            if sharedCase {
                try folder(shared.appendingPathComponent("codex-one"))
                try folder(shared.appendingPathComponent("codex-two"))
            } else {
                try file(user.appendingPathComponent(hidden))
                try file(user.appendingPathComponent(".com.openai.codex.bbb123"))
            }
            var visits = [String]()
            scanner.afterOpen = { path in
                visits.append(path)
                guard visits.count == 4 else { return }
                let earlier = visits[2]
                #expect(earlier != path)
                switch change {
                case "rename": #expect(rename(earlier, earlier + "-moved") == 0)
                case "sharedMode": #expect(chmod(earlier, 0o755) == 0)
                default:
                    let fd = open(earlier, O_WRONLY | O_NOFOLLOW)
                    #expect(fd >= 0 && ftruncate(fd, 4096) == 0)
                    close(fd)
                }
            }
            let policy = request([.codex])
            let result = try scanner.inspect(policy) { policy }
            #expect(visits.count == 4)
            if sharedCase {
                #expect(result.sharedCoverage == .changed && result.unattributedSharedDirectories == nil)
            } else {
                #expect(result.userCoverage == .changed && result.userGroups.isEmpty)
            }
        }
    }

    @Test func insufficientWatchesNeverPublishUncheckedResults() throws {
        try isolated { scanner, user, shared in
            try file(user.appendingPathComponent(hidden))
            try folder(shared.appendingPathComponent("codex-shared"))
            scanner.watchLimit = 0
            let policy = request()
            let result = try scanner.inspect(policy, compare: true) { policy }
            #expect(result.comparison == .unavailable && result.firstPass?.coverage == .limited)
            #expect(result.userGroups.isEmpty && result.userCoverage == .limited)
            #expect(result.sharedCoverage == .limited && result.unattributedSharedDirectories == nil)
        }
    }

    @Test(arguments: ["private", "ancestor", "shared"])
    func lateRootPermissionChangeDiscardsPass(_ target: String) throws {
        try isolated { scanner, user, shared in
            try file(user.appendingPathComponent(hidden))
            try folder(shared.appendingPathComponent("codex-example"))
            let ancestor = user.deletingLastPathComponent()
            try folder(ancestor)
            defer {
                _ = chmod(ancestor.path, 0o700)
                _ = chmod(user.path, 0o700)
            }
            var commits = 0
            scanner.beforeCommit = {
                commits += 1
                if target == "shared" {
                    if commits == 2 { #expect(chmod(shared.path, 0o700) == 0) }
                } else if commits == 1 {
                    let root = target == "private" ? user : ancestor
                    #expect(chmod(root.path, 0o500) == 0)
                }
            }
            let policy = request([.codex])
            let result = try scanner.inspect(policy) { policy }
            #expect(commits == 2)
            if target == "shared" {
                #expect(result.sharedCoverage == .changed && result.unattributedSharedDirectories == nil)
            } else {
                #expect(result.userCoverage == .changed && result.userGroups.isEmpty)
            }
        }
    }

    @Test(arguments: [false, true])
    func transientPermissionChangeDuringMembershipChurn(_ parent: Bool) throws {
        try isolated { scanner, user, _ in
            let target = parent ? user.deletingLastPathComponent() : user
            try folder(target)
            try file(user.appendingPathComponent(hidden))
            var changed = false
            scanner.afterOpen = { _ in
                guard !changed else { return }
                changed = true
                #expect(chmod(target.path, 0o750) == 0)
                #expect(mkdir(user.appendingPathComponent("unrelated").path, 0o700) == 0)
                #expect(chmod(target.path, 0o700) == 0)
            }
            let policy = request([.codex])
            let result = try scanner.inspect(policy, compare: true) { policy }
            #expect(changed && result.firstPass?.coverage == .changed)
            #expect(result.comparison == .unavailable && result.userGroups.first?.unchangedMetadata == nil)
        }
    }

    @Test func publicationKeepsBothPolicyLocks() throws {
        try local { scanner, store, journal, _ in
            var delivered = false
            _ = try scanner.inspectLocal(families: [.codex], knownUse: [], publish: { report in
                #expect(report.userGroups.first?.count == 1)
                #expect(throws: (any Error).self) { try store.withInspectionPolicy { _, _ in } }
                #expect(throws: (any Error).self) { try journal.withInspectionLock { _ in } }
                delivered = true
            }, isCurrent: { true })
            #expect(delivered)
            try store.withInspectionPolicy { _, _ in }
            try journal.withInspectionLock { _ in }
        }
    }

    @Test func replacementBetweenEnumerationAndFirstStatInvalidatesPass() throws {
        try isolated { scanner, user, _ in
            let name = user.appendingPathComponent(hidden)
            let replacement = user.appendingPathComponent("replacement")
            try file(name)
            try file(replacement)
            var replaced = false
            scanner.beforeProbe = { path, _ in
                guard !replaced, path == name.path else { return }
                replaced = rename(replacement.path, path) == 0
            }
            let policy = request([.codex])
            let result = try scanner.inspect(policy, compare: true) { policy }
            #expect(replaced && result.firstPass?.coverage == .changed)
            #expect(result.userCoverage == .complete && result.comparison == .unavailable)
            #expect(result.userGroups.first?.unchangedMetadata == nil)
        }
    }

    @Test func privateChurnStopsNewSiblingAdmission() throws {
        try isolated { scanner, user, _ in
            try file(user.appendingPathComponent(hidden))
            try file(user.appendingPathComponent(".com.openai.codex.aaa555"))
            var opened = [String]()
            scanner.afterOpen = { path in
                opened.append(path)
                if opened.count == 1 {
                    #expect(mkdir(user.appendingPathComponent("unrelated").path, 0o700) == 0)
                }
            }
            let policy = request([.codex])
            let result = try scanner.inspect(policy) { policy }
            #expect(opened.count == 2 && opened.first == opened.last)
            #expect(result.userCoverage == .partial && result.latestPass.contentsChanged)
            #expect(result.userGroups.first?.count == 1)
        }
    }

    @Test func firstOnlyGroupKeepsItsTimestampAndMeasurements() throws {
        try isolated { scanner, user, _ in
            let original = user.appendingPathComponent(hidden)
            try Data([1, 2, 3]).write(to: original)
            try #require(chmod(original.path, 0o600) == 0)
            let start = PaperStudio.observed
            var clock = start
            scanner.now = { defer { clock.addTimeInterval(1) }; return clock }
            var calls = 0
            scanner.userRoot = {
                calls += 1
                if calls == 2 { #expect(rename(original.path, original.path + ".old") == 0) }
                return user.path
            }
            let policy = request([.codex])
            let result = try scanner.inspect(policy, compare: true) { policy }
            #expect(result.firstObserved == start && result.observed == start.addingTimeInterval(1))
            #expect(result.sharedObserved == start.addingTimeInterval(2))
            let first = try #require(result.firstGroups.first)
            #expect(first.count == 1 && first.logicalBytes == 3 && first.allocatedBytes != nil)
            #expect(first.unchangedMetadata == nil && first.changedMetadata == nil)
            #expect(result.userGroups.isEmpty && result.comparison == .available)
        }
    }

    @Test func verifiedRowsAreLocalAndResolveOnlyTheDisplayedItem() throws {
        try local { scanner, _, _, _ in
            let root = URL(fileURLWithPath: try #require(scanner.userRoot()), isDirectory: true)
            let name = "plugins-" + UUID().uuidString
            _ = try harness(root.appendingPathComponent(name))
            let shared = URL(fileURLWithPath: scanner.sharedRoot, isDirectory: true)
            try folder(shared.appendingPathComponent("codex-local/secret"))
            try folder(shared.appendingPathComponent("codex-local"))
            try folder(shared.appendingPathComponent("codex-visible"), 0o755)
            let report = try scanner.inspectLocal(families: [.codex, .thoroughlyFixtures], knownUse: [],
                                                  compare: true, isCurrent: { true })
            #expect(report.sharedItems?.map(\.name) == ["codex-local"])
            #expect(report.sharedPass.skipped == [.notPrivate: 1])
            #expect(report.userGroups.allSatisfy { $0.items.count == $0.count })
            let rows = (report.firstGroups + report.userGroups).flatMap(\.items)
            #expect(rows.count == 22)
            let first = try #require(report.firstGroups.first?.items.first)
            let sample = try #require(rows.first { $0.name.hasSuffix("Staging/page1.dat") })
            let fixture = try #require(rows.first { $0.name == name })
            let top = try #require(report.sharedItems?.first)
            #expect(first.name == hidden && first.allocatedBytes == 0)
            #expect(sample.name.hasPrefix(name + "/") && sample.allocatedBytes != nil && fixture.allocatedBytes == nil)
            #expect(!String(reflecting: report).contains(root.path) && !String(reflecting: sample).contains(name))
            for row in [first, sample, fixture, top] {
                let expected = (row.id == top.id ? shared : root).appendingPathComponent(row.name)
                let delivered = ConfirmationBox()
                scanner.beforeProbe = { path, _ in
                    #expect(!path.contains("secret") && !path.contains("codex-visible"))
                    if row.id == first.id { #expect(!path.contains(name)) }
                }
                try scanner.withVerifiedPath(row, in: report) { url in
                    #expect(url.path.utf8.elementsEqual(expected.path.utf8))
                    delivered.record()
                }
                #expect(delivered.received)
            }
            #expect(chmod(shared.appendingPathComponent("codex-local").path, 0o755) == 0)
            #expect(throws: (any Error).self) {
                try scanner.withVerifiedPath(top, in: report) { _ in Issue.record("Shared mode drift") }
            }
        }
    }

    private final class ConfirmationBox: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        var received: Bool { lock.withLock { value } }
        func record() { lock.withLock { value = true } }
    }

    @Test(arguments: ["otherReport", "replaced", "symlink", "hardlink", "modified", "policy", "registry", "cancelled"])
    func staleRowsNeverReachTheAction(_ change: String) throws {
        try local { scanner, store, _, defaults in
            let original = try report(scanner)
            let row = try #require(original.userGroups.first?.items.first)
            let file = try #require(scanner.userRoot()) + "/" + hidden
            let target = change == "otherReport" ? try report(scanner) : original
            switch change {
            case "replaced", "symlink":
                try #require(rename(file, file + ".old") == 0)
                if change == "replaced" { try self.file(URL(fileURLWithPath: file)) }
                else { try #require(symlink(file + ".old", file) == 0) }
            case "hardlink": try #require(link(file, file + ".link") == 0)
            case "modified": try Data([1, 2]).write(to: URL(fileURLWithPath: file))
            case "policy": defaults.set(UUID().uuidString, forKey: "exclusionRevision")
            case "registry": try self.file(store.directory.appendingPathComponent("writing-test"))
            case "cancelled": scanner.afterOpen = { _ in withUnsafeCurrentTask { $0?.cancel() } }
            default: break
            }
            #expect(throws: (any Error).self) {
                try scanner.withVerifiedPath(row, in: target) { _ in Issue.record("Stale item disclosed") }
            }
        }
    }

    @Test(arguments: ["registry", "receipt", "transientReceipt", "exclusions", "item", "expired", "cancelled"])
    func driftBetweenVerificationAndDeliveryBlocksAction(_ change: String) throws {
        try local { scanner, store, journal, defaults in
            let snapshot = try report(scanner)
            let row = try #require(snapshot.userGroups.first?.items.first)
            let original = try #require(scanner.userRoot()) + "/" + hidden
            var reachedDelivery = false
            var instant = ContinuousClock.now
            scanner.clock = { instant }
            scanner.beforePathDelivery = {
                reachedDelivery = true
                switch change {
                case "expired": instant += .seconds(9)
                case "cancelled": withUnsafeCurrentTask { $0?.cancel() }
                case "transientReceipt":
                    let scratch = journal.directory.appendingPathComponent("receipt-v1.writing").path
                    #expect(mkdir(scratch, 0o700) == 0)
                    #expect(rmdir(scratch) == 0)
                case "registry":
                    #expect(mkdir(store.directory.appendingPathComponent("unexpected").path, 0o700) == 0)
                case "receipt":
                    #expect(mkdir(journal.directory.appendingPathComponent("receipt-v1.writing").path, 0o700) == 0)
                case "exclusions": defaults.set(UUID().uuidString, forKey: "exclusionRevision")
                default: #expect(chmod(original, 0o400) == 0)
                }
            }
            #expect(throws: (any Error).self) {
                try scanner.withVerifiedPath(row, in: snapshot) { _ in Issue.record("Stale action delivered") }
            }
            #expect(reachedDelivery)
        }
    }
}
