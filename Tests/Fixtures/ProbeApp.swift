import SwiftUI
import ThoroughlyCore

/// Manual inspection of a single generated folder, outside both test apps.
@main
struct ProbeApp: App {
    private struct Saved: Codable {
        let data: Data
        let anchor: ProbeCore.Anchor
    }

    @State private var status = "Access needed"
    private let root: URL
    private let bookmark: URL

    init() {
        let args = CommandLine.arguments
        guard getuid() != 0, getuid() == geteuid(),
              let i = args.firstIndex(of: "--fixture"), args.count > i + 1 else { exit(2) }
        let base = URL(fileURLWithPath: args[i + 1], isDirectory: true)
        guard let id = UUID(uuidString: base.lastPathComponent) else { exit(2) }
        root = base.appendingPathComponent("Grant", isDirectory: true)
        #if APP_STORE
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("local.thoroughly.ProbeSandbox/" + id.uuidString)
        guard support.pathComponents.contains("Containers") else { exit(3) }
        do { try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true) }
        catch { exit(4) }
        let journal = support.appendingPathComponent("Journal")
        #else
        let support = base
        if args.contains("--exercise") {
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            do {
                try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: false)
                try FileManager.default.createDirectory(at: temp.appendingPathComponent("Parent/Child"),
                                                        withIntermediateDirectories: true)
                try ProbeCore.exercise(temp)
                print("PASS modeled stale and denied scopes, balanced release, missing and replaced child, replaced parent")
            } catch { exit(5) }
            exit(0)
        }
        let journal = base.appendingPathComponent(".thoroughly")
        #endif
        bookmark = support.appendingPathComponent("scope")
        if args.contains("--observe") {
            print("containerHome=\(NSHomeDirectory().contains("/Containers/")) " +
                  ProbeCore.observations(root, journalRoot: journal))
            exit(0)
        }
    }

    var body: some Scene {
        WindowGroup {
            VStack {
                Text("Inspection only • Moves locked")
                Text(status)
                Button("Choose generated Grant folder…") {
                    let panel = NSOpenPanel()
                    panel.canChooseFiles = false
                    panel.canChooseDirectories = true
                    panel.directoryURL = root.deletingLastPathComponent()
                    guard panel.runModal() == .OK, let url = panel.url, url.path == root.path else {
                        status = "Access needed"
                        return
                    }
                    do {
                        let data = try url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
                                                        includingResourceValuesForKeys: nil, relativeTo: nil)
                        let saved = Saved(data: data, anchor: try ProbeCore.anchor(url))
                        try JSONEncoder().encode(saved).write(to: bookmark, options: .withoutOverwriting)
                        status = "Saved once. Relaunch to check."
                    } catch { status = "Access needed" }
                }
                Button("Check saved access") {
                    do {
                        var stale = false
                        let saved = try JSONDecoder().decode(Saved.self, from: Data(contentsOf: bookmark))
                        let url = try URL(resolvingBookmarkData: saved.data,
                                          options: [.withoutUI, .withoutMounting, .withSecurityScope],
                                          relativeTo: nil, bookmarkDataIsStale: &stale)
                        let readable = url.path == root.path && ProbeCore.inspect(url, expected: saved.anchor,
                            stale: stale, start: { url.startAccessingSecurityScopedResource() },
                            stop: { url.stopAccessingSecurityScopedResource() })
                        status = readable ? "Inspection available" : "Access needed"
                    } catch { status = "Access needed" }
                }
            }.padding()
        }
    }
}
