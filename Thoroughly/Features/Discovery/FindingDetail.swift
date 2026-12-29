#if !APP_STORE && !LEGACY_REVIEW
import SwiftUI
import ThoroughlyCore

/// Initially collapsed. Unknown and protected rows can be inspected, never included.
struct FindingDetail: View {
    let folder: DiscoveryScope.Folder
    let scope: DiscoveryScope
    let session: DiscoveryDraft
    private var observed: Date { scope.observed }
    @Binding var included: Bool
    @State private var expanded = false

    // Only fixed host pattern identifiers belong in automation. The native
    // checkbox title already supplies its accessible name with labels hidden.
    private var inclusionIdentifier: String {
        switch folder.name {
        case "RenderPreviews": "discovery.include.renderPreviews"
        case "Thumbnails": "discovery.include.thumbnails"
        default: "discovery.include"
        }
    }

    var body: some View {
        let matches = folder.canInclude ? session.age.map { days in
            folder.files.filter { $0.matchesAge(days: days, at: observed) }
        } : nil
        let ageSummary = matches.map { String(localized: "\($0.count) of \(folder.files.count) files meet the age rule") }
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                if folder.canInclude {
                    Toggle("Include \(folder.name)", isOn: $included).labelsHidden().toggleStyle(.checkbox)
                        .accessibilityIdentifier(inclusionIdentifier)
                } else {
                    Image(systemName: "lock.fill").foregroundStyle(.secondary).accessibilityLabel("Locked")
                }
                Button { expanded.toggle() } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "folder.fill").font(.title).foregroundStyle(.tint)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(verbatim: folder.name).font(.headline).lineLimit(1).truncationMode(.middle)
                            if let ageSummary {
                                Text(verbatim: ageSummary).foregroundStyle(.secondary)
                            } else if let newest = folder.files.map(\.modified).max() {
                                Text("\(folder.files.count) files · \(age(newest))").foregroundStyle(.secondary)
                            } else { Text("No direct files").foregroundStyle(.secondary) }
                        }
                        Spacer()
                        if !folder.canInclude {
                            Text(folder.reason == .protected ? "Protected" : "Unverified").foregroundStyle(.secondary)
                        }
                        Text(verbatim: reviewSize(matches?.reduce(0) { $0 + $1.length } ?? folder.length))
                            .font(.headline).monospacedDigit()
                        Image(systemName: expanded ? "chevron.down" : "chevron.right").foregroundStyle(.secondary)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .accessibilityLabel("Inspect \(folder.name)")
                    .accessibilityValue(Text(verbatim: [String(localized: expanded ? "Expanded" : "Collapsed"), ageSummary]
                        .compactMap { $0 }.joined(separator: ", ")))
            }
            if expanded { details }
        }.padding(.vertical, 14)
    }

    private func age(_ date: Date) -> String {
        let days = Int(observed.timeIntervalSince(date) / 86400)
        if date > observed { return String(localized: "Future modification date") }
        return String(localized: "Modified \(days) days ago")
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: folder.url.path).font(.callout.monospaced()).textSelection(.enabled)
            Text("Thoroughly discovery · 1.0").font(.headline)
            switch folder.reason {
            case .pattern:
                Text("Direct preview files match a supported scan pattern. Rebuilding them may take time.")
            case .protected:
                Text("Protected data may contain recovery drafts, settings, logs or evidence. Excluded from rules.")
            case .unknown:
                Text("The file layout or purpose is unverified. Excluded from rules.")
            }
            Text("Allocated on disk · \(reviewSize(folder.allocated))").foregroundStyle(.secondary)
            if folder.nestedCount > 0 { Text("\(folder.nestedCount) subfolders not inspected") }
            InsightPanel(facts: InsightFacts(folder, in: scope), useLabel: { session.useName($0, for: folder) })
            if let name = session.confirmedNames[folder.id] {
                Text("Draft name if included · \(name)").font(.callout.bold())
            }
            Label(folder.canInclude ? "Eligible for a scan rule only" : "Locked · Excluded from scan rules",
                  systemImage: folder.canInclude ? "shield" : "lock.fill").bold()
            ForEach(folder.files, id: \.url) { file in
                Divider()
                Text(verbatim: file.url.lastPathComponent).textSelection(.enabled)
                HStack {
                    Text(verbatim: file.url.pathExtension)
                    Text(verbatim: age(file.modified))
                    if folder.canInclude, let days = session.age, !file.matchesAge(days: days, at: observed) {
                        Text("Excluded by age").foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text("Length \(reviewSize(file.length)) · Allocated \(reviewSize(file.allocated))")
                }.font(.caption).foregroundStyle(.secondary)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(12)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
    }
}
#endif
