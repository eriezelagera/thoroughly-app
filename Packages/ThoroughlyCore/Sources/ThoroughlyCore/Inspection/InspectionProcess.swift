import Foundation
import os

/// Runs synchronously on the dedicated inspection worker. The caller has its
/// own deadline. Keep both leases until termination AND both pipe EOFs.
struct InspectionProcess {
    typealias Spawn = @Sendable (Process, @escaping @Sendable (Int32?) -> Void) throws -> Void
    typealias Failure = PackageInspection.Failure
    let spawn: Spawn
    let lease: Int32
    let handoff: (@escaping @Sendable () -> Void) throws -> Void

    func activity() throws -> Activity {
        let files = try output("/usr/sbin/lsof", Activity.handleArguments, limit: 16 << 20)
        let names = try output("/bin/ps", ["-axww", "-o", "comm="], limit: 4 << 20)
        guard let handles = String(data: files, encoding: .utf8),
              let commands = String(data: names, encoding: .utf8) else { throw Check.activity }
        return try Activity.parse(handles: handles, commands: commands)
    }

    func inspect(_ plan: PackageInspection.Confirmation, home: URL) throws -> PackageInspection.Observation {
        var environment = ["HOME": home.path, "NO_COLOR": "1"]
        guard let profile = plan.action.manager.inspection else { throw Failure.unavailable }
        environment.merge(profile.environment) { existing, _ in existing }
        if plan.action.role == .preview, let binding = profile.measurementRoot {
            environment[binding] = plan.cache.path
        }
        let data = try output(plan.executable.path, plan.arguments, environment: environment, limit: 4096)
        return try plan.action.parse(data, cache: plan.cache)
    }

    private func output(_ path: String, _ arguments: [String], environment: [String: String] = [:],
                        limit: Int) throws -> Data {
        let process = Process(), stdout = Pipe(), stderr = Pipe()
        process.executableURL = URL(fileURLWithPath: path, isDirectory: false)
        process.arguments = arguments
        process.environment = environment.merging(["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LC_ALL": "C"]) { _, v in v }
        process.currentDirectoryURL = URL(fileURLWithPath: "/", isDirectory: true)
        // Noninteractive, read-only directory. The child's duplicate also holds
        // the kernel flock if the host quits. No receipt file is ever opened.
        process.standardInput = FileHandle(fileDescriptor: lease, closeOnDealloc: false)
        process.standardOutput = stdout
        process.standardError = stderr
        let group = DispatchGroup()
        let status = OSAllocatedUnfairLock<Result<Int32, Failure>>(initialState: .failure(.launch))
        let spawn = self.spawn
        let started = DispatchSemaphore(value: 0)
        try handoff {
            defer { started.signal() }
            group.enter()
            do {
                try spawn(process) { code in
                    status.withLock { $0 = code.map(Result.success) ?? .failure(.interrupted) }
                    group.leave()
                }
            } catch {
                try? stdout.fileHandleForWriting.close()
                try? stderr.fileHandleForWriting.close()
                group.leave()
            }
        }
        started.wait()
        let bytes = drain(stdout, limit: limit, group: group)
        let diagnostics = drain(stderr, limit: 0, group: group)
        group.wait()
        let code = try status.withLock { try $0.get() }
        guard code == 0 else { throw Failure.nonzero }
        guard diagnostics.withLock({ $0 != nil }), let data = bytes.withLock({ $0 })
        else { throw Failure.invalidOutput }
        return data
    }

    /// nil denotes a read failure or overflow. Continue draining discarded bytes.
    private func drain(_ pipe: Pipe, limit: Int, group: DispatchGroup) -> OSAllocatedUnfairLock<Data?> {
        let result = OSAllocatedUnfairLock<Data?>(initialState: nil)
        DispatchQueue.global().async(group: group) {
            var data = Data(), valid = true
            do {
                while let part = try pipe.fileHandleForReading.read(upToCount: 8192), !part.isEmpty {
                    if valid, part.count <= limit - data.count { data.append(part) }
                    else { valid = false }
                }
                let finished = valid ? data : nil
                result.withLock { $0 = finished }
            } catch { /* Discard partial output. */ }
        }
        return result
    }
}
