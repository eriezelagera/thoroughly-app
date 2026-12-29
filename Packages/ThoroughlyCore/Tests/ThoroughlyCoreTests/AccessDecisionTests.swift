import Foundation
import Testing
@testable import ThoroughlyCore

@Test func reasonPrecedenceDoesNotConferAuthority() throws {
    try Sandbox().run { s in
        let rule = s.rules[0]
        #expect(AccessDecision.reasons(protected: true, active: true, denied: true) == [.protected, .inUse, .needed])
        #expect(AccessDecision.reasons(protected: false, active: true, denied: true) == [.inUse, .needed])
        #expect(AccessDecision.reasons(protected: false, active: false, denied: true) == [.needed])
        let unknown = EligibilityPolicy.decide(rule, restricted: false, activity: nil, denied: false)
        #expect(unknown == .reviewOnly(Check.activity.localizedDescription))
        var metadata = stat()
        metadata.st_mode = 0o100600
        metadata.st_dev = 1
        #expect(throws: Check.self) { try PathSafety.validate(metadata, device: 1) }
        metadata.st_uid = getuid()
        try PathSafety.validate(metadata, device: 1)
        let shared = Rule("Shared", "Tests", URL(fileURLWithPath: "/private/tmp/Canvas-test-DD"), "Generated")
        #expect(EligibilityPolicy.decide(shared, restricted: false, activity: inactive, denied: false).reason != nil)
    }
}

@Test func unavailableRowsKeepKnownVetoesAheadOfDenial() throws {
    try Sandbox().run { s in
        let rule = s.rules[0]
        let discovery = Discovery(permits: { _ in false })
        let absent = EligibilityPolicy.Boundaries([])
        #expect(!absent.permits(rule) && !absent.hasKnownConflict(rule))
        _ = discovery.children(rule.url)
        let lock = Rule("Keep", "Tests", rule.url.appendingPathComponent(fixtureCacheFile),
                        "Protected evidence", reviewOnly: true)
        for constraints in [[Rule](), [lock]] {
            let result = ScanSnapshot.build(rules: [rule], activity: inactive, discovery: discovery,
                                            constraints: constraints)
            let row = try #require(result.entries.first)
            #expect(row.accessState == (constraints.isEmpty ? .needed : .protected))
            #expect(row.block?.contains("Access needed") == true)
            #expect(row.block?.contains("Overlapping rules") == !constraints.isEmpty)
            #expect(result.coverage == .partial([.denied]))
            #expect(row.inspectionTarget == nil && !row.selectable)
        }
        let busy = Activity(files: [rule.id], processes: [])
        let row = try #require(ScanSnapshot.build(rules: [rule], activity: busy, discovery: discovery,
                                                  constraints: [lock]).entries.first)
        #expect(row.accessState == .protected)
        #expect(row.block?.hasPrefix("Protected · In use · Access needed") == true)
    }
}

@Test func resolverDenialAloneDoesNotProvePolicyOverlap() throws {
    try Sandbox().run { s in
        let caches = s.root.appendingPathComponent("Library/Caches")
        let path = caches.appendingPathComponent("Homebrew/downloads")
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
        let discovery = Discovery(permits: { $0.path != caches.path })
        let rules = RuleResolver.resolve(mode: .caches, discovery: discovery,
                                         home: s.root, tmp: s.root, inventory: AppInventory())
        let target = try #require(rules.visible.first { $0.id == path.path })
        #expect(rules.constraints.contains { $0.id == caches.path })
        #expect(!EligibilityPolicy.permits(target, among: rules.visible + rules.constraints))
        let keep = Rule("Keep", "Fixtures", path.appendingPathComponent("protected"), "Keep", reviewOnly: true)
        let incompleteChild = Rule.incompleteLocation(keep.url, gap: .denied)
        let boundaries = EligibilityPolicy.Boundaries([target, incompleteChild])
        #expect(!boundaries.permits(target) && !boundaries.hasKnownConflict(target))
        for hasVeto in [false, true] {
            let snapshot = ScanSnapshot.build(rules: rules.visible, activity: inactive, discovery: discovery,
                                              constraints: rules.constraints + (hasVeto ? [keep] : []))
            let entry = try #require(snapshot.entries.first { $0.id == target.id })
            #expect(entry.accessState == (hasVeto ? .protected : .needed))
            #expect(entry.block?.contains("Overlapping rules") == hasVeto)
            #expect(!entry.selectable && entry.inspectionTarget == nil)
            #expect(!snapshot.canSelectAll)
        }
    }
}

@Test func readableParentOfIncompleteLocationKeepsEvidenceWithoutOfferingCleanup() throws {
    try Sandbox().run { s in
        let rule = s.rules[0]
        let missing = rule.url.appendingPathComponent("unreadable")
        let discovery = Discovery(permits: { $0 != missing })
        _ = discovery.children(missing)
        let result = ScanSnapshot.build(rules: [rule], activity: inactive, discovery: discovery,
                                        constraints: discovery.vetoes)
        let row = try #require(result.entries.first)
        #expect(row.files > 0 && !result.findings.isEmpty)
        #expect(row.accessState == nil && row.inspectionTarget == nil)
        #expect(row.block?.contains("Partial scan") == true)
        #expect(row.block?.contains("Overlapping rules") == false)
        #expect(!row.selectable && !result.canSelectAll)
        #expect(SelectionPlan(result, selecting: [rule.id]) == nil)
        #expect(!EligibilityPolicy.permits(rule, among: [rule] + discovery.vetoes))
        for finding in result.findings {
            if case .reviewOnly = finding.status { continue }
            Issue.record("Incomplete coverage must remain review-only")
        }
    }
}

@Test func enumerationDenialIsNeverEmptySuccess() throws {
    try Sandbox().run { s in
        for leftovers in [true, false] {
            let d = Discovery(permits: { _ in false })
            _ = leftovers ? Leftovers.rules(home: s.root, inventory: AppInventory(), discovery: d)
                          : Catalog.rules(home: s.root, tmp: s.root, discovery: d)
            #expect(d.gaps.contains(.denied))
            let result = ScanSnapshot.build(rules: s.rules, activity: inactive, discovery: d)
            #expect(result.coverage == .partial([.denied]))
            #expect(!result.canSelectAll)
        }
    }
}

@Test func lateConflictAndRevocationSkipEveryDispatch() throws {
    for fault in ["parent", "same", "child", "revoked", "unknown"] {
        try Sandbox().run { s in
            var final = false
            let rule = s.rules[0]
            let scope = fault == "parent" ? s.root : fault == "child" ? rule.url.appendingPathComponent(fixtureCacheFile) : rule.url
            let lock = Rule("Locked", "Leftovers", scope, "Keep", reviewOnly: true)
            let c = TrashCoordinator(journal: s.journal, rules: { _ in
                final && fault != "revoked" ? [rule, lock] : [rule]
            }, activity: {
                if fault == "unknown" { throw Check.activity }
                return inactive
            }, beforeFinalCheck: { final = true }, permitsRemoval: { _ in !(final && fault == "revoked") }) { _ in
                Issue.record("Unresolved evidence reached the adapter"); return nil
            }
            let result = try c.run([s.entries()[0]])
            #expect(result.items[0].state == .skipped)
        }
    }
}

@Test func deniedAncestorCannotHideAliasConstraints() throws {
    try Sandbox().run { s in
        let caches = s.root.appendingPathComponent("Library/Caches")
        let folder = caches.appendingPathComponent("Codex/Default/Cache/Cache_Data")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data().write(to: folder.appendingPathComponent("data_0"))
        let d = Discovery(permits: { $0.path != caches.path })
        let rules = RuleResolver.resolve(mode: .caches, discovery: d, home: s.root, tmp: s.root, inventory: AppInventory())
        let result = ScanSnapshot.build(rules: rules.visible, activity: inactive, discovery: d, constraints: rules.constraints)
        #expect(!result.canSelectAll)
        #expect(result.entries.first?.block?.contains("Access needed") == true)
    }
}

@Test(arguments: ["denied", "link", "missing", "directory", "unreadable", "buildFile", "valid"])
func markerFailureCannotConcealLinkedCache(_ fault: String) throws {
    try Sandbox().run { s in
        let fm = FileManager.default
        let workspace = s.root.appendingPathComponent("Library/Developer/MobileBuildMCP/workspaces/Canvas-test")
        let marker = workspace.appendingPathComponent("info.plist")
        let target = s.root.appendingPathComponent("Library/Caches/Codex/Default/Cache/Cache_Data")
        try fm.createDirectory(at: target, withIntermediateDirectories: true)
        try Data().write(to: target.appendingPathComponent("data_0"))
        try fm.createDirectory(at: workspace.appendingPathComponent("Build"), withIntermediateDirectories: true)
        try Data().write(to: marker)
        var late = false
        func resolve() -> RuleResolver {
            let deny = late && fault == "denied"
            let d = Discovery(permits: { !deny || $0.path != marker.path })
            return RuleResolver.resolve(mode: .caches, discovery: d, home: s.root, tmp: s.root, inventory: AppInventory())
        }
        let rule = try #require(resolve().visible.first { $0.id == target.path })
        let row = try Review.inspect(rule, activity: inactive)
        try #require(row.block == nil)
        var changed = false
        let result = try TrashCoordinator(journal: s.journal, rules: { _ in
            let fresh = resolve()
            return fresh.visible + fresh.constraints
        }, activity: { inactive }, beforeFinalCheck: {
            late = true
            try fm.createSymbolicLink(at: workspace.appendingPathComponent("ModuleCache.noindex"), withDestinationURL: target)
            switch fault {
            case "link":
                try fm.removeItem(at: marker)
                try fm.createSymbolicLink(at: marker, withDestinationURL: target)
            case "missing": try fm.removeItem(at: marker)
            case "directory":
                try fm.removeItem(at: marker)
                try fm.createDirectory(at: marker, withIntermediateDirectories: false)
            case "unreadable": try #require(chmod(marker.path, 0) == 0)
            case "buildFile":
                let build = workspace.appendingPathComponent("Build")
                try fm.removeItem(at: build)
                try Data().write(to: build)
            default: break
            }
            changed = true
        }) { _ in Issue.record("Workspace veto lost"); return nil }.run([row])
        #expect(changed)
        #expect(result.items.first?.state == .skipped)
        let fresh = resolve()
        let path = workspace.appendingPathComponent("ModuleCache.noindex").path
        #expect(fresh.visible.contains { $0.id == path } == (fault == "valid"))
        #expect(fresh.constraints.contains { $0.id == path } == (fault != "valid"))
    }
}

@Test func staleWorkspaceWithValidMarkersCannotAuthorizeAMove() throws {
    try Sandbox().run { s in
        let fm = FileManager.default
        let root = s.root.appendingPathComponent("Library/Developer/MobileBuildMCP/workspaces/Canvas-test")
        let marker = root.appendingPathComponent("info.plist")
        let build = root.appendingPathComponent("Build")
        let module = root.appendingPathComponent("ModuleCache.noindex")
        let payload = module.appendingPathComponent("Fixture-ABCD1234.pcm")
        let paths = [build, module, root.appendingPathComponent("Logs")]
        for path in paths { try fm.createDirectory(at: path, withIntermediateDirectories: true) }
        try Data().write(to: marker)
        try Data().write(to: payload)
        let old = Date().addingTimeInterval(-90 * 3600)
        for path in paths + [root, payload] { try fm.setAttributes([.modificationDate: old], ofItemAtPath: path.path) }
        let rules = Catalog.rules(home: s.root, tmp: s.root)
        let rule = try #require(rules.first { $0.id == module.path })
        let row = try Review.inspect(rule, activity: inactive)
        #expect(rule.reviewOnly)
        #expect(!row.selectable)
        #expect(throws: Check.self) { try Review.authorize(row, activity: inactive) }
        let receipt = try TrashCoordinator(journal: s.journal, rules: { _ in rules }, activity: { inactive }) { _ in
            Issue.record("Unverified workspace reached the move adapter")
            return nil
        }.run([row])
        #expect(receipt.items.first?.state == .skipped)
    }
}

@Test(arguments: ["Canvas-test-DD", "Sketch-Builder-42", "Canvas-123-job/DerivedData", "CanvasLayers.a/DD-reset"])
func temporaryLayoutsOnlyVetoLinkedCaches(_ layout: String) throws {
    try Sandbox().run { s in
        let fm = FileManager.default
        let root = s.root.appendingPathComponent(layout)
        let cache = root.appendingPathComponent("Index.noindex")
        let other = s.root.appendingPathComponent("Library/Caches/Codex/Default/Cache/Cache_Data")
        try fm.createDirectory(at: other, withIntermediateDirectories: true)
        try Data().write(to: other.appendingPathComponent("data_0"))
        try fm.createDirectory(at: root.appendingPathComponent("Build"), withIntermediateDirectories: true)
        try Data().write(to: root.appendingPathComponent("info.plist"))
        func resolve(_ leftovers: Bool) -> RuleResolver {
            let d = Discovery(permits: { url in
                if url.path.hasPrefix(root.path + "/") { Issue.record("Inspected shared build contents") }
                return true
            })
            return RuleResolver.resolve(mode: leftovers ? .leftovers : .caches, discovery: d, home: s.root, tmp: s.root, inventory: AppInventory())
        }
        let original = resolve(false)
        let rule = try #require(original.visible.first { $0.id == other.path })
        try #require(EligibilityPolicy.permits(rule, among: original.visible + original.constraints))
        try fm.createSymbolicLink(at: cache, withDestinationURL: other)
        for mode in [true, false] {
            let fresh = resolve(mode)
            #expect(!fresh.visible.contains { $0.id == cache.path })
            #expect(fresh.constraints.contains { $0.id == cache.path && $0.reviewOnly })
            #expect(!EligibilityPolicy.permits(rule, among: fresh.visible + fresh.constraints))
        }
    }
}

@Test func exhaustedWorkspaceBudgetLocksOtherwiseEligibleRules() throws {
    try Sandbox().run { s in
        let tmp = s.root.appendingPathComponent("temporary")
        try FileManager.default.createDirectory(at: tmp.appendingPathComponent("Canvas-test-DD"),
                                                withIntermediateDirectories: true)
        let discovery = Discovery(limit: 3)
        let fresh = RuleResolver.resolve(mode: .caches, discovery: discovery, home: s.root,
                                         tmp: tmp, inventory: AppInventory())
        #expect(discovery.aliasFailure == .budget)
        #expect(!fresh.visible.isEmpty)
        #expect(fresh.visible.allSatisfy { $0.reviewOnly })
    }
}

@Test func workspaceOwnershipFiltersPrivateRootsButRetainsLinkAndDenialVetoes() throws {
    try Sandbox().run { s in
        let fm = FileManager.default
        let tmp = s.root.appendingPathComponent("temporary")
        let root = tmp.appendingPathComponent("Cache-Service-123")
        let link = tmp.appendingPathComponent("Canvas-test-DD")
        try fm.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try fm.createSymbolicLink(at: link, withDestinationURL: s.root)
        try Data().write(to: tmp.appendingPathComponent("Not-A-Directory"))

        // Compare the same no-follow stat against a different UID without changing
        // the fixture owner, process identity or permissions of another account.
        let foreign = Discovery().children(tmp, workspaceOwner: getuid() &+ 1)
        #expect(foreign.isEmpty)
        let owned = Discovery().children(tmp, workspaceOwner: getuid())
        #expect(Set(owned.map(\.path)) == Set([link.path, root.path]))

        let cache = s.root.appendingPathComponent("ModuleCache.noindex")
        try fm.createSymbolicLink(at: cache, withDestinationURL: s.rules[0].url)
        let discovery = Discovery()
        _ = Catalog.rules(home: s.root, tmp: tmp, discovery: discovery)
        let boundaries = EligibilityPolicy.Boundaries(s.rules + discovery.vetoes)
        #expect(!boundaries.permits(s.rules[0]))
        #expect(boundaries.permits(s.rules[1]))

        try #require(chmod(root.path, 0) == 0)
        defer { _ = chmod(root.path, 0o700) }
        let denied = Discovery()
        _ = Catalog.rules(home: s.root, tmp: tmp, discovery: denied)
        #expect(denied.vetoes.contains { $0.id.hasPrefix(root.path + "/") })
        #expect(!EligibilityPolicy.permits(s.rules[1], among: s.rules + denied.vetoes))
    }
}
