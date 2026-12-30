#if !APP_STORE
import SwiftUI
import ThoroughlyCore

extension Entry {
    var confidenceValue: String {
        if let packageLayout { return NSLocalizedString(packageLayout.confidence, comment: "Reviewed layout") }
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
    @State private var showingGuide = false
    @Environment(\.scenePhase) private var phase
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
            if entry.tombstoneCount > 0 {
                LabeledContent("Tombstone files", value: entry.tombstoneCount.formatted())
                Text("Inspection only. A tombstone name can’t tell us whether a build still needs this file.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if entry.isBuildWorkspace {
                Text("Build workspace · Inspection only. The scan can’t verify that the run has finished.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if entry.packageLayout != nil && entry.exceedsGuidanceLimit {
                Text("This folder has too many items to monitor safely. Cleanup guidance is unavailable.")
            }
            if let commands = ManagerCommands(entry), let scan = model.selection?.snapshot.request.generation {
                Button("Manage with \(commands.manager.name)…") {
                    showingGuide = true
                }
                .sheet(isPresented: $showingGuide) {
                    ManagerGuide(commands: commands) { model.acceptsManualGuide(entry, scan: scan) }
                        .id(scan)
                }
            }
            if let finding = entry.rule.finding { LabeledContent("Finding", value: finding) }
            if let date = entry.modified { LabeledContent("Last modified", value: date.formatted()) }
            #if !LEGACY_REVIEW
            if phase == .active, !showingGuide, entry.packageLayout != nil, !entry.isExcluded,
               model.mayChoose, !model.reviewing, model.plan == nil, model.details?.id == entry.id {
                PackageMeasurement(entry: entry, model: model, revision: model.inspectorRevision)
                    .id(model.inspectorRevision)
            } else {
                allocation
            }
            #else
            allocation
            #endif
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

    private var allocation: some View {
        LabeledContent("Allocated on disk", value: entry.files == 0
                       ? String(localized: "Unavailable") : reviewSize(entry.bytes))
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

#if !LEGACY_REVIEW
extension PackageScanEvidence {
    var scopeNote: String {
        NSLocalizedString(manager.scopeNote, comment: "Unverified package location")
    }

    var activityLabel: String {
        switch activity {
        case .unavailable: String(localized: "Unavailable")
        case .inUse: String(localized: "In use")
        case .noUseObserved: String(localized: "No use observed")
        }
    }
}

/// Scope the result and its task to one active presentation of one projection.
private struct PackageMeasurement: View {
    let entry: Entry
    let model: ReviewModel
    let revision: UUID
    @State private var facts: PackageScanEvidence?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            LabeledContent("Allocated on disk", value: reviewSize(facts?.allocatedBytes ?? entry.bytes))
            if let facts {
                LabeledContent("Files scanned", value: facts.fileCount.formatted())
                LabeledContent("Scanned", value: facts.scannedAt.formatted())
                LabeledContent("Activity at scan time", value: facts.activityLabel)
                Text(verbatim: facts.scopeNote)
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .task { facts = await model.packageEvidence(for: entry, revision: revision) }
    }
}
#endif

/// The reported path is compared locally and never becomes part of a command.
@MainActor @Observable final class ManagerCommands {
    typealias Line = String
    private let strategy: ManagerStrategy
    private let row: Entry
    var dryRun: Bool { strategy.dryRun }

    let manager: PackageManager
    let expected: String
    var reported = "" { didSet { acknowledged = false } }
    var acknowledged = false { didSet { pending = nil } }

    struct Request: Identifiable {
        let id = UUID()
        let line: Line
    }
    private(set) var pending: Request?

    @discardableResult func begin(_ line: Line) -> Request {
        let request = Request(line: line)
        pending = request
        return request
    }

    func cancel() { pending = nil }

    init?(_ entry: Entry) {
        guard !entry.isExcluded, let manager = entry.rule.packageManager,
              let strategy = try? ManagerStrategy(manager) else { return nil }
        guard manager.supportsGuidance(for: entry) else { return nil }
        self.row = entry
        self.strategy = strategy
        self.manager = manager
        expected = manager.reportedDirectory(for: entry.rule.url).path
    }

    var matches: Bool { reported.utf8.elementsEqual(expected.utf8) }
    var recognized: Bool { row.packageLayout == manager }
    var canGuideCleanup: Bool { manager.supportsGuidance(for: row, role: .cleanup) }
    var exceedsLimit: Bool { row.exceedsGuidanceLimit }
    var location: Line { strategy.manual(.locate) }
    var check: Line { strategy.manual(.preview) }
    var cleanup: Line { strategy.manual(.cleanup) }

    private func permits(_ request: Request) -> Bool {
        guard pending?.id == request.id, !request.line.isEmpty else { return false }
        let permitted = [location] + (matches ? [check] : []) + (matches && acknowledged ? [cleanup] : [])
        return permitted.contains { $0.utf8.elementsEqual(request.line.utf8) }
    }

    func copy(_ request: Request, to board: NSPasteboard, current: () -> Bool) async -> Bool {
        guard (try? ManagerStrategy(manager)) == strategy, current(), permits(request) else { return false }
        let role: ManagerStrategy.Role = request.line == location ? .locate : request.line == check ? .preview : .cleanup
        return await PluginHost.store.copyGuidance(for: row, role: role, underExclusions: { commit in
            try Review.withExclusionChange { try commit() }
        }, current: {
            current() && self.permits(request)
        }) {
            guard self.permits(request), !Task.isCancelled else { return false }
            board.prepareForNewContents(with: .currentHostOnly)
            return board.setString(request.line, forType: .string)
        }
    }
}

private struct ManagerGuide: View {
    @State var commands: ManagerCommands
    let current: () -> Bool
    @State private var message = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let manager = commands.manager
        VStack(alignment: .leading, spacing: 12) {
            Text("Manage with \(manager.name)").font(.title2.bold())
            Text("Copy and run this in Terminal to find your cache folder.")
            command(commands.location, label: "Copy location command")
            Text("Enter the cache path printed by the tool. It must match this location.")
            Text(verbatim: commands.expected).font(.callout.monospaced()).textSelection(.enabled)
            TextField("Reported cache path", text: $commands.reported)
                .accessibilityIdentifier("maintenance.path")
                .onChange(of: commands.reported) { message = "" }
            if commands.matches {
                Divider()
                if manager.scope == "installation" {
                    Text("This affects the installation, including items outside the measured folder.")
                } else {
                    Text("The measured size is not a cleanup estimate. Maintenance can affect shared resources.")
                }
                Text(verbatim: NSLocalizedString(manager.warning, comment: "Reviewed maintenance scope"))
                if !commands.check.isEmpty {
                    command(commands.check, label: commands.dryRun ? "Copy preview command" : "Copy size command")
                } else {
                    Text("No cleanup preview is available.")
                }
                if commands.canGuideCleanup {
                    Text("Copying requires a fresh check of every item. Large or busy folders may exceed the time or monitoring limit.")
                    Text("Cleanup skips Trash and Thoroughly’s exclusions. Rescan afterward.")
                        .fontWeight(.medium)
                    Toggle(commands.dryRun ? "I reviewed the preview and its scope." :
                           commands.check.isEmpty ? "I checked shared resources and understand the scope." :
                           "I checked the environments and understand the scope.",
                           isOn: $commands.acknowledged)
                    command(commands.cleanup, label: "Copy cleanup command").disabled(!commands.acknowledged)
                } else if commands.exceedsLimit {
                    Text("This folder has too many items to monitor safely. Cleanup guidance is unavailable.")
                } else if commands.recognized {
                    Text("The scan couldn’t verify safe conditions for cleanup guidance.")
                } else {
                    Text("The folder layout is unfamiliar. Cleanup guidance is unavailable.")
                }
            } else if !commands.reported.isEmpty {
                Text("Different cache location. Check your tool’s configuration before continuing.")
                    .foregroundStyle(.secondary)
            }
            HStack {
                Text(verbatim: message).font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Done") { commands.cancel(); dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(22).frame(width: 530)
        .task(id: commands.pending?.id) { [request = commands.pending] in
            guard let request else { return }
            let success = await commands.copy(request, to: .general, current: current)
            guard !Task.isCancelled, commands.pending?.id == request.id else { return }
            commands.cancel()
            message = success ? String(localized: "Command copied.") :
                String(localized: "Couldn’t verify this command. Check for active tools and rescan.")
        }
        .onDisappear { commands.cancel() }
    }

    private func command(_ line: ManagerCommands.Line, label: LocalizedStringKey) -> some View {
        HStack(spacing: 12) {
            Text(verbatim: line).font(.callout.monospaced())
            Spacer()
            Button {
                commands.begin(line)
            } label: {
                Label(label, systemImage: "doc.on.doc").labelStyle(.iconOnly)
            }
            .disabled(commands.pending != nil)
            .help(Text(label))
        }.padding(8).background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
    }
}
#endif
