import Foundation
import Testing
@testable import ThoroughlyCore

struct ContributionTests {
    @Test func exportRebuildsWithOnlyAgeAndRuleCount() throws {
        var doc = PluginDocument.draft(example: true)
        let privateName = "CanaryPrivate"
        doc.name = privateName
        doc.id = "personal.canary"
        doc.application.bundleID = "local.CanaryPrivate"
        doc.rules[0].components = [privateName]
        doc.rules[0].extensions = [privateName]
        doc.rules[0].purpose = privateName
        doc.rules[0].minimumAgeDays = 42
        let bytes = try Contribution.redacted(doc)
        let text = String(decoding: bytes, as: UTF8.self)
        #expect(!text.localizedCaseInsensitiveContains("canary"))
        let value = try Contribution.validate(bytes)
        let raw = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        #expect(raw["schemaVersion"] as? Int == 1)
        #expect(raw["rules"] != nil && raw["submission"] != nil && raw["document"] == nil)
        let slug = Data(text.replacingOccurrences(of: "community.example", with: "paper-studio").utf8)
        #expect(try Contribution.validate(slug).document.id == "paper-studio")
        #expect(value.document.rules[0].minimumAgeDays == 42)
        #expect(throws: (any Error).self) { try PluginDocument.importing(bytes) }
        for (before, after) in [("community.example", "builtin.example"), ("preview.heic", "/Users/Private/file"),
                                ("Example Team", ""), ("Thumbnails", "Recovery"), ("userCaches", "Documents"),
                                ("\"author\":", "\"author\":\"A\",\"author\":"), ("1.0.0", "1.0")] {
            let malformed = text.replacingOccurrences(of: before, with: after)
            #expect(malformed != text)
            #expect(throws: (any Error).self) { try Contribution.validate(Data(malformed.utf8)) }
        }
    }
}
