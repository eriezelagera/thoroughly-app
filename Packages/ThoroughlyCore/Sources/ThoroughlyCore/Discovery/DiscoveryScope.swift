import Foundation

/// One in-memory observation. No inspection grant, move unit or Codable representation.
public struct DiscoveryScope: Sendable {
    public enum Reason: Sendable { case pattern, protected, unknown }

    public struct File: Sendable, Equatable {
        public let url: URL
        public let length, allocated: Int64
        public let modified: Date
        let createdOrChanged: Date?
        let identity: PathSafety.Identity

        public func matchesAge(days: Int, at observed: Date) -> Bool {
            Self.matchesAge(createdOrChanged: createdOrChanged, modified: modified, days: days, at: observed)
        }

        // A recently copied file can retain an old modification time.
        static func matchesAge(createdOrChanged: Date?, modified: Date, days: Int, at observed: Date) -> Bool {
            guard let createdOrChanged, (1...365).contains(days) else { return false }
            return observed.timeIntervalSince(max(createdOrChanged, modified)) >= Double(days * 86400)
        }
    }

    public struct Folder: Identifiable, Equatable, Sendable {
        public struct ID: Hashable, Sendable {
            let generation: UUID
            let url: URL
        }
        public let id: ID
        public let files: [File]
        public let reason: Reason
        public let nestedCount: Int
        public var url: URL { id.url }
        public var name: String { url.lastPathComponent }
        public var canInclude: Bool { reason == .pattern }
        public var length: Int64 { files.reduce(0) { $0 + $1.length } }
        public var allocated: Int64 { files.reduce(0) { $0 + $1.allocated } }
        let chain: [PathSafety.Identity]
    }

    public let app: URL
    public let observed: Date
    public let folders: [Folder]
    public var bundleID: String { installation.bundleID }
    public var length: Int64 { folders.reduce(0) { $0 + $1.length } }
    let generation: UUID
    let installation: RuleResolver.Installation
    let appIdentity: PathSafety.Identity
    let root: [PathSafety.Identity]
    let state: PluginStore.State
}

public enum DiscoveryIssue: LocalizedError, Equatable {
    case identity, inventory, conflict, inUse, supported, denied, limit, unavailable, changed, selection
    public var errorDescription: String? {
        switch self {
        case .identity: String(localized: "Couldn’t verify this app and its version. Choose an installed application.")
        case .inventory: String(localized: "App inventory is incomplete. Check the installation before discovering again.")
        case .conflict: String(localized: "Multiple installations or a related helper make this app’s identity uncertain.")
        case .inUse: String(localized: "In use. Discover again after the app is idle.")
        case .supported: String(localized: "This app already has a rule. Use Scan and Filter or check Cleaning Plugins.")
        case .denied: String(localized: "Access needed. App metadata couldn’t be read. Skip this app or try again when available.")
        case .limit: String(localized: "Scan limit reached. Incomplete results can’t create a plugin.")
        case .unavailable: String(localized: "Protected or unavailable location. No plugin can be created.")
        case .changed: String(localized: "App, folder or plugin evidence changed. Discover again and review the new results.")
        case .selection: String(localized: "Select only verified cache patterns from this discovery.")
        }
    }
}
