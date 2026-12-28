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
                ReviewWindow(model: review)
                    .preferredColorScheme(review.appearance.scheme)
                    .background(WindowChrome(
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
        .windowToolbarStyle(.unified(showsTitle: false))
        .commands {
            ReviewCommands()
            CommandGroup(replacing: .appInfo) { AboutButton() }
        }
        #endif

        #if !APP_STORE && !LEGACY_REVIEW
        Window("Plugins", id: "plugins") {
            PluginWindow(review: review).preferredColorScheme(review.appearance.scheme)
                .background(WindowChrome(searchWidth: 176))
        }
        .defaultSize(width: 700, height: 660)
        .windowResizability(.contentMinSize)
        .windowToolbarStyle(.unified)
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
/// Match native toolbar search in both windows. Only Review requests navigation resizing.
private struct WindowChrome: NSViewRepresentable {
    var expanded: Bool? = nil
    var banner = false
    var searchWidth: CGFloat?

    func makeNSView(context: Context) -> Anchor {
        let anchor = Anchor()
        anchor.searchWidth = searchWidth
        return anchor
    }

    func updateNSView(_ view: Anchor, context: Context) {
        view.request = expanded.map { $0 ? .results : (banner ? .notice : .home) }
    }

    final class Anchor: NSView {
        var searchWidth: CGFloat?
        enum Mode { case home, notice, results }
        private var applied: Mode?
        private weak var compactWidth: NSLayoutConstraint?
        var request: Mode? {
            didSet { if request != oldValue { schedule() } }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let center = NotificationCenter.default
            center.removeObserver(self, name: NSToolbar.willAddItemNotification, object: nil)
            if window != nil {
                center.addObserver(self, selector: #selector(configureSearch),
                                   name: NSToolbar.willAddItemNotification, object: nil)
            }
            applied = nil
            schedule()
        }

        // SwiftUI installs Search after the results appear. Let AppKit expand it on focus.
        @objc private func configureSearch(_ note: Notification) {
            guard let bar = note.object as? NSToolbar, bar === window?.toolbar,
                  let item = note.userInfo?[NSToolbarUserInfoKey.itemKey] as? NSSearchToolbarItem else { return }
            item.preferredWidthForSearchField = searchWidth ?? 224
            compactWidth?.isActive = false
            let width = item.searchField.widthAnchor.constraint(equalToConstant: 38)
            width.priority = .defaultLow
            width.isActive = true
            compactWidth = width

            // After insertion, keep our fixed gap and hide only the extra flexible
            // space SwiftUI puts between that gap and Search.
            if #available(macOS 26, *) {
                DispatchQueue.main.async { [weak self] in
                    guard bar === self?.window?.toolbar, let index = bar.items.firstIndex(of: item),
                          index >= 2, bar.items[index - 2].itemIdentifier == .space,
                          bar.items[index - 1].itemIdentifier == .flexibleSpace else { return }
                    bar.items[index - 1].isHidden = true
                }
            }
        }

        private func schedule() {
            // Wait for SwiftUI to install the toolbar and new minimum size.
            DispatchQueue.main.async { [weak self] in self?.resize() }
        }

        private func resize() {
            guard let window, let request, request != applied else { return }
            let previous = applied
            applied = request
            guard let screen = window.screen, !window.styleMask.contains(.fullScreen),
                  !window.inLiveResize, window.attachedSheet == nil else { return }
            let current = window.frame
            let layout = window.contentLayoutRect.size
            let target = request == .results
                ? NSSize(width: max(layout.width, 900), height: max(layout.height, 540))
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
