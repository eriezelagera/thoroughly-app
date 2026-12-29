#if !APP_STORE && !LEGACY_REVIEW
import Foundation
@testable import ThoroughlyCore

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

/// Only the staged Debug app imports Core's internal proposal builder.
private actor FixtureInsights: InsightProvider {
    nonisolated var unavailable: InsightFailure? { CommandLine.arguments.contains("--ai-unavailable") ? .service : nil }
    private var returnedLateAnswer = false

    func generate(_ input: InsightInput) async throws -> InsightProposal {
        let args = CommandLine.arguments
        if input.task == .explain && args.contains("--fixture-prose") {
            if args.contains("--discovery") {
                return try input.generated(purpose: "The app can reuse previews, for faster display.,",
                                           impact: "Regenerating them may take time.")
            }
            if args.contains("--cancel-late") && !returnedLateAnswer {
                do {
                    try await Task.sleep(for: .seconds(20))
                    throw InsightFailure.timeout
                } catch is CancellationError {
                    // Simulate a provider that returns a valid answer after cancellation.
                    // Only a subsequent request can produce the expected retry text.
                    returnedLateAnswer = true
                    return try input.generated(purpose: "A page can reuse saved images to load faster.",
                                               impact: "Downloading them again may take extra time.")
                }
            }
            return try input.generated(purpose: "A page can reuse images, to load faster.,",
                impact: args.contains("--mismatch") ? "Regenerating them may take time." : "Downloading them again may take time.")
        }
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
