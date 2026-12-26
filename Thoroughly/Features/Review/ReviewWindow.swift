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

// The toolbar owns a separate focus chain. Keep a weak reference to this
// window's field so Find can make it first responder without activating a window.
@MainActor
final class ReviewSearchTarget: NSObject, NSTextFieldDelegate {
    weak var field: NSTextField?
    weak var model: ReviewModel?

    func focus() {
        guard let field, let window = field.window, window.isKeyWindow,
              window.attachedSheet == nil else { return }
        field.selectText(nil)
    }

    func controlTextDidChange(_ notification: Notification) {
        guard let sender = notification.object as? NSTextField, sender === field else { return }
        model?.query = sender.stringValue
    }
}

private struct ReviewSearchField: NSViewRepresentable {
    let model: ReviewModel
    let target: ReviewSearchTarget

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.isBordered = false
        field.drawsBackground = false
        field.usesSingleLineMode = true
        field.placeholderString = String(localized: "Search")
        field.setAccessibilityLabel(String(localized: "Search"))
        field.delegate = target
        target.field = field
        target.model = model
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        if field.stringValue != model.query { field.stringValue = model.query }
    }
}

struct ReviewSearchCommands: Commands {
    let model: ReviewModel
    let search: ReviewSearchTarget

    var body: some Commands {
        CommandGroup(after: .textEditing) {
            Button("Search") { search.focus() }
                .keyboardShortcut("f", modifiers: .command)
                .disabled(model.selection == nil || !model.idle || model.reviewing ||
                          model.showingReceipt || model.details != nil)
        }
    }
}

struct ReviewWindow: View {
    let model: ReviewModel
    var search = ReviewSearchTarget()
    @State private var targeted = false
    @State private var pendingDrop: URL?
    #if !LEGACY_REVIEW
    @State private var discovery: DiscoveryDraft?
    #endif
    @Environment(\.scenePhase) private var phase
    @Environment(\.openWindow) private var openWindow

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
                results(state)
            } else {
                welcome
            }
        }
        .frame(minWidth: model.selection == nil ? 490 : 510,
               minHeight: model.selection == nil ? 280 : 350)
        .toolbar {
            #if !LEGACY_REVIEW
            Button("Cleaning Plugins", systemImage: "puzzlepiece.extension") {
                openWindow(id: "plugins")
            }.help("Cleaning Plugins")
            #endif
            if model.receipt != nil {
                Button("Last receipt", systemImage: "doc.text") { model.showingReceipt = true }
            }
            if model.selection != nil {
                Button("Drop view", systemImage: "tray.and.arrow.down") { model.home() }
                    .help("Return to drop view and clear selection")
                Button("Rescan", systemImage: "arrow.clockwise") { model.rescan() }
                    .keyboardShortcut("r")
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    ReviewSearchField(model: model, target: search).frame(width: 125)
                    if !model.query.isEmpty {
                        Button("Clear search", systemImage: "xmark.circle.fill") { model.query = "" }
                            .buttonStyle(.plain)
                    }
                }.padding(.horizontal, 8).padding(.vertical, 5).background(.quaternary, in: Capsule())
            }
        }
        .onAppear { model.recover() }
        #if !LEGACY_REVIEW
        .sheet(item: $discovery) { session in DiscoveryWindow(session: session) }
        #endif
        .onDisappear { pendingDrop = nil; model.closeWindow() }
        .onChange(of: phase) { _, phase in
            if phase == .active { model.revalidateAccess() }
        }
        .sheet(item: $model.details) { entry in FindingInspector(entry: entry, model: model) }
        .sheet(isPresented: $model.reviewing, onDismiss: { model.cancel() }) {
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

    private var dropView: some View {
        VStack(spacing: 12) {
            Image(systemName: "tray.and.arrow.down")
                .font(.system(size: 46, weight: .light)).foregroundStyle(Color.accentColor)
                .frame(width: 110, height: 84)
                .background(Color.accentColor.opacity(targeted ? 0.16 : 0.05), in: RoundedRectangle(cornerRadius: 18))
                .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(
                    Color.accentColor.opacity(targeted ? 1 : 0.5), style: StrokeStyle(lineWidth: 2, dash: [6, 5])))
                .accessibilityHidden(true)
            Text("Your Mac has a junk drawer, too.").font(.title2.bold())
            Text("Drop an app here to see what it left behind. You choose what goes.")
                .multilineTextAlignment(.center).foregroundStyle(.secondary).frame(maxWidth: 355)
            HStack(spacing: 12) {
                Button("Scan All Caches") { model.start() }
                    .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                Button("App Leftovers") { model.start(leftovers: true) }
                #if !LEGACY_REVIEW
                Button("Discover App…") {
                    do {
                        guard let url = try PluginHost.selectApplication() else { return }
                        discovery = DiscoveryDraft(app: url, review: model)
                    } catch { model.notice = DiscoveryIssue.identity.localizedDescription }
                }
                .help("Find scan rules for an unsupported app")
                #endif
            }.controlSize(.large).padding(.top, 10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .dropDestination(for: URL.self) { urls, _ in
            guard urls.count == 1, let url = urls.first, url.isFileURL, model.idle else { return false }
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
                Text(model.leftovers ? "Checking apps and versions…" : "Scanning caches…")
                Button("Cancel scan") { model.stop() }.keyboardShortcut(.cancelAction)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func results(_ state: SelectionState) -> some View {
        @Bindable var model = model
        let groups = state.groups
        let total = groups.reduce(Int64(0)) { $0 + $1.bytes }
        return VStack(spacing: 0) {
            HStack {
                Picker("Group", selection: $model.grouping) {
                    Label("By App", systemImage: "square.grid.2x2").tag(ReviewGrouping.app)
                    Label("By Type", systemImage: "list.bullet").tag(ReviewGrouping.type)
                    if model.grouping == .location { Text("By Location").tag(ReviewGrouping.location) }
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
                Menu {
                    Picker("Show", selection: $model.filter) {
                        Text("All").tag(ReviewFilter.all)
                        Text("Available").tag(ReviewFilter.available)
                        Text("Protected & locked").tag(ReviewFilter.protected)
                        Text("Selected").tag(ReviewFilter.selected)
                    }
                    Divider()
                    Button("By Location") { model.grouping = .location }
                } label: {
                    Label("Filter and group", systemImage: model.filter == .all
                          ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                        .labelStyle(.iconOnly)
                }.menuStyle(.borderlessButton).fixedSize()
                Spacer()
                if groups.isEmpty && state.snapshot.warning != nil {
                    Text("Size unavailable").foregroundStyle(.secondary)
                } else if groups.contains(where: { $0.rows.contains { $0.files == 0 } }) {
                    Text("Partial estimate").foregroundStyle(.secondary)
                } else {
                    Text("\(reviewSize(total)) shown").foregroundStyle(.secondary).monospacedDigit()
                }
            }.padding(.horizontal, 17).padding(.vertical, 12)
            if !model.exclusions.isEmpty {
                Label("Some locations are excluded in Settings.", systemImage: "folder.badge.minus")
                    .font(.callout).foregroundStyle(.secondary).padding(.bottom, 8)
            }
            if let url = model.requestedFolder ?? model.drop {
                HStack {
                    Text(url.lastPathComponent).lineLimit(1)
                    Spacer()
                    Button("Show all caches") { model.start() }.buttonStyle(.link)
                }.padding(.horizontal, 17).padding(.bottom, 8)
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
                    LazyVStack(spacing: 0) {
                        ForEach(groups) { group in
                            FindingRow(group: group, state: state, model: model)
                            Divider()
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
                    if state.complete || state.foundBytes > 0 {
                        Text("Estimates · \(reviewSize(state.foundBytes)) found · \(reviewSize(state.eligibleBytes)) eligible")
                            .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    }
                    if state.hiddenCount > 0 {
                        if state.hiddenCount == 1 { Text("1 selected target hidden").font(.caption) }
                        else { Text("\(state.hiddenCount) selected targets hidden").font(.caption) }
                    } else if model.receipt != nil {
                        Text("Dismiss the receipt before cleanup.").font(.caption)
                    }
                }
                Spacer()
                if !state.selected.isEmpty { Button("Clear") { model.clear() }.buttonStyle(.link) }
                Button("Review…") { model.review() }.buttonStyle(.borderedProminent).controlSize(.large)
                    .keyboardShortcut(.defaultAction).disabled(!model.mayReview)
            }.padding(.horizontal, 18).padding(.vertical, 13)
        }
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
            ContentUnavailableView(model.leftovers ? "No matching leftovers" : "No matching caches",
                                   systemImage: "tray", description: Text("Only supported locations are checked."))
        }
    }
}
#endif
