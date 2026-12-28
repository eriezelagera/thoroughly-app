import SwiftUI
import AppKit
import ThoroughlyCore

@main
struct ThoroughlyApp: App {
    #if !APP_STORE
    private let catalogAvailableAtLaunch = Catalog.available
    // The single review window can be recreated while recovery evidence is still live.
    #if LEGACY_REVIEW
    @State private var legacy = DashboardSession()
    #else
    @State private var review = ReviewModel(preferences: .standard)
    @State private var search = ReviewSearchTarget()
    #endif
    #endif

    init() {
        // Never start a privileged cleanup session, even when launched outside Finder.
        guard getuid() == geteuid(), getuid() != 0 else { exit(EXIT_FAILURE) }
    }

    var body: some Scene {
        Window("Thoroughly", id: "review") {
            Group {
                #if APP_STORE
                StorePreview()
                #else
                #if LEGACY_REVIEW
                Dashboard(session: legacy)
                #else
                ReviewWindow(model: review, search: search)
                    .preferredColorScheme(review.appearance.scheme)
                    .background(ReviewWindowSize(
                        expanded: review.idle ? review.selection != nil : nil,
                        banner: !catalogAvailableAtLaunch || review.journalError != nil || review.notice != nil
                    ))
                #endif
                #endif
            }
            #if APP_STORE || LEGACY_REVIEW
            .frame(minWidth: 450, minHeight: 330)
            #endif
            #if !APP_STORE
            .safeAreaInset(edge: .top) {
                if !catalogAvailableAtLaunch {
                    Label("Built-in catalog unavailable. Reinstall the app.", systemImage: "exclamationmark.triangle")
                        .padding(8)
                }
            }
            #endif
            .tint(Color.accentColor)
        }
        #if APP_STORE || LEGACY_REVIEW
        .defaultSize(width: 560, height: 440)
        #else
        .defaultSize(width: 500, height: 280)
        #endif
        .windowResizability(.contentMinSize)
        #if !APP_STORE && !LEGACY_REVIEW
        .commands {
            ReviewSearchCommands(model: review, search: search)
            CommandGroup(replacing: .appInfo) { AboutButton() }
        }
        #endif

        #if !APP_STORE && !LEGACY_REVIEW
        Window("Cleaning Plugins", id: "plugins") {
            PluginWindow(review: review).preferredColorScheme(review.appearance.scheme)
        }
        .defaultSize(width: 700, height: 660)
        .windowResizability(.contentMinSize)
        Settings {
            AppSettings(review: review).preferredColorScheme(review.appearance.scheme)
        }
        Window("About Thoroughly", id: "about") {
            AboutThoroughly().preferredColorScheme(review.appearance.scheme)
        }
        .windowResizability(.contentSize)
        #endif
    }
}

#if !APP_STORE && !LEGACY_REVIEW
/// SwiftUI's defaultSize applies only to new windows. Follow the owning review
/// scene through restoration and mode changes without touching other windows.
private struct ReviewWindowSize: NSViewRepresentable {
    let expanded: Bool?
    let banner: Bool

    func makeNSView(context: Context) -> Anchor { Anchor() }

    func updateNSView(_ view: Anchor, context: Context) {
        view.request = expanded.map { $0 ? .results : (banner ? .notice : .home) }
    }

    final class Anchor: NSView {
        enum Mode { case home, notice, results }
        private var applied: Mode?
        var request: Mode? {
            didSet { if request != oldValue { schedule() } }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            applied = nil
            schedule()
        }

        private func schedule() {
            // Wait for SwiftUI to install the toolbar and new minimum size.
            DispatchQueue.main.async { [weak self] in self?.resize() }
        }

        private func resize() {
            guard let window, let request, request != applied else { return }
            // Keep Search visible even when the user or a sheet controls the frame.
            let previous = applied
            window.titleVisibility = request == .results ? .hidden : .visible
            applied = request
            guard let screen = window.screen, !window.styleMask.contains(.fullScreen),
                  !window.inLiveResize, window.attachedSheet == nil else { return }
            let current = window.frame
            let layout = window.contentLayoutRect.size
            let target = request == .results
                ? NSSize(width: max(layout.width, 720), height: max(layout.height, 540))
                : NSSize(width: 500, height: request == .notice ? 370 : 280)
            let bounds = screen.visibleFrame
            let width = min(bounds.width, current.width - layout.width + target.width)
            let height = min(bounds.height, current.height - layout.height + target.height)
            let x = min(max(bounds.minX, current.midX - width / 2), bounds.maxX - width)
            let y = min(max(bounds.minY, current.maxY - height), bounds.maxY - height)
            // Restore silently. Animate only navigation between Home and results.
            let navigating = previous == .results || (previous != nil && request == .results)
            window.setFrame(NSRect(x: x, y: y, width: width, height: height), display: true,
                            animate: navigating && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        }
    }
}
#endif
