#if !APP_STORE
import SwiftUI
import ThoroughlyCore

/// One owner per running app, shared by the two presentation options.
@MainActor @Observable
final class ReceiptSession {
    private(set) var record: Receipt?

    func retain(_ receipt: Receipt) { record = receipt }

    func reload() throws {
        // Disk may contain only the pre-dispatch attempt. Preserve the adapter's
        // destination until explicit dismissal succeeds, including on retry.
        guard record?.persistenceFailed != true else { return }
        record = try Review.recover()
    }

    func dismiss(_ receipt: Receipt) throws {
        guard record?.id == receipt.id else { throw CancellationError() }
        try Review.dismiss(receipt)
        record = nil
    }
}

enum ReviewHotkey: String, CaseIterable {
    case primary, search, rescan, app, type, location, clearFilters, selectAll, clear

    var standard: String {
        switch self {
        case .primary: "⌘↩"
        case .search: "⌘F"
        case .rescan: "⌘R"
        case .app: "⌘1"
        case .type: "⌘2"
        case .location: "⌘3"
        case .clearFilters: "⇧⌘F"
        case .selectAll: "⌘A"
        case .clear: "⇧⌘A"
        }
    }

    // The same canonical format is used for recording, display and existing preferences.
    static func chord(_ key: KeyEquivalent, _ modifiers: EventModifiers) -> String {
        var value = ""
        if modifiers.contains(.control) { value += "⌃" }
        if modifiers.contains(.option) { value += "⌥" }
        if modifiers.contains(.shift) { value += "⇧" }
        if modifiers.contains(.command) { value += "⌘" }
        return value + (key == .return ? "↩" : String(key.character).uppercased())
    }

    func accepts(_ value: String) -> Bool {
        if value.isEmpty || value == standard { return true }
        guard let key = value.last, "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789↩".contains(key) else { return false }
        switch value.dropLast() {
        case "⌘": return !"ACFHMNOPSQTVWXZ".contains(key)
        case "⇧⌘": return !"AHNQSTWZ345".contains(key)
        case "⌥⌘": return !"DHMW".contains(key)
        case "⌃⇧", "⌃⌥", "⌃⌥⇧", "⌃⌘", "⌃⇧⌘", "⌥⇧⌘", "⌃⌥⌘", "⌃⌥⇧⌘": return true
        default: return false
        }
    }
}

struct ReviewHotkeys: Equatable {
    private(set) var overrides: [String: String] = [:]

    init(_ preferences: UserDefaults? = nil) {
        guard let saved = preferences?.dictionary(forKey: "reviewHotkeys") as? [String: String] else { return }
        let keys = ReviewHotkey.allCases.map { saved[$0.rawValue] ?? $0.standard }.filter { !$0.isEmpty }
        guard Set(keys).count == keys.count, saved.allSatisfy({ name, key in
            ReviewHotkey(rawValue: name)?.accepts(key) == true
        }) else { return }
        overrides = saved
    }

    subscript(action: ReviewHotkey) -> String {
        get { overrides[action.rawValue] ?? action.standard }
        set {
            guard action.accepts(newValue), available(newValue, for: action) else { return }
            overrides[action.rawValue] = newValue == action.standard ? nil : newValue
        }
    }

    func available(_ key: String, for action: ReviewHotkey) -> Bool {
        key.isEmpty || !ReviewHotkey.allCases.contains { $0 != action && self[$0] == key }
    }

    func shortcut(_ action: ReviewHotkey) -> KeyboardShortcut? {
        let value = self[action]
        guard let last = value.lowercased().last else { return nil }
        let key: KeyEquivalent = last == "↩" ? .return : KeyEquivalent(last)
        var modifiers: EventModifiers = []
        if value.contains("⌃") { modifiers.insert(.control) }
        if value.contains("⌘") { modifiers.insert(.command) }
        if value.contains("⇧") { modifiers.insert(.shift) }
        if value.contains("⌥") { modifiers.insert(.option) }
        return KeyboardShortcut(key, modifiers: modifiers)
    }
}

@MainActor @Observable
final class ReviewModel {
    enum Appearance: String {
        case system, light, dark
        var scheme: ColorScheme? {
            switch self { case .system: nil; case .light: .light; case .dark: .dark }
        }
    }

    private let preferences: UserDefaults?
    var hotkeys: ReviewHotkeys {
        didSet { preferences?.set(hotkeys.overrides, forKey: "reviewHotkeys") }
    }
    var appearance: Appearance {
        didSet { preferences?.set(appearance.rawValue, forKey: "appearance") }
    }
    var defaultGrouping: ReviewGrouping {
        didSet { preferences?.set(defaultGrouping.rawValue, forKey: "defaultGrouping") }
    }
    private var policy: ReviewExclusions
    var exclusions: Set<ScanLocation> { policy.locations }
    var resultExclusions: [ResultExclusion] { policy.rules ?? [] }
    var invalidExclusions: Bool { policy.needsRepair }
    var exclusionDraft: ResultExclusion?

    init(preferences: UserDefaults? = nil) {
        self.preferences = preferences
        hotkeys = ReviewHotkeys(preferences)
        appearance = Appearance(rawValue: preferences?.string(forKey: "appearance") ?? "") ?? .system
        defaultGrouping = ReviewGrouping(rawValue: preferences?.string(forKey: "defaultGrouping") ?? "") ?? .app
        policy = ReviewExclusions(preferences)
    }

    func saveExclusion(_ rule: ResultExclusion) {
        guard canChangeExclusions, !invalidExclusions, selection != nil, exclusionDraft != nil,
              rule.valid, !resultExclusions.contains(rule) else { return }
        updateExclusions { $0.rules = resultExclusions + [rule] }
    }

    func removeExclusion(_ rule: ResultExclusion) {
        guard !invalidExclusions, canChangeExclusions, exclusionDraft == nil, resultExclusions.contains(rule) else { return }
        updateExclusions { $0.rules = resultExclusions.filter { $0 != rule } }
    }

    func resetInvalidExclusions() {
        guard invalidExclusions, canChangeExclusions else { return }
        updateExclusions { $0.resetUnreadable() }
    }

    private func updateExclusions(_ change: (inout ReviewExclusions) -> Void) {
        let hadResults = selection != nil
        do {
            try Review.withExclusionChange {
                guard exclusionsAreCurrent() else { return }
                var updated = policy
                change(&updated)
                if let preferences { try updated.saveChanges(from: policy, in: preferences) }
                policy = updated
                home()
                if hadResults { notice = String(localized: "Scan exclusions changed. Start a new scan.") }
            }
        } catch {
            home()
            notice = String(localized: "Couldn’t save exclusions. Check for another open copy or an outstanding receipt.")
        }
    }

    /// Reuse the exclusion check before sending scan facts and before publishing an answer.
    func acceptsInsight(for scan: UUID?) -> Bool {
        guard idle, !reviewing, let scan, selection?.snapshot.request.generation == scan else { return false }
        return exclusionsAreCurrent()
    }

    /// A retired result cannot supply even a manual clipboard action.
    func acceptsManualGuide(_ entry: Entry, scan: UUID) -> Bool {
        guard preferences?.synchronize() != false, !policy.needsRepair else { return false }
        revalidateAccess()
        guard mayChoose, !reviewing, plan == nil, let manager = entry.rule.packageManager,
              details?.id.utf8.elementsEqual(entry.id.utf8) == true,
              let selection, selection.snapshot.request.generation == scan,
              manager.supportsGuidance(for: entry),
              selection.visible.contains(where: {
                  !$0.isExcluded && manager.supportsGuidance(for: $0) && $0.rule.packageManager == manager && $0.id.utf8.elementsEqual(entry.id.utf8)
              }) else { return false }
        return exclusionsAreCurrent()
    }

    private func exclusionsAreCurrent() -> Bool {
        guard let preferences else { return true }
        let latest = ReviewExclusions(preferences)
        guard policy != latest else { return true }
        policy = latest
        cancel()
        home()
        notice = String(localized: "Scan exclusions changed. Start a new scan.")
        return false
    }

    var canChangeExclusions: Bool {
        mayChoose && !reviewing && plan == nil && details == nil && selection?.selected.isEmpty != false
    }

    func exclude(_ location: ScanLocation, enabled: Bool) {
        guard !invalidExclusions, canChangeExclusions, exclusionDraft == nil, exclusions.contains(location) != enabled else { return }
        updateExclusions {
            if enabled { $0.locations.insert(location) } else { $0.locations.remove(location) }
        }
    }

    enum Work { case scanning, moving, choosing }
    private let coordinator = ScanCoordinator()
    private let access = FolderAccessCoordinator()
    private var worker: Task<Void, Never>?
    private var generation: UUID?
    private var loaded = false
    private var rescanAfterMove = false
    private var closingDuringMove = false
    private(set) var work: Work?
    private(set) var drop: URL?
    private let recovery = ReceiptSession()
    var receipt: Receipt? { recovery.record }
    private(set) var journalError: String?
    private(set) var selection: SelectionState? {
        didSet { if details != nil { inspectorRevision = UUID() } }
    }
    private(set) var pluginGeneration = UUID()
    private(set) var inspectorRevision = UUID()
    var details: Entry? { didSet { inspectorRevision = UUID() } }

    #if !LEGACY_REVIEW
    private var retiringInspections = 0
    var artifactsBusy: Bool { artifacts != nil || retiringInspections > 0 }
    var artifacts: TemporaryArtifactSession? {
        didSet {
            guard let previous = oldValue, previous !== artifacts else { return }
            previous.cancel()
            // Cancel invalidates publication immediately. The worker still owns its policy locks.
            if let worker = previous.worker {
                retiringInspections += 1
                Task {
                    await worker.value
                    retiringInspections -= 1
                }
            }
        }
    }
    // Plugin windows share this model. Reserve their work before an asynchronous task starts.
    var pendingPluginOperations = 0
    var artifactBlocker: String? {
        if pendingPluginOperations > 0 { return String(localized: "Wait for Cleaning Plugins to finish, then try again.") }
        if journalError != nil { return String(localized: "Resolve the recovery error before inspecting temporary files.") }
        if receipt != nil { return String(localized: "Review the last receipt before inspecting temporary files.") }
        if invalidExclusions { return String(localized: "Check unreadable exclusions in Settings before inspecting temporary files.") }
        guard mayChoose, !reviewing, plan == nil, details == nil, exclusionDraft == nil else {
            return String(localized: "Finish the current review before opening Temporary Artifacts.")
        }
        return nil
    }
    var mayPresentArtifacts: Bool { artifactBlocker == nil }
    func presentArtifacts() {
        guard TemporaryArtifactSession.available else { return }
        presentArtifacts(TemporaryArtifactSession())
    }

    func presentArtifacts(_ session: TemporaryArtifactSession) {
        if let artifactBlocker { artifactMessage = artifactBlocker; return }
        artifactMessage = nil
        artifacts = session
    }
    var artifactMessage: String?

    /// A sheet can close and reopen for the same row without another scan.
    func packageEvidence(for entry: Entry, revision: UUID) async -> PackageScanEvidence? {
        func current() -> Bool {
            !Task.isCancelled && inspectorRevision == revision && mayChoose && !reviewing && plan == nil &&
            details?.id.utf8.elementsEqual(entry.id.utf8) == true && exclusionsAreCurrent()
        }
        guard current(), let selection, let manager = entry.packageLayout, !entry.isExcluded,
              let facts = await coordinator.packageEvidence(for: manager, in: selection,
                                                             exclusions: policy, store: PluginHost.store),
              current(), generation == facts.generation,
              facts.scannedFolder.path.utf8.elementsEqual(entry.id.utf8) else { return nil }
        return facts
    }
    #endif
    var reviewing = false
    var showingReceipt = false
    var notice: String?
    var expanded = Set<String>()
    var showingSearch = false
    func shortcut(_ action: ReviewHotkey) -> KeyboardShortcut? {
        let key = hotkeys.shortcut(action)
        // Keep Command-based resets available, leaving Control editing keys to the field editor.
        if showingSearch && (action != .clearFilters || key?.modifiers.contains(.command) != true) { return nil }
        return key
    }
    var query = "" { didSet { selection?.query = query } }
    var filter: ReviewFilter = .all { didSet { selection?.filter = filter } }
    var grouping: ReviewGrouping = .app {
        didSet { selection?.grouping = grouping; expanded.removeAll() }
    }

    var idle: Bool {
        #if !LEGACY_REVIEW
        guard !artifactsBusy else { return false }
        #endif
        return work == nil
    }
    var mayChoose: Bool {
        return idle && receipt == nil && journalError == nil && !showingReceipt
    }
    var mayReview: Bool { mayChoose && selection?.selected.isEmpty == false && !reviewing }
    var plan: SelectionPlan? { selection?.plan }
    var requestedFolder: URL? { access.target?.url }

    func recover() {
        guard !loaded, idle else { return }
        loaded = true
        do {
            try recovery.reload()
            journalError = nil
            showingReceipt = receipt != nil
        } catch {
            journalError = Review.recoveryMessage(error)
        }
    }

    func retryReceipt() {
        guard idle else { return }
        loaded = false
        recover()
    }

    func start(confirmedFilter: URL? = nil) {
        guard idle, !reviewing, !showingReceipt else { return }
        grouping = defaultGrouping
        access.end()
        drop = confirmedFilter
        rescan()
    }

    func home() {
        guard idle, !reviewing else { return }
        reset()
        access.end()
        drop = nil
    }

    func pluginsChanged() {
        pluginGeneration = UUID()
        if work == .scanning { stop() }
        guard work == nil else { return }
        let hadReview = selection != nil
        reset()
        access.end()
        if hadReview { notice = String(localized: "Plugin settings changed. Scan again to continue.") }
    }

    func closeWindow() {
        // Never transfer a sheet or read scope to a new window session.
        if work == .moving {
            closingDuringMove = true
            stop()
            return
        }
        if work == .scanning { stop() }
        guard work == nil else { return }
        reset()
        access.end()
        drop = nil
        loaded = false
        rescanAfterMove = false
    }

    private func reset() {
        #if !LEGACY_REVIEW
        artifactMessage = nil
        artifacts = nil
        #endif
        selection = nil
        generation = nil
        expanded.removeAll()
        details = nil
        exclusionDraft = nil
        reviewing = false
        notice = nil
        filter = .all
        showingSearch = false
        query = ""
    }

    func rescan() {
        guard idle, !showingReceipt else { return }
        reset()
        if let preferences { policy = ReviewExclusions(preferences) }
        guard !invalidExclusions else {
            notice = String(localized: "Can’t read all exclusions. Reset unreadable entries in Settings before scanning.")
            return
        }
        work = .scanning
        let request = ScanRequest(mode: drop == nil ? .combined : .caches, dropped: drop, inspection: access.target,
                                  confirmedInventory: drop != nil && access.target == nil,
                                  excludedLocations: exclusions)
        generation = request.generation
        worker = Task {
            let result = await Review.scan(request, using: coordinator)
            guard self.generation == request.generation else { return }
            self.work = nil
            self.worker = nil
            guard !Task.isCancelled, !result.cancelled, result.request.generation == request.generation else {
                self.notice = String(localized: "Scan cancelled")
                return
            }
            self.selection = policy.project(result)
            self.selection?.grouping = self.grouping
            self.revalidateAccess()
        }
    }

    func stop() {
        worker?.cancel()
        if work == .scanning {
            generation = nil
            work = nil
            worker = nil
            access.end()
            notice = String(localized: "Scan cancelled")
        }
    }

    func grant(_ row: Entry) {
        guard idle, !reviewing, !showingReceipt,
              let current = selection?.snapshot.entries.first(where: { $0.id.utf8.elementsEqual(row.id.utf8) }),
              let target = current.inspectionTarget, current.accessState == .needed
        else { return }
        work = .choosing
        let error = access.request(target)
        work = nil
        details = nil
        if let error { notice = error }
        else { rescan() }
    }

    func revalidateAccess() {
        guard idle, let target = access.target, !target.readable else { return }
        rescanAfterMove = false
        reset()
        access.end()
        notice = String(localized: "Access needed. The folder changed or is no longer readable. Scan again to continue.")
    }

    func toggle(_ row: Entry) {
        guard mayChoose, !reviewing else { return }
        selection?.toggle(row)
    }

    func toggleGroup(_ rows: [Entry]) {
        guard mayChoose, !reviewing else { return }
        selection?.toggleVisible(rows)
    }

    func selectAll() {
        guard mayChoose, !reviewing else { return }
        selection?.selectAllVisible()
    }

    func clear() {
        guard mayChoose, !reviewing, plan == nil else { return }
        selection?.clear()
    }

    func review() {
        revalidateAccess()
        guard mayReview, exclusionsAreCurrent(), selection?.freeze() != nil else { return }
        reviewing = true
    }

    func remove(_ entry: Entry) {
        selection?.remove(entry)
        if plan == nil { reviewing = false }
    }

    func cancel() {
        selection?.cancel()
        reviewing = false
    }

    func confirm(_ id: UUID) {
        revalidateAccess()
        guard mayChoose, reviewing, exclusionsAreCurrent(), plan?.generation == generation,
              let frozen = selection?.consume(id) else { return }
        let pinned = policy
        reset()
        work = .moving
        let task = Task.detached(priority: .userInitiated) {
            Result { try Review.moveToTrash(frozen.entries, exclusions: pinned) }
        }
        worker = Task {
            let outcome = await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
            self.worker = nil
            self.work = nil
            // Let the in-flight adapter finish recording its outcome before releasing
            // the session. A reopened window may show the receipt, never reuse access.
            let endedSession = self.closingDuringMove
            if endedSession {
                self.closingDuringMove = false
                self.access.end()
                self.drop = nil
                self.rescanAfterMove = false
            }
            switch outcome {
            case .success(let record):
                self.recovery.retain(record)
                self.showingReceipt = true
                if let target = self.access.target, record.items.count == 1,
                   let item = record.items.first, item.state == .moved,
                   item.id.utf8.elementsEqual(target.url.path.utf8) {
                    // The sole inspection root no longer exists. Don't widen a rescan
                    // to all caches or treat the expected absence as loss of access.
                    self.access.end()
                    self.drop = nil
                    self.rescanAfterMove = false
                    self.notice = String(localized: "The inspected folder was moved to Trash. Its access session has ended.")
                } else {
                    self.rescanAfterMove = !endedSession
                }
            case .failure(let error):
                self.journalError = Review.recoveryMessage(error)
            }
        }
    }

    func dismissReceipt(_ record: Receipt) {
        guard idle, record.id == receipt?.id else { return }
        do {
            try recovery.dismiss(record)
            showingReceipt = false
            journalError = nil
            if rescanAfterMove {
                rescanAfterMove = false
                rescan()
            }
        } catch {
            showingReceipt = false
            journalError = Review.recoveryMessage(error)
        }
    }
}
#endif
