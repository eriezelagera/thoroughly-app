import Foundation
import Testing
@testable import ThoroughlyCore

struct VersionedResourcesTests {
    @Test func versionTwoStaysOutsideTheVersionOneReader() throws {
        let revision = try PluginValidator.personal(paper())
        let template = try TemplateCodec.encode(revision.document)
        #expect(try TemplateCodec.decode(template) == revision.document)
        let upgraded = template.replacingOccurrences(of: "schemaVersion: 1", with: "schemaVersion: 2")
        #expect(throws: PluginIssue.self) { try TemplateCodec.decode(upgraded) }
        for name in ["manager", "application"] {
            let url = plugins.appending(path: "fixtures/v2/\(name).json")
            let bytes = try Data(contentsOf: url)
            #expect(throws: PluginIssue.self) { try PluginValidator.personal(bytes) }
            #expect(throws: PluginIssue.self) { try BuiltinCatalog.reviewed(bytes) }
        }
        #expect(try PluginValidator.personal(revision.bytes).bytes == revision.bytes)
    }

    @Test func renderedPromptsMatchTheOriginalRequests() throws {
        let prompts = try #require(InsightPrompts.bundled)
        let tasks: [(InsightTask, String)] = [
            (.classify, "Classify the item."),
            (.explain, "Explain likely purpose and rebuilding impact."),
            (.discover, "Find possible relationships and suggest a category for this item.")
        ]
        for (task, text) in tasks {
            let input = InsightInput(task: task, type: .web, age: nil, size: nil, peer: nil,
                                     context: nil, usesPluginChoices: false)
            #expect(input.prompt == text + " type=web")
        }
        var web = ExplanationContext(topic: .web)
        web.formats = [.scripts, .images]
        let purpose = #"Start with "A page can reuse images and scripts" and end with "to load faster" without a comma."#
        let impact = #"Start with "Downloading them again" and describe a possible delay such as "may take time"."#
        #expect(web.purposeGuide == purpose)
        #expect(web.impactGuide == impact)
        #expect(web.instructions == """
            Explain these files in plain English using only the supplied terms.
            Write one short sentence per field. End each with a period.
            Purpose: \(purpose)
            Impact: \(impact)
            Age is modification time only. Never infer last use, name an app or folder, give cleanup
            advice or claim safety. No numbers or markup.
            """)
        #expect(prompts.interpretation == """
            Choose the interpretation supported by the supplied category. A web category indicates
            cached website resources that may need to download again. It says nothing about sign-ins,
            cookies or browsing history. Render and thumbnail patterns can be related previews.
            Previews and build files may take time to regenerate. Size and age never establish purpose.
            Choose uncertainty if evidence is insufficient. Never infer last use or recommend actions.
            """)
    }

    @Test func promptsFailClosedIndependentlyOfTheCatalog() throws {
        let bytes = try #require(CoreResource.prompts.read())
        #expect(InsightPrompts.reviewed(bytes) != nil)
        let changed = String(decoding: bytes, as: UTF8.self)
            .replacingOccurrences(of: "Classify the item.", with: "Classify {{path}}.")
        for invalid: Data? in [nil, Data(), Data([0xff]), Data(repeating: 32, count: 65_537),
                              bytes + Data([32]), Data(changed.utf8), BuiltinCatalog.resource()] {
            #expect(InsightPrompts.reviewed(invalid) == nil)
        }
        try Sandbox().run { s in
            let base = s.root.appending(path: "ThoroughlyCore_ThoroughlyCore.bundle")
            let dir = base.appending(path: "Contents/Resources/Prompts")
            let fm = FileManager.default
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let path = dir.appending(component: "v1.json")
            let resource = CoreResource.prompts
            #expect(resource.testResource(products: s.root.path) == nil)
            try bytes.write(to: path)
            #expect(resource.testResource(products: s.root.path, unhosted: false) == bytes)
            let other = base.appending(component: "copy.json")
            try fm.moveItem(at: path, to: other)
            try fm.createSymbolicLink(at: path, withDestinationURL: other)
            #expect(resource.testResource(products: s.root.path) == nil)
        }
        _ = try BuiltinCatalog.reviewed(BuiltinCatalog.resource())
    }
}
