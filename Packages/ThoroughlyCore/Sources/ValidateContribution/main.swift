import Darwin
import Foundation
import ThoroughlyCore

let arguments = CommandLine.arguments
let personal = arguments.count == 3 && arguments[1] == "--personal"
guard getuid() != 0, geteuid() == getuid(), arguments.count == 2 || personal else { exit(2) }
do {
    if CommandLine.arguments[1] == "--example" {
        try FileHandle.standardOutput.write(contentsOf: Contribution.redacted(.draft(example: true)))
    } else {
        let fd = open(arguments[personal ? 2 : 1], O_RDONLY | O_NOFOLLOW_ANY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { exit(2) }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, (1...65536).contains(info.st_size),
              let data = try FileHandle(fileDescriptor: fd, closeOnDealloc: false).read(upToCount: 65537),
              data.count == info.st_size else { exit(2) }
        if personal {
            _ = try PluginDocument.importing(data)
            print("Valid personal plugin. Test against a confirmed app before saving.")
        } else {
            _ = try Contribution.validate(data)
            print("Valid contribution. Publication requires separate review.")
        }
    }
} catch {
    print((error as? PluginIssue)?.localizedDescription ?? "Invalid contribution.")
    exit(1)
}
