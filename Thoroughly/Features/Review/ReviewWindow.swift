#if !APP_STORE
import SwiftUI
import ThoroughlyCore

func reviewSize(_ bytes: Int64) -> String {
    bytes.formatted(.byteCount(style: .decimal, allowedUnits: [.bytes, .kb, .mb, .gb, .tb]))
}

/// Keep an unconfirmed URL in presentation state only. No file inspection on drop.
struct DropFilterChoice: View {
    @Binding var pending: URL?
    var discover: ((URL) -> Void)?
    let confirm: (URL) -> Void

    var body: some View {
        if let pending {
            VStack(spacing: 12) {
                Text(verbatim: pending.lastPathComponent).font(.headline).lineLimit(1).truncationMode(.middle)
                Text("Thoroughly checks installed apps, caches and leftover locations across your Library for conflicts. Only matches appear here. These checks run again before each move.")
                    .multilineTextAlignment(.center).foregroundStyle(.secondary)
                HStack {
                    Button("Cancel") { self.pending = nil }.keyboardShortcut(.cancelAction)
                    if pending.pathExtension.lowercased() == "app", let discover {
                        Button("Discover App…") {
                            self.pending = nil
                            discover(pending)
                        }
                    }
                    Button("Scan and Filter") {
                        self.pending = nil
                        confirm(pending)
                    }.buttonStyle(.borderedProminent)
                }
            }.frame(maxWidth: 390).padding()
        }
    }
}


extension ResultExclusion.Kind {
    var title: LocalizedStringKey {
        switch self {
        case .app: "App group"
        case .folder: "Folder"
        case .filename: "Filename"
        case .path: "Full path"
        }
    }

    var action: LocalizedStringKey {
        switch self {
        case .app: "Exclude App Group…"
        case .folder: "Exclude Folder…"
        case .filename: "Exclude Filename…"
        case .path: "Exclude Path…"
        }
    }
}

private struct ExclusionEditor: View {
    let model: ReviewModel
    @State private var kind: ResultExclusion.Kind
    @State private var value: String
    @Environment(\.dismiss) private var dismiss

    init(model: ReviewModel, initial: ResultExclusion) {
        self.model = model
        _kind = State(initialValue: initial.kind)
        _value = State(initialValue: initial.value)
    }

    var body: some View {
        let rule = ResultExclusion(kind, value)
        let matches = rule.valid ? model.selection?.preview(rule) ?? [] : []
        let duplicate = model.resultExclusions.contains(rule)
        VStack(alignment: .leading, spacing: 12) {
            Text("New Exclusion").font(.title2.bold())
            if kind == .app || kind == .folder {
                LabeledContent(kind.title) { Text(verbatim: value).textSelection(.enabled) }
                if kind == .app { Text("Includes all results with this app group name.") }
                else { Text("Includes this folder and everything inside it.") }
            } else {
                Picker("Match", selection: $kind) {
                    Text("Filename").tag(ResultExclusion.Kind.filename)
                    Text("Full path").tag(ResultExclusion.Kind.path)
                }.pickerStyle(.segmented)
                TextField("Pattern", text: $value, prompt: kind == .filename ? Text("*.webp") : Text("*/Images/*"))
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("Pattern")
                    .accessibilityIdentifier("exclusion.pattern")
                Text("Match the entire name or path, ignoring case. Use * for any text, including / in paths.")
            }
            Text("Matches are scanned but locked. A match inside a whole folder protects the entire folder.")
                .foregroundStyle(.secondary)
            Divider()
            if !rule.valid {
                Text("Enter a pattern. Use Full path for patterns containing /.")
            } else {
                Text("Results affected in this scan (\(matches.count))").font(.headline)
                if matches.isEmpty {
                    Text("No matches here. This rule will still apply to future scans.")
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 6) {
                            ForEach(matches) { entry in
                                Text(verbatim: entry.id).textSelection(.enabled)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.frame(maxHeight: 130)
                }
            }
            if duplicate { Text("This exclusion is already saved.") }
            Text("Saving clears these results. Remove rules in Settings.").font(.callout).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save Exclusion") { model.saveExclusion(rule) }
                    .keyboardShortcut(.defaultAction).disabled(!rule.valid || duplicate || !model.canChangeExclusions)
            }
        }.padding(22).frame(width: 480).fixedSize(horizontal: false, vertical: true)
    }
}

private struct ActiveReview: FocusedValueKey {
    typealias Value = ReviewModel
}

private extension FocusedValues {
    var activeReview: ReviewModel? {
        get { self[ActiveReview.self] }
        set { self[ActiveReview.self] = newValue }
    }
}

struct ReviewCommands: Commands {
    @FocusedValue(\.activeReview) private var model

    var body: some Commands {
        CommandGroup(after: .textEditing) {
            Button("Clear Selection") { model?.clear() }
                .keyboardShortcut(model?.shortcut(.clear))
                .disabled(model?.selection?.selected.isEmpty != false)
            Button("Search") { model?.showingSearch = true }
                .keyboardShortcut(model?.shortcut(.search)).disabled(model?.selection == nil)
            Button("Clear Filters") {
                model?.query = ""
                model?.filter = .all
                model?.showingSearch = false
            }
            .keyboardShortcut(model?.shortcut(.clearFilters))
            .disabled(model?.selection == nil)
        }
        CommandGroup(after: .toolbar) {
            Group {
                Button("By App") { model?.grouping = .app }.keyboardShortcut(model?.shortcut(.app))
                Button("By Type") { model?.grouping = .type }.keyboardShortcut(model?.shortcut(.type))
                Button("By Location") { model?.grouping = .location }.keyboardShortcut(model?.shortcut(.location))
            }.disabled(model?.selection == nil)
        }
        CommandGroup(after: .newItem) {
            if let model, model.selection != nil {
                Button("Review…") { model.review() }
                    .keyboardShortcut(model.shortcut(.primary))
                    .disabled(!model.mayReview || model.showingSearch)
            } else {
                Button("Scan My Mac") { model?.start() }
                    .keyboardShortcut(model?.shortcut(.primary)).disabled(model == nil)
            }
            #if !LEGACY_REVIEW
            if TemporaryArtifactSession.available {
                Button("Temporary Artifacts…") { model?.presentArtifacts() }
                    .disabled(model == nil)
            }
            #endif
        }
    }
}

struct ReviewWindow: View {
    let model: ReviewModel
    @State private var targeted = false
    @FocusState private var searchFocused: Bool
    @State private var searchPresented = false
    @State private var summaryPresented = false
    @State private var pendingDrop: URL?
    @FocusState private var reviewFocused: Bool
    @AccessibilityFocusState private var reviewAccessibilityFocused: Bool
    #if !LEGACY_REVIEW
    @State private var discovery: DiscoveryDraft?
    #endif
    @Environment(\.scenePhase) private var phase
    @Environment(\.openWindow) private var openWindow

    private var activeReview: ReviewModel? {
        #if !LEGACY_REVIEW
        if discovery != nil || model.artifacts != nil { return nil }
        #endif
        guard pendingDrop == nil, model.idle, !summaryPresented, !model.reviewing, !model.showingReceipt,
              model.details == nil, model.exclusionDraft == nil else { return nil }
        return model
    }

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            if let problem = model.journalError {
                HStack {
                    Text(problem).font(.callout)
                    Button("Try again") { model.retryReceipt() }
                }.padding(10).background(.orange.opacity(0.12))
            }
            if let notice = model.notice {
                Text(notice).font(.callout).padding(8).accessibilityLabel(Text(notice))
            }
            if let work = model.work, work != .choosing {
                progress(work)
            } else if let state = model.selection {
                if #available(macOS 15, *) {
                    results(state)
                        .searchable(text: $model.query, placement: .toolbar, prompt: "Search")
                        .searchFocused($searchFocused)
                        .onChange(of: searchFocused) { _, focused in model.showingSearch = focused }
                } else {
                    results(state)
                        .searchable(text: $model.query, isPresented: $searchPresented, placement: .toolbar, prompt: "Search")
                        .onChange(of: searchPresented) { _, presented in model.showingSearch = presented }
                }
            } else {
                welcome
            }
        }
        .focusedSceneValue(\.activeReview, activeReview)
        .onPreferenceChange(SummaryPresented.self) { summaryPresented = $0 }
        .frame(minWidth: model.selection == nil ? 490 : 510,
               minHeight: model.selection == nil ? 280 : 350)
        .toolbar {
            #if compiler(>=6.2)
            if #available(macOS 26, *) {
                windowTitle.sharedBackgroundVisibility(.hidden)
                if model.selection == nil { ToolbarSpacer(.flexible) }
            } else {
                windowTitle
            }
            #else
            windowTitle
            #endif
            if model.selection != nil {
                ToolbarItem(placement: .navigation) {
                    Button("Home", systemImage: "house") { model.home() }
                        .labelStyle(.iconOnly)
                        .help("Return Home and clear the selection")
                        .accessibilityHint("Return Home and clear the selection")
                }
                ToolbarItem(placement: .principal) {
                    Picker("Group", selection: $model.grouping) {
                        Text("By App").tag(ReviewGrouping.app)
                        Text("By Type").tag(ReviewGrouping.type)
                        Text("By Location").tag(ReviewGrouping.location)
                    }.pickerStyle(.segmented).labelsHidden().fixedSize()
                        .modifier(ResultMotion(value: model.grouping))
                }
                #if compiler(>=6.2)
                if #available(macOS 26, *) { ToolbarSpacer(.flexible) }
                #endif
            }
            ToolbarItemGroup(placement: .primaryAction) {
                if model.receipt != nil {
                    Button("Last receipt", systemImage: "doc.text") { model.showingReceipt = true }
                }
                #if !LEGACY_REVIEW
                pluginsButton
                #endif
            }
            #if compiler(>=6.2)
            if #available(macOS 26, *), model.selection != nil {
                ToolbarSpacer(.fixed, placement: .primaryAction)
                DefaultToolbarItem(kind: .search, placement: .primaryAction)
            }
            #endif
        }
        .onChange(of: model.showingSearch) { _, show in
            // Request focus after SwiftUI has installed the toolbar item.
            DispatchQueue.main.async {
                guard model.showingSearch == show else { return }
                if #available(macOS 15, *) { searchFocused = show }
                else { searchPresented = show }
            }
        }
        .onAppear { model.recover() }
        #if !LEGACY_REVIEW
        .onChange(of: model.artifactsBusy) { _, busy in
            if !busy { model.recover(); model.revalidateAccess() }
        }
        .sheet(item: $discovery) { session in DiscoveryWindow(session: session) }
        .alert("Temporary Artifacts Unavailable", isPresented: Binding(
            get: { model.artifactMessage != nil }, set: { if !$0 { model.artifactMessage = nil } }
        )) {
            Button("OK", role: .cancel) { model.artifactMessage = nil }
        } message: { Text(verbatim: model.artifactMessage ?? "") }
        .sheet(item: $model.artifacts) { session in
            TemporaryArtifactSheet(session: session)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willResignActiveNotification)) { _ in
            model.artifacts?.suspend()
        }
        #endif
        .onDisappear { pendingDrop = nil; model.closeWindow() }
        .onChange(of: phase) { _, phase in
            if phase == .active { model.revalidateAccess() }
        }
        .sheet(item: $model.exclusionDraft) { rule in ExclusionEditor(model: model, initial: rule) }
        .sheet(item: $model.details) { entry in FindingInspector(entry: entry, model: model) }
        .sheet(isPresented: $model.reviewing, onDismiss: {
            model.cancel()
            guard model.mayReview else { return }
            reviewFocused = true
            reviewAccessibilityFocused = true
        }) {
            ConfirmationSheet(model: model)
        }
        .sheet(isPresented: $model.showingReceipt) {
            if let receipt = model.receipt {
                ReceiptView(record: receipt, close: { model.showingReceipt = false },
                            dismiss: { model.dismissReceipt(receipt) })
            }
        }
    }

    @ViewBuilder private var welcome: some View {
        if pendingDrop != nil {
            #if LEGACY_REVIEW
            DropFilterChoice(pending: $pendingDrop) { model.start(confirmedFilter: $0) }
            #else
            DropFilterChoice(pending: $pendingDrop, discover: {
                discovery = DiscoveryDraft(app: $0, review: model)
            }) { model.start(confirmedFilter: $0) }
            #endif
        } else {
            dropView
        }
    }

    // The system title follows navigation buttons. Keep the app name first on both screens.
    private var windowTitle: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Text("Thoroughly").font(.title3.bold()).padding(.horizontal, 8)
        }
    }

    private var dropView: some View {
        VStack(spacing: 12) {
            Image(systemName: "tray.and.arrow.down")
                .font(.system(size: 46, weight: .light)).foregroundStyle(Color.accentColor)
                .frame(width: 110, height: 84)
                .background(Color.accentColor.opacity(targeted ? 0.16 : 0.05), in: RoundedRectangle(cornerRadius: 18))
                .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(
                    Color.accentColor.opacity(targeted ? 1 : 0.5), style: StrokeStyle(lineWidth: 2, dash: [6, 5])))
                .accessibilityHidden(true)
            Text("Even Macs collect crumbs.").font(.title2.bold())
            Text("Drop an app here to review its caches.")
                .multilineTextAlignment(.center).foregroundStyle(.secondary).frame(maxWidth: 355)
            HStack(spacing: 10) {
                Button("Scan My Mac") { model.start() }
                    .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                    .accessibilityHint("Check supported caches and possible app leftovers")
                #if !LEGACY_REVIEW
                if TemporaryArtifactSession.available {
                    Button("Temporary Artifacts…") { model.presentArtifacts() }
                        .disabled(activeReview == nil)
                        .accessibilityIdentifier("review.temporaryArtifacts")
                        .accessibilityHint("Open an inspection-only report for temporary files")
                }
                #endif
            }
            .controlSize(.large).padding(.top, 10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .dropDestination(for: URL.self) { urls, _ in
            guard urls.count == 1, let url = urls.first, url.isFileURL, activeReview != nil else { return false }
            pendingDrop = url
            return true
        } isTargeted: { targeted = $0 }
    }

    private func progress(_ work: ReviewModel.Work) -> some View {
        VStack(spacing: 16) {
            ProgressView()
            if work == .moving {
                Text("Rechecking selection…")
                Button("Stop remaining moves") { model.stop() }
            } else {
                Text(model.drop == nil ? "Scanning caches and app leftovers…" : "Scanning caches…")
                Button("Cancel scan") { model.stop() }.keyboardShortcut(.cancelAction)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var pluginsButton: some View {
        Button("Cleaning Plugins", systemImage: "puzzlepiece.extension") {
            openWindow(id: "plugins")
        }.labelStyle(.iconOnly).help("Cleaning Plugins")
    }

    private func results(_ state: SelectionState) -> some View {
        @Bindable var model = model
        let sections = state.sections
        let groups = sections.flatMap(\.groups)
        let total = groups.reduce(Int64(0)) { $0 + $1.bytes }
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                Group {
                    if groups.isEmpty && state.snapshot.warning != nil {
                        Text("Size unavailable")
                    } else if groups.contains(where: { $0.rows.contains { $0.files == 0 } }) {
                        Text("Partial estimate")
                    } else {
                        Text("\(reviewSize(total)) shown").monospacedDigit()
                    }
                }.font(.title2.weight(.semibold))
                Button("Rescan", systemImage: "arrow.clockwise") { model.rescan() }
                    .labelStyle(.iconOnly).buttonStyle(.borderless)
                    .keyboardShortcut(activeReview?.shortcut(.rescan)).help("Rescan")
                Spacer()
                if state.excludedCount > 0 && model.filter != .excluded {
                    Button("\(state.excludedCount) excluded") {
                        model.query = ""
                        model.filter = .excluded
                    }.buttonStyle(.link)
                }
                Picker("Filter", selection: $model.filter) {
                    Text("All Items").tag(ReviewFilter.all)
                    Text("Available").tag(ReviewFilter.available)
                    Text("Locked").tag(ReviewFilter.protected)
                    Text("Selected").tag(ReviewFilter.selected)
                    Text("Excluded (\(state.excludedCount))").tag(ReviewFilter.excluded)
                }.pickerStyle(.menu).labelsHidden().fixedSize()
                    .buttonBorderShape(.capsule).accessibilityIdentifier("review.filter")
                Button("New Exclusion…", systemImage: "minus.circle") {
                    model.exclusionDraft = ResultExclusion(.filename, "")
                }.labelStyle(.iconOnly).buttonBorderShape(.circle).disabled(!model.canChangeExclusions)
                    .help(model.canChangeExclusions ? "New Exclusion…" : "Clear your selection to change exclusions.")
            }.padding(.horizontal, 18).padding(.vertical, 12)
            if !model.exclusions.isEmpty {
                Label("Some locations are excluded in Settings.", systemImage: "folder.badge.minus")
                    .font(.callout).foregroundStyle(.secondary).padding(.bottom, 8)
            }
            if let url = model.requestedFolder ?? model.drop {
                HStack {
                    Text(url.lastPathComponent).lineLimit(1)
                    Spacer()
                    Button("Scan My Mac") { model.start() }.buttonStyle(.link)
                }.padding(.horizontal, 18).padding(.bottom, 8)
            }
            if let warning = state.snapshot.warning {
                Text(warning).font(.callout).padding(7).frame(maxWidth: .infinity)
                    .background(.orange.opacity(0.12)).accessibilityLabel(Text(warning))
            }
            Divider()
            if groups.isEmpty {
                empty(state)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    // Lay out Caches and App Leftovers together as either section changes height.
                    VStack(spacing: 0) {
                        ForEach(sections) { section in
                            ResultSection(section: section, state: state, model: model)
                        }
                    }.padding(.horizontal, 18)
                }.background(.background)
            }
            Divider()
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    if state.selected.isEmpty { Text("Nothing selected").bold() }
                    else if state.fileCount == 1 { Text("1 file selected · \(reviewSize(state.selectedBytes))").bold() }
                    else { Text("\(state.fileCount) files selected · \(reviewSize(state.selectedBytes))").bold() }
                    if state.hiddenCount > 0 {
                        HStack(spacing: 5) {
                            Image(systemName: "eye.slash").accessibilityHidden(true)
                            if state.hiddenCount == 1 { Text("1 selected target hidden") }
                            else { Text("\(state.hiddenCount) selected targets hidden") }
                        }.font(.callout)
                    } else if model.receipt != nil {
                        Text("Dismiss the receipt before cleanup.").font(.caption)
                    }
                    if state.complete || state.foundBytes > 0 {
                        Text("Estimates · \(reviewSize(state.foundBytes)) found · \(reviewSize(state.eligibleBytes)) eligible")
                            .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    }
                }
                Spacer()
                Button("Select All") { model.selectAll() }
                    .keyboardShortcut(activeReview?.shortcut(.selectAll))
                    .buttonStyle(.link)
                    .disabled(!model.mayChoose || !state.complete || !state.visible.contains {
                        state.canChoose($0) && !state.selected.contains($0.id)
                    })
                    .help("Select all eligible results matching the current filters")
                if !state.selected.isEmpty {
                    Button("Clear") { model.clear() }.buttonStyle(.link)
                        .help("Clear all selections, including hidden results")
                }
                Button("Review…", action: openReview)
                    .buttonStyle(.borderedProminent).controlSize(.large)
                    .focusable(model.mayReview)
                    .focused($reviewFocused)
                    .accessibilityFocused($reviewAccessibilityFocused)
                    .onKeyPress(.space, phases: .down) { key in
                        guard key.modifiers.isEmpty, reviewFocused, model.mayReview else { return .ignored }
                        openReview()
                        return .handled
                    }
                    .keyboardShortcut(.defaultAction).disabled(!model.mayReview)
            }.padding(.horizontal, 18).padding(.vertical, 13)
        }
    }

    private func openReview() {
        model.review()
    }

    @ViewBuilder private func empty(_ state: SelectionState) -> some View {
        if !state.snapshot.entries.isEmpty && !model.query.isEmpty {
            ContentUnavailableView("No search results", systemImage: "magnifyingglass",
                                   description: Text("Try another search or clear the search field."))
        } else if !state.snapshot.entries.isEmpty {
            ContentUnavailableView("No results for this filter", systemImage: "line.3.horizontal.decrease.circle")
        } else if state.snapshot.warning != nil {
            ContentUnavailableView("Scan incomplete", systemImage: "exclamationmark.triangle")
        } else {
            ContentUnavailableView("No matching items",
                                   systemImage: "tray", description: Text("Only supported locations are checked."))
        }
    }
}
#endif
