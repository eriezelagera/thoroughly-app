import Foundation

/// Only the signed index lives at a moving ref. Release URLs are constructed
/// locally from verified, fixed alphabets. No request depends on installed apps.
struct CatalogClient: Sendable {
    static let repository = "https://raw.githubusercontent.com/eriezelagera/thoroughly-app/"
    static let index = URL(string: repository + "main/Plugins/catalog-v1.json")!
    let verifier: CatalogVerifier
    let transport: @Sendable (URL) async throws -> Data

    init(verifier: CatalogVerifier, transport: @escaping @Sendable (URL) async throws -> Data = download) {
        self.verifier = verifier
        self.transport = transport
    }

    func fetch(_ entry: CatalogRelease? = nil) async throws -> Data {
        let url: URL
        if let entry {
            guard PluginValidator.matches(entry.commit, "[a-f0-9]{40}"),
                  PluginValidator.matches(entry.id, Contribution.idPattern),
                  let asset = URL(string: Self.repository + entry.commit + "/Plugins/community/" + entry.id + ".json")
            else { throw PluginIssue("asset URL") }
            url = asset
        } else { url = Self.index }
        try Task.checkCancellation()
        let bytes = try await transport(url)
        try Task.checkCancellation()
        guard (1...65536).contains(bytes.count) else { throw PluginIssue("response size") }
        return bytes
    }

    static func accept(_ response: URLResponse, expected: URL) -> Bool {
        guard let http = response as? HTTPURLResponse else { return false }
        return http.statusCode == 200 && http.url == expected && http.expectedContentLength <= 65536
    }

    private static func download(_ url: URL) async throws -> Data {
        let config = URLSessionConfiguration.ephemeral
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.timeoutIntervalForResource = 30
        let session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (stream, response) = try await session.bytes(from: url)
        guard accept(response, expected: url) else { throw PluginIssue("response") }
        var data = Data()
        for try await byte in stream {
            guard data.count < 65536 else { throw PluginIssue("response size") }
            data.append(byte)
        }
        return data
    }

    final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                        completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
            completionHandler(challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust
                              ? .performDefaultHandling : .cancelAuthenticationChallenge, nil)
        }
    }
}
