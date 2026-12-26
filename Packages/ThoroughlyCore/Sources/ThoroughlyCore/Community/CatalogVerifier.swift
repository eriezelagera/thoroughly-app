import CryptoKit
import Foundation

/// The app owns all trusted keys. A signed asset carries no authority to
/// replace one. Previous epochs can authenticate local history only.
struct CatalogVerifier: Sendable {
    let keys: [Int: Data]

    func open(_ bytes: Data, after previous: CatalogManifest? = nil, cached: Bool = false) throws -> CatalogManifest {
        let signed = try CatalogJSON.decode(SignedCatalog.self, bytes)
        guard cached || signed.epoch == keys.keys.max(), let raw = keys[signed.epoch],
              try Curve25519.Signing.PublicKey(rawRepresentation: raw)
                .isValidSignature(signed.signature, for: signed.manifest) else { throw PluginIssue("signature") }
        let value = try CatalogJSON.decode(CatalogManifest.self, signed.manifest)
        guard value.schema == 1, value.sequence > (previous?.sequence ?? 0),
              (1...128).contains(value.releases.count),
              value.releases.starts(with: previous?.releases ?? []),
              Set(value.revoked).isSuperset(of: previous?.revoked ?? []),
              Set(value.revoked).count == value.revoked.count else { throw PluginIssue("catalog history") }
        var highest = [String: [Int]](), seen = Set<String>(), locations = Set<String>()
        for entry in value.releases {
            guard PluginValidator.matches(entry.id, Contribution.idPattern),
                  let version = PluginValidator.version(entry.version), entry.version.split(separator: ".").count == 3,
                  (highest[entry.id] ?? []).lexicographicallyPrecedes(version),
                  PluginValidator.matches(entry.commit, "[a-f0-9]{40}"),
                  locations.insert(entry.commit + "/" + entry.id).inserted,
                  PluginValidator.matches(entry.digest, "[a-f0-9]{64}"), seen.insert(entry.digest).inserted
            else { throw PluginIssue("release") }
            highest[entry.id] = version
        }
        guard highest.count <= 32, seen.isSuperset(of: value.revoked) else { throw PluginIssue("revocations") }
        return value
    }
}

struct SignedCatalog: Codable {
    let epoch: Int
    let manifest, signature: Data
}

struct CatalogManifest: Codable, Sendable, Equatable {
    let schema, sequence: Int
    let releases: [CatalogRelease]
    let revoked: [String]

    /// A revoked newest release never implicitly promotes a prior revision.
    var available: [CatalogRelease] {
        var seen = Set<String>()
        return releases.reversed().filter { seen.insert($0.id).inserted && !revoked.contains($0.digest) }
            .sorted { $0.id < $1.id }
    }
}

struct CatalogRelease: Codable, Sendable, Equatable {
    let id, version, commit, digest: String

    static func digest(_ bytes: Data) -> String {
        SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }

    func verify(_ bytes: Data) throws -> Contribution {
        guard bytes.count <= 65536, Self.digest(bytes) == digest else { throw PluginIssue("asset digest") }
        let value = try Contribution.validate(bytes)
        guard value.document.id == id, value.document.version == version else { throw PluginIssue("asset identity") }
        return value
    }
}
