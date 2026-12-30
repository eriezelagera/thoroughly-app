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
}
