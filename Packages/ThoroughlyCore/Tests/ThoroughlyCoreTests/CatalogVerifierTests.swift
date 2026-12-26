import CryptoKit
import Foundation
import Testing
@testable import ThoroughlyCore

struct SignedSample {
    let key = Curve25519.Signing.PrivateKey()
    var trust: CatalogVerifier { .init(keys: [1: key.publicKey.rawRepresentation]) }
    func commit(_ version: Int) -> String { String(repeating: String(version), count: 40) }

    func asset(_ version: Int = 1) throws -> Data {
        let original = try Contribution.redacted(.draft(example: true))
        let text = String(decoding: original, as: UTF8.self)
            .replacingOccurrences(of: "1.0.0", with: "\(version).0.0")
            .replacingOccurrences(of: "community.example", with: "community.paper")
            .replacingOccurrences(of: "\"heic\"", with: version == 1 ? "\"heic\"" : "\"heic\",\"png\"")
        return Data(text.utf8)
    }

    func release(_ version: Int = 1) throws -> CatalogRelease {
        .init(id: "community.paper", version: "\(version).0.0", commit: commit(version), digest: try CatalogRelease.digest(asset(version)))
    }

    func sign(_ releases: [CatalogRelease], sequence: Int = 1, revoked: [String] = [],
              epoch: Int = 1, schema: Int = 1) throws -> Data {
        let bytes = try CatalogJSON.encode(CatalogManifest(schema: schema, sequence: sequence, releases: releases, revoked: revoked))
        return try CatalogJSON.encode(SignedCatalog(epoch: epoch, manifest: bytes, signature: key.signature(for: bytes)))
    }
}

struct CatalogVerifierTests {
    @Test func exactBytesWrongKeyRotationAndRevocations() throws {
        let sample = SignedSample(), other = SignedSample()
        let first = try sample.release(), second = try sample.release(2)
        let bytes = try sample.sign([first])
        let trust = sample.trust
        let one = try trust.open(bytes)
        #expect(try first.verify(sample.asset()).author == "Example Team")
        #expect(throws: (any Error).self) { try first.verify(sample.asset(2)) }
        #expect(throws: (any Error).self) { try other.trust.open(bytes) }
        let envelope = try CatalogJSON.decode(SignedCatalog.self, bytes)
        let modified = SignedCatalog(epoch: 1, manifest: envelope.manifest + Data([32]), signature: envelope.signature)
        #expect(throws: (any Error).self) { try trust.open(CatalogJSON.encode(modified)) }
        for invalid in try [bytes, sample.sign([]), sample.sign([first], schema: 2),
                            sample.sign([second], sequence: 2), sample.sign([first, first], sequence: 2),
                            sample.sign([first, second]), sample.sign([first], sequence: 2, revoked: ["invalid"])] {
            #expect(throws: (any Error).self) { try trust.open(invalid, after: one) }
        }
        let rotated = CatalogVerifier(keys: [1: sample.key.publicKey.rawRepresentation, 2: other.key.publicKey.rawRepresentation])
        #expect(try rotated.open(bytes, cached: true) == one)
        #expect(throws: (any Error).self) { try rotated.open(sample.sign([first], sequence: 2), after: one) }
        let next = try rotated.open(other.sign([first, second], sequence: 2, revoked: [first.digest], epoch: 2), after: one)
        #expect(next.available == [second])
        #expect(throws: (any Error).self) {
            try rotated.open(other.sign([first, second], sequence: 3, epoch: 2), after: next)
        }
    }

    @Test func rejectsRedirectsAndOversizeTransport() async throws {
        let client = CatalogClient(verifier: SignedSample().trust) { url in
            #expect(url.absoluteString == "https://raw.githubusercontent.com/eriezelagera/thoroughly-app/main/Plugins/catalog-v1.json")
            return Data(repeating: 1, count: 65537)
        }
        await #expect(throws: (any Error).self) { try await client.fetch() }
        let url = CatalogClient.index
        try redirectDelegate(url)
        for destination in ["https://example.org/test", url.absoluteString + "?id=1", "http://raw.githubusercontent.com"] {
            let response = try #require(HTTPURLResponse(url: URL(string: destination)!, statusCode: 200, httpVersion: nil, headerFields: nil))
            #expect(!CatalogClient.accept(response, expected: url))
        }
        for status in [301, 302, 307, 308, 404] {
            let response = try #require(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil))
            #expect(!CatalogClient.accept(response, expected: url))
        }
    }

    private func redirectDelegate(_ url: URL) throws {
        let delegate: any URLSessionTaskDelegate = CatalogClient.NoRedirect()
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let response = try #require(HTTPURLResponse(url: url, statusCode: 307, httpVersion: nil, headerFields: nil))
        let invoked: Void? = delegate.urlSession?(session, task: session.dataTask(with: url),
            willPerformHTTPRedirection: response, newRequest: URLRequest(url: url)) { request in
            #expect(request == nil)
        }
        #expect(invoked != nil)
    }
}
