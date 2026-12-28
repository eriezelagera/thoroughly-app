// Empty-state UI fixture. Only compiled into the isolated test bundle.
import ThoroughlyCore

/// Shadows the imported review service in the fixture executable only.
enum Review {
    static let stagingHelp = "Fixture staging unavailable"
    static func recoveryMessage(_ error: Error) -> String { stagingHelp }
    /// Return a deterministic empty inventory without accessing the user's caches.
    static func scan(_ request: ScanRequest, using coordinator: ScanCoordinator) async -> ScanSnapshot {
        RecoveryFixture.inventory(request)
    }

    static func recover() throws -> Receipt? { try RecoveryFixture.recover() }
    static func dismiss(_ receipt: Receipt) throws { try RecoveryFixture.dismiss(receipt) }

    /// Accept only the generated targets allowed by the active fixture scenario.
    static func withExclusionChange(_ update: () throws -> Void) throws { try update() }

    static func moveToTrash(_ entries: [Entry], exclusions: ReviewExclusions) throws -> Receipt {
        try RecoveryFixture.simulate(entries)
    }
}
