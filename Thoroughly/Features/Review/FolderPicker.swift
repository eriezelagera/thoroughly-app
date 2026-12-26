#if !APP_STORE
import AppKit

/// Use the system chooser exclusively in response to Grant Access.
@MainActor
enum FolderPicker {
    static func choose(_ expected: URL) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = false
        panel.allowsMultipleSelection = false
        panel.resolvesAliases = false
        panel.directoryURL = expected.deletingLastPathComponent()
        panel.prompt = String(localized: "Grant Access")
        panel.message = String(localized: "Choose \(expected.path) to inspect its cache for this session. Nothing will be selected.")
        return panel.runModal() == .OK ? panel.url : nil
    }
}
#endif
