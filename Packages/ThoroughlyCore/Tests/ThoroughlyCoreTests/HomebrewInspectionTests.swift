import Darwin
import Foundation
import Testing
@testable import ThoroughlyCore

/// All files contain three inert bytes. No fixture is ever run.
struct BrewFixture {
    static let digest = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
    static let scripts = ["bin/brew", "Library/Homebrew/brew.sh", "Library/Homebrew/utils/os.sh",
                          "Library/Homebrew/help.sh"]
    static let uv = "Cellar/uv/0.14.0/bin/uv"
    let home: URL
    let layout: InspectionTool.Layout
    let entry: URL
    let target: URL
    let manager: PackageManager

    init(_ home: URL, _ manager: PackageManager, intel: Bool = false) throws {
        self.home = home
        self.manager = manager
        let arm = home.appending(path: "opt/homebrew", directoryHint: .isDirectory)
        let local = home.appending(path: "usr/local", directoryHint: .isDirectory)
        let base = intel ? local : arm
        let repository = intel ? local.appending(path: "Homebrew", directoryHint: .isDirectory) : base
        let fm = FileManager.default
        let bin = base.appending(path: "bin", directoryHint: .isDirectory)
        try fm.createDirectory(at: bin, withIntermediateDirectories: true)
        var info = stat()
        guard stat(bin.path, &info) == 0 else { throw Check.unsafe }
        layout = .init(arm: arm, intel: local, group: info.st_gid,
                       scripts: Self.scripts.map { ($0, Self.digest) }, linkedPins: [Self.digest],
                       systemEtc: home.path + "/etc")
        let brew = manager == .homebrew
        entry = bin.appending(path: brew ? "brew" : "uv", directoryHint: .notDirectory)
        target = repository.appending(path: brew ? "bin/brew" : Self.uv, directoryHint: .notDirectory)
        for path in brew ? Self.scripts : [Self.uv] {
            let url = repository.appending(path: path, directoryHint: .notDirectory)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("abc".utf8).write(to: url)
            try fm.setAttributes([.posixPermissions: url == target ? 0o755 : 0o644], ofItemAtPath: url.path)
        }
        if intel || !brew {
            try fm.createSymbolicLink(atPath: entry.path, withDestinationPath: intel ? "../Homebrew/bin/brew" : "../" + Self.uv)
        }
        try fm.setAttributes([.posixPermissions: 0o775], ofItemAtPath: bin.path)
        if !brew {
            try fm.setAttributes([.posixPermissions: 0o775], ofItemAtPath: base.path + "/Cellar")
        }
    }

    func resolve(_ pinned: InspectionTool? = nil) throws -> InspectionTool {
        try layout.resolve(manager, home: home, pinned: pinned)
    }
}

struct HomebrewInspectionTests {
    @Test(arguments: ["arm", "intel", "uv"])
    func onlyLaunchPrivateBytes(_ kind: String) throws {
        try Sandbox().run { sandbox in
            let manager: PackageManager = kind == "uv" ? .uv : .homebrew
            let f = try BrewFixture(sandbox.root, manager, intel: kind == "intel")
            let tool = try f.resolve()
            #expect(tool.executable == f.target)
            #expect(tool.alias == (kind == "arm" ? nil : f.entry))
            #expect(try f.resolve(tool) == tool)
            // The shared source still fails the ordinary executable check.
            if kind != "intel" {
                #expect(throws: Check.unsafe) {
                    try InspectionTool.verify(f.target, digest: BrewFixture.digest, executable: true)
                }
            }
            let copy = try #require(try InspectionCopy.prepare(tool))
            #expect(!FileManager.default.fileExists(atPath: copy.root.path))
            try copy.withFiles { check in
                try check()
                #expect(copy.executable != f.target && copy.executable != f.entry)
                for name in manager == .uv ? ["bin/uv"] : BrewFixture.scripts {
                    let url = copy.root.appending(path: name)
                    #expect(try Data(contentsOf: url) == Data("abc".utf8))
                }
                #expect(try f.resolve(tool) == tool)
            }
            #expect(!FileManager.default.fileExists(atPath: copy.root.path))
            #expect(try Data(contentsOf: f.target) == Data("abc".utf8))
        }
    }

    @Test(arguments: ["extra", "link", "dangling", "traversal", "directory link", "shared parent", "wrong group",
                      "world", "writable", "setid", "hardlink", "wrong bytes", "quarantine", "unapproved bottle"])
    func denyUnsafeBottle(_ fault: String) throws {
        try Sandbox().run { sandbox in
            let f = try BrewFixture(sandbox.root, .uv)
            let fm = FileManager.default
            var layout = f.layout
            switch fault {
            case "extra":
                let other = sandbox.root.appending(path: ".local/bin/uv")
                try fm.createDirectory(at: other.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fm.createSymbolicLink(at: other, withDestinationURL: f.target)
            case "link", "dangling", "traversal":
                try fm.removeItem(at: f.entry)
                let link = fault == "link" ? "../bin/other" : fault == "dangling" ? "../Cellar/uv/1/bin/uv" :
                    "../Cellar/../" + BrewFixture.uv
                try fm.createSymbolicLink(atPath: f.entry.path, withDestinationPath: link)
            case "directory link":
                let directory = f.target.deletingLastPathComponent()
                let other = directory.deletingLastPathComponent().appending(path: "other")
                try fm.moveItem(at: directory, to: other)
                try fm.createSymbolicLink(at: directory, withDestinationURL: other)
            case "shared parent":
                try fm.setAttributes([.posixPermissions: 0o775], ofItemAtPath: layout.arm!.path)
            case "wrong group": layout.group ^= 1
            case "world": try fm.setAttributes([.posixPermissions: 0o777], ofItemAtPath: layout.arm!.path + "/Cellar")
            case "writable": try fm.setAttributes([.posixPermissions: 0o775], ofItemAtPath: f.target.path)
            case "setid": try fm.setAttributes([.posixPermissions: 0o4755], ofItemAtPath: f.target.path)
            case "hardlink": try fm.linkItem(at: f.target, to: sandbox.root.appending(path: "second-link"))
            case "wrong bytes": try Data("xyz".utf8).write(to: f.target)
            case "quarantine":
                try #require(setxattr(f.target.path, "com.apple.quarantine", "0001", 4, 0, 0) == 0)
            default: layout.linkedPins = []
            }
            #expect(throws: (any Error).self) { try layout.resolve(.uv, home: sandbox.root, pinned: nil) }
        }
    }

    @Test func replacedAliasAndSource() throws {
        try Sandbox().run { sandbox in
            let f = try BrewFixture(sandbox.root, .uv)
            let original = try f.resolve()
            try FileManager.default.removeItem(at: f.entry)
            try FileManager.default.createSymbolicLink(atPath: f.entry.path, withDestinationPath: "../" + BrewFixture.uv)
            #expect(throws: Check.changed) { try f.resolve(original) }
            let next = try f.resolve()
            let copy = try #require(try InspectionCopy.prepare(next))
            try Data("xyz".utf8).write(to: f.target)
            #expect(throws: Check.changed) { try copy.withFiles { _ in Issue.record("Unexpected handoff") } }
            #expect(!FileManager.default.fileExists(atPath: copy.root.path))
        }
    }

    @Test func replacedPrivateFileIsRejectedAndPreserved() throws {
        try Sandbox().run { sandbox in
            let f = try BrewFixture(sandbox.root, .uv)
            let copy = try #require(try InspectionCopy.prepare(f.resolve()))
            // Remove only the synthetic replacement we introduce below.
            defer {
                _ = unlink(copy.executable.path)
                _ = rmdir(copy.executable.deletingLastPathComponent().path)
                _ = rmdir(copy.root.path)
            }
            try copy.withFiles { check in
                try Data("new".utf8).write(to: copy.executable, options: .atomic)
                #expect(throws: Check.self) { try check() }
            }
            #expect(try Data(contentsOf: copy.executable) == Data("new".utf8))
        }
    }

    @Test func changedHelperOrConfig() throws {
        try Sandbox().run { sandbox in
            let f = try BrewFixture(sandbox.root, .homebrew)
            let tool = try f.resolve()
            let helper = f.layout.arm!.appending(path: "Library/Homebrew/utils/os.sh")
            let config = f.layout.arm!.appending(path: "etc/homebrew/brew.env")
            try FileManager.default.createDirectory(at: config.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: config)
            #expect(throws: Check.unsafe) { try f.resolve(tool) }
            try FileManager.default.removeItem(at: config)
            try Data("xyz".utf8).write(to: helper)
            #expect(throws: Check.changed) { try f.resolve(tool) }
            #expect(throws: Check.changed) { try f.resolve() }
        }
    }
}
