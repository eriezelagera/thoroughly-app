import CryptoKit
import Foundation

/// The text revision is independent of plugin versions and cannot be supplied by a plugin.
struct InsightPrompts: Decodable, Sendable {
    private static let digest = "36721705154d808af0122c06d8b7d1f07dacea1009cf67640ba2692a5c34ccf0"
    static let bundled = reviewed(CoreResource.prompts.read())

    private let schemaVersion: Int
    private let version: String
    private let explain, classify, discover: String
    let instructions, purposeGuide, impactGuide, interpretation: String

    static func reviewed(_ data: Data?) -> Self? {
        guard let data, (1...65536).contains(data.count),
              SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == digest,
              let prompts = try? JSONDecoder().decode(Self.self, from: data),
              prompts.schemaVersion == 1, prompts.version == "1.0.0" else { return nil }
        return prompts
    }

    func instruction(for task: InsightTask) -> String {
        switch task {
        case .explain: explain
        case .classify: classify
        case .discover: discover
        }
    }
}
