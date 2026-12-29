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
        // Only synthetic entries. Assert generated prose reached the renderer without logging it.
        let scan = ScanRequest()
        let rows = [84, 56, 20].enumerated().map { index, size in
            let rule = Rule("Safari", "Website Cache", URL(fileURLWithPath: "/Example/image\(index).webp"),
                            "", unit: .independentFile, payload: .web)
            return Entry(rule: rule, bytes: Int64(size) * 1_000_000, files: 1,
                         modified: scan.timestamp.addingTimeInterval(-60 * 86400),
                         block: nil, fingerprint: Data(), chain: [])
        }
        let summary = try #require(InsightFacts(summary: ReviewGroup(id: "Images", rows: rows), scan: scan))
        let web = try #require(summary.input(for: .explain))
        do {
            let response = try await provider.generate(web)
            let prose = try #require(response.explanation)
            print("Generated web fields received")
            let result = try web.validate(response)
            let context = try #require(web.context)
            let expected = try context.validate(purpose: prose.purpose, impact: prose.impact)
            let matches = result.text == expected
            #expect(matches)
            #expect(result.text != web.offlineExplanation && result.label == nil)
            print("Generated synthetic web summary validated")
        } catch let failure as InsightFailure {
            print("Fallback", "web", failure.message)
            Issue.record("No validated synthetic web summary")
        }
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
                    if answer.explanation != nil { print("Generated preview fields received") }
                    let result = try input.validate(answer)
                    if task == .explain {
                        #expect(answer.explanation != nil)
                        #expect(result.text != input.offlineExplanation && result.label == nil)
                    }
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
