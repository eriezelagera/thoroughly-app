#if !APP_STORE
import AppKit
import ThoroughlyCore

/// Session-only read access. Selection, dispatch and policy live elsewhere.
@MainActor
final class FolderAccessCoordinator {
    private final class Scope {
        let url: URL
        let started: Bool
        init(_ url: URL) {
            self.url = url
            started = url.startAccessingSecurityScopedResource()
        }
        deinit {
            if started { url.stopAccessingSecurityScopedResource() }
        }
    }

    private var scope: Scope?
    private(set) var target: InspectionTarget?

    func end() {
        scope = nil
        target = nil
    }

    func request(_ expected: InspectionTarget) -> String? {
        guard let chosen = FolderPicker.choose(expected.url) else {
            return String(localized: "Access skipped. Other results are still available.")
        }
        guard chosen.isFileURL, chosen.path.utf8.elementsEqual(expected.url.path.utf8) else {
            return String(localized: "Choose only the folder shown in Details.")
        }
        let next = Scope(chosen)
        guard expected.accepts(chosen), expected.readable else {
            return String(localized: "The folder changed or is still unavailable. No access was added.")
        }
        scope = next
        target = expected
        return nil
    }
}
#endif
