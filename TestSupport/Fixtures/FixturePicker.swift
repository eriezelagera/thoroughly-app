import Foundation

/// Replaces the picker exclusively in the private UI copy. Never opens a permission panel.
@MainActor
enum FolderPicker {
    static var response: ((URL) -> URL?)?
    static func choose(_ expected: URL) -> URL? {
        if let response { return response(expected) }
        let args = CommandLine.arguments
        guard args.contains("--access"), !args.contains("--cancel") else { return nil }
        if args.contains("--wrong") { return expected.deletingLastPathComponent() }
        if args.contains("--deny") { return nil }
        return expected
    }
}
