import Foundation
import Darwin

/// Fixed native process probes only. No rule supplies executable paths or arguments.
struct Activity {
    let files: [String]
    let processes: Set<String>

    static func current() throws -> Activity {
        let observation = try probe()
        return try parse(handles: observation.handles, commands: observation.commands)
    }

    /// Ephemeral output. Never log it, persist it or authorize a move without parsing both streams.
    static func probe() throws -> (handles: String, commands: String) {
        try (handles: output("/usr/sbin/lsof", ["-nP", "-u", "\(getuid())", "-F0pfn"]),
                  commands: output("/bin/ps", ["-axww", "-o", "comm="]))
    }

    static func parse(handles: String, commands: String) throws -> Activity {
        let fields = handles.split(separator: "\0").map { $0.drop(while: { $0 == "\n" }) }
        guard fields.contains(where: { $0.first == "p" }), handles.hasSuffix("\0\n"),
              !fields.contains(where: { $0 == "ferr" || $0 == "fNOFD" || $0.contains("Permission denied")
                  || $0.contains("Operation not permitted") || $0.contains("(readlink:") })
        else { throw Check.activity }
        let files = fields.filter { $0.hasPrefix("n/") }.map { String($0.dropFirst()) }
        let lines = commands.split(separator: "\n")
        guard !files.isEmpty, !lines.isEmpty, commands.hasSuffix("\n"),
              !files.contains(where: { $0.contains("\\x") || $0.contains("\n") }) else { throw Check.activity }
        return Activity(files: files, processes: Set(lines.map {
            (String($0) as NSString).lastPathComponent.lowercased()
        }))
    }

    /// Drain diagnostics concurrently so a full error pipe cannot stall a probe.
    private static func output(_ path: String, _ arguments: [String]) throws -> String {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: path)
        task.arguments = arguments
        let pipe = Pipe(), errors = Pipe()
        task.standardOutput = pipe
        task.standardError = errors
        try task.run()
        let clean = DispatchSemaphore(value: 0)
        let drain = DispatchGroup()
        DispatchQueue.global().async(group: drain) {
            if errors.fileHandleForReading.readDataToEndOfFile().isEmpty { clean.signal() }
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        drain.wait()
        guard task.terminationReason == .exit, task.terminationStatus == 0,
              clean.wait(timeout: .now()) == .success, let text = String(data: data, encoding: .utf8)
        else { throw Check.activity }
        return text
    }

    func reason(_ rule: Rule) -> Check? {
        let root = (rule.buildRoot ?? rule.url).path.lowercased()
        if files.contains(where: { path in
            let lower = path.lowercased()
            return lower == root || lower.hasPrefix(root + "/") || lower == "/system/volumes/data" + root ||
                lower.hasPrefix("/system/volumes/data" + root + "/")
        }) { return .open }
        if !processes.isDisjoint(with: rule.processes) { return .running }
        return nil
    }
}
