import Darwin
import Foundation

/// Created only for a known, otherwise inspectable rule. A picker result cannot create a target.
public struct InspectionTarget: Sendable {
    public let url: URL
    private let ancestors: [PathSafety.Identity]
    private let identity: PathSafety.Identity

    /// Only a prior supported scan may nominate a rule. Preserve its full overlap index.
    struct Scope: Sendable {
        let rule: Rule
        let boundaries: EligibilityPolicy.Boundaries
        let dropped: URL?
        let mode: ScanRequest.Mode
        var pluginToken: Data?
        var excludedLocations: Set<ScanLocation> = []
        var excludedPaths: Set<String> = []
    }
    let scope: Scope?

    init?(_ url: URL, scope: Scope? = nil) {
        guard url.isFileURL, !PathSafety.protectedComponent(url),
              let pair = try? PathSafety.withTarget(url.deletingLastPathComponent(), { fd, chain in
                  var info = stat()
                  guard fstatat(fd, url.lastPathComponent, &info, AT_SYMLINK_NOFOLLOW) == 0,
                        info.st_mode & S_IFMT == S_IFDIR, info.st_uid == getuid(),
                        info.st_dev == chain.last?.device, info.st_mode & 0o022 == 0 else { throw Check.unsafe }
                  return (chain, PathSafety.Identity(info))
              }) else { return nil }
        self.url = url
        self.scope = scope
        ancestors = pair.0
        identity = pair.1
    }

    public func accepts(_ candidate: URL) -> Bool {
        guard candidate.isFileURL, candidate.path.utf8.elementsEqual(url.path.utf8),
              let now = InspectionTarget(candidate) else { return false }
        return identity == now.identity && ancestors == now.ancestors
    }

    public var readable: Bool {
        accepts(url) && (try? PathSafety.withTarget(url) { _, _ in true }) == true
    }
}
