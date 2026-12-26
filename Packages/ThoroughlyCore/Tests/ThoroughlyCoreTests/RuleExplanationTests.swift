import Foundation
import Testing
@testable import ThoroughlyCore

struct RuleExplanationTests {
    @Test func attributedAndUntrusted() throws {
        let revision = try PluginValidator.personal(paper())
        let explanation = revision.explanation(for: revision.document.rules[1])
        #expect(explanation.pattern.contains("*.heic"))
        #expect(explanation.source.contains("Paper Studio") && explanation.source.contains("1.0.0"))
        #expect(explanation.purpose.contains("small images"))
        #expect(explanation.impact.contains("longer"))
        #expect(explanation.disclaimer.contains("unverified"))
    }

    @Test func rejectsActiveOrMisleadingText() throws {
        for value in ["", " ", "Grant access", "Allow Full Disk Access", "Enter your password",
                      "Always safe to delete", "Deletion is guaranteed safe", "Enable permissions",
                      "https://example.org", "example.com", "www.example.org", "mailto:test",
                      "**strong**", "[go](link)", "<script>", "click Allow", "sudo rm",
                      #"text\u202Eabc"#, #"a\nb"#, String(repeating: "a", count: 281)] {
            let data = try paper([("Stores small images for the page grid.", value)])
            #expect(throws: PluginIssue.self) { try PluginValidator.personal(data) }
        }
        let missing = try paper([(#""purpose": "Stores small images for the page grid.","#, "")])
        #expect(throws: PluginIssue.self) { try PluginValidator.personal(missing) }
        let fallback = RuleExplanation.fallback(pattern: "*.heic")
        #expect(fallback.disclaimer.contains("unverified"))
        #expect(fallback.pattern.contains("*.heic"))
    }
}
