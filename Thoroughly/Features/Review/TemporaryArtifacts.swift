#if !APP_STORE && !LEGACY_REVIEW
import SwiftUI
import ThoroughlyCore

/// One sheet owns one transient result. Retiring it also cancels the detached filesystem walk.
@MainActor @Observable
final class TemporaryArtifactSession: Identifiable {
    typealias Report = TemporaryArtifactInspector.Report
    typealias Operation = @Sendable (_ publish: (Report) -> Void) throws -> Void
    nonisolated static var available: Bool {
        TemporaryArtifactHost.available
    }

    private let inspect: Operation
    private var generation: UUID?
    private var actionID: UUID?
    private(set) var worker: Task<Void, Never>?
    private(set) var report: Report?
    private(set) var failed = false
    private(set) var message: String?
    var running: Bool { generation != nil }

    init(inspect: @escaping Operation = { publish in
        guard TemporaryArtifactSession.available else { throw CancellationError() }
        try TemporaryArtifactHost.inspect(publish)
    }) {
        self.inspect = inspect
    }

    func start() {
        guard worker == nil else { return }
        report = nil
        failed = false
        message = nil
        let token = UUID()
        generation = token
        let task = Task.detached(priority: .userInitiated) { [weak self, inspect] in
            do {
                try inspect { result in
                    // Only the generation check and assignment cross queues under the policy locks.
                    DispatchQueue.main.sync { [weak self] in
                        self?.finish(token, result)
                    }
                }
            } catch {
                await self?.finish(token, nil)
            }
        }
        worker = task
        Task {
            await task.value
            worker = nil
            generation = nil
        }
    }

    private func finish(_ token: UUID, _ result: Report?) {
        guard generation == token else { return }
        report = result
        failed = result == nil
    }

    func cancel() {
        generation = nil
        actionID = nil
        worker?.cancel()
        report = nil
        failed = false
        message = nil
    }

    func suspend() {
        guard report != nil || worker != nil else { return }
        cancel()
        message = String(localized: "The report was cleared when you switched apps. Inspect again for current results.")
    }

    /// Never pass a cached path to AppKit. The worker keeps the verified descriptors and policy
    /// leases until the synchronous action returns, even when Finder activates another app.
    func use(_ item: TemporaryArtifactInspector.Item, in current: Report,
             action: @escaping @MainActor @Sendable (URL) -> Bool) {
        guard worker == nil, report?.id == current.id, Self.available else { return }
        let token = UUID()
        actionID = token
        message = nil
        let task = Task.detached(priority: .userInitiated) { [weak self] in
            do {
                try TemporaryArtifactHost.withVerifiedPath(item, in: current) { [weak self] url in
                    guard let self, self.actionID == token, self.report?.id == current.id, NSApp.isActive else { return }
                    if !action(url) {
                        self.message = String(localized: "The path couldn’t be copied.")
                    }
                }
            } catch {
                await self?.invalidate(current.id)
            }
        }
        worker = task
        Task {
            await task.value
            actionID = nil
            worker = nil
        }
    }

    private func invalidate(_ id: UUID) {
        guard report?.id == id else { return }
        report = nil
        message = String(localized: "The item or its access could not be verified. Inspect again before using its path.")
    }
}

struct TemporaryArtifactSheet: View {
    let session: TemporaryArtifactSession
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Temporary Artifacts", systemImage: "clock").font(.title2.bold())
            Text("Inspection only. This report won’t select or remove anything.")
                .foregroundStyle(.secondary)
            if let message = session.message {
                Text(verbatim: message).fixedSize(horizontal: false, vertical: true).foregroundStyle(.secondary)
            }
            if session.running {
                HStack(spacing: 12) {
                    ProgressView().controlSize(.small)
                    Text("Comparing temporary file metadata…")
                }.frame(maxWidth: .infinity, minHeight: 70)
            } else if let report = session.report {
                results(report)
            } else {
                Text("Check your temporary folder twice for Codex naming patterns and Thoroughly test fixtures. In shared temporary storage, only top-level directory names and metadata are checked.")
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("artifacts.scope")
                Text("Thoroughly reads metadata only. An unchanged item may still be in use.")
                Text("Expand a group to see its entries. Switching apps clears the report.")
                    .foregroundStyle(.secondary)
                if session.failed {
                    Label("Inspection unavailable. Check for an open receipt or another operation. If this is your first visit, open Cleaning Plugins before trying again.",
                          systemImage: "exclamationmark.triangle")
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Divider()
            HStack {
                Spacer()
                Button(session.running ? String(localized: "Cancel") : String(localized: "Close")) {
                    session.cancel()
                    dismiss()
                }.keyboardShortcut(.cancelAction)
                if !session.running {
                    Button(session.report == nil ? String(localized: "Inspect") : String(localized: "Inspect Again")) { session.start() }
                        .disabled(session.worker != nil)
                        .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                }
            }
        }
        .padding(22).frame(width: 540)
        .onDisappear { session.cancel() }
    }

    private func results(_ report: TemporaryArtifactInspector.Report) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if report.usedVerifiedDefaults { Text("Using verified built-in defaults.").foregroundStyle(.secondary) }
                if !report.admitted.contains(.codex) { Text("Codex checks are excluded by current settings.") }
                if !report.admitted.contains(.thoroughlyFixtures) { Text("Fixture checks are excluded by current settings.") }
                Text("Your temporary folder").font(.headline)
                if let first = report.firstPass, let time = report.firstObserved {
                    pass("First check", first, time)
                    if !report.firstGroups.isEmpty {
                        DisclosureGroup("First check measurements") {
                            measurements(report.firstGroups, in: report)
                        }
                    } else {
                        Text("No verified matches in the first check.").foregroundStyle(.secondary)
                    }
                }
                pass("Latest check", report.latestPass, report.observed)
                if report.comparison == .differentRoot {
                    Text("The folder changed between checks. Comparison unavailable.")
                } else if report.comparison == .unavailable {
                    Text("There wasn’t enough verified information to compare both checks.")
                }
                if report.userGroups.isEmpty {
                    if report.userCoverage == .complete { Text("No matching artifacts found.") }
                    else { Text("No verified matches to show.") }
                }
                measurements(report.userGroups, in: report)
                Text("Names and layouts suggest an origin. Unmatched items couldn’t be paired across both checks. Current use is unknown, even if metadata stayed the same.")
                Text("Sparse files can have a large logical size and use very few disk blocks. These measurements don’t estimate recoverable space.")
                Divider()
                Text("Shared temporary folder").font(.headline)
                pass("Top-level check", report.sharedPass, report.sharedObserved)
                if let items = report.sharedItems {
                    entries("Unattributed prefix matches", items, in: report)
                }
                Text("Shared names alone can’t establish an app match. No shared folder contents were listed.")
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.trailing, 8)
        }
        .frame(height: 360)
    }

    private func measurements(_ groups: [TemporaryArtifactInspector.Group], in report: TemporaryArtifactInspector.Report) -> some View {
        ForEach(groups, id: \.evidence) { group in
            GroupBox {
                VStack(alignment: .leading, spacing: 5) {
                    entries(group.evidence.title, group.items, in: report)
                    if let allocated = group.allocatedBytes, let logical = group.logicalBytes {
                        LabeledContent("Allocated on disk", value: reviewSize(allocated))
                        LabeledContent("Logical file size", value: reviewSize(logical))
                    } else {
                        Text("Folder size wasn’t measured.").foregroundStyle(.secondary)
                    }
                    LabeledContent("Older than 24 hours", value: group.olderThanOneDay.formatted())
                    if let same = group.unchangedMetadata, let changed = group.changedMetadata {
                        Text("\(same) unchanged · \(changed) changed · \(group.unmatched) unmatched")
                    }
                }.padding(5)
            }
        }
    }

    private func entries(_ title: LocalizedStringKey, _ items: [TemporaryArtifactInspector.Item],
                         in report: TemporaryArtifactInspector.Report) -> some View {
        DisclosureGroup {
            LazyVStack(alignment: .leading, spacing: 8) {
                ForEach(items) { item in
                    HStack {
                        Image(systemName: item.allocatedBytes == nil ? "folder" : "doc")
                            .foregroundStyle(.secondary).accessibilityHidden(true)
                        Text(verbatim: item.name).lineLimit(2).truncationMode(.middle)
                        Spacer()
                        if let bytes = item.allocatedBytes { Text(verbatim: reviewSize(bytes)).monospacedDigit() }
                        Menu {
                            actions(item, in: report)
                        } label: { Image(systemName: "ellipsis.circle") }
                            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                            .accessibilityLabel("Actions for \(item.name)")
                    }
                    .contentShape(Rectangle())
                    .help(item.name)
                    .contextMenu { actions(item, in: report) }
                }
            }.padding(.vertical, 6)
        } label: {
            Text("\(Text(title)) · \(items.count)").font(.headline)
        }.disabled(items.isEmpty)
    }

    @ViewBuilder private func actions(_ item: TemporaryArtifactInspector.Item, in report: TemporaryArtifactInspector.Report) -> some View {
        Group {
            Button("Reveal in Finder") {
                session.use(item, in: report) { url in
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                    return true
                }
            }
            Button("Copy Path") {
                session.use(item, in: report) { ResultPathActions.copyVerifiedPath($0, to: .general) }
            }
        }.disabled(session.worker != nil)
    }

    private func pass(_ title: LocalizedStringKey, _ pass: TemporaryArtifactInspector.Pass, _ time: Date) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            LabeledContent(title) { Text(pass.coverage.title) }
            Text(time.formatted(date: .abbreviated, time: .standard)).foregroundStyle(.secondary)
            if pass.contentsChanged { Text("Folder contents changed during this check.") }
            if pass.policyFiltered { Text("Current exclusions skipped some entries.") }
            ForEach(TemporaryArtifactInspector.SkipReason.allCases, id: \.self) { reason in
                if let count = pass.skipped[reason] {
                    LabeledContent(reason.title, value: count.formatted()).foregroundStyle(.secondary)
                }
            }
        }
    }
}

private extension TemporaryArtifactInspector.Coverage {
    var title: LocalizedStringKey {
        switch self {
        case .complete: "Complete"
        case .partial: "Partial"
        case .excluded: "Excluded"
        case .unavailable: "Unavailable"
        case .changed: "Changed during inspection"
        case .limited: "Inspection limit reached"
        }
    }
}

private extension TemporaryArtifactInspector.SkipReason {
    var title: LocalizedStringKey {
        switch self {
        case .notPrivate: "Skipped for broader permissions"
        case .safety: "Skipped by safety checks"
        case .inaccessible: "Couldn’t read metadata"
        }
    }
}

private extension TemporaryArtifactInspector.Evidence {
    var title: LocalizedStringKey {
        switch self {
        case .codexFilePattern: "Codex file name matches"
        case .codexDirectoryPattern: "Codex folder name matches"
        case .likelyFixtureRoot: "Likely Thoroughly fixture folders"
        case .matchingSample: "Matching fixture files"
        }
    }
}
#endif
