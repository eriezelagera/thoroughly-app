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

@MainActor @Observable
final class ReviewModel {
    enum Appearance: String {
        case system, light, dark
        var scheme: ColorScheme? {
            switch self { case .system: nil; case .light: .light; case .dark: .dark }
        }
    }

    private let preferences: UserDefaults?
    var appearance: Appearance {
        didSet { preferences?.set(appearance.rawValue, forKey: "appearance") }
    }
    var defaultGrouping: ReviewGrouping {
        didSet { preferences?.set(defaultGrouping.rawValue, forKey: "defaultGrouping") }
    }
    private(set) var exclusions: Set<ScanLocation>

    init(preferences: UserDefaults? = nil) {
        self.preferences = preferences
        appearance = Appearance(rawValue: preferences?.string(forKey: "appearance") ?? "") ?? .system
        defaultGrouping = ReviewGrouping(rawValue: preferences?.string(forKey: "defaultGrouping") ?? "") ?? .app
        exclusions = Set((preferences?.stringArray(forKey: "excludedScanLocations") ?? []).compactMap(ScanLocation.init))
    }

    var canChangeExclusions: Bool {
        mayChoose && !reviewing && plan == nil && details == nil && selection?.selected.isEmpty != false
    }

    func exclude(_ location: ScanLocation, enabled: Bool) {
        guard canChangeExclusions, exclusions.contains(location) != enabled else { return }
        let hadResults = selection != nil
        home()
        if enabled { exclusions.insert(location) } else { exclusions.remove(location) }
        preferences?.set(exclusions.map(\.rawValue).sorted(), forKey: "excludedScanLocations")
        if hadResults { notice = String(localized: "Scan exclusions changed. Start a new scan.") }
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
    private(set) var leftovers = false
    private(set) var drop: URL?
    private let recovery = ReceiptSession()
    var receipt: Receipt? { recovery.record }
    private(set) var journalError: String?
    private(set) var selection: SelectionState?
    private(set) var pluginGeneration = UUID()
    var details: Entry?
    var reviewing = false
    var showingReceipt = false
    var notice: String?
    var expanded = Set<String>()
    var query = "" { didSet { selection?.query = query } }
    var filter: ReviewFilter = .all { didSet { selection?.filter = filter } }
    var grouping: ReviewGrouping = .app {
        didSet { selection?.grouping = grouping; expanded.removeAll() }
    }

    var idle: Bool { work == nil }
    var mayChoose: Bool { idle && receipt == nil && journalError == nil && !showingReceipt }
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

    func start(leftovers: Bool = false, confirmedFilter: URL? = nil) {
        guard idle, !reviewing, !showingReceipt else { return }
        grouping = defaultGrouping
        access.end()
        drop = confirmedFilter
        self.leftovers = leftovers
        rescan()
    }

    func home() {
        guard idle, !reviewing else { return }
        reset()
        access.end()
        drop = nil
        leftovers = false
    }

    func pluginsChanged() {
        pluginGeneration = UUID()
        if work == .scanning { stop() }
        guard idle else { return }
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
        guard idle else { return }
        reset()
        access.end()
        drop = nil
        leftovers = false
        loaded = false
        rescanAfterMove = false
    }

    private func reset() {
        selection = nil
        generation = nil
        expanded.removeAll()
        details = nil
        reviewing = false
        notice = nil
        filter = .all
        query = ""
    }

    func rescan() {
        guard idle, !showingReceipt else { return }
        reset()
        work = .scanning
        let request = ScanRequest(leftovers: leftovers, dropped: drop, inspection: access.target,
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
            self.selection = SelectionState(result)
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

    func clear() { selection?.clear() }

    func review() {
        revalidateAccess()
        guard mayReview, selection?.freeze() != nil else { return }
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
        guard mayChoose, reviewing, plan?.generation == generation,
              let frozen = selection?.consume(id) else { return }
        reset()
        work = .moving
        let task = Task.detached(priority: .userInitiated) {
            Result { try Review.moveToTrash(frozen.entries) }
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
                self.leftovers = false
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
                    self.leftovers = false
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
