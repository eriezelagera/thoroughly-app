#if !APP_STORE && !LEGACY_REVIEW
import SwiftUI
import ThoroughlyCore

struct RulePreview: View {
    let preview: PluginPreview
    let document: PluginDocument

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                if preview.matches.isEmpty {
                    Label("No matching files", systemImage: "tray").font(.title2.bold())
                    Text("The folders were checked. No direct files matched the extensions and age.")
                } else {
                    Text(preview.matches.count == 1 ? "1 match · Review only" : "\(preview.matches.count) matches · Review only")
                        .font(.title2.bold())
                    if let length = preview.totalLength {
                        Text("Total file length · \(reviewSize(length))").foregroundStyle(.secondary)
                    }
                }
                Text("Protected files stay locked. This plugin cannot authorize a move.").foregroundStyle(.secondary)
                Text(verbatim: "\(document.name) · \(document.version) · \(document.application.bundleID)").bold()
                if let summary = document.intelligenceSummary { Text(verbatim: summary) }
                if let guidance = document.contributorGuidance {
                    Text("Unverified contributor note · \(guidance)").foregroundStyle(.secondary)
                }
                ForEach(document.rules.indices, id: \.self) { index in
                    let rule = document.rules[index]
                    GroupBox {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(verbatim: rule.label).font(.headline)
                            Text(verbatim: preview.locations[index].path).font(.callout.monospaced()).textSelection(.enabled)
                            Text("Direct files · \(rule.extensions.joined(separator: ", ")) · At least \(rule.minimumAgeDays) days old")
                            Text(verbatim: rule.purpose)
                            Text(verbatim: rule.impact)
                            Text("Personal description · Unverified").font(.caption).foregroundStyle(.secondary)
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(6)
                    }
                }
                ForEach(preview.matches.indices, id: \.self) { index in
                    let match = preview.matches[index]
                    Divider()
                    Text(verbatim: match.url.path).textSelection(.enabled)
                    Text(verbatim: match.explanation.source).font(.headline)
                    Text(verbatim: match.explanation.pattern).font(.callout)
                    Text(verbatim: match.explanation.purpose)
                    Text(verbatim: match.explanation.impact)
                    Text("Modified \(match.modified.formatted()) · File length \(reviewSize(match.length))")
                    InsightPanel(facts: InsightFacts(match, now: preview.observed))
                    HStack {
                        Label(match.reason, systemImage: "lock.fill")
                    }.foregroundStyle(.secondary)
                }
                Divider()
                Text("Reviewed draft · SHA-256").font(.caption.bold())
                Text(verbatim: preview.digest).font(.caption.monospaced()).textSelection(.enabled)
            }.padding(20).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
#endif
