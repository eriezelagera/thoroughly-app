import Foundation
import Testing
@testable import ThoroughlyCore

struct TemplateCodecTests {
    @Test func incompleteTemplatesAreForEditingOnly() throws {
        for example in [false, true] {
            var document = PluginDocument.draft(example: example)
            document.application.bundleID = ""
            let text = try TemplateCodec.editorText(document)
            #expect(text.contains("bundleID: \"\""))
            if !example { #expect(text.contains("components: []")) }
            #expect(throws: PluginIssue.self) { try TemplateCodec.decode(text) }
            #expect(throws: PluginIssue.self) { try TemplateCodec.encode(document) }
            #expect(throws: PluginIssue.self) { try document.json() }
        }
    }

    @Test func fullRoundTripAndLimits() throws {
        let bytes = try paper([(#""bundleID":"#, #""minimumVersion":"1.2","bundleID":"#),
                               (#""mode":"#, #""maximumOS":"34","mode":"#)])
        let document = try PluginValidator.personal(bytes).document
        let text = try TemplateCodec.encode(document)
        let copy = try TemplateCodec.decode(text)
        #expect(document == copy)
        #expect(try PluginValidator.personal(copy.json()).document == document)
        #expect(throws: PluginIssue.self) { try TemplateCodec.decode(String(repeating: "x", count: 65537)) }
    }

    @Test func restrictedSyntaxOnly() throws {
        let text = try TemplateCodec.encode(PluginValidator.personal(paper()).document)
        for bad in ["---\n", "...\n", "id: \"duplicate\"\n", "!!tag ", "&ref ", "*alias ", "<<: ", "# note\n"] {
            #expect(throws: PluginIssue.self) { try TemplateCodec.decode(bad + text) }
        }
        for bad in ["$HOME", "{{path}}", "../x", "*all", "!eval", "&x", "a\\nb"] {
            #expect(throws: PluginIssue.self) {
                try TemplateCodec.decode(text.replacingOccurrences(of: "Thumbnails", with: bad))
            }
        }
        for suffix in ["---", "name: \"B\"", "    id: \"again\"", "    extra: 5"] {
            #expect(throws: PluginIssue.self) { try TemplateCodec.decode(text + "\n" + suffix) }
        }
    }

    @Test func legacyRequiresExplicitMappingAndExtension() throws {
        let text = """
        schemaVersion: 1
        app: "Paper Studio"
        rule: "Preview thumbnails"
        root: userCaches
        folder: "com.paperstudio.mac/Thumbnails"
        minimumAgeDays: 30
        """
        #expect(throws: PluginIssue.self) { try TemplateCodec.decode(text) }
        let draft = try TemplateCodec.legacy(text)
        #expect(draft.application.bundleID == "com.paperstudio.mac")
        #expect(draft.rules.first?.components == ["Thumbnails"])
        #expect(draft.rules.first?.extensions.isEmpty == true)
        #expect(throws: PluginIssue.self) { try draft.json() }
        for path in ["Thumbnails", "/Library/Caches", "com.paperstudio.mac/../Thumbnails"] {
            #expect(throws: PluginIssue.self) {
                try TemplateCodec.legacy(text.replacingOccurrences(of: "com.paperstudio.mac/Thumbnails", with: path))
            }
        }
    }
}
