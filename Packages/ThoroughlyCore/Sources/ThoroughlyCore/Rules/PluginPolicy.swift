import Foundation

public struct PluginPreview: Sendable {
    public struct Match: Sendable, Equatable {
        public let url: URL
        public let length: Int64
        public let reason: String
        public let explanation: RuleExplanation
        public let modified: Date
        let protected: Bool
    }
    public let matches: [Match]
    public let observed: Date
    public var totalLength: Int64? {
        var sum: Int64 = 0
        for match in matches {
            let (total, overflow) = sum.addingReportingOverflow(match.length)
            guard !overflow else { return nil }
            sum = total
        }
        return sum
    }
    public let locations: [URL]
    public let digest: String
    fileprivate let revision: PluginStore.Revision
    fileprivate let state: PluginStore.State
    fileprivate let source: PluginDraftBuilder?
}

extension PluginStore {
    /// Test exactly the proposed paths. Never discover other caches or run a move adapter.
    public func preview(_ draft: PluginDocument, app: URL, in state: State,
                        source: PluginDraftBuilder? = nil) throws -> PluginPreview {
        if let source {
            guard source.scope.generation == discoveryGeneration, load() == state else { throw DiscoveryIssue.changed }
            try source.check(draft, app: app, state: state)
            try source.revalidate(using: discovery, home: home)
        } else {
            guard !state.readOnly, load() == state else { throw Check.changed }
        }
        let revision = Revision(try draft.json(), app: app)
        return try resolvePreview(draft, revision: revision, in: state, source: source, origin: .personal)
    }

    func resolvePreview(_ draft: PluginDocument, revision: Revision, in state: State,
                        source: PluginDraftBuilder?, origin: Item.Source) throws -> PluginPreview {
        let app = revision.app
        let candidate = try revision.validate(id: draft.id, origin: origin)
        let catalog = try BuiltinCatalog.reviewed(BuiltinCatalog.resource())
        let locations = draft.locations(home)
        let builtins = catalog.rules.map { $0.resolve(home: home, version: catalog.version) }
        let constraints = (builtins + (try state.vetoes(home: home, excluding: draft.id))).filter { rule in
            locations.contains { location in
                let a = PluginValidator.folded(rule.id) + "/"
                let b = PluginValidator.folded(location.path) + "/"
                return a.hasPrefix(b) || b.hasPrefix(a)
            }
        }
        let matches: [PersonalMatch]
        let observed = discovery.clock()
        do {
            matches = try RuleResolver.preview(candidate, confirmedApp: app, home: home, now: observed,
                                               constraints: constraints)
        } catch let gap as Gap {
            throw PluginIssue("Cache folder", gap.rawValue)
        } catch let issue as PluginIssue {
            throw issue
        } catch {
            throw PluginIssue("Cache folder", "Protected, linked or changed. Check the exact folder before testing again.")
        }
        if let source {
            guard load() == state, !matches.contains(where: {
                if case .protected = $0.status { return true }
                return false
            }) else { throw DiscoveryIssue.changed }
            try source.revalidate(using: discovery, home: home)
        }
        return PluginPreview(matches: matches.map {
            let locked = if case .protected = $0.status { true } else { false }
            return .init(url: $0.url, length: $0.length, reason: $0.status.reason ?? "Review only",
                         explanation: $0.explanation, modified: $0.modified, protected: locked)
        }, observed: observed, locations: locations, digest: revision.digest.map { String(format: "%02x", $0) }.joined(),
           revision: revision, state: state, source: source)
    }

    /// The reviewed digest, local installation and registry generation must all still agree.
    public func save(_ draft: PluginDocument, reviewed: PluginPreview, replacing id: String?) throws -> State {
        guard try draft.json() == reviewed.revision.bytes else { throw Check.changed }
        guard reviewed.source == nil || id == nil else { throw DiscoveryIssue.changed }
        let fresh = try preview(draft, app: reviewed.revision.app, in: reviewed.state, source: reviewed.source)
        guard fresh.digest == reviewed.digest, fresh.matches == reviewed.matches,
              fresh.locations == reviewed.locations else { throw Check.changed }
        return try publish(fresh.revision.bytes, app: fresh.revision.app, replacing: id, in: reviewed.state,
                           source: reviewed.source)
    }
}

extension PluginDocument {
    func locations(_ home: URL) -> [URL] {
        rules.map { rule in
            (["Library", "Caches", application.bundleID] + rule.components).reduce(home) {
                $0.appending(component: $1, directoryHint: .isDirectory)
            }
        }
    }
}

extension PluginStore.State {
    func require(_ pin: Data?) throws {
        guard !readOnly, pin == token else { throw Check.changed }
    }

    fileprivate func vetoes(home: URL, excluding id: String? = nil) throws -> [Rule] {
        // A remote revocation must never make a native overlap eligible.
        try items.filter { ($0.enabled || revoked($0.id)) && $0.id != id }.flatMap { item -> [Rule] in
            guard let revision = item.active else { return [] }
            let document = try revision.validate(id: item.id, origin: item.source).document
            return document.locations(home).map {
                Rule(document.name, item.category, $0, "Plugin scan scope. Review only.", reviewOnly: true)
            }
        }
    }

    /// Keep disabled declarations as native boundaries. Personal scopes veto overlapping
    /// host units even when the app becomes unavailable or no file meets the age threshold.
    func applying(to base: RuleResolver, request: ScanRequest, home: URL,
                  discovery: Discovery, dispatch: Bool = false) throws -> RuleResolver {
        guard !readOnly else { throw Check.changed }
        let catalog = try BuiltinCatalog.reviewed(BuiltinCatalog.resource())
        let disabled = Set(items.filter { !$0.enabled && $0.source == .builtin }.map(\.id))
        var hidden = catalog.rules.filter { disabled.contains($0.id) }
            .map { $0.resolve(home: home, version: catalog.version) }
        if disabled.contains(catalog.workspace.id) {
            hidden += base.visible.filter { $0.buildRoot != nil && $0.category == "MobileBuildMCP" }
        }
        let hiddenPaths = Set(hidden.map(\.id))
        var visible = base.visible.filter { !hiddenPaths.contains($0.id) }
        let native = (base.constraints + hidden).map { rule in
            hiddenPaths.contains(rule.id) ? rule.disabledBoundary() : rule
        }
        let vetoes = try vetoes(home: home)
        if !dispatch, request.mode != .leftovers {
            for item in items where item.enabled {
                guard let revision = item.active else { continue }
                let candidate = try revision.validate(id: item.id, origin: item.source)
                if let drop = request.dropped, drop.pathExtension.lowercased() == "app",
                   !drop.path.utf8.elementsEqual(revision.app.path.utf8) { continue }
                do {
                    let matches = try RuleResolver.preview(candidate, confirmedApp: revision.app, home: home,
                        now: request.timestamp, constraints: native + base.visible, budget: discovery)
                    // Protected descendants remain visible as exceptions in the editor.
                    // They cannot become new scan candidates through an extension match.
                    for match in matches where !RuleResolver.protected(match.url) {
                        let note = match.status.reason ?? "Review only"
                        var explanation = match.explanation
                        if case .protected = match.status { explanation.policy.hideType = true }
                        visible.append(Rule(candidate.document.name, item.category, match.url, note,
                                            reviewOnly: true, unit: .observation, explanation: explanation,
                                            boundApplication: revision.app,
                                            iconBundleID: candidate.document.application.bundleID))
                    }
                } catch {
                    discovery.record(error as? Gap ?? .plugin)
                }
            }
        }
        var result = RuleResolver(visible: visible, constraints: native + vetoes)
        if !dispatch, request.pluginToken == token, request.mode != .leftovers,
           request.inspection == nil, request.dropped == nil {
            result.packageRules = catalog.rules.compactMap { declaration in
                guard declaration.manager != nil,
                      items.contains(where: { $0.id == declaration.id && $0.source == .builtin && $0.enabled })
                else { return nil }
                return declaration.resolve(home: home, version: catalog.version)
            }
        }
        return result
    }
}

public extension PluginStore.Item {
    fileprivate var category: String { source == .community ? "Community" : "Personal" }

    /// The registry indexes bundled rules individually. Show the entire verified owner document.
    private func owner() throws -> BundledPlugin {
        guard source == .builtin, active == nil, let bytes = BuiltinCatalog.resource() else { throw Check.changed }
        _ = try BuiltinCatalog.reviewed(bytes)
        let bundle = try JSONDecoder().decode(BundledPlugin.Catalog.self, from: bytes)
        guard let plugin = bundle.plugins.first(where: { $0.rules[id] != nil }) else { throw Check.changed }
        return plugin
    }

    func configurationJSON() throws -> String {
        let bytes: Data
        if source == .builtin {
            bytes = try JSONEncoder().encode(owner())
        } else {
            guard let active else { throw Check.changed }
            _ = try active.validate(id: id, origin: source)
            bytes = active.bytes
        }
        let object = try JSONSerialization.jsonObject(with: bytes)
        let pretty = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        return String(decoding: pretty, as: UTF8.self)
    }

    /// A clone starts as an untested personal scan. Native locations, operations and AI stay behind.
    func personalDraft(in state: PluginStore.State) throws -> PluginDocument {
        guard !state.readOnly, state.items.contains(self), !state.revoked(id) else { throw Check.changed }
        let fresh = PluginDocument.draft()
        if source == .builtin {
            let plugin = try owner()
            var draft = fresh
            draft.name = plugin.name + " Copy"
            draft.application.bundleID = plugin.detection["bundleID"] ?? ""
            draft.rules = plugin.rules.sorted { $0.key < $1.key }.map { key, rule in
                var pattern = PluginDocument.Pattern.blank()
                pattern.id = key
                pattern.label = (try? PluginValidator.prose(rule.name, field: "label")) == nil
                    ? key.replacingOccurrences(of: "-", with: " ") : rule.name
                pattern.purpose = rule.purpose
                pattern.impact = rule.impact
                return pattern
            }
            return draft
        }
        guard let active else { throw Check.changed }
        let document = try active.validate(id: id, origin: source).document
        return PluginDocument(schemaVersion: 1, id: fresh.id, version: fresh.version,
                              name: String(document.name.prefix(275)).trimmingCharacters(in: .whitespaces) + " Copy",
                              minimumOS: document.minimumOS, maximumOS: document.maximumOS,
                              mode: .standard, application: document.application, rules: document.rules, intelligence: nil)
    }

    var contribution: Contribution? {
        guard source == .community, let active else { return nil }
        return try? Contribution.validate(active.bytes)
    }

    /// Display cache only. Disk reads and authorization still revalidate the live bundle.
    private static let labels = try? BuiltinCatalog.reviewed(BuiltinCatalog.resource())
    struct Details: Sendable {
        public let title, version: String
        public let rules: [RuleExplanation]
        public let iconHint: AppIconHint?
    }

    /// A display hint for the local plugin list. Never an installation or authorization check.
    var bundledApplicationID: String? {
        guard source == .builtin else { return nil }
        return Self.labels?.rules.first { $0.id == id }?.adapter.iconBundleID
    }

    /// Reuse the native family name without inferring ownership from a plugin title.
    var bundledApplicationName: String? { bundledApplicationID.flatMap(Rule.family) }

    var details: Details? {
        if let active, let revision = try? active.validate(id: id, origin: source) {
            let doc = revision.document
            return Details(title: doc.name, version: doc.version, rules: doc.rules.map(revision.explanation),
                           iconHint: AppIconHint(bundleID: doc.application.bundleID, installation: active.app))
        }
        guard source == .builtin, let catalog = Self.labels,
              let rule = (catalog.rules + [catalog.workspace]).first(where: { $0.id == id }) else { return nil }
        return Details(title: rule.label, version: catalog.version,
                       rules: [rule.explanation(version: catalog.version)],
                       iconHint: rule.adapter.iconBundleID.map { AppIconHint(bundleID: $0, installation: nil) })
    }
}
