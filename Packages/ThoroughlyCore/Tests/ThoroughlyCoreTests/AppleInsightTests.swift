import Foundation
import Testing
@testable import ThoroughlyCore

/// A single consented, synthetic batch. No real app preference is read or written.
struct AppleInsightTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["THOROUGHLY_SYNTHETIC_AFM"] == "I_AGREE_SYNTHETIC_ONLY"))
    func syntheticModel() async throws {
        let provider = AppleInsightProvider()
        print("Model check", ProcessInfo.processInfo.operatingSystemVersionString, Locale.current.identifier)
        if let reason = provider.unavailable {
            print("Unavailable", reason.message)
            Issue.record("No eligible on-device model")
            return
        }
        print("On-device model available")
        let f = PaperStudio()
        try f.prepare()
        defer { f.dispose() }
        let scope = try await f.store.discover(f.app)
        for folder in scope.folders {
            let facts = InsightFacts(folder, in: scope)
            let tasks: [InsightTask] = folder.name == "RenderPreviews" ? InsightTask.allCases : [.classify]
            for task in tasks {
                let input = try #require(facts.input(for: task))
                do {
                    let answer = try await provider.generate(input)
                    let result = try input.validate(answer)
                    #expect(!result.evidence.isEmpty)
                    #expect(folder.canInclude || (answer.kind == .unknown && result.label == nil))
                    print("Bounded", folder.name, task.rawValue, answer.kind.rawValue,
                          answer.reference.rawValue, answer.impact.rawValue)
                } catch let failure as InsightFailure {
                    print("Fallback", folder.name, task.rawValue, failure.message)
                    Issue.record("No validated answer for the synthetic case")
                }
            }
        }
    }
}
