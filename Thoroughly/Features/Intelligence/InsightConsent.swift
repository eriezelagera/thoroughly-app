#if !APP_STORE && !LEGACY_REVIEW
import Foundation
import Observation
import ThoroughlyCore

/// App-wide, main-actor consent. The preference lives only in the named persistent
/// domain. Argument defaults and system settings cannot grant permission.
@MainActor @Observable
final class InsightConsent {
    static let key = "OnDeviceAIDisclosure"
    private static let version = "v2-explain-formats-quantity"
    private let domain: String
    private let preferences: UserDefaults?
    private let provider: any InsightProvider
    private let timeout: Duration
    private(set) var enabled = false
    private var owner: UUID?
    private var generation: UUID?
    private var result: InsightResult?
    private var failure: InsightFailure?
    private var task: Task<Void, Never>?
    private var timer: Task<Void, Never>?

    init(domain: String, provider: any InsightProvider, timeout: Duration = .seconds(30)) {
        self.domain = domain
        self.provider = provider
        self.timeout = timeout
        preferences = Self.store(for: domain)
        refresh()
    }

    /// Foundation rejects the running app's own identifier as a suite name.
    static func store(for domain: String) -> UserDefaults? {
        guard !domain.isEmpty, domain != UserDefaults.globalDomain else { return nil }
        return domain == Bundle.main.bundleIdentifier ? .standard : UserDefaults(suiteName: domain)
    }

    private var agreed: Bool {
        preferences?.persistentDomain(forName: domain)?[Self.key] as? String == Self.version
    }

    func refresh() {
        let current = agreed
        if enabled != current {
            reset()
            enabled = current
        }
    }

    func setEnabled(_ value: Bool) {
        reset()
        enabled = false
        guard let preferences else { return }
        if value {
            preferences.set(Self.version, forKey: Self.key)
            enabled = agreed
        } else {
            preferences.removeObject(forKey: Self.key)
        }
    }

    var unavailable: InsightFailure? { enabled ? provider.unavailable : nil }
    var settingsStatus: String {
        guard enabled else { return String(localized: "Off") }
        switch unavailable {
        case nil: return String(localized: "Ready")
        case .downloading: return String(localized: "Setting up")
        default: return String(localized: "Unavailable")
        }
    }
    var status: String {
        if !enabled { return String(localized: "On-device AI is off") }
        return unavailable?.message ?? String(localized: "On-device AI is on")
    }

    func running(_ id: UUID) -> Bool { owner == id && generation != nil }
    func answer(for id: UUID) -> InsightResult? { owner == id ? result : nil }
    func problem(for id: UUID) -> InsightFailure? { owner == id ? failure : nil }

    /// One explicit click owns one request. Supersession, timeout and navigation retire the
    /// token before cancellation. Even a non-cooperative provider cannot publish a late reply.
    func start(_ input: InsightInput, for id: UUID, isCurrent: @escaping @MainActor () -> Bool = { true }) {
        refresh()
        guard enabled, !running(id) else { return }
        reset()
        owner = id
        if let unavailable { failure = unavailable; return }
        let token = UUID()
        generation = token
        task = Task { [weak self, provider] in
            self?.refresh()
            guard self?.generation == token, !Task.isCancelled else { return }
            guard isCurrent() else { self?.clear(id); return }
            do {
                let proposal = try await provider.generate(input)
                guard self?.generation == token else { return }
                guard isCurrent() else { self?.clear(id); return }
                let answer = try input.validate(proposal)
                self?.finish(token, .success(answer))
            } catch {
                self?.finish(token, .failure(error as? InsightFailure ?? .failed))
            }
        }
        timer = Task { [weak self, timeout] in
            do { try await Task.sleep(for: timeout) } catch { return }
            self?.finish(token, .failure(.timeout))
        }
    }

    private func finish(_ token: UUID, _ response: Result<InsightResult, InsightFailure>) {
        guard generation == token else { return }
        refresh()
        guard enabled else { return }
        stop()
        switch response {
        case .success(let answer): result = answer
        case .failure(let reason): failure = reason
        }
    }

    private func stop() {
        generation = nil
        task?.cancel()
        timer?.cancel()
        task = nil
        timer = nil
    }

    func clear(_ id: UUID) {
        if owner == id { reset() }
    }

    private func reset() {
        stop()
        owner = nil
        result = nil
        failure = nil
    }

    func waitForResponse() async { await task?.value }
}
#endif
