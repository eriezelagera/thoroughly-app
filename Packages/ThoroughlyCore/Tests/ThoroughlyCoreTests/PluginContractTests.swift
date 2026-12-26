import Foundation
import Testing
@testable import ThoroughlyCore

let plugins = (0..<5).reduce(URL(fileURLWithPath: #filePath)) { u, _ in u.deletingLastPathComponent() }
    .appendingPathComponent("Plugins")
func paper(_ replacing: [(String, String)] = []) throws -> Data {
    let source = try String(contentsOf: plugins.appendingPathComponent("templates/personal.json"), encoding: .utf8)
    return Data(replacing.reduce(source) { $0.replacingOccurrences(of: $1.0, with: $1.1) }.utf8)
}

struct PluginContractTests {
    @Test func acceptedRevision() throws {
        let bytes = try paper()
        let revision = try PluginValidator.personal(bytes)
        #expect(revision.bytes == bytes)
        #expect(revision.document.rules.count == 2)
        #expect(revision.document.mode == .standard)
        #expect(try PluginValidator.personal(JSONEncoder().encode(revision.document)).document == revision.document)
    }

    @Test func conformanceCorpus() throws {
        let files = try FileManager.default.contentsOfDirectory(at: plugins.appendingPathComponent("fixtures"),
                                                               includingPropertiesForKeys: nil)
        #expect(files.count >= 4)
        for file in files where file.pathExtension == "json" {
            let raw = try Data(contentsOf: file)
            #expect(throws: PluginIssue.self) { try PluginValidator.personal(raw) }
        }
    }

    @Test func hostileRevisionHasAFieldAndNeverPartiallyActivates() throws {
        for (before, after) in [
            (#""schemaVersion": 1"#, #""schemaVersion": 2"#),
            (#""schemaVersion": 1"#, #""schemaVersion": 1.0"#),
            (#""bundleID":"#, #""bund\u006ceID":"x.y","bundleID":"#),
            (#""name":"#, #""trust":"builtin","name":"#),
            (#""name":"#, #""name":null,"name":"#),
            (#""application":"#, #""processes":[],"application":"#),
            (#""root":"#, #""move":true,"root":"#),
            ("personal.paperstudio", "builtin.paperstudio"), ("com.paperstudio.mac", "../tmp"),
            ("com.paperstudio.mac", "demo"), ("1.0.0", "1.0.0;ls"), ("userCaches", "/Library"),
            ("Thumbnails", "renderpreviews"), ("Thumbnails", "**"), ("Thumbnails", "."),
            ("Thumbnails", "$HOME"), ("Thumbnails", "x/y"), ("Thumbnails", "file:abc"),
            ("Thumbnails", #"a\\b"#), ("Thumbnails", #"a\u0000b"#), ("Thumbnails", ""),
            ("Thumbnails", ".."), ("Thumbnails", "ab?"), ("Thumbnails", "(.+)"),
            ("pages", "render"), ("heic", "*.heic"), ("heic", "heic/heic"),
            (#""heic""#, #""heic","HEIC""#), ("30", "0"), ("30", "366"),
            ("30", "3e1"), ("standard", "hybrid"), ("standard", "intelligent"),
            (#""heic""#, (0..<17).map { "\"x\($0)\"" }.joined(separator: ",")),
            (#""Thumbnails""#, Array(repeating: "\"a\"", count: 13).joined(separator: ","))
        ] {
            let revision = try paper([(before, after)])
            do { _ = try PluginValidator.personal(revision); Issue.record("Accepted \(after)") }
            catch let error as PluginIssue { #expect(!error.field.isEmpty && !error.reason.isEmpty) }
        }
        let oversized = try paper() + Data(repeating: 32, count: 65536)
        #expect(throws: PluginIssue.self) { try PluginValidator.personal(oversized) }
    }

    @Test func optionalModesRequireCompatibleHostTasks() throws {
        for mode in ["intelligent", "hybrid"] {
            let bytes = try paper([(#""standard""#, "\"\(mode)\"," +
                #""intelligence":{"task":"explain","instructionID":"explain-v1","signals":["age"],"guidance":"Preview groups."}"#)])
            let revision = try PluginValidator.personal(bytes)
            #expect(revision.active == (mode == "hybrid"))
            let discovery = Data(String(decoding: bytes, as: UTF8.self)
                .replacingOccurrences(of: "explain", with: "discover").utf8)
            #expect(try PluginValidator.personal(discovery).active == (mode == "intelligent"))
            for unsafe in ["tools", "admin", "https://example.com", "run script"] {
                let text = String(decoding: bytes, as: UTF8.self).replacingOccurrences(of: "age\"", with: unsafe + "\"")
                #expect(throws: PluginIssue.self) { try PluginValidator.personal(Data(text.utf8)) }
            }
        }
    }
}

extension PluginContractTests {
    @Test func boundedVocabularyAndNormalization() throws {
        for (from, to) in [
            ("Thumbnails", "RENDERPREVIEWS"),
            ("Thumbnails", "ＲｅｎｄｅｒＰｒｅｖｉｅｗｓ"),
            (#""mode":"#, #""minimumOS":"15","maximumOS":"14","mode":"#),
            (#""mode":"#, #""minimumOS":"14.x","mode":"#),
            (#""mode":"#, #""mode": null,"mode":"#),
            ("Stores small images for the page grid.", "Removal can never cause data loss."),
            ("Stores small images for the page grid.", "Give this app elevated privileges."),
            ("Stores small images for the page grid.", "Please unlock the disk."),
            ("Stores small images for the page grid.", "Open System Settings."),
            ("Stores small images for the page grid.", "rm -rf caches"),
            ("Stores small images for the page grid.", "Remove these files now.")
        ] {
            let bytes = try paper([(from, to)])
            #expect(throws: PluginIssue.self) { try PluginValidator.personal(bytes) }
        }
        let unicode = try paper([("RenderPreviews", "Café"), ("Thumbnails", "Cafe\u{301}")])
        #expect(throws: PluginIssue.self) { try PluginValidator.personal(unicode) }

        var document = try #require(JSONSerialization.jsonObject(with: paper()) as? [String: Any])
        let rows = try #require(document["rules"] as? [[String: Any]])
        document["rules"] = (0..<33).map { i in
            var row = rows[0]
            row["id"] = "rule\(i)"
            row["components"] = ["Cache\(i)"]
            return row
        }
        let over = try JSONSerialization.data(withJSONObject: document)
        #expect(throws: PluginIssue.self) { try PluginValidator.personal(over) }
        let malformed = [Data([0xff]), Data("[]".utf8), Data("{}".utf8), try paper() + Data("{}".utf8)]
        for data in malformed {
            #expect(throws: PluginIssue.self) { try PluginValidator.personal(data) }
        }
    }
}
