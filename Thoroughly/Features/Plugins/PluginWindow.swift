#if !APP_STORE && !LEGACY_REVIEW
import SwiftUI
import ThoroughlyCore

@MainActor @Observable
final class PluginManager {
    var state: PluginStore.State?
    private(set) var installedApps = Set<String>()
    private(set) var appWarnings = [String: String]()
    private var applicationCheck = UUID()

    /// Registration is a hint for unbound apps. A saved installation always takes precedence.
    func refreshApplications() async {
        let check = UUID()
        applicationCheck = check
        appWarnings = [:]
        guard let state else { installedApps = []; return }
        var unbound = [String: String]()
        for item in state.items where item.source == .builtin {
            unbound[item.id] = item.bundledApplicationID
        }
        let installed = Set(state.items.map(\.id))
        for offer in state.offers where !installed.contains(offer.id) {
            unbound[offer.id] = offer.value.document.application.bundleID
        }
        let registered = Set(unbound.values).filter { PluginHost.registered($0) }
        let issues = await store.applicationIssues(in: state)
        guard !Task.isCancelled, check == applicationCheck, self.state == state else { return }
        installedApps = registered
        appWarnings = issues.mapValues { issue in
            switch issue {
            case .missing: String(localized: "App not found at the saved location. It may have moved or been uninstalled.")
            case .denied: String(localized: "Thoroughly can’t read the linked app.")
            case .changed: String(localized: "A different app is at the saved location.")
            case .unverified: String(localized: "Thoroughly couldn’t verify the linked app.")
            }
        }
        for (id, bundle) in unbound where !registered.contains(bundle) {
            appWarnings[id] = String(localized: "macOS couldn’t find this app. It may not be installed.")
        }
    }
    // Window-local so visiting a rule's detail keeps the application open.
    var expandedApps = Set<String>()
    var draft: PluginDraft?
    var detail: PluginStore.Item?
    var problem: String?
    var busy = false {
        didSet { if busy != oldValue { review.pendingPluginOperations += busy ? 1 : -1 } }
    }
    var offer: CatalogOffer?
    var tested: CatalogReview?
    var allowChecks = false
    var automaticChecks = false
    var checkStatus: String?
    var checking = false {
        didSet { if checking != oldValue { review.pendingPluginOperations += checking ? 1 : -1 } }
    }
    var refreshTask: Task<Void, Never>?
    var canApprove: Bool { writable && !review.reviewing && !checking }

    private(set) var savedDiscovery = false
    let review: ReviewModel
    let store: PluginStore
    init(_ review: ReviewModel, store: PluginStore = PluginHost.store) {
        self.review = review
        self.store = store
    }
    var writable: Bool { state?.readOnly == false && !busy && !checking && review.idle }

    func reload() async {
        guard !busy, !checking, !review.artifactsBusy else { return }
        busy = true
        let latest = await store.load()
        if state != nil, latest != state {
            review.pluginsChanged()
            detail = nil
            dismissOffer()
            draft?.preview = nil
        }
        state = latest
        busy = false
    }

    func change(_ operation: @escaping (PluginStore, PluginStore.State) async throws -> PluginStore.State) {
        guard writable, let state else { return }
        busy = true
        problem = nil
        Task {
            do {
                self.state = try await operation(store, state)
                savedDiscovery = draft?.source != nil
                draft = nil
                detail = nil
            } catch {
                problem = pluginMessage(error)
                self.state = await store.load()
                draft?.preview = nil
                if draft?.source != nil { draft = nil }
                detail = nil
            }
            dismissOffer()
            review.pluginsChanged()
            busy = false
        }
    }

    func setEnabled(_ enabled: Bool, for item: PluginStore.Item) {
        guard writable, state?.items.contains(item) == true,
              state?.revoked(item.id) == false, item.enabled != enabled else { return }
        change { try await $0.setEnabled(enabled, id: item.id, in: $1) }
    }

    func setEnabled(_ enabled: Bool, for group: PluginGroup) {
        guard group.items.contains(where: { $0.enabled != enabled }) else { return }
        change { try await $0.setEnabled(enabled, bundledGroup: group.items, in: $1) }
    }

    func clone(_ item: PluginStore.Item) {
        guard writable, let state, draft == nil else { return }
        do {
            let copy = try item.personalDraft(in: state)
            draft = PluginDraft(copy, app: item.active?.app, clonedFrom: item.source)
            detail = nil
            problem = nil
        } catch { problem = pluginMessage(error) }
    }

    func showInfo(_ item: PluginStore.Item) {
        guard state?.items.contains(item) == true else { return }
        if item.source == .personal { open(item) }
        detail = item
    }

    func open(_ item: PluginStore.Item?, previous: Bool = false) {
        do {
            guard let item else { return }
            if item.source == .community { clone(item); return }
            guard item.source == .personal, let revision = previous ? item.previous : item.active else { return }
            var document = try PluginDocument.importing(revision.bytes)
            let version = item.details?.version.components(separatedBy: ".") ?? []
            if version.count == 3, let patch = Int(version[2]), patch < 999999999 {
                document.version = version[0] + "." + version[1] + "." + String(patch + 1)
            }
            draft = PluginDraft(document, app: revision.app, replacing: item.id, base: item.active)
            detail = nil
        } catch { problem = pluginMessage(error) }
    }

    func importDocument() {
        do {
            guard let bytes = try PluginHost.read() else { return }
            if let text = String(data: bytes, encoding: .utf8), text.hasPrefix("schemaVersion:") {
                if text.contains("\napp: ") {
                    draft = PluginDraft(try TemplateCodec.legacy(text))
                } else { draft = PluginDraft(try TemplateCodec.decode(text)) }
            } else { draft = PluginDraft(try PluginDocument.importing(bytes)) }
            problem = nil
        } catch { problem = pluginMessage(error) }
    }
}

func pluginMessage(_ error: Error) -> String {
    if let issue = error as? DiscoveryIssue { return issue.localizedDescription }
    if let issue = error as? PluginIssue { return issue.localizedDescription }
    return String(localized: "Couldn’t verify or save this plugin. Check the app, folder, available space and current version. Test again before saving.")
}

/// A display-only projection. Neither the stored source nor rule enablement changes.
struct PluginListing {
    // Explicit list: being signed by Apple does not make Xcode part of macOS.
    private static let systemApps: Set<String> = ["com.apple.safari", "com.apple.mail", "com.apple.finder"]

    static func matchesRegistration(_ actual: String?, requested: String) -> Bool {
        actual?.lowercased() == requested.lowercased()
    }

    static func label(_ source: PluginStore.Item.Source, _ bundleID: String?) -> String {
        switch source {
        case .personal: String(localized: "Personal")
        case .community: String(localized: "Community")
        case .builtin:
            if let bundleID, systemApps.contains(bundleID.lowercased()) {
                String(localized: "Built-in")
            } else {
                String(localized: "Thoroughly")
            }
        }
    }

    private var targets = Set<String>()
    private var titles = Set<String>()

    init(installed: Set<String>, results: [(category: String, title: String)]) {
        targets = Set(installed.map { $0.lowercased() })
        for rule in results {
            if rule.category == "Leftovers" {
                let owner = rule.title.components(separatedBy: " • ")[0].lowercased()
                targets.insert(owner == "jetbrains air" ? "com.jetbrains.air" : owner)
            } else {
                titles.insert(rule.title)
                if rule.category == "MobileBuildMCP" { titles.insert(rule.category) }
            }
        }
    }

    func includes(_ item: PluginStore.Item, showAll: Bool) -> Bool {
        // Keep explicitly installed plugins, revocations and disabled rules manageable.
        if showAll || item.source != .builtin || !item.enabled { return true }
        if let id = item.bundledApplicationID?.lowercased(),
           Self.systemApps.contains(id) || targets.contains(id) { return true }
        guard let details = item.details else { return true }
        return titles.contains(details.title)
    }

    static func official(_ state: PluginStore.State, search: String) -> [PluginGroup] {
        PluginGroup.make(state.items.filter { $0.source == .builtin }).filter { $0.matches(search) }
    }
}

/// A group displays existing rules. Browse can switch them together without changing trust.
struct PluginGroup: Identifiable {
    let id: String
    let appName: String?
    private(set) var items: [PluginStore.Item]

    static func make(_ items: [PluginStore.Item]) -> [Self] {
        var groups: [Self] = []
        var indices: [String: Int] = [:]
        for item in items {
            guard item.source == .builtin, let name = item.bundledApplicationName,
                  let bundle = item.bundledApplicationID?.lowercased() else {
                groups.append(Self(id: "plugin." + item.id, appName: nil, items: [item]))
                continue
            }
            if let index = indices[bundle] {
                groups[index].items.append(item)
            } else {
                indices[bundle] = groups.count
                groups.append(Self(id: "app." + bundle, appName: name, items: [item]))
            }
        }
        // Keep user-managed documents visible above the bundled catalog.
        return groups.filter { $0.items.first?.source != .builtin } +
            groups.filter { $0.items.first?.source == .builtin }
    }

    func matches(_ search: String) -> Bool {
        search.isEmpty || appName?.localizedCaseInsensitiveContains(search) == true ||
            items.contains { $0.details?.title.localizedCaseInsensitiveContains(search) == true }
    }

    var enabledCount: Int { items.filter(\.enabled).count }
}

/// Keep validation feedback outside the editor's scrollable content and header.
struct PluginFeedback: View {
    let message: String

    var body: some View {
        Divider()
        HStack(alignment: .firstTextBaseline) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                .accessibilityHidden(true)
            Text(verbatim: message).textSelection(.enabled).accessibilityIdentifier("plugins.error")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal).padding(.vertical, 10)
    }
}

struct PluginAppWarning: View {
    let message: String?

    var body: some View {
        if let message {
            Label {
                Text(verbatim: message).fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }.font(.callout).accessibilityElement(children: .combine)
        }
    }
}

struct PluginWindow: View {
    @State private var discovery: DiscoveryDraft?
    @State private var manager: PluginManager
    @State private var search = ""
    @State private var browseSearch = ""
    @State private var browsing = false
    @State private var showAll = false
    private struct ApplicationCheck: Equatable {
        let state: PluginStore.State?
        let activity: ControlActiveState
        let detail: String?
    }
    @Environment(\.controlActiveState) private var activity

    init(review: ReviewModel) {
        _manager = State(initialValue: PluginManager(review))
    }

    var body: some View {
        VStack(spacing: 0) {
            if let offer = manager.offer, let state = manager.state {
                CatalogDetail(manager: manager, state: state, offer: offer).disabled(manager.busy)
            } else if let item = manager.detail {
                PluginDetail(item: item, manager: manager)
                    .disabled(manager.busy)
            } else if let state = manager.state {
                installed(state)
                    .disabled(manager.busy)
            } else {
                ProgressView("Loading plugins…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if manager.draft == nil { feedback }
        }
        .frame(minWidth: 620, minHeight: 500)
        .sheet(item: $discovery) { session in DiscoveryWindow(session: session) }
        // Use Example replaces the draft without closing and reopening the sheet.
        .sheet(isPresented: Binding(get: { manager.draft != nil }, set: { shown in
            if !shown && !manager.busy {
                manager.draft = nil
                manager.problem = nil
            }
        })) {
            VStack(spacing: 0) {
                if let draft = manager.draft {
                    PluginEditor(draft: draft, manager: manager).disabled(manager.busy)
                    feedback
                }
            }
            .frame(width: 620, height: 560)
            .interactiveDismissDisabled(manager.busy)
        }
        .onDisappear { manager.endChecks(); manager.dismissOffer() }
        .onChange(of: manager.state?.items.map(\.id), initial: true) { previous, _ in
            // Keep the originating tab and query until a new personal plugin actually exists.
            if let previous, manager.state?.items.contains(where: {
                $0.source == .personal && !previous.contains($0.id)
            }) == true {
                search = ""
                browsing = false
            }
        }
        .task(id: ApplicationCheck(state: manager.state, activity: activity,
                                   detail: manager.detail?.id ?? manager.offer?.id)) {
            await manager.refreshApplications()
        }
        .task(id: manager.review.artifactsBusy ? nil : manager.review.pluginGeneration) {
            await manager.reload()
        }
    }

    @ViewBuilder private var feedback: some View {
        if let problem = manager.problem { PluginFeedback(message: problem) }
        if manager.state?.readOnly == true {
            PluginFeedback(message: String(localized: "Plugin storage is unavailable. Showing a read-only fallback. Scanning and changes are paused. Preserve your settings and reopen the window to check again."))
        }
    }

    private func installed(_ state: PluginStore.State) -> some View {
        let results = manager.review.selection?.snapshot.entries.map { ($0.rule.category, $0.rule.title) } ?? []
        let listing = PluginListing(installed: manager.installedApps, results: results)
        // Keep all sibling controls available when one rule has findings or was disabled.
        let relevant = PluginGroup.make(state.items).filter { group in
            group.items.contains { listing.includes($0, showAll: showAll) }
        }
        let items = relevant.filter { $0.matches(search) }
        return VStack(spacing: 0) {
            HStack {
                if !browsing {
                    Toggle("Show all plugins", isOn: $showAll)
                        .help("Include bundled rules even when the app or its data hasn’t been detected. Scanning is unchanged.")
                }
                Spacer()
                Button("Discover App…") {
                    do {
                        guard let url = try PluginHost.selectApplication() else { return }
                        discovery = DiscoveryDraft(app: url, review: manager.review)
                    } catch { manager.problem = DiscoveryIssue.identity.localizedDescription }
                }
                .help("Find scan rules for an unsupported app")
                .disabled(!manager.writable)
                Button("Import…") { manager.importDocument() }.disabled(!manager.writable)
                Button("Add Plugin…", systemImage: "plus") {
                    manager.draft = PluginDraft(.draft())
                    manager.problem = nil
                }.buttonStyle(.borderedProminent).disabled(!manager.writable)
            }.padding()
            Divider()
            if browsing {
                CatalogBrowse(manager: manager, state: state, search: $browseSearch)
                    .onDisappear { manager.cancelRefresh() }
            } else {
                List {
                    ForEach(items) { group in
                        PluginGroupRow(group: group, manager: manager, search: search)
                    }
                }.listStyle(.plain)
                .overlay {
                    if state.items.isEmpty && state.readOnly {
                        ContentUnavailableView("Plugin storage unavailable", systemImage: "lock")
                    } else if state.items.isEmpty {
                        ContentUnavailableView("No installed plugins", systemImage: "puzzlepiece.extension",
                            description: Text("Create a personal plugin or import one from a file."))
                    } else if relevant.isEmpty {
                        ContentUnavailableView("No matching apps detected", systemImage: "puzzlepiece.extension",
                            description: Text("Choose Show all plugins or Browse to see every bundled rule."))
                    } else if items.isEmpty {
                        ContentUnavailableView.search(text: search)
                    }
                }
            }
            Divider()
            HStack {
                if browsing {
                    Text("Browse plugins").bold()
                } else {
                    Text(items.count == 1 ? "1 plugin shown" : "\(items.count) plugins shown").bold()
                }
                Spacer()
                if manager.allowChecks {
                    Label("Checks allowed", systemImage: "network")
                } else { Label("Local only", systemImage: "lock") }
            }.foregroundStyle(.secondary).padding()
        }
        .searchable(text: browsing ? $browseSearch : $search, placement: .toolbar, prompt: "Search")
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("Plugins", selection: $browsing) {
                    Text("Installed").tag(false)
                    Text("Browse").tag(true)
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
                    .modifier(ResultMotion(value: browsing))
            }
        }
    }
}

struct PluginGroupRow: View {
    let group: PluginGroup
    let manager: PluginManager
    let search: String
    var browsing = false
    @State private var foldedSearch: String?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var disclosure: Binding<Bool> {
        Binding(get: {
            search.isEmpty ? manager.expandedApps.contains(group.id) : foldedSearch != search
        }, set: { expanded in
            withAnimation(reduceMotion ? nil : .default) {
                if !search.isEmpty { foldedSearch = expanded ? nil : search }
                else if expanded { manager.expandedApps.insert(group.id) }
                else { manager.expandedApps.remove(group.id) }
            }
        })
    }

    var body: some View {
        if let item = group.items.first, let details = item.details {
            if let name = group.appName {
                DisclosureGroup(isExpanded: disclosure) {
                    ForEach(group.items) { child in
                        if let info = child.details {
                            HStack(spacing: 12) {
                                Text(verbatim: shortTitle(info.title, app: name))
                                    .lineLimit(2).textSelection(.enabled)
                                Spacer()
                                controls(child, info)
                            }.padding(.vertical, 7)
                            .contentShape(Rectangle())
                            .contextMenu { Button("Get Info") { manager.showInfo(child) } }
                        }
                    }
                } label: {
                    SummaryRow(title: name) {
                        Button { disclosure.toggleDisclosure() } label: {
                            HStack(spacing: 12) {
                                icon(item, details)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(verbatim: name).font(.headline)
                                    metadata(item, count: group.items.count)
                                    PluginAppWarning(message: manager.appWarnings[item.id])
                                }
                                Spacer()
                                status.font(.callout).foregroundStyle(.secondary)
                            }.contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("plugins.group." + group.id)
                        .accessibilityLabel(Text("\(name), \(status)"))
                        .accessibilityHint(Text(verbatim: manager.appWarnings[item.id] ?? ""))
                        .accessibilityValue(disclosure.wrappedValue ? Text("Expanded") : Text("Collapsed"))
                        if browsing && group.items.count > 1 {
                            Toggle("All rules for \(name)", isOn: Binding(
                                get: { group.enabledCount == group.items.count },
                                set: { manager.setEnabled($0, for: group) }
                            ))
                            .labelsHidden().toggleStyle(.switch).controlSize(.small)
                            .accessibilityValue(status)
                            .accessibilityIdentifier("plugins.all." + group.id)
                            .help("All rules for \(name)")
                            .disabled(!manager.writable)
                        }
                    } info: {
                        status.foregroundStyle(.secondary)
                        Divider()
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(group.items) { child in
                                if let info = child.details {
                                    LabeledContent {
                                        Text(child.enabled ? "Enabled" : "Disabled")
                                    } label: {
                                        Text(verbatim: shortTitle(info.title, app: name)).fontWeight(.medium)
                                    }
                                    ForEach(info.rules, id: \.self) { rule in
                                        Text(verbatim: rule.purpose).font(.callout).foregroundStyle(.secondary)
                                        Text(verbatim: rule.pattern).font(.callout.monospaced()).textSelection(.enabled)
                                        Text(verbatim: rule.impact)
                                        if !rule.disclaimer.isEmpty { Text(verbatim: rule.disclaimer).bold() }
                                    }
                                    Divider()
                                }
                            }
                        }
                    } actions: {
                        EmptyView()
                    }.padding(.vertical, 9)
                }
            } else {
                HStack(spacing: 12) {
                    icon(item, details)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: details.title).font(.headline).lineLimit(2)
                        metadata(item, count: details.rules.count)
                        PluginAppWarning(message: manager.appWarnings[item.id])
                    }
                    Spacer()
                    if manager.state?.revoked(item.id) == true {
                        Text("Revoked").font(.caption).foregroundStyle(.red)
                    } else if manager.state?.update(for: item.id) != nil {
                        Text("Update staged").font(.caption).foregroundStyle(.tint)
                    }
                    controls(item, details)
                }.padding(.vertical, 9)
                .contentShape(Rectangle())
                .contextMenu { Button("Get Info") { manager.showInfo(item) } }
            }
        }
    }

    private var status: Text {
        if group.enabledCount == 0 { return Text("All off") }
        if group.enabledCount == group.items.count { return Text("All on") }
        return Text("\(group.enabledCount) of \(group.items.count) on")
    }

    private func shortTitle(_ title: String, app: String) -> String {
        let prefix = app + " • "
        return title.hasPrefix(prefix) ? String(title.dropFirst(prefix.count)) : title
    }

    private func metadata(_ item: PluginStore.Item, count: Int) -> some View {
        HStack(spacing: 5) {
            Text(verbatim: PluginListing.label(item.source, item.bundledApplicationID))
            Text("·")
            Text(count == 1 ? "1 rule" : "\(count) rules")
        }.foregroundStyle(.secondary)
    }

    @ViewBuilder private func icon(_ item: PluginStore.Item, _ details: PluginStore.Item.Details) -> some View {
        if let icon = PluginHost.icon(details) {
            Image(nsImage: icon).resizable().frame(width: 34, height: 34).accessibilityHidden(true)
        } else {
            Image(systemName: item.source == .builtin ? "shippingbox.fill" : "app.dashed")
                .font(.title).foregroundStyle(.tint).frame(width: 34).accessibilityHidden(true)
        }
    }

    @ViewBuilder private func controls(_ item: PluginStore.Item, _ details: PluginStore.Item.Details) -> some View {
        if item.source == .builtin {
            Toggle(isOn: Binding(get: { item.enabled }, set: { manager.setEnabled($0, for: item) })) {
                Text(verbatim: details.title)
            }
            .labelsHidden().toggleStyle(.switch).controlSize(.small)
            .disabled(!manager.writable)
            .accessibilityLabel(Text(verbatim: details.title))
            .accessibilityIdentifier("plugins.toggle." + item.id)
        } else {
            Button { manager.setEnabled(!item.enabled, for: item) } label: {
                Image(systemName: item.enabled ? "checkmark.circle.fill" : "circle")
                    .font(.title2).foregroundStyle(item.enabled ? Color.accentColor : .secondary)
            }.buttonStyle(.plain).disabled(!manager.writable || manager.state?.revoked(item.id) == true)
                .accessibilityLabel(item.enabled ? "Disable \(details.title)" : "Enable \(details.title)")
                .help(item.enabled ? "Disable plugin" : "Enable plugin")
        }
        Button { manager.showInfo(item) } label: { Image(systemName: "info.circle") }
            .accessibilityLabel("Details for \(details.title)").buttonStyle(.borderless)
            .accessibilityIdentifier("plugins.details." + item.id)
            .help("View details")
    }
}
#endif
