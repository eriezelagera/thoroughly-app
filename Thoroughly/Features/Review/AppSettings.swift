#if !APP_STORE && !LEGACY_REVIEW
import AppKit
import SwiftUI
import ThoroughlyCore

struct AboutButton: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("About Thoroughly") { openWindow(id: "about") }
            .accessibilityIdentifier("thoroughly.about.open")
    }
}

struct AppSettings: View {
    @Bindable var review: ReviewModel
    var bundle: Bundle = .main
    @Environment(\.openWindow) private var openWindow
    @State private var showExclusions = false
    @State private var showRecovery = false

    // The grouped Form can expose a DisclosureGroup's count as its only
    // action label. Give the entire header one named, keyboard-operable action.
    private func disclosure(_ title: LocalizedStringKey, id: String, expanded: Binding<Bool>,
                            count: Int? = nil) -> some View {
        Button {
            expanded.wrappedValue.toggle()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: expanded.wrappedValue ? "chevron.down" : "chevron.forward")
                    .font(.caption.bold()).foregroundStyle(.secondary).frame(width: 12)
                Text(title)
                Spacer()
                if let count { Text(count, format: .number).foregroundStyle(.secondary) }
            }
            .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(title))
        .accessibilityValue(expanded.wrappedValue ? Text("Expanded") : Text("Collapsed"))
        .accessibilityHint(count.map { Text("\($0) excluded") } ?? Text(""))
        .accessibilityIdentifier(id)
    }

    var body: some View {
        Form {
            Section("General") {
                Picker("Appearance", selection: $review.appearance) {
                    Text("System").tag(ReviewModel.Appearance.system)
                    Text("Light").tag(ReviewModel.Appearance.light)
                    Text("Dark").tag(ReviewModel.Appearance.dark)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("settings.appearance")
                Picker("Group new scans by", selection: $review.defaultGrouping) {
                    Text("App").tag(ReviewGrouping.app)
                    Text("Type").tag(ReviewGrouping.type)
                    Text("Location").tag(ReviewGrouping.location)
                }
                .accessibilityIdentifier("settings.grouping")
            }
            Section("Scanning") {
                disclosure("Excluded locations", id: "settings.exclusions", expanded: $showExclusions,
                           count: review.exclusions.count)
                if showExclusions {
                    ForEach(ScanLocation.allCases, id: \.self) { location in
                        Toggle(isOn: Binding(
                            get: { review.exclusions.contains(location) },
                            set: { review.exclude(location, enabled: $0) }
                        )) {
                            Text(verbatim: "~/" + location.rawValue).monospaced()
                        }
                        .disabled(!review.canChangeExclusions)
                        .accessibilityIdentifier("settings.exclude." + location.rawValue)
                    }
                    Text("Checked locations stay out of cache and leftover results. Safety checks still use metadata. Discovery and plugin previews are separate.")
                        .font(.callout).foregroundStyle(.secondary)
                    if !review.canChangeExclusions {
                        Text("Finish the current task, close any review or receipt, and clear your selection to change exclusions.")
                            .font(.callout)
                    } else if review.selection != nil {
                        Text("Changing exclusions clears the current results.").font(.callout)
                    }
                }
            }
            Section("Cleaning Plugins") {
                HStack {
                    Text("Community catalog offline").foregroundStyle(.secondary)
                    Spacer()
                    Button("Manage Plugins…") { openWindow(id: "plugins") }
                        .accessibilityIdentifier("settings.plugins")
                }
            }
            Section("Apple Intelligence") {
                InsightControls(consent: InsightEnvironment.consent, inSettings: true)
            }
            Section("Privacy & Safety") {
                disclosure("Folder access and recovery", id: "settings.recovery", expanded: $showRecovery)
                if showRecovery {
                    Text("Folder access is for inspection only. It ends when you leave the review. You must confirm every move to Trash.")
                        .accessibilityIdentifier("settings.recovery.access")
                    Text("If a move is interrupted, open Last receipt in the review window. Check the original location and Trash in Finder before retrying.")
                        .accessibilityIdentifier("settings.recovery.receipt")
                }
            }
            Section {
                HStack {
                    AboutButton()
                    Spacer()
                    Text(verbatim: AboutThoroughly.version(bundle)).foregroundStyle(.secondary).textSelection(.enabled)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 520, height: 628)
    }
}

struct AboutThoroughly: View {
    @Environment(\.dismiss) private var dismiss
    static let repository = URL(string: "https://github.com/eriezelagera/thoroughly-app")!
    var bundle: Bundle = .main

    private var icon: NSImage {
        bundle.url(forResource: "AppIcon", withExtension: "icns").flatMap(NSImage.init(contentsOf:))
            ?? NSApp.applicationIconImage
    }

    static func version(_ bundle: Bundle = .main) -> String {
        let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
        let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
        return String(localized: "Version \(version) (\(build))")
    }

    var body: some View {
        VStack(spacing: 16) {
            Image(nsImage: icon)
                .resizable().scaledToFit().frame(width: 96, height: 96)
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .shadow(color: .black.opacity(0.12), radius: 4, y: 2)
                .accessibilityHidden(true)
            VStack(spacing: 5) {
                Text("Thoroughly").font(.largeTitle.bold())
                Text(verbatim: Self.version(bundle)).monospacedDigit().textSelection(.enabled)
                    .foregroundStyle(.secondary).accessibilityIdentifier("about.version")
            }
            Text("Your Mac has a junk drawer, too.")
                .font(.headline)
            Link(destination: Self.repository) {
                Label("View on GitHub", systemImage: "arrow.up.right.square")
            }
            .accessibilityIdentifier("about.github")
            Divider()
            VStack(spacing: 4) {
                Text("Created by @eriezelagera")
                Text("App icon created with ChatGPT")
                Text("Local build · Apache License 2.0")
            }
            .font(.callout).foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .padding(28).frame(width: 380).fixedSize(horizontal: false, vertical: true)
        .onExitCommand { dismiss() }
    }
}
#endif
