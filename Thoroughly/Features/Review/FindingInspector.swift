#if !APP_STORE
import SwiftUI
import ThoroughlyCore

extension Entry {
    var confidenceValue: String {
        if matchesChromiumLayout { return String(localized: "High · Chromium cache layout") }
        return switch matchConfidence {
        case .high: String(localized: "High")
        case .limited: String(localized: "Limited")
        case .unknown: String(localized: "Unknown")
        }
    }

    var eligibilityLabel: String { lockLabel ?? String(localized: "Available for review") }

    var lockLabel: String? {
        if isExcluded { return String(localized: "Excluded") }
        return switch accessState {
        case .protected: String(localized: "Protected")
        case .inUse: String(localized: "In use")
        case .needed: String(localized: "Access needed")
        case nil: selectable ? nil : String(localized: "Review only")
        }
    }
}

extension ScanSnapshot {
    var coverageLabel: String { warning ?? String(localized: "Complete") }
}

struct FindingInspector: View {
    let entry: Entry
    let model: ReviewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let copy = entry.rule.explanation
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: entry.displayName).font(.title2.bold())
            ScrollView {
                evidence(copy)
            }.frame(maxHeight: 500)
            controls
        }.padding(24).frame(width: 530)
        .onExitCommand { dismiss() }
    }

    private func evidence(_ copy: RuleExplanation) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: entry.id).font(.callout.monospaced()).textSelection(.enabled)
            if entry.inspectionTarget != nil {
                Text("If this location appears under Thoroughly in System Settings → Privacy & Security → Files & Folders, turn on access for it, then rescan.")
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("inspection.privacyHelp")
            }
            Divider()
            LabeledContent("Matched rule", value: entry.rule.title)
            LabeledContent("Match confidence", value: entry.confidenceValue)
            LabeledContent("Cleanup eligibility", value: entry.eligibilityLabel)
            LabeledContent("Scan coverage", value: model.selection?.snapshot.coverageLabel ?? String(localized: "Unavailable"))
            Text("Confidence describes the rule match. It doesn’t determine what can be removed.")
                .font(.callout).foregroundStyle(.secondary)
            if let finding = entry.rule.finding { LabeledContent("Finding", value: finding) }
            if let date = entry.modified { LabeledContent("Last modified", value: date.formatted()) }
            LabeledContent("Allocated on disk", value: entry.files == 0
                           ? String(localized: "Unavailable") : reviewSize(entry.bytes))
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: copy.source).font(.headline)
                Text(verbatim: copy.pattern).font(.callout).foregroundStyle(.secondary)
                Text(verbatim: copy.purpose)
                Text(verbatim: copy.impact)
                if !copy.disclaimer.isEmpty { Text(verbatim: copy.disclaimer).bold() }
            }.fixedSize(horizontal: false, vertical: true)
            Divider()
            #if !LEGACY_REVIEW
            let scan = model.selection?.snapshot.request.generation
            InsightPanel(facts: InsightFacts(entry, now: .now, complete: model.selection?.complete == true,
                                             children: model.selection?.children(of: entry) ?? []),
                         isCurrent: { model.acceptsInsight(for: scan) })
                .id(scan)
            Divider()
            #endif
            Text("Thoroughly decision").font(.headline)
            Text(verbatim: entry.rule.note)
            if let lock = entry.lockLabel {
                Label(lock, systemImage: "lock.fill").bold().accessibilityLabel(Text(lock))
                if let reason = entry.block, reason != entry.rule.note {
                    Text(verbatim: reason).foregroundStyle(.secondary)
                }
            } else if !entry.independent {
                Text("Only the entire folder can be moved. Its files cannot be selected separately.")
            }
            if entry.inspectionTarget != nil {
                Text("Grant access to inspect this folder for this session. It won’t be selected.")
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private var controls: some View {
        HStack {
            Button("Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([entry.rule.url])
            }
            Spacer()
            if entry.inspectionTarget != nil {
                Button("Skip") { dismiss() }
                Button("Grant Access…") { model.grant(entry) }
            } else {
                if entry.accessState == .inUse {
                    Button("Rescan") { model.rescan() }
                }
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
    }
}
#endif
