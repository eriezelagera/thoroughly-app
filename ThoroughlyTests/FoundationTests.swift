import Foundation
import ThoroughlyCore
import XCTest

/// Unhosted tests inspect the product without opening a personal receipt.
final class FoundationTests: XCTestCase {
    private func product() throws -> Bundle {
        let products = Bundle(for: Self.self).bundleURL.deletingLastPathComponent()
        return try XCTUnwrap(Bundle(url: products.appendingPathComponent("Thoroughly.app")))
    }

    func testDirectIdentityAndResources() throws {
        let app = try product()
        XCTAssertEqual(app.bundleIdentifier, "com.prgrnnr.Thoroughly")
        XCTAssertEqual(app.object(forInfoDictionaryKey: "LSMinimumSystemVersion") as? String, "14.0")
        XCTAssertEqual(app.executableURL?.lastPathComponent, "Thoroughly")
        XCTAssertNotNil(app.url(forResource: "AppIcon", withExtension: "icns"))
        let url = try XCTUnwrap(app.url(forResource: "PrivacyInfo", withExtension: "xcprivacy"))
        let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil)
        let manifest = try XCTUnwrap(plist as? [String: Any])
        let entries = try XCTUnwrap(manifest["NSPrivacyAccessedAPITypes"] as? [[String: Any]])
        let defaults = entries.filter {
            $0["NSPrivacyAccessedAPIType"] as? String == "NSPrivacyAccessedAPICategoryUserDefaults"
        }
        XCTAssertEqual(defaults.count, 1)
        XCTAssertEqual(defaults.first?["NSPrivacyAccessedAPITypeReasons"] as? [String], ["CA92.1"])
        XCTAssertNotNil(app.url(forResource: "Localizable", withExtension: "strings"))
        XCTAssertFalse(Review.stagingHelp.isEmpty)
    }

    func testCatalogIsBundledDataOnly() throws {
        let base = try XCTUnwrap(product().resourceURL)
        let bytes = try Data(contentsOf: base.appending(path:
            "ThoroughlyCore_ThoroughlyCore.bundle/Contents/Resources/builtin/catalog.json"))
        let catalog = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        XCTAssertEqual(Set(catalog.keys), ["schemaVersion", "version", "rules"])
        XCTAssertEqual(catalog["schemaVersion"] as? Int, 1)
        let rules = try XCTUnwrap(catalog["rules"] as? [[String: Any]])
        XCTAssertEqual(rules.count, 17)
        for rule in rules {
            XCTAssertEqual(Set(rule.keys), ["id", "adapter", "components", "label", "note", "purpose", "impact"])
        }
        XCTAssertTrue(Catalog.available)
        XCTAssertEqual(Catalog.examples.map(\.title), ["Steam", "Codex"])
        XCTAssertEqual(Catalog.examples.map(\.relativePath),
                       ["Steam/config/htmlcache/Default/Cache", "Codex/Default/Cache/Cache_Data"])
    }
}
