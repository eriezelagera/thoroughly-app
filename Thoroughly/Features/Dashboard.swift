#if !APP_STORE
import SwiftUI
import AppKit
import ThoroughlyCore

private let accent = Color.accentColor

private func display(_ n: Int64) -> String {
    let unit = n >= 1 << 30 ? "GiB" : n >= 1 << 20 ? "MiB" : "KiB"
    let divisor: Double = unit == "GiB" ? 1073741824 : unit == "MiB" ? 1048576 : 1024
    return String(format: "%.2f %@", Double(n) / divisor, unit)
}

private func total(_ items: [Entry]) -> String { display(items.reduce(0) { $0 + $1.bytes }) }

@MainActor @Observable
final class DashboardSession {
    let recovery = ReceiptSession()
    var worker: Task<Receipt, Error>?
    var showingReceipt = false
    var journalUnavailable = false
    var journalMessage = ""

    func resetExclusions(_ invalid: ReviewExclusions, in defaults: UserDefaults) throws -> ReviewExclusions {
        guard invalid.needsRepair, worker == nil, recovery.record == nil, journalMessage.isEmpty else {
            throw CancellationError()
        }
        var repaired = invalid
        repaired.resetUnreadable()
        try Review.withExclusionChange { try repaired.saveChanges(from: invalid, in: defaults) }
        return repaired
    }

    func closeWindow() {
        // The worker still owns the current attempt and must publish its receipt.
        worker?.cancel()
    }
}

struct Dashboard: View {
    @Bindable var session: DashboardSession
    @State private var coordinator = ScanCoordinator()
    @State private var snapshot: ScanSnapshot?
    @State private var exclusions = ReviewExclusions()
    @State private var exclusionNotice: String?
    @State private var plan: SelectionPlan?
    private var entries: [Entry] { snapshot?.entries ?? [] }
    @State private var selected: Set<String> = []

    @State private var showingList = false
    @State private var leftovers = false
    @State private var targeted = false
    @State private var dropped: URL?
    @State private var pendingDrop: URL?
    @State private var query = ""
    @State private var expanded: String?
    @State private var filter = "All"
    @State private var busy = ""
    private var last: Receipt? { session.recovery.record }
    @State private var free = "—"
    private var chosen: [Entry] { entries.filter { selected.contains($0.id) && $0.block == nil } }
    private var visible: [Entry] {
        entries.filter { entry in
            if entry.isExcluded && filter != "Locked" { return false }
            guard dropped.map({ entry.rule.matches(drop: $0) }) ?? true else { return false }
            let fields = entry.rule.title + " " + entry.id + " " + (entry.rule.finding ?? "")
            guard query.isEmpty || fields.localizedCaseInsensitiveContains(query) else { return false }
            switch filter {
            case "Available": return entry.block == nil
            case "Locked": return entry.block != nil
            case "Selected": return selected.contains(entry.id)
            default: return true
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if let exclusionNotice { Text(exclusionNotice).padding(10) }
            if exclusions.needsRepair {
                Button("Reset Unreadable Exclusions", role: .destructive) {
                    do {
                        exclusions = try session.resetExclusions(exclusions, in: .standard)
                        exclusionNotice = String(localized: "Scan exclusions changed. Start a new scan.")
                    } catch {
                        exclusionNotice = String(localized: "Couldn’t save exclusions. Check for another open copy or an outstanding receipt.")
                    }
                }
                .disabled(!busy.isEmpty || session.worker != nil || last != nil || !session.journalMessage.isEmpty)
            }
            if !session.journalMessage.isEmpty {
                HStack {
                    Text(session.journalMessage)
                    Button("Try again") { loadReceipt() }
                }.padding(10).background(.orange.opacity(0.12))
            }
            if !busy.isEmpty || session.worker != nil {
                VStack(spacing: 16) {
                    ProgressView()
                    Text(session.worker == nil ? busy : String(localized: "Rechecking selection…")).foregroundStyle(.secondary)
                    if let worker = session.worker {
                        Button("Stop remaining moves") { worker.cancel() }
                            .keyboardShortcut(.cancelAction)
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if showingList {
                listView
            } else {
                dropView
            }
        }
        .toolbar {
            if last != nil {
                Button { session.showingReceipt = true } label: { Label("Last receipt", systemImage: "doc.text") }
                    .help("Last cleanup receipt")
            }
            if showingList {
                Button { scan() } label: { Label("Rescan", systemImage: "arrow.clockwise") }
                    .keyboardShortcut("r").help("Scan again")
            }
            Picker("View", selection: Binding(get: { showingList }, set: { list in
                guard busy.isEmpty, session.worker == nil else { return }
                dropped = nil
                selected.removeAll()
                if list { scan() } else { showingList = false; leftovers = false }
            })) {
                Image(systemName: "square.and.arrow.down").accessibilityLabel("Drop view").tag(false)
                Image(systemName: "list.bullet").accessibilityLabel("Scan and list caches").tag(true)
            }.pickerStyle(.segmented).labelsHidden().frame(width: 76)
        }
        .onAppear { loadReceipt() }
        .onDisappear { session.closeWindow() }
        .alert("Cleanup paused", isPresented: $session.journalUnavailable) {
            Button("Try again") { loadReceipt() }
            Button("Close", role: .cancel) {}
        } message: {
            Text(session.journalMessage)
        }
        .sheet(item: $plan) { confirmation($0) }
        .sheet(isPresented: $session.showingReceipt) { report }
    }

    @ViewBuilder private var dropView: some View {
        if pendingDrop != nil {
            DropFilterChoice(pending: $pendingDrop) { url in
                dropped = url
                leftovers = false
                scan()
            }
        } else {
            dropTarget
        }
    }

    private var dropTarget: some View {
        VStack(spacing: 12) {
            Image(systemName: "tray.and.arrow.down")
                .font(.system(size: 42, weight: .light))
                .foregroundStyle(targeted ? accent : Color.secondary)
                .frame(width: 94, height: 86)
                .overlay(RoundedRectangle(cornerRadius: 17)
                    .strokeBorder(targeted ? accent : Color.secondary.opacity(0.5),
                                  style: StrokeStyle(lineWidth: 2, dash: [6, 5])))
            Text(targeted ? "Release to find caches" : "Drop an app or folder here")
                .font(.system(size: 22, weight: .regular))
            Text("Find related caches without removing the app.")
                .foregroundStyle(.secondary)
            HStack(spacing: 10) {
                Button("Scan All Caches") { dropped = nil; leftovers = false; scan() }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                Button("App Leftovers") { dropped = nil; leftovers = true; scan() }
                    .help("Find possible traces of removed apps and older versions")
            }.controlSize(.large).padding(.top, 6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(targeted ? accent.opacity(0.08) : Color(nsColor: .windowBackgroundColor))
        .contentShape(Rectangle())
        .dropDestination(for: URL.self) { urls, _ in
            guard urls.count == 1, let url = urls.first, url.isFileURL else { return false }
            pendingDrop = url
            return true
        } isTargeted: { targeted = $0 }
    }

    private var listView: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Menu {
                        Picker("Show", selection: $filter) {
                            ForEach(["All", "Available", "Locked", "Selected"], id: \.self) { Text($0) }
                        }
                    } label: {
                        Text(filter == "All" ? (leftovers ? "App Leftovers" : "Caches") : filter).font(.headline)
                    }.menuStyle(.borderlessButton).fixedSize()
                    Text("\(visible.count) shown  ·  \(free) free").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search", text: $query).textFieldStyle(.plain)
                    if !query.isEmpty {
                        Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain)
                    }
                }.padding(.horizontal, 10).padding(.vertical, 6)
                    .background(.background, in: Capsule()).frame(width: 176)
            }.padding(.horizontal, 16).padding(.vertical, 10)
            if leftovers {
                Text("\(visible.filter { $0.block == nil }.count) available to move  ·  Expand a row to see why it was flagged.")
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.bottom, 8)
            }
            if let dropped {
                HStack {
                    Text(dropped.lastPathComponent).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button("Show all caches") { self.dropped = nil; scan() }
                }.padding(.horizontal, 16).padding(.bottom, 8)
            }
            Divider()
            if let warning = snapshot?.warning {
                Text(warning).font(.caption).padding(6).accessibilityLabel(Text(warning))
            }
            if visible.isEmpty {
                Group {
                    if !entries.isEmpty && !query.isEmpty {
                        ContentUnavailableView("No search results", systemImage: "magnifyingglass",
                            description: Text("Try another search or clear the search field."))
                    } else if !entries.isEmpty {
                        ContentUnavailableView("No results for this filter", systemImage: "line.3.horizontal.decrease.circle")
                    } else if snapshot?.warning != nil {
                        ContentUnavailableView("Scan incomplete", systemImage: "exclamationmark.triangle")
                    } else {
                        ContentUnavailableView(leftovers ? "No matching leftovers" : "No matching caches", systemImage: "tray",
                            description: Text(leftovers ? "Only supported Library locations are checked." : "Only known, nonempty cache locations are listed."))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(visible) { entry in
                            row(entry)
                            Divider().padding(.leading, 42)
                        }
                    }
                }.background(Color(nsColor: .controlBackgroundColor))
            }
            Divider()
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(chosen.count) selected  ·  \(total(chosen))").fontWeight(.medium).monospacedDigit()
                    if snapshot?.warning != nil && !entries.contains(where: { $0.files > 0 }) {
                        Text("Size unavailable").font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text("Estimates · \(total(entries)) found · \(total(entries.filter { $0.block == nil })) eligible")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if !selected.isEmpty {
                    Button("Clear") { selected.removeAll() }.buttonStyle(.link)
                }
                if last != nil {
                    Button("Review last receipt…") { session.showingReceipt = true }
                } else {
                    Button("Review…") {
                        if let snapshot { plan = SelectionPlan(snapshot, selecting: selected) }
                    }.buttonStyle(.borderedProminent)
                        .disabled(chosen.isEmpty || !session.journalMessage.isEmpty)
                }
            }.padding(.horizontal, 16).padding(.vertical, 11)
        }
    }

    private func row(_ entry: Entry) -> some View {
        let open = expanded == entry.id
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 10) {
                if entry.block == nil {
                    Toggle("Select \(entry.rule.title)", isOn: Binding(get: { selected.contains(entry.id) }, set: { value in
                        if value { selected.insert(entry.id) } else { selected.remove(entry.id) }
                    })).labelsHidden().toggleStyle(.checkbox).frame(width: 18)
                } else {
                    Image(systemName: "lock.fill").foregroundStyle(.secondary)
                        .frame(width: 18).help(entry.block ?? "")
                }
                Button { expanded = open ? nil : entry.id } label: {
                    HStack(spacing: 10) {
                        Image(systemName: entry.rule.finding != nil ? "folder.badge.questionmark" :
                            entry.rule.category == "Xcode" ? "hammer.fill" :
                            entry.rule.category == "Apps" ? "square.grid.2x2.fill" : "terminal.fill")
                            .font(.title3).foregroundStyle(accent).frame(width: 24)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(entry.rule.title).lineLimit(1).truncationMode(.middle).fontWeight(.medium)
                            if let finding = entry.rule.finding {
                                Text(finding).font(.caption).foregroundStyle(.secondary)
                            }
                            Text((entry.id as NSString).abbreviatingWithTildeInPath)
                                .lineLimit(1).truncationMode(.middle).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(entry.files == 0 ? "—" : display(entry.bytes)).monospacedDigit()
                        Image(systemName: open ? "chevron.up" : "chevron.down").font(.caption).foregroundStyle(.secondary)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            if open {
                VStack(alignment: .leading, spacing: 7) {
                    if entry.rule.reviewOnly { Text("Review only").fontWeight(.medium) }
                    if let block = entry.block, block != entry.rule.note { Text(block).fontWeight(.medium) }
                    Text(entry.rule.note)
                    Text(entry.id).font(.caption.monospaced()).textSelection(.enabled).foregroundStyle(.secondary)
                    HStack {
                        if let date = entry.modified {
                            Text("\(entry.files.formatted()) files  ·  \(date.formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([entry.rule.url]) }
                            .controlSize(.small)
                    }
                }.padding(.leading, 28).fixedSize(horizontal: false, vertical: true)
            }
        }.padding(.horizontal, 14).padding(.vertical, 10).background(open ? accent.opacity(0.05) : Color.clear)
    }
    private func confirmation(_ frozen: SelectionPlan) -> some View {
        let chosen = frozen.entries
        return VStack(alignment: .leading, spacing: 15) {
            Text("Move selection to Trash?").font(.title2.bold())
            Text("\(total(chosen)) estimated. Only the paths below will be moved. Changed or busy folders will be skipped.")
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(chosen) { e in
                        Text("\(e.rule.title)   ·   \(display(e.bytes))").bold()
                        Text(e.id).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                        if e.rule.finding != nil { Text(e.rule.note).font(.callout).foregroundStyle(.secondary) }
                        Divider()
                    }
                }
            }
            Text("Restore from Finder’s Trash if needed. Actual space freed may vary.").foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel") { plan = nil }.keyboardShortcut(.cancelAction)
                Button("Move to Trash", role: .destructive) {
                    startMove(frozen)
                }.buttonStyle(.borderedProminent).tint(.red)
            }
        }.padding(24).frame(width: 590, height: 410)
    }

    private func showJournalError(_ error: Error) {
        session.journalMessage = Review.recoveryMessage(error)
        session.journalUnavailable = true
    }

    /// No automatic retry. A live worker owns its receipt until its last write finishes.
    private func loadReceipt() {
        guard session.worker == nil else { return }
        do {
            try session.recovery.reload()
            session.journalMessage = ""
            session.showingReceipt = last != nil
        } catch { showJournalError(error) }
    }

    private func startMove(_ frozen: SelectionPlan) {
        guard plan?.id == frozen.id, snapshot?.request.generation == frozen.generation,
              busy.isEmpty, last == nil, session.worker == nil, session.journalMessage.isEmpty else { return }
        plan = nil
        let pinned = exclusions
        guard pinned == ReviewExclusions(.standard) else {
            snapshot = nil
            selected.removeAll()
            showingList = false
            exclusionNotice = String(localized: "Scan exclusions changed. Start a new scan.")
            return
        }
        let requested = frozen.entries
        let task = Task.detached(priority: .userInitiated) { try Review.moveToTrash(requested, exclusions: pinned) }
        session.worker = task
        Task {
            let outcome = await task.result
            session.worker = nil
            busy = ""
            selected.removeAll()
            snapshot = nil
            showingList = false
            dropped = nil
            leftovers = false
            switch outcome {
            case .success(let record):
                session.recovery.retain(record)
                session.showingReceipt = true
            case .failure(let error): showJournalError(error)
            }
        }
    }

    @ViewBuilder private var report: some View {
        if let last {
            ReceiptView(record: last, close: { session.showingReceipt = false }) {
                do {
                    try session.recovery.dismiss(last)
                    session.showingReceipt = false
                    session.journalMessage = ""
                } catch {
                    session.showingReceipt = false
                    showJournalError(error)
                }
            }
        }
    }

    private func scan() {
        guard busy.isEmpty, session.worker == nil else { return }
        busy = leftovers ? "Checking apps and versions…" : "Scanning caches…"
        Task { await refresh() }
    }

    private func refresh() async {
        plan = nil
        snapshot = nil
        selected.removeAll()
        filter = "All"
        expanded = nil
        query = ""
        showingList = true
        exclusionNotice = nil
        let policy = ReviewExclusions(.standard)
        exclusions = policy
        guard !policy.needsRepair else {
            busy = ""
            showingList = false
            exclusionNotice = String(localized: "Can’t read all exclusions. Reset unreadable entries before scanning.")
            return
        }
        let request = ScanRequest(mode: leftovers ? .leftovers : .caches, dropped: dropped, confirmedInventory: dropped != nil,
                                  excludedLocations: policy.locations)
        let result = await Review.scan(request, using: coordinator)
        guard !result.cancelled, !Task.isCancelled else { busy = ""; showingList = false; return }
        snapshot = policy.project(result)?.snapshot
        if let attrs = try? FileManager.default.attributesOfFileSystem(forPath: NSHomeDirectory()),
           let n = attrs[.systemFreeSize] as? NSNumber { free = display(n.int64Value) }
        busy = ""
    }
}
#endif
