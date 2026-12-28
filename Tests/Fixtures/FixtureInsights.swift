#if !APP_STORE && !LEGACY_REVIEW
import Foundation
import ThoroughlyCore

/// A fresh test domain per generated UUID. Never touch app consent or the real model.
@MainActor
enum InsightEnvironment {
    static let annotationTitle = "Simulated answer · Example data"
    static let domain: String = {
        let args = CommandLine.arguments
        let id = args.firstIndex(of: "--journal").flatMap { args.dropFirst($0 + 1).first }
            .flatMap(UUID.init(uuidString:)) ?? UUID()
        return "local.thoroughly.EmptyFixture." + id.uuidString
    }()
    static let consent = InsightConsent(domain: domain, provider: FixtureInsights())
}

private struct FixtureInsights: InsightProvider {
    var unavailable: InsightFailure? { CommandLine.arguments.contains("--ai-unavailable") ? .service : nil }
    func generate(_ input: InsightInput) async throws -> InsightProposal {
        try await Task.sleep(for: .milliseconds(300))
        if input.task == .discover {
            return .init(kind: .preview, impact: .rebuild, reference: .pair)
        }
        let web = InsightProposal(kind: .web, impact: input.task == .explain ? .rebuild : .unknown, reference: .type)
        if (try? input.validate(web)) != nil { return web }
        return .init(kind: .unknown, impact: .unknown, reference: .type)
    }
}
#endif
