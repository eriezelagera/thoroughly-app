import Foundation

extension PluginStore {
    /// Admission can proceed while the registry is locked for a native call.
    /// This file stores only signed public metadata. It can veto a dispatch,
    /// never approve a plugin, replace the registry or authorize a move.
    private nonisolated func withHead<T>(_ body: (RegistryFiles) throws -> T) throws -> T {
        let directory = home.appending(path: "Library/Application Support/com.prgrnnr.Thoroughly.Catalog",
                                       directoryHint: .isDirectory)
        return try RegistryFiles.withLock(home: home, directory: directory, body)
    }

    /// The pending record is inert until verified. Bind it to the online
    /// epoch at receipt so a later app update cannot change its meaning.
    private struct Intent: Codable {
        let epoch: Int
        let response: Data
        let checksum: String

        init(_ bytes: Data, epoch: Int) {
            self.epoch = epoch
            response = bytes
            checksum = CatalogRelease.digest(Data(String(epoch).utf8) + bytes)
        }
    }

    private nonisolated func effectiveHead(_ files: RegistryFiles, using verifier: CatalogVerifier) throws -> Data? {
        let committed = try files.read("head")
        guard let raw = try files.read("pending") else { return committed }
        guard raw.count <= 90_000 else { throw Check.changed }
        let pending = try JSONDecoder().decode(Intent.self, from: raw)
        let bytes = pending.response
        guard let key = verifier.keys[pending.epoch], (1...65536).contains(bytes.count),
              Intent(bytes, epoch: pending.epoch).checksum == pending.checksum else { throw Check.changed }
        if bytes == committed { return committed }
        let old = try committed.map { try verifier.open($0, cached: true) }
        // Invalid, stale or conflicting responses cannot poison a good head.
        let pinned = CatalogVerifier(keys: [pending.epoch: key])
        guard (try? pinned.open(bytes, after: old)) != nil else { return committed }
        return bytes
    }

    func admit(_ signed: Data, using verifier: CatalogVerifier) throws -> CatalogManifest {
        try withHead { files in
            let committed = try files.read("head")
            let previous = try effectiveHead(files, using: verifier)
            let old = try previous.map { try verifier.open($0, cached: true) }
            // Never overwrite the only durable copy of a recovered decision.
            if let previous, previous != committed {
                try files.replace("head", expected: committed, data: previous) { _ in try self.admissionFault(.head) }
            }
            guard let epoch = verifier.keys.keys.max(), (1...65536).contains(signed.count) else { throw Check.unsafe }
            let intent = try CatalogJSON.encode(Intent(signed, epoch: epoch))
            try files.replace("pending", expected: try files.read("pending"), data: intent) { _ in
                try self.admissionFault(.intent)
            }
            // Authentication starts only after the complete candidate is
            // durable. A failed head promotion is recoverable without a fetch.
            let manifest = try verifier.open(signed)
            if old == manifest { return manifest }
            _ = try verifier.open(signed, after: old)
            try files.replace("head", expected: previous, data: signed) { _ in try self.admissionFault(.head) }
            return manifest
        }
    }

    /// A missing, pending, changed or contended head prevents dispatch.
    nonisolated func requireAdmitted(_ state: State) throws {
        guard let client else { return }
        let head = try withHead { try effectiveHead($0, using: client.verifier) }
        guard head == state.index?.cache.signed else { throw Check.changed }
    }

    /// Finish only the local metadata transaction, including after a crash.
    /// Downloads remain pending until an explicitly allowed catalog check.
    func reconcile(_ state: State, using verifier: CatalogVerifier) throws -> State {
        let signed = try withHead { try effectiveHead($0, using: verifier) }
        let old = state.index?.cache
        if signed == old?.signed { return state }
        guard let signed else { throw Check.changed }
        let manifest = try verifier.open(signed, after: state.index?.manifest, cached: true)
        let saved = (old?.assets ?? old?.retained ?? []).filter {
            !manifest.revoked.contains(CatalogRelease.digest($0))
        }
        return try cache(.init(signed: signed, assets: nil, retained: saved), in: state, manifest: manifest)
    }
}
