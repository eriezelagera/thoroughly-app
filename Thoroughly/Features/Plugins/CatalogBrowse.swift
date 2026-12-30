#if !APP_STORE && !LEGACY_REVIEW
import SwiftUI
import ThoroughlyCore

extension PluginManager {
    /// Network permission is session-only and independent of AI and scans.
    func endChecks() {
        allowChecks = false
        cancelRefresh()
        checkStatus = nil
    }

    func cancelRefresh() {
        automaticChecks = false
        refreshTask?.cancel()
    }

    func scheduledCheck(after interval: Duration = .seconds(3600)) async throws {
        guard automaticChecks, allowChecks else { return }
        try await Task.sleep(for: interval)
        try Task.checkCancellation()
        if automaticChecks && allowChecks { refresh() }
    }

    func refresh() {
        guard allowChecks, store.catalogAvailable, canApprove, offer == nil, detail == nil, draft == nil else { return }
        checking = true
        checkStatus = nil
        problem = nil
        refreshTask = Task {
            let latest: PluginStore.State
            do {
                latest = try await store.refreshCatalog()
                if !Task.isCancelled { checkStatus = String(localized: "Catalog checked. Review changes before installing.") }
            } catch {
                latest = await store.load()
                automaticChecks = false
                if !Task.isCancelled {
                    checkStatus = String(localized: "Check failed. Saved rules remain available. The catalog may be stale.")
                }
            }
            // Revocations may already be durable, even after Cancel or a failed download.
            if latest != state {
                state = latest
                detail = nil
                dismissOffer()
                review.pluginsChanged()
            }
            refreshTask = nil
            checking = false
        }
    }

    func view(_ candidate: CatalogOffer) {
        guard !checking, !busy else { return }
        detail = nil
        tested = nil
        problem = nil
        offer = candidate
    }

    func dismissOffer() {
        offer = nil
        tested = nil
    }

    func testOffer() {
        guard let offer, let state, canApprove else { return }
        do {
            let existing = state.items.first { $0.id == offer.id }?.active?.app
            guard let app = try existing ?? PluginHost.chooseApp()?.0 else { return }
            busy = true
            tested = nil
            problem = nil
            Task {
                defer { busy = false }
                do {
                    let result = try await store.review(offer, app: app, in: state)
                    if self.offer == offer, self.state == state { tested = result }
                } catch { problem = pluginMessage(error) }
            }
        } catch { problem = pluginMessage(error) }
    }
}

struct CatalogBrowse: View {
    @Bindable var manager: PluginManager
    let state: PluginStore.State
    @Binding var search: String

    var body: some View {
        let official = PluginListing.official(state, search: search)
        if state.readOnly || !manager.store.catalogAvailable {
            Label(state.readOnly ? "Plugin storage unavailable" : "Community catalog unavailable",
                  systemImage: "lock.shield")
                .frame(maxWidth: .infinity, alignment: .leading).padding()
            List {
                bundled(official)
            }.listStyle(.plain)
                .overlay {
                    if official.isEmpty {
                        if search.isEmpty {
                            ContentUnavailableView("Bundled plugins unavailable", systemImage: "lock")
                        } else { ContentUnavailableView.search(text: search) }
                    }
                }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                if manager.allowChecks {
                    HStack {
                        if manager.checking {
                            ProgressView().controlSize(.small)
                            Button("Cancel Check") { manager.cancelRefresh() }
                        } else {
                            Button("Check for Updates") { manager.refresh() }.disabled(!manager.canApprove)
                        }
                        Toggle("Hourly while browsing", isOn: $manager.automaticChecks)
                        Spacer()
                        Button("Go Offline") { manager.endChecks() }
                    }
                } else {
                    Text("Check GitHub for the same public catalog and rules as everyone else. GitHub sees your network address. No app list or scan results are sent.")
                    Button("Allow Catalog Checks") { manager.allowChecks = true }
                }
            }.padding().frame(maxWidth: .infinity, alignment: .leading)
            .task(id: manager.automaticChecks) {
                while manager.automaticChecks {
                    do { try await manager.scheduledCheck() } catch { return }
                }
            }
            Divider()
            let offers = state.offers.filter { search.isEmpty || $0.value.document.name.localizedCaseInsensitiveContains(search) }
            List {
                ForEach(offers) { offer in
                    let installed = state.items.first { $0.id == offer.id }
                    HStack(spacing: 14) {
                        Image(systemName: "puzzlepiece.extension.fill").font(.title).foregroundStyle(.tint)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(verbatim: offer.value.document.name).font(.headline)
                            PluginAppWarning(message: manager.appWarnings[offer.id])
                            Text(verbatim: offer.value.rationale).foregroundStyle(.secondary).lineLimit(2)
                        }
                        Spacer()
                        Text("Community").foregroundStyle(.secondary)
                        if let installed {
                            if state.update(for: offer.id) != nil {
                                Text(verbatim: installed.details?.version ?? "")
                                Button("Review Update") { manager.view(offer) }
                            } else {
                                Text("Installed")
                                Button("View Installed") { manager.detail = installed }
                            }
                        } else { Button("View") { manager.view(offer) } }
                    }.padding(.vertical, 10)
                    .contentShape(Rectangle())
                    .contextMenu {
                        Button("Get Info") {
                            if let installed, state.update(for: offer.id) == nil {
                                manager.detail = installed
                            } else {
                                manager.view(offer)
                            }
                        }
                    }
                    .disabled(manager.checking)
                }
                if offers.isEmpty && search.isEmpty { emptyCatalog }
                bundled(official)
            }.listStyle(.plain)
                .overlay { if offers.isEmpty && official.isEmpty && !search.isEmpty { ContentUnavailableView.search(text: search) } }
            VStack(alignment: .leading, spacing: 4) {
                if let status = manager.checkStatus {
                    Text(verbatim: status).foregroundStyle(.secondary)
                }
                if state.downloadsPending {
                    Text("Download incomplete. Check again to finish. Revocations still apply.")
                    if !state.savedCatalog.isEmpty {
                        Text("Previously available · \(state.savedCatalog.map(\.document.name).joined(separator: ", "))")
                            .lineLimit(2).foregroundStyle(.secondary)
                    }
                } else if manager.checkStatus == nil, let sequence = state.sequence {
                    Text("Saved catalog \(sequence) · May be stale").foregroundStyle(.secondary)
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal)
        }
    }

    @ViewBuilder private func bundled(_ items: [PluginGroup]) -> some View {
        if !items.isEmpty {
            Section("Included with Thoroughly") {
                ForEach(items) { group in
                    PluginGroupRow(group: group, manager: manager, search: search, browsing: true)
                }
            }
        }
    }

    @ViewBuilder private var emptyCatalog: some View {
        if !state.offers.isEmpty {
            ContentUnavailableView.search(text: search)
        } else if manager.checking {
            Text("Checking the catalog…").foregroundStyle(.secondary)
        } else if state.downloadsPending {
            ContentUnavailableView("Waiting for plugins", systemImage: "arrow.down.circle")
        } else if state.sequence == nil {
            ContentUnavailableView("No saved catalog", systemImage: "square.grid.2x2",
                description: Text("Personal plugins work offline."))
        } else {
            ContentUnavailableView("No available plugins", systemImage: "square.grid.2x2",
                description: Text("Personal plugins work offline."))
        }
    }
}

struct CatalogDetail: View {
    let manager: PluginManager
    let state: PluginStore.State
    let offer: CatalogOffer

    var body: some View {
        let value = offer.value
        let old = state.items.first { $0.id == offer.id }?.contribution
        HStack {
            Text(verbatim: value.document.name).font(.title2.bold())
            Spacer()
            if let old {
                Text(verbatim: "\(old.document.version) → \(value.document.version)")
            } else { Text(verbatim: value.document.version) }
        }.padding()
        Divider()
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(verbatim: "Community · \(value.author) · \(value.source)")
                Text(verbatim: value.rationale)
                PluginAppWarning(message: manager.appWarnings[offer.id])
                if let old {
                    Text("What changes in this version").font(.headline)
                    if old.document.rules != value.document.rules {
                        Label("Scan scope or descriptions changed. Compare both versions.", systemImage: "arrow.left.arrow.right")
                    }
                }
                section(value, title: old == nil ? "Proposed rules" : "Proposed version")
                if let old { section(old, title: "Installed version") }
                Label("Scan only. Native protections always apply. No cleanup permission is granted.", systemImage: "shield")
                if let result = manager.tested {
                    ForEach(result.locations, id: \.self) { location in
                        Text(verbatim: location.path).textSelection(.enabled)
                    }
                    Text("\(result.protectedCount) protected")
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(20)
        }
        Divider()
        HStack {
            Button("Cancel", role: .cancel) { manager.dismissOffer(); manager.problem = nil }
            Spacer()
            if let result = manager.tested {
                if result.matches == 1 { Text("1 match · Review only") }
                else { Text("\(result.matches) matches · Review only") }
                Button(offer.rollback ? "Restore Previous" : old == nil ? "Add" : "Apply Update") {
                    guard manager.canApprove else { return }
                    manager.change { store, _ in try await store.approve(result) }
                }.buttonStyle(.borderedProminent).disabled(!manager.canApprove)
            } else {
                Button(old == nil ? "Choose App…" : "Test Update") { manager.testOffer() }
                    .disabled(!manager.canApprove)
            }
        }.padding()
    }

    private func section(_ value: Contribution, title: LocalizedStringKey) -> some View {
        let doc = value.document
        return GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                Text(title).bold()
                Text(verbatim: "\(doc.id) · \(doc.version) · \(doc.application.bundleID)")
                Text(verbatim: "macOS \(doc.minimumOS ?? "")–\(doc.maximumOS ?? "") · App \(doc.application.minimumVersion ?? "")–\(doc.application.maximumVersion ?? "")")
                ForEach(doc.rules, id: \.id) { rule in
                    Divider()
                    Label { Text(verbatim: rule.label).bold() } icon: { Image(systemName: "folder") }
                    Text(verbatim: "~/Library/Caches/\(doc.application.bundleID)/\(rule.components.joined(separator: "/"))")
                        .font(.callout.monospaced()).textSelection(.enabled)
                    Text("Direct files · \(rule.extensions.joined(separator: ", ")) · At least \(rule.minimumAgeDays) days old")
                    Text(verbatim: rule.purpose)
                    Text(verbatim: rule.impact)
                }
                Text("Protected · \(value.exclusions.joined(separator: ", "))")
                Text(verbatim: doc.intelligenceSummary ?? String(localized: "No on-device tasks"))
                if let guidance = doc.contributorGuidance { Text(verbatim: guidance) }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(8)
        }
    }
}
#endif
