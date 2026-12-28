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

/// Double-clicking the label uses the same state as the native disclosure triangle.
@MainActor
private func resultDisclosure<Content: View, Label: View>(
    _ expanded: Binding<Bool>, @ViewBuilder content: @escaping () -> Content, @ViewBuilder label: () -> Label
) -> some View {
    DisclosureGroup(isExpanded: expanded, content: content) {
        label().contentShape(Rectangle()).onTapGesture(count: 2) { expanded.wrappedValue.toggle() }
    }
}

struct ResultSection: View {
    let section: ReviewSection
    let state: SelectionState
    let model: ReviewModel
    @State private var expanded = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        resultDisclosure($expanded.animation(reduceMotion ? nil : .default)) {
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
        resultDisclosure(expanded([group.id])) {
            ForEach(sections) { section in
                resultDisclosure(expanded([group.id, section.id])) {
                    let files = section.rows.filter { !$0.isFolder }
                    ForEach(ReviewGroup.partition(files, by: \.location)) { folder in
                        resultDisclosure(expanded([group.id, section.id, folder.id])) {
                            ForEach(folder.rows) { row in unit(row).padding(.leading, 24) }
                        } label: {
                            summary(folder, title: (folder.id as NSString).lastPathComponent, folder: true)
                        }.padding(.leading, 18)
                    }
                    ForEach(section.rows.filter(\.isFolder)) { row in
                        let children = state.visibleChildren(of: row)
                        if children.isEmpty {
                            unit(row).padding(.leading, 24)
                        } else {
                            resultDisclosure(expanded([group.id, section.id, row.id])) {
                                Text("Whole folder only. Files are shown for inspection.")
                                    .font(.caption).foregroundStyle(.secondary)
                                FileList(files: children).padding(.leading, 18)
                            } label: { unit(row) }
                            .padding(.leading, 18)
                        }
                    }
                } label: {
                    summary(section, title: section.id)
                }.padding(.leading, 18)
            }
        } label: {
            HStack(spacing: 10) {
                checkbox(group)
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
                GroupInfo(group: group, title: group.id, state: state)
            }.padding(.vertical, 10)
            .contentShape(Rectangle())
            .contextMenu {
                if apps { exclude(.app, group.id) }
                if state.grouping == .location { exclude(.folder, group.id) }
            }
        }.accessibilityIdentifier("group." + group.id)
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

    private func summary(_ group: ReviewGroup, title: String, folder: Bool = false) -> some View {
        HStack(spacing: 8) {
            checkbox(group)
            Image(systemName: folder ? "folder.fill" : "externaldrive").frame(width: 18).foregroundStyle(.secondary)
            Text(verbatim: title).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
            affected(group)
            Spacer()
            Text(group.displayBytes).monospacedDigit().foregroundStyle(.secondary)
            if folder { GroupInfo(group: group, title: title, state: state) }
        }.padding(.vertical, 5)
        .contentShape(Rectangle())
        .contextMenu {
            if folder { exclude(.folder, group.id) }
            else if state.grouping != .app { exclude(.app, group.id) }
        }
    }

    private func unit(_ row: Entry) -> some View {
        HStack(spacing: 8) {
            if row.selectable {
                SelectionCheckbox(label: String(localized: "Select \(row.displayName)"),
                                  mark: state.selected.contains(row.id) ? .on : .off, isGroup: false) {
                    model.toggle(row)
                }
                .disabled(!model.mayChoose || !state.canChoose(row))
                .frame(width: 18, height: 18)
            } else {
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
            if row.isFolder {
                Button("Details for \(row.displayName)", systemImage: "info.circle") { model.details = row }
                    .labelStyle(.iconOnly).buttonStyle(.borderless).help("Details")
            }
        }.padding(.vertical, 4).help(row.id)
        .contentShape(Rectangle())
        .contextMenu {
            Button("Get Info") { model.details = row }
            if row.isFolder { exclude(.folder, row.id) }
            else { exclude(.filename, row.displayName) }
            exclude(.path, row.id)
        }
    }
}

/// Summarize only the current projection. Matching a child still counts its whole folder.
private struct GroupInfo: View {
    let group: ReviewGroup
    let title: String
    let state: SelectionState
    @State private var showing = false

    var body: some View {
        Button("Summary for \(title)", systemImage: "info.circle") { showing = true }
            .labelStyle(.iconOnly).buttonStyle(.borderless).help("Get Summary Info")
            .popover(isPresented: $showing) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(verbatim: title).font(.headline).lineLimit(2).truncationMode(.middle)
                    if state.filter != .all || !state.query.isEmpty {
                        Text("Filtered results. Folder totals include all their files.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    let count = group.rows.reduce(0) { $0 + $1.files }
                    LabeledContent("File matches", value: count == 0 ? "—" : count.formatted())
                    LabeledContent("Allocated on disk", value: group.displayBytes)
                    LabeledContent("Locked", value: group.locked.formatted())
                    if !state.complete || group.rows.contains(where: { $0.files == 0 }) {
                        Text("Partial estimate").foregroundStyle(.secondary)
                    }
                    Divider()
                    let breakdown = VStack(alignment: .leading, spacing: 10) {
                        ForEach(ReviewGroup.partition(group.rows, by: \.category)) { part in
                            LabeledContent {
                                Text(verbatim: part.displayBytes).monospacedDigit()
                            } label: { Text(verbatim: part.id).fontWeight(.medium) }
                            if let note = part.rows.first?.rule.note, part.rows.allSatisfy({ $0.rule.note == note }) {
                                Text(verbatim: note).font(.callout).foregroundStyle(.secondary)
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    ViewThatFits(in: .vertical) {
                        breakdown.fixedSize(horizontal: false, vertical: true)
                        ScrollView { breakdown }
                    }.frame(maxHeight: 180)
                }
                .padding(16).frame(width: 310)
                .onExitCommand { showing = false }
            }
    }
}

private extension ReviewGroup {
    var displayBytes: String {
        if rows.allSatisfy({ $0.files == 0 }) { return "—" }
        return rows.contains { $0.files == 0 } ? "≥ " + reviewSize(bytes) : reviewSize(bytes)
    }
}

/// An app name can be shared by unrelated rules. Require agreement across every visible row.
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

    static func image(_ hint: AppIconHint?, applications: (String) -> [URL] = {
        NSWorkspace.shared.urlsForApplications(withBundleIdentifier: $0)
    }) -> NSImage? {
        guard let hint else { return nil }
        let url: URL
        if let selected = hint.installation {
            url = selected
        } else {
            let candidates = Set(applications(hint.bundleID))
            guard candidates.count == 1, let only = candidates.first else { return nil }
            url = only
        }
        guard url.isFileURL, url.host()?.isEmpty != false,
              (try? url.resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal) == true,
              let key = hint.cacheKey(for: url) else { return nil }
        if let image = images.object(forKey: key as NSString) { return image }
        let image = NSWorkspace.shared.icon(forFile: url.path)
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
    var removeUnit: (() -> Void)?
    @State private var limit = 50
    var body: some View {
        LazyVStack(alignment: .leading, spacing: 7) {
            ForEach(files.prefix(limit)) { file in
                HStack {
                    Image(systemName: "doc").foregroundStyle(.secondary)
                    Text(verbatim: file.url.path).lineLimit(1).truncationMode(.middle)
                        .help(file.url.path).textSelection(.enabled)
                    Spacer()
                    Text(reviewSize(file.bytes)).monospacedDigit()
                    if let removeUnit {
                        Button("Deselect whole folder", systemImage: "minus.circle", action: removeUnit)
                            .labelStyle(.iconOnly).buttonStyle(.borderless)
                    }
                }.font(.caption)
            }
            if files.count > limit { Button("Show more files") { limit += 50 } }
        }.padding(.vertical, 6)
    }
}
#endif
