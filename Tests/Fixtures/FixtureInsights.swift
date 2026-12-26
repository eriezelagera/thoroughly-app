#if !APP_STORE && !LEGACY_REVIEW
import Foundation
import ThoroughlyCore

/// A fresh test domain per generated UUID. Never touch app consent or the real model.
@MainActor
enum InsightEnvironment {
    static let consent: InsightConsent = {
        let args = CommandLine.arguments
        let id = args.firstIndex(of: "--journal").flatMap { args.dropFirst($0 + 1).first }
            .flatMap(UUID.init(uuidString:)) ?? UUID()
        return InsightConsent(domain: "local.thoroughly.EmptyFixture." + id.uuidString,
                              provider: FixtureInsights())
    }()
}

private struct FixtureInsights: InsightProvider {
    var unavailable: InsightFailure? { CommandLine.arguments.contains("--ai-unavailable") ? .service : nil }
    func generate(_ input: InsightInput) async throws -> InsightProposal {
        try await Task.sleep(for: .milliseconds(300))
        if input.task == .discover {
            return .init(kind: .preview, impact: .rebuild, reference: .pair)
        }
        return .init(kind: .unknown, impact: .unknown, reference: .type)
    }
}
#endif
