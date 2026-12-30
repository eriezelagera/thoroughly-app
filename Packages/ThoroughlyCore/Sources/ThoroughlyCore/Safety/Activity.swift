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

    static var handleArguments: [String] { ["-nP", "-u", String(getuid()), "-F0pftn"] }

    /// Ephemeral output. Never log it, persist it or authorize a move without parsing both streams.
    static func probe() throws -> (handles: String, commands: String) {
        try (handles: output("/usr/sbin/lsof", handleArguments),
                  commands: output("/bin/ps", ["-axww", "-o", "comm="]))
    }

    static func parse(handles: String, commands: String) throws -> Activity {
        // -F0pftn terminates every field with NUL and every record with LF.
        guard handles.hasSuffix("\0\n"), !handles.contains("Permission denied"),
              !handles.contains("Operation not permitted"), !handles.contains("(readlink:"),
              !handles.contains("no more information"), !handles.contains("\0n(revoked)\0")
        else { throw Check.activity }
        var files = [String]()
        var hasProcess = false, needsPath = false
        for record in handles.dropLast().split(separator: "\n", omittingEmptySubsequences: false) {
            guard record.last == "\0" else { throw Check.activity }
            let fields = record.dropLast().split(separator: "\0", omittingEmptySubsequences: false)
            guard let first = fields.first, first.count > 1 else { throw Check.activity }
            let id = first.dropFirst()
            if first.first == "p" {
                guard !needsPath, fields.count == 1, id.utf8.allSatisfy({ (48...57).contains($0) }),
                      Int32(id) != nil else { throw Check.activity }
                hasProcess = true
                needsPath = true
            } else {
                guard hasProcess, fields.count == 3, first.first == "f", fields[2].first == "n"
                else { throw Check.activity }
                let name = fields[2].dropFirst()
                guard name.first != "\\", name.utf8.allSatisfy({ (32...126).contains($0) })
                else { throw Check.activity }
                try validate(id, type: fields[1], absolute: name.first == "/")
                if name.first == "/" {
                    files.append(try path(name))
                    needsPath = false
                }
            }
        }
        let lines = commands.split(separator: "\n")
        guard !needsPath, !files.isEmpty, !lines.isEmpty, commands.hasSuffix("\n") else { throw Check.activity }
        return Activity(files: files, processes: Set(lines.map {
            (String($0) as NSString).lastPathComponent.lowercased()
        }))
    }

    // Both numeric descriptors and Darwin fileports can represent files or
    // non-files. Only a known non-file type can explain a missing path.
    private static func validate(_ id: Substring, type: Substring, absolute: Bool) throws {
        let numeric = id.utf8.allSatisfy { (48...57).contains($0) } && Int32(id) != nil
        switch type {
        case "tDIR":
            guard absolute, numeric || ["cwd", "twd", "rtd", "fp."].contains(id) else { throw Check.activity }
        case "tREG":
            guard absolute, numeric || ["txt", "mem", "fp."].contains(id) else { throw Check.activity }
        case "tCHR", "tBLK", "tFIFO", "tLINK":
            guard absolute, numeric || id == "fp." else { throw Check.activity }
        case "tPIPE", "tunix", "tIPv4", "tIPv6", "tsystm", "tPSXSHM":
            guard numeric || id == "fp." else { throw Check.activity }
        case "tKQUEUE", "tNPOLICY", "tNEXUS", "tCHAN", "tPSXSEM":
            guard numeric else { throw Check.activity }
        default: throw Check.activity
        }
    }

    // In the C locale lsof escapes non-ASCII bytes as \xhh and doubles literal
    // backslashes. Consume each byte once so a literal \xhh stays literal.
    private static func path(_ name: Substring) throws -> String {
        if !name.utf8.contains(UInt8(ascii: "\\")), !name.utf8.contains(UInt8(ascii: "^")) {
            return String(name)
        }
        var input = name.utf8.makeIterator()
        var bytes = [UInt8]()
        while let byte = input.next() {
            // A literal ^A and a rendered control byte are indistinguishable.
            if bytes.last == UInt8(ascii: "^"), (64...95).contains(byte) { throw Check.activity }
            if byte != UInt8(ascii: "\\") {
                bytes.append(byte)
                continue
            }
            let escape = input.next()
            if escape == byte {
                bytes.append(byte)
                continue
            }
            guard escape == UInt8(ascii: "x"), let high = input.next(), let low = input.next(),
                  let upper = hex(high), upper >= 8, let lower = hex(low)
            else { throw Check.activity }
            bytes.append(upper << 4 | lower)
        }
        guard let result = String(bytes: bytes, encoding: .utf8),
              !result.unicodeScalars.contains(where: { $0.properties.generalCategory == .control })
        else { throw Check.activity }
        return result
    }

    private static func hex(_ byte: UInt8) -> UInt8? {
        switch byte {
        case 48...57: byte - 48
        case 97...102: byte - 97 + 10
        default: nil
        }
    }

    /// Drain diagnostics concurrently so a full error pipe cannot stall a probe.
    private static func output(_ path: String, _ arguments: [String]) throws -> String {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: path)
        task.arguments = arguments
        if path == "/usr/sbin/lsof" { task.environment = ["LC_ALL": "C", "PATH": "/usr/bin:/bin:/usr/sbin:/sbin"] }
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
        // A combining mark at the start of a filename can join the preceding
        // slash in a Swift Character. Match normalized bytes at that boundary.
        let root = (rule.buildRoot ?? rule.url).path.lowercased().precomposedStringWithCanonicalMapping
        let dataRoot = "/system/volumes/data" + root
        if files.contains(where: { path in
            let lower = path.lowercased().precomposedStringWithCanonicalMapping
            return lower == root || lower.utf8.starts(with: (root + "/").utf8) || lower == dataRoot ||
                lower.utf8.starts(with: (dataRoot + "/").utf8)
        }) { return .open }
        if !processes.isDisjoint(with: rule.processes) { return .running }
        return nil
    }
}
