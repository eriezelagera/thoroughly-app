#if !APP_STORE
import SwiftUI
import ThoroughlyCore

/// Keep native checkbox values (0, 1, 2) and describe them separately from disclosure.
private struct SelectionCheckbox: NSViewRepresentable {
    @Environment(\.isEnabled) private var enabled
    let label: String
    let mark: SelectionMark
    let isGroup: Bool
    let action: () -> Void

    final class Handler: NSObject {
        var toggle: (() -> Void)?
        @objc func press() { toggle?() }
    }
    func makeCoordinator() -> Handler { Handler() }
    func makeNSView(context: Context) -> NSButton {
        let box = NSButton(checkboxWithTitle: "", target: context.coordinator, action: #selector(Handler.press))
        box.allowsMixedState = isGroup
        return box
    }
    func updateNSView(_ box: NSButton, context: Context) {
        context.coordinator.toggle = enabled ? action : nil
        box.setAccessibilityLabel(label)
        let description: String
        switch mark {
        case .mixed:
            box.state = .mixed
            description = String(localized: "Mixed")
        case .on:
            box.state = .on
            description = String(localized: "Checked")
        case .off:
            box.state = .off
            description = String(localized: "Unchecked")
        }
        box.isEnabled = enabled
        box.setAccessibilityEnabled(enabled)
        box.setAccessibilityValueDescription(enabled ? description : String(localized: "Unavailable"))
        box.toolTip = isGroup && enabled ? String(localized: "Select eligible items shown in this group") : nil
    }
}

/// Animate only the presentation change, including when a keyboard command drives it.
struct ResultMotion<Value: Equatable>: ViewModifier {
    let value: Value
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.animation(reduceMotion ? nil : .default, value: value)
    }
}

extension Binding where Value == Bool {
    /// Act on the first click without waiting for a double-click recognizer.
    @MainActor func toggleDisclosure() {
        if let event = NSApp.currentEvent, event.type == .leftMouseUp || event.type == .leftMouseDown,
           event.clickCount > 1 { return }
        wrappedValue.toggle()
    }
}

private extension View {
    /// The checkbox and info button are siblings, outside this hit area.
    @ViewBuilder func disclosureRow(_ expanded: Binding<Bool>?) -> some View {
        if let expanded {
            contentShape(Rectangle()).onTapGesture { expanded.toggleDisclosure() }
        } else {
            self
        }
    }
}

/// Suppress review commands while a row presents a sheet.
struct SummaryPresented: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) {
        value = value || nextValue()
    }
}

/// Root and folder buttons open the same details as Get Info.
struct SummaryRow<Content: View, Info: View, Actions: View>: View {
    let title: String
    var showsButton = true
    var spacing: CGFloat = 10
    @ViewBuilder let content: () -> Content
    @ViewBuilder let info: () -> Info
    @ViewBuilder let actions: () -> Actions
    @State private var showing = false

    var body: some View {
        HStack(spacing: spacing) {
            content()
            if showsButton {
                Button("Summary for \(title)", systemImage: "info.circle") { showing = true }
                    .labelStyle(.iconOnly).buttonStyle(.borderless).help("Get Summary Info")
            }
        }
        .contentShape(Rectangle())
        .contextMenu {
            Button("Get Info") { showing = true }
            actions()
        }
        .preference(key: SummaryPresented.self, value: showing)
        .sheet(isPresented: $showing) {
            VStack(alignment: .leading, spacing: 14) {
                Text(verbatim: title).font(.title2.bold()).lineLimit(2).truncationMode(.middle)
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) { info() }
                        .frame(maxWidth: .infinity, alignment: .leading)
                }.frame(maxHeight: 440)
                HStack {
                    Spacer()
                    Button("Done") { showing = false }.keyboardShortcut(.defaultAction)
                }
            }
            .padding(24).frame(width: 530)
            .onExitCommand { showing = false }
        }
    }
}

struct ResultSection: View {
    let section: ReviewSection
    let state: SelectionState
    let model: ReviewModel
    @State private var expanded = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let disclosure = $expanded.animation(reduceMotion ? nil : .default)
        DisclosureGroup(isExpanded: disclosure) {
            ForEach(section.groups) { group in
                FindingRow(group: group, state: state, model: model)
                Divider()
            }
        } label: {
            HStack {
                Text(section.id == .caches ? "Caches" : "App Leftovers")
                Spacer()
                if section.groups.contains(where: { $0.rows.contains { $0.files == 0 } }) {
                    Text("Partial estimate").foregroundStyle(.secondary)
                } else {
                    Text(reviewSize(section.bytes)).monospacedDigit()
                }
            }.font(.headline).padding(.vertical, 8)
            .disclosureRow(disclosure)
        }
    }
}

extension Entry.MatchConfidence {
    var label: String {
        switch self {
        case .high: String(localized: "High match confidence")
        case .limited: String(localized: "Limited match confidence")
        case .unknown: String(localized: "Match confidence unknown")
        }
    }
}

struct FindingRow: View {
    let group: ReviewGroup
    let state: SelectionState
    let model: ReviewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func expanded(_ path: [String]) -> Binding<Bool> {
        let key = (group.rows.first?.isAppLeftover == true ? "leftovers:" : "") +
            path.map { "\($0.utf8.count):\($0)" }.joined()
        return Binding(get: { model.expanded.contains(key) }, set: { on in
            withAnimation(reduceMotion ? nil : .default) {
                if on { model.expanded.insert(key) } else { model.expanded.remove(key) }
            }
        })
    }

    var body: some View {
        let apps = state.grouping == .app
        let sections = ReviewGroup.partition(group.rows) { apps ? $0.category : $0.appName }
        let root = expanded([group.id])
        DisclosureGroup(isExpanded: root) {
            ForEach(sections) { section in
                let category = expanded([group.id, section.id])
                DisclosureGroup(isExpanded: category) {
                    let files = section.rows.filter { !$0.isFolder }
                    ForEach(ReviewGroup.partition(files, by: \.location)) { folder in
                        let disclosure = expanded([group.id, section.id, folder.id])
                        DisclosureGroup(isExpanded: disclosure) {
                            ForEach(folder.rows) { row in unit(row).padding(.leading, 24) }
                        } label: {
                            summary(folder, title: (folder.id as NSString).lastPathComponent, expanded: disclosure, folder: true)
                        }.padding(.leading, 18)
                    }
                    ForEach(section.rows.filter(\.isFolder)) { row in
                        let children = state.visibleChildren(of: row)
                        if children.isEmpty {
                            unit(row).padding(.leading, 24)
                        } else {
                            let disclosure = expanded([group.id, section.id, row.id])
                            DisclosureGroup(isExpanded: disclosure) {
                                Text("Whole folder only. Files are shown for inspection.")
                                    .font(.caption).foregroundStyle(.secondary)
                                FileList(files: children, inspection: (row, state, model))
                                    .id(state.snapshot.request.generation).padding(.leading, 18)
                            } label: { unit(row, expanded: disclosure) }
                            .padding(.leading, 18)
                        }
                    }
                } label: {
                    summary(section, title: section.id, expanded: category)
                }.padding(.leading, 18)
            }
        } label: {
            SummaryRow(title: group.id, spacing: 0) {
                checkbox(group)
                HStack(spacing: 10) {
                    if apps { AppBadge(group: group) }
                    else { Image(systemName: state.grouping == .type ? "square.stack.3d.up.fill" : "folder.fill")
                            .foregroundStyle(Color.accentColor).font(.title2).frame(width: 34) }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: group.id).font(.headline).lineLimit(1).truncationMode(.middle)
                        HStack(spacing: 4) {
                            if sections.count == 1 {
                                Text(apps ? "1 category" : "1 app")
                            } else if apps { Text("\(sections.count) categories") }
                            else { Text("\(sections.count) apps") }
                            if group.locked > 0 { Text("· \(group.locked) locked") }
                            if let confidence = group.rows.first?.matchConfidence {
                                let same = group.rows.allSatisfy { $0.matchConfidence == confidence }
                                Text(verbatim: "· " + (same ? confidence.label : String(localized: "Mixed match confidence")))
                            }
                            affected(group)
                        }.font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(group.displayBytes).monospacedDigit().fontWeight(.medium)
                }
                .padding(10)
                .disclosureRow(root)
            } info: {
                GroupInfo(group: group, state: state, model: model)
            } actions: {
                if apps { appActions(group.id) }
                if state.grouping == .location { locationActions(group.id) }
            }
        }.accessibilityIdentifier("group." + group.id)
    }

    @ViewBuilder private func appActions(_ name: String) -> some View {
        ResultPathActions.app(name, in: state, current: { model.selection })
        exclude(.app, name)
    }

    @ViewBuilder private func locationActions(_ path: String) -> some View {
        ResultPathActions.folder(URL(fileURLWithPath: path, isDirectory: true), in: state, current: { model.selection })
        exclude(.folder, path)
    }

    private func exclude(_ kind: ResultExclusion.Kind, _ value: String) -> some View {
        Button(kind.action) { model.exclusionDraft = ResultExclusion(kind, value) }
            .disabled(!model.canChangeExclusions)
    }

    @ViewBuilder private func affected(_ group: ReviewGroup) -> some View {
        let count = group.rows.count(where: state.canChoose)
        if state.complete && count > 0 {
            Text("· \(count) available").font(.caption).foregroundStyle(.secondary)
        }
    }

    private func checkbox(_ group: ReviewGroup) -> some View {
        SelectionCheckbox(label: String(localized: "Select visible items in \(group.id)"),
                          mark: state.mark(for: group.rows), isGroup: true) {
            model.toggleGroup(group.rows)
        }
        .disabled(!model.mayChoose || !state.complete || !group.rows.contains(where: state.canChoose))
        .frame(width: 18, height: 18)
    }

    private func summary(_ group: ReviewGroup, title: String, expanded: Binding<Bool>, folder: Bool = false) -> some View {
        SummaryRow(title: title, showsButton: folder, spacing: 0) {
            checkbox(group)
            HStack(spacing: 10) {
                Image(systemName: folder ? "folder.fill" : "externaldrive").frame(width: 18).foregroundStyle(.secondary)
                Text(verbatim: title).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                affected(group)
                Spacer()
                Text(group.displayBytes).monospacedDigit().foregroundStyle(.secondary)
            }
            .padding(.vertical, 5).padding(.leading, 10).padding(.trailing, folder ? 10 : 0)
            .disclosureRow(expanded)
        } info: {
            if folder { Text(verbatim: group.id).font(.callout.monospaced()).textSelection(.enabled) }
            GroupInfo(group: group, state: state, model: model)
        } actions: {
            if folder { locationActions(group.id) }
            else if state.grouping != .app { appActions(group.id) }
        }
    }

    private func unit(_ row: Entry, expanded: Binding<Bool>? = nil) -> some View {
        HStack(spacing: 0) {
            if row.selectable {
                SelectionCheckbox(label: String(localized: "Select \(row.displayName)"),
                                  mark: state.selected.contains(row.id) ? .on : .off, isGroup: false) {
                    model.toggle(row)
                }
                .disabled(!model.mayChoose || !state.canChoose(row))
                .frame(width: 18, height: 18)
            }
            HStack(spacing: 8) {
                if !row.selectable {
                    Image(systemName: "lock.fill").foregroundStyle(.secondary).frame(width: 18)
                }
                Image(systemName: row.isFolder ? "folder.fill" : "doc")
                    .frame(width: 18)
                    .foregroundStyle(row.selectable && row.isFolder ? Color.accentColor : Color.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    let name = Text(verbatim: row.displayName).lineLimit(1).truncationMode(.middle)
                    if row.isFolder {
                        name
                    } else {
                        Button { model.details = row } label: { name }
                            .buttonStyle(.plain).help("Get Info")
                            .accessibilityLabel("Get Info for \(row.displayName)")
                    }
                    if let status = row.lockLabel {
                        Text(status).foregroundStyle(.secondary).font(.caption)
                    } else if !state.matchesUnit(row) {
                        Text("File match. Clear search to select the whole folder.").font(.caption).foregroundStyle(.secondary)
                    } else if let date = row.modified {
                        Text(date, style: .relative).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Text(row.files > 0 ? reviewSize(row.bytes) : "—")
                    .monospacedDigit().fixedSize().frame(minWidth: 64, alignment: .trailing)
            }
            .padding(.vertical, 4).padding(.leading, row.selectable ? 8 : 0)
            .padding(.trailing, row.isFolder ? 8 : 0)
            .disclosureRow(expanded)
            if row.isFolder {
                Button("Details for \(row.displayName)", systemImage: "info.circle") { model.details = row }
                    .labelStyle(.iconOnly).buttonStyle(.borderless).help("Details")
            }
        }.help(row.id)
        .contentShape(Rectangle())
        .contextMenu {
            Button("Get Info") { model.details = row }
            if row.isFolder {
                ResultPathActions.folder(row.rule.url, in: state, current: { model.selection })
                exclude(.folder, row.id)
            } else {
                ResultPathActions.file(row.rule.url, of: row, in: state, current: { model.selection })
                exclude(.filename, row.displayName)
            }
            exclude(.path, row.id)
        }
    }
}

/// Summarize only the current projection. Matching a child still counts its whole folder.
private struct GroupInfo: View {
    let group: ReviewGroup
    let state: SelectionState
    let model: ReviewModel

    /// Local view identity only. A replacement scan or changed membership retires the answer.
    private struct ExplanationScope: Hashable {
        let scan: UUID
        let members: [String]
        let facts: InsightFacts
    }

    var body: some View {
        if state.filter != .all || !state.query.isEmpty {
            Text("Filtered results. Folder totals include all their files.")
                .font(.callout).foregroundStyle(.secondary)
        }
        LabeledContent("File matches", value: group.fileCount == 0 ? "—" : group.fileCount.formatted())
        LabeledContent("Allocated on disk", value: group.displayBytes)
        LabeledContent("Locked", value: group.locked.formatted())
        LabeledContent("Scan coverage", value: state.snapshot.coverageLabel)
        if !state.complete || group.rows.contains(where: { $0.files == 0 }) {
            Text("Partial estimate").foregroundStyle(.secondary)
        }
        Divider()
        Text("Confidence describes the rule match. It doesn’t determine what can be removed.")
            .font(.callout).foregroundStyle(.secondary)
        #if !LEGACY_REVIEW
        InsightControls(consent: InsightEnvironment.consent)
        #endif
        LazyVStack(alignment: .leading, spacing: 8) {
            ForEach(ReviewGroup.partition(group.rows, by: { state.grouping == .type ? $0.appName : $0.category })) { part in
                LabeledContent {
                    Text(verbatim: part.displayBytes).monospacedDigit()
                } label: { Text(verbatim: part.id).fontWeight(.medium) }
                HStack {
                    if part.fileCount == 1 { Text("1 file") }
                    else if part.fileCount > 0 { Text("\(part.fileCount) files") }
                    if part.locked > 0 { Text("· \(part.locked) locked") }
                }.font(.caption).foregroundStyle(.secondary)
                ForEach(Set(part.rows.map(\.rule.note)).sorted(), id: \.self) { note in
                    Text(verbatim: note).font(.callout).foregroundStyle(.secondary)
                }
                #if !LEGACY_REVIEW
                if let facts = InsightFacts(summary: part, scan: state.snapshot.request, complete: state.complete, state: state) {
                    let scope = ExplanationScope(scan: state.snapshot.request.generation,
                                                 members: part.rows.map(\.id), facts: facts)
                    InsightPanel(facts: facts, summaryTitle: part.id,
                                 isCurrent: { model.acceptsInsight(for: scope.scan) }).id(scope)
                } else if InsightEnvironment.consent.enabled {
                    Text("No shared scan facts are available for this explanation.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                #endif
                ForEach(part.rows) { row in
                    VStack(alignment: .leading, spacing: 3) {
                        LabeledContent {
                            Text(row.files == 0 ? "—" : reviewSize(row.bytes)).monospacedDigit()
                        } label: { Text(verbatim: row.displayName) }
                        Text(verbatim: row.id).lineLimit(1).truncationMode(.middle)
                            .textSelection(.enabled).help(row.id)
                        LabeledContent("Match confidence", value: row.confidenceValue)
                        LabeledContent("Cleanup eligibility") {
                            if let lock = row.lockLabel { Label(lock, systemImage: "lock.fill") }
                            else { Text(verbatim: row.eligibilityLabel) }
                        }
                    }.font(.callout).padding(.leading, 12)
                }
                Divider()
            }
        }
    }
}

private extension ReviewGroup {
    var fileCount: Int { rows.reduce(0) { $0 + $1.files } }

    var displayBytes: String {
        if rows.allSatisfy({ $0.files == 0 }) { return "—" }
        return rows.contains { $0.files == 0 } ? "≥ " + reviewSize(bytes) : reviewSize(bytes)
    }
}

/// Capture the menu target once. Recheck before involving Finder or replacing the clipboard.
struct ResultPathActions: View {
    let url: URL?
    private let isCurrent: () -> Bool

    static func folder(_ url: URL, in state: SelectionState, current: @escaping () -> SelectionState?) -> Self {
        let scan = state.snapshot.request.generation
        return Self(url: url) { current()?.snapshot.request.generation == scan }
    }

    /// A child belongs to its displayed folder. It never becomes a cleanup unit.
    static func file(_ url: URL, of row: Entry, in state: SelectionState,
                     current: @escaping () -> SelectionState?) -> Self {
        let scan = state.snapshot.request.generation
        return Self(url: url) {
            guard let latest = current(), latest.snapshot.request.generation == scan,
                  let entry = latest.snapshot.entries.first(where: { $0.id.utf8.elementsEqual(row.id.utf8) }),
                  entry.isFolder == row.isFolder else { return false }
            if !entry.isFolder { return entry.id.utf8.elementsEqual(url.path.utf8) }
            return latest.children(of: entry).contains { $0.url.path.utf8.elementsEqual(url.path.utf8) }
        }
    }

    static func app(_ name: String, in state: SelectionState, current: @escaping () -> SelectionState?,
                    applications: @escaping @MainActor (String) -> [URL] = ApplicationIcon.applications) -> Self {
        // Filtering or regrouping must never hide a conflicting installation.
        func resolve(_ state: SelectionState) -> ApplicationIcon.Installation? {
            let rows = state.snapshot.entries.filter { $0.appName == name }
            return ApplicationIcon.resolve(ApplicationIcon.hint(for: rows), applications: applications)
        }
        let scan = state.snapshot.request.generation
        let target = resolve(state)
        return Self(url: target?.url) {
            guard let latest = current(), latest.snapshot.request.generation == scan else { return false }
            return resolve(latest) == target
        }
    }

    func reveal(using select: @MainActor ([URL]) -> Void) -> Bool {
        guard let url, isCurrent() else { return false }
        select([url])
        return true
    }

    func copy(to board: NSPasteboard) -> Bool {
        guard let url, isCurrent() else { return false }
        return Self.copyVerifiedPath(url, to: board)
    }

    static func copyVerifiedPath(_ url: URL, to board: NSPasteboard) -> Bool {
        board.prepareForNewContents(with: .currentHostOnly)
        return board.setString(url.path, forType: .string)
    }

    var body: some View {
        Group {
            Button("Reveal in Finder") {
                if !reveal(using: { NSWorkspace.shared.activateFileViewerSelecting($0) }) { NSSound.beep() }
            }
            Button("Copy Path") {
                if !copy(to: .general) { NSSound.beep() }
            }
        }.disabled(url == nil)
    }
}

/// An app name can be shared by unrelated rules. Require agreement across every supplied row.
@MainActor
enum ApplicationIcon {
    private static let images: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 64
        return cache
    }()

    static func hint(for rows: [Entry]) -> AppIconHint? {
        guard let hint = rows.first?.rule.iconHint,
              rows.allSatisfy({ $0.rule.iconHint == hint }) else { return nil }
        return hint
    }

    struct Installation: Equatable {
        let url: URL
        let key: String
        let device: dev_t
        let inode: ino_t
    }

    static func applications(_ bundleID: String) -> [URL] {
        NSWorkspace.shared.urlsForApplications(withBundleIdentifier: bundleID)
    }

    static func resolve(_ hint: AppIconHint?, applications: @MainActor (String) -> [URL]) -> Installation? {
        guard let hint else { return nil }
        let url: URL
        if let selected = hint.installation {
            url = selected
        } else {
            let candidates = Set(applications(hint.bundleID))
            guard candidates.count == 1, let only = candidates.first else { return nil }
            url = only
        }
        var directory = stat()
        guard url.isFileURL, url.host()?.isEmpty != false,
              (try? url.resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal) == true,
              lstat(url.path, &directory) == 0, directory.st_mode & S_IFMT == S_IFDIR,
              let key = hint.cacheKey(for: url) else { return nil }
        return Installation(url: url, key: key, device: directory.st_dev, inode: directory.st_ino)
    }

    static func image(_ hint: AppIconHint?, applications: @MainActor (String) -> [URL] = applications) -> NSImage? {
        guard let app = resolve(hint, applications: applications) else { return nil }
        let key = app.key
        if let image = images.object(forKey: key as NSString) { return image }
        let image = NSWorkspace.shared.icon(forFile: app.url.path)
        images.setObject(image, forKey: key as NSString)
        return image
    }
}

private struct AppBadge: View {
    let group: ReviewGroup
    var body: some View {
        Group {
            if let icon = ApplicationIcon.image(ApplicationIcon.hint(for: group.rows)) {
                Image(nsImage: icon).resizable()
            } else {
                Image(systemName: "terminal.fill").font(.title2).foregroundStyle(.secondary)
            }
        }.frame(width: 36, height: 36).accessibilityHidden(true)
    }
}

struct FileList: View {
    let files: [InspectedFile]
    var inspection: (parent: Entry, state: SelectionState, model: ReviewModel)?
    var removeUnit: (() -> Void)?
    @State private var limit = 50
    @State private var detail: InspectedFile?
    var body: some View {
        LazyVStack(alignment: .leading, spacing: 7) {
            ForEach(files.prefix(limit)) { file in
                HStack {
                    Image(systemName: "doc").foregroundStyle(.secondary)
                    let path = Text(verbatim: file.url.path).lineLimit(1).truncationMode(.middle)
                        .help(file.url.path)
                    // Selectable text intercepts the row's context menu. Get Info retains selectable text.
                    if inspection != nil { path } else { path.textSelection(.enabled) }
                    Spacer()
                    Text(reviewSize(file.bytes)).monospacedDigit()
                    if let removeUnit {
                        Button("Deselect whole folder", systemImage: "minus.circle", action: removeUnit)
                            .labelStyle(.iconOnly).buttonStyle(.borderless)
                    }
                }.font(.caption)
                #if !LEGACY_REVIEW
                .contentShape(Rectangle())
                .contextMenu {
                    if let inspection {
                        Button("Get Info…") { detail = file }
                        ResultPathActions.file(file.url, of: inspection.parent, in: inspection.state,
                                               current: { inspection.model.selection })
                    }
                }
                #endif
            }
            if files.count > limit { Button("Show more files") { limit += 50 } }
        }.padding(.vertical, 6)
        #if !LEGACY_REVIEW
        .preference(key: SummaryPresented.self, value: detail != nil)
        .sheet(item: $detail) { file in
            VStack(alignment: .leading, spacing: 12) {
                Text(verbatim: file.url.lastPathComponent).font(.headline)
                Text(verbatim: file.url.path).font(.callout.monospaced()).textSelection(.enabled)
                    .lineLimit(3).truncationMode(.middle)
                Text("Whole folder only. Files are shown for inspection.")
                if let inspection,
                   let facts = InsightFacts(file: file, parentID: inspection.parent.id, state: inspection.state) {
                    let scan = inspection.state.snapshot.request.generation
                    InsightPanel(facts: facts, isCurrent: { inspection.model.acceptsInsight(for: scan) })
                } else {
                    Text("There isn’t enough verified information to explain this file’s purpose or what may need to be rebuilt.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Spacer()
                    Button("Done") { detail = nil }.keyboardShortcut(.defaultAction)
                }
            }.padding(20).frame(width: 480).onExitCommand { detail = nil }
        }
        #endif
    }
}
#endif
