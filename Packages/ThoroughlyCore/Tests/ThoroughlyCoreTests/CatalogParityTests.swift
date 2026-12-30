import CryptoKit
import Foundation
import Testing
@testable import ThoroughlyCore

struct CatalogParityTests {
    @Test func v3GrammarRejectsDiscardedFieldsBeforeDecoding() throws {
        let bytes = try #require(BuiltinCatalog.resource())
        let source = String(decoding: bytes, as: UTF8.self)
        // Exercise admission without the resource digest masking a parser regression.
        _ = try PluginValidator.decode(BundledPlugin.Catalog.self, bytes: bytes, bundled: true)
        for (field, replacement) in [
            (#""schemaVersion": 3"#, #""schemaVersion": 3.0"#),
            (#""operationVersion": 1"#, #""operationVersion": 1e0"#),
            (#""plugins":"#, #""extra": "ignored", "plugins":"#),
            (#""name": "npm""#, #""na\u006de": "npm", "name": "npm""#),
            (#""npm-packages":"#, #""npm-packages": {}, "npm-packages":"#),
            (#""type": "inventory""#, #""type": "inventory", "restriction": "locked""#),
            (#""tool": "uv""#, #""tool": "uv", "arguments": ["--force"]"#),
            (#""operation": "locate""#, #""operation": "locate", "root": null"#),
            (#""unit": "whole-folder""#, #""unit": "whole-folder", "un\u0069t": "whole-folder""#),
            (#""profile": "cache""#, #""profile": "cache", "prompt": "extra""#)
        ] {
            let altered = Data(source.replacingOccurrences(of: field, with: replacement).utf8)
            try #require(altered != bytes)
            #expect(throws: PluginIssue.self) {
                try PluginValidator.decode(BundledPlugin.Catalog.self, bytes: altered, bundled: true)
            }
        }
    }

    @Test func bundledV3PreservesEveryLegacyDeclaration() throws {
        let bytes = try #require(BuiltinCatalog.resource())
        let catalog = try BuiltinCatalog.reviewed(bytes)
        #expect(catalog.schemaVersion == 3)
        let document = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        let wire = try JSONDecoder().decode(BundledPlugin.Catalog.self, from: bytes)
        let encoded = try JSONEncoder().encode(wire)
        #expect(try JSONSerialization.jsonObject(with: encoded) as? NSDictionary == document as NSDictionary)
        let definitions = try #require(document["plugins"] as? [[String: Any]])
        #expect(definitions.count == 11 + catalog.rules.filter(\.additive).count)
        #expect(catalog.workspace.id == "mobilebuildmcp-workspaces")
        for plugin in definitions {
            #expect(plugin["schemaVersion"] as? Int == 3)
            let data = try JSONSerialization.data(withJSONObject: plugin)
            #expect(throws: PluginIssue.self) { try PluginValidator.personal(data) }
            #expect(throws: PluginIssue.self) { try BuiltinCatalog.reviewed(data) }
        }
        // Ordered v1 rules, including every original path, adapter and explanatory field.
        let fields = catalog.rules.filter { !$0.additive }.map { rule -> [String: Any] in
            ["id": rule.id, "label": rule.label, "components": rule.components,
             "adapter": rule.legacyName, "purpose": rule.purpose, "impact": rule.impact, "note": rule.note]
        }
        let canonical = try JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys, .withoutEscapingSlashes])
        let digest = SHA256.hash(data: canonical).map { String(format: "%02x", $0) }.joined()
        #expect(digest == "3d2800da482e3e2e0cad451ffaffc9c536f552c60565d4f7b70d4c0ed805095f")
    }

    @Test func pluginCommandsSeparateGuidanceFromInspection() throws {
        let brew = try ManagerStrategy(.homebrew)
        let uv = try ManagerStrategy(.uv)
        #expect(brew.manual(.cleanup) == "HOMEBREW_NO_AUTOREMOVE=1 brew cleanup")
        #expect(uv.manual(.cleanup) == "uv cache prune")
        #expect(try brew.inspection(.locate) == ["--cache"])
        #expect(try uv.inspection(.locate) == ["cache", "dir", "--offline", "--no-config"])
        #expect(throws: (any Error).self) { try brew.inspection(.preview) }
        for strategy in [brew, uv] {
            #expect(throws: (any Error).self) { try strategy.inspection(.cleanup) }
        }
    }

    @Test func bundledOperationsCannotBeSubstitutedOrActivatedByImports() throws {
        let bytes = try #require(BuiltinCatalog.resource())
        let text = String(decoding: bytes, as: UTF8.self)
        for (from, to) in [("manager.preview-cleanup", "manager.cleanup"),
                           ("--dry-run", "--force"), ("--cache", "--version"),
                           ("--offline", "--online"), ("HOMEBREW_NO_AUTOREMOVE", "PATH"),
                           ("manager.measure-size", "manager.prune"), ("userCaches", "home"),
                           ("thoroughly.uv", "thoroughly.npm"), ("thoroughly.codex", "personal.codex"),
                           ("whole-folder", "file"), (".tombstone", "any"),
                           ("mobileBuildWorkspaces", "userCaches"), ("mobilebuildmcp-workspace\"", "cache\""),
                           (#""type": "none""#, #""type": "trash""#),
                           ("0.1.0", "99.0.0"), ("steam-code-cache", "chromium-simple-cache")] {
            let changed = Data(text.replacingOccurrences(of: from, with: to).utf8)
            try #require(changed != bytes)
            #expect(throws: PluginIssue.self) { try BuiltinCatalog.reviewed(changed) }
            let unpinned = try JSONDecoder().decode(BundledPlugin.Catalog.self, from: changed)
            #expect(throws: PluginIssue.self) { try BundledPlugin.declarations(in: unpinned) }
        }
    }

    @Test func compilerMarkerBlocksTheEntireMigratedFolder() throws {
        try Sandbox().run { s in
            let catalog = try BuiltinCatalog.reviewed(BuiltinCatalog.resource())
            let modules = try #require(catalog.rules.first { $0.id == "xcode-module" })
            let rule = modules.resolve(home: s.root, version: catalog.version)
            let fm = FileManager.default
            try fm.createDirectory(at: rule.url, withIntermediateDirectories: true)
            try Data("module".utf8).write(to: rule.url.appending(component: "Module-ABCDEFGH.pcm"))
            let request = ScanRequest(now: Date().addingTimeInterval(10 * 86400))
            func scan() -> SelectionState {
                SelectionState(.build(rules: [rule], activity: inactive, request: request))
            }
            #expect(scan().visible.first?.selectable == true)
            for name in ["tombstone", ".tombstone"] {
                let file = rule.url.appending(component: name)
                try Data("marker".utf8).write(to: file)
                var state = scan()
                let row = try #require(state.visible.first)
                #expect(row.tombstoneCount == 1 && !row.selectable)
                state.selectAllVisible()
                #expect(state.freeze() == nil)
                #expect(throws: Check.unsafe) { try Review.authorize(row, activity: inactive) }
                try fm.removeItem(at: file)
            }
        }
    }

    @Test func flatPackageCatalogRequiresAnUnhostedTestAndNoContentsDirectory() throws {
        let fm = FileManager.default
        try Sandbox().run { s in
            let bundle = s.root.appendingPathComponent("ThoroughlyCore_ThoroughlyCore.bundle")
            let folder = bundle.appendingPathComponent("builtin")
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appendingPathComponent("catalog.json")
            let bytes = try #require(BuiltinCatalog.resource())
            try bytes.write(to: file)
            #expect(BuiltinCatalog.testResource(products: s.root.path) == bytes)
            #expect(BuiltinCatalog.testResource(products: s.root.path, unhosted: false) == nil)

            let contents = bundle.appendingPathComponent("Contents")
            try fm.createDirectory(at: contents, withIntermediateDirectories: false)
            #expect(BuiltinCatalog.testResource(products: s.root.path) == nil)
            try fm.removeItem(at: contents)
            try fm.createSymbolicLink(at: contents, withDestinationURL: s.root.appendingPathComponent("absent"))
            #expect(BuiltinCatalog.testResource(products: s.root.path) == nil)
            try fm.removeItem(at: contents)

            try (bytes + Data([32])).write(to: file)
            #expect(throws: PluginIssue.self) {
                try BuiltinCatalog.reviewed(BuiltinCatalog.testResource(products: s.root.path))
            }
            let other = s.root.appendingPathComponent("other.json")
            try bytes.write(to: other)
            try fm.removeItem(at: file)
            try fm.createSymbolicLink(at: file, withDestinationURL: other)
            #expect(BuiltinCatalog.testResource(products: s.root.path) == nil)
        }
    }

    @Test func temporaryProductsAllowOnlyTheSystemAlias() throws {
        let fm = FileManager.default
        let name = "Thoroughly-Catalog-" + UUID().uuidString
        let root = URL(fileURLWithPath: "/private/tmp/" + name, isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: root) }
        let alias = "/tmp/" + name
        let folder = root.appending(path: "ThoroughlyCore_ThoroughlyCore.bundle/Contents/Resources/builtin")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(component: "catalog.json")
        let bytes = try #require(BuiltinCatalog.resource())
        try bytes.write(to: file)
        #expect(BuiltinCatalog.testResource(products: root.path) == bytes)
        #expect(BuiltinCatalog.testResource(products: alias) == bytes)

        let link = root.appending(component: "linked-products")
        try fm.createSymbolicLink(at: link, withDestinationURL: root)
        #expect(BuiltinCatalog.testResource(products: alias + "/linked-products") == nil)
        let other = root.appending(component: "other.json")
        try fm.moveItem(at: file, to: other)
        try fm.createSymbolicLink(at: file, withDestinationURL: other)
        #expect(BuiltinCatalog.testResource(products: alias) == nil)
    }

    @Test func reviewedCatalog() throws {
        try Sandbox().run { s in
            let baseline = Catalog.rules(home: s.root, tmp: s.root).filter { $0.packageManager?.additive != true }.map { rule in
                [String(rule.id.dropFirst(s.root.path.count + 1)), rule.title, rule.category,
                 rule.note, rule.processes.joined(separator: ","), String(rule.reviewOnly),
                 String(describing: rule.payload), rule.app, String(describing: rule.unit)].joined(separator: "|")
            }
            // Captured on the generated root at b745101, before replacing the definitions.
            let expected = """
            .npm/_cacache|npm packages|Developer|Future installs may need to download packages again.|npm,node,npx|false|contentAddressed|npm|wholeFolder
            .npm/_npx|npx tools|Developer|Future installs may need to download packages again.|npm,node,npx|false|cache|npx|wholeFolder
            Library/Caches/Homebrew/downloads|Homebrew downloads|Developer|Cached installers only. Homebrew may recreate download links later.|brew,ruby|false|cache|Homebrew|wholeFolder
            Library/Caches/pip/http-v2|pip downloads|Developer|Future installs may need to download packages again.|pip,python|false|cache|pip|wholeFolder
            .gradle/caches/jars-9|Gradle JAR cache|Developer|Gradle may regenerate JARs on the next build.|java,gradle,idea|false|cache|Gradle|wholeFolder
            Library/Caches/Steam/config/htmlcache/Default/Cache|Steam • Cache|Apps|Web interface cache. Excludes games, saves and account settings.|steam,steam_osx,steamwebhelper|false|web|Steam|wholeFolder
            Library/Caches/Steam/config/htmlcache/Default/Code Cache|Steam • Code Cache|Apps|Web interface cache. Excludes games, saves and account settings.|steam,steam_osx,steamwebhelper|false|web|Steam|wholeFolder
            Library/Caches/JetBrains/Air/download-api/downloads|JetBrains Air downloads|Apps|Future installs may need to download packages again.|air,jetbrainsd|false|cache|JetBrains Air|wholeFolder
            Library/Caches/JetBrains/Air/downloaded_artifacts|JetBrains Air • downloaded_artifacts|Apps|Air may download or regenerate these cached resources.|air,jetbrainsd|false|cache|JetBrains Air|wholeFolder
            Library/Caches/JetBrains/Air/downloaded-code-cache|JetBrains Air • downloaded-code-cache|Apps|Air may download or regenerate these cached resources.|air,jetbrainsd|false|cache|JetBrains Air|wholeFolder
            Library/Caches/JetBrains/Air/cef_cache|JetBrains Air • cef_cache|Apps|Air may download or regenerate these cached resources.|air,jetbrainsd|false|web|JetBrains Air|wholeFolder
            Library/Caches/Codex/Default/Cache/Cache_Data|Codex • Web cache|Apps|Cached web resources. Excludes session history.|codex|false|web|Codex|wholeFolder
            Library/Caches/Codex/Default/Code Cache/js|Codex • JavaScript|Apps|Cached web resources. Excludes session history.|codex|false|web|Codex|wholeFolder
            .cache/uv|uv packages|Developer|Managed by uv. May include active tools and linked environments. Review only.||true|cache|uv|wholeFolder
            Library/Developer/Xcode/DerivedData/SDKExplicitPrecompiledModules|Xcode • SDKExplicitPrecompiledModules|Xcode|Shared compiler cache. Xcode rebuilds it when needed.|xcode,xcodebuild,xcbuildservice,swift-frontend|false|compiler|Xcode|wholeFolder
            Library/Developer/Xcode/DerivedData/ModuleCache.noindex|Xcode • ModuleCache.noindex|Xcode|Shared compiler cache. Xcode rebuilds it when needed.|xcode,xcodebuild,xcbuildservice,swift-frontend|false|compiler|Xcode|wholeFolder
            Library/Developer/Xcode/DerivedData/SDKStatCaches.noindex|Xcode • SDKStatCaches.noindex|Xcode|Shared compiler cache. Xcode rebuilds it when needed.|xcode,xcodebuild,xcbuildservice,swift-frontend|false|compiler|Xcode|wholeFolder
            """
            #expect(baseline == expected.components(separatedBy: "\n"))
            for rule in Catalog.rules(home: s.root, tmp: s.root) {
                #expect(rule.finding == nil && rule.buildRoot == nil)
                for process in rule.processes {
                    #expect(Activity(files: [], processes: [process]).reason(rule) == .running)
                }
            }
        }
    }
}

extension CatalogParityTests {
    @Test func migratedOwnersExerciseNativePolicy() throws {
        try Sandbox().run { s in
            let rules = Catalog.rules(home: s.root, tmp: s.root)
            #expect(rules.filter({ $0.packageManager?.additive != true }).count == 17)
            for rule in rules {
                #expect(rule.explanation.source.contains("1.0.0"))
                #expect(!rule.explanation.purpose.isEmpty && !rule.explanation.impact.isEmpty)
                let leaf = switch rule.payload {
                case .cache: fixtureCacheFile
                case .web: "data_0"
                case .compiler: "Module-ABCDEFGH.pcm"
                case .contentAddressed: String(repeating: "a", count: 32)
                }
                try FileManager.default.createDirectory(at: rule.url, withIntermediateDirectories: true)
                try Data("generated".utf8).write(to: rule.url.appendingPathComponent(leaf))
                let entry = try Review.inspect(rule, activity: inactive)
                #expect(entry.selectable == !rule.reviewOnly)
                try Data().write(to: rule.url.appendingPathComponent("secrets.sqlite"))
                #expect(try !Review.inspect(rule, activity: inactive).selectable)
            }
        }
    }

    @Test func failClosedInAllModesAndAtDispatch() throws {
        try Sandbox().run { s in
            let bytes = try #require(BuiltinCatalog.resource())
            #expect(try BuiltinCatalog.reviewed(bytes).rules.filter({ !$0.additive }).count == 17)
            #expect(throws: PluginIssue.self) { try PluginValidator.personal(bytes) }
            for mode in [ScanRequest.Mode.caches, .leftovers, .combined] {
                for raw in [nil, Data(), bytes + Data([32])] {
                    let discovery = Discovery()
                    let set = RuleResolver.resolve(mode: mode, discovery: discovery, home: s.root,
                                                   tmp: s.root, inventory: AppInventory(), resource: raw)
                    #expect(set.visible.isEmpty && set.constraints.isEmpty)
                    #expect(discovery.gaps.contains(.catalog))
                }
            }
            let rule = try #require(Catalog.rules(home: s.root, tmp: s.root).first { $0.title == "pip downloads" })
            try FileManager.default.createDirectory(at: rule.url, withIntermediateDirectories: true)
            try Data("fixture".utf8).write(to: rule.url.appendingPathComponent(fixtureCacheFile))
            let entry = try Review.inspect(rule, activity: inactive)
            var raw: Data? = bytes
            let coordinator = TrashCoordinator(journal: s.journal, rules: { _ in
                let set = RuleResolver.resolve(mode: .caches, discovery: Discovery(), home: s.root,
                                               tmp: s.root, inventory: AppInventory(), resource: raw)
                return set.visible + set.constraints
            }, activity: { inactive }, beforeFinalCheck: { raw = nil }, move: { _ in
                Issue.record("Missing resource reached dispatch")
                return nil
            })
            let receipt = try coordinator.run([entry])
            #expect(raw == nil)
            #expect(receipt.items.first?.state == .skipped)
        }
    }
}
