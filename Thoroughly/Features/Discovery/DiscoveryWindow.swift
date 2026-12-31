#if !APP_STORE && !LEGACY_REVIEW
import SwiftUI
import ThoroughlyCore

/// A bounded sheet keeps discovery separate from the main review's cleanup selection.
struct DiscoveryWindow: View {
    @Bindable var session: DiscoveryDraft
    @Environment(\.dismiss) private var dismiss
    private var manager: PluginManager { session.manager }

    var body: some View {
        VStack(spacing: 0) {
            if let draft = manager.draft {
                PluginEditor(draft: draft, manager: manager).disabled(manager.busy)
            } else if manager.savedDiscovery {
                ContentUnavailableView("Plugin saved", systemImage: "checkmark.circle",
                    description: Text("Choose Scan My Mac to see matches. Edit or disable this plugin in Cleaning Plugins."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction).padding()
            } else {
                header
                Divider()
                if session.busy {
                    Spacer()
                    ProgressView("Checking app and folder metadata…")
                    Spacer()
                    Button("Cancel Discovery") { session.cancel() }.keyboardShortcut(.cancelAction).padding()
                } else if let scope = session.scope {
                    review(scope)
                } else {
                    start
                }
            }
            if let problem = manager.problem { PluginFeedback(message: problem) }
        }
        .frame(minWidth: 640, idealWidth: 680, minHeight: 530, idealHeight: 600)
        .interactiveDismissDisabled(manager.busy)
        .onDisappear { session.cancel() }
        .onChange(of: manager.draft == nil) { _, closed in
            if closed && manager.problem != nil { session.cancel() }
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image(systemName: "square.stack.3d.up.fill")
                .font(.title2).foregroundStyle(.white).frame(width: 42, height: 42)
                .background(Color.accentColor.gradient, in: RoundedRectangle(cornerRadius: 10))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: session.app.deletingPathExtension().lastPathComponent).font(.title2.bold())
                    .lineLimit(1).truncationMode(.middle)
                if let scope = session.scope {
                    Text("\(scope.folders.count) folders · \(reviewSize(scope.length)) file length")
                        .foregroundStyle(.secondary).monospacedDigit()
                } else {
                    Text("App Discovery").foregroundStyle(.secondary)
                }
            }
            Spacer()
            Label(InsightEnvironment.consent.status, systemImage: "sparkles").foregroundStyle(.secondary)
                .frame(maxWidth: 220, alignment: .trailing)
        }.padding(20)
    }

    private var start: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "folder.badge.questionmark").font(.system(size: 46)).foregroundStyle(.tint)
                .accessibilityHidden(true)
            Text("No plugin for this app?").font(.title2.bold())
            Text("Check the installed app’s identity, then review its cache folders and Recovery metadata in Application Support. Everything stays on this Mac.")
                .multilineTextAlignment(.center).frame(maxWidth: 390)
            Text(verbatim: session.app.path).font(.callout.monospaced()).foregroundStyle(.secondary)
                .lineLimit(3).truncationMode(.middle).textSelection(.enabled)
            Spacer()
            Divider()
            HStack {
                Button("Skip") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Discover Files") { session.start() }
                    .disabled(manager.review.artifactsBusy)
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }.padding([.horizontal, .bottom])
        }
    }

    private func review(_ scope: DiscoveryScope) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text("Include in scan rule").bold()
                Spacer()
                Text(verbatim: scope.bundleID).foregroundStyle(.secondary).lineLimit(1)
            }.padding(.horizontal, 20).padding(.vertical, 10)
            Divider()
            if scope.folders.isEmpty {
                ContentUnavailableView("No matching folders", systemImage: "folder",
                    description: Text("No app-specific cache folders or Recovery folder were found."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(scope.folders.sorted { $0.canInclude && !$1.canInclude }) { folder in
                            FindingDetail(folder: folder, scope: scope, session: session,
                                included: Binding(get: { session.selected.contains(folder.id) },
                                                  set: { session.include(folder, $0) }))
                            Divider()
                        }
                    }.padding(.horizontal, 20)
                }.background(.background)
            }
            Divider()
            VStack(alignment: .leading, spacing: 12) {
                Label("Only direct files count. Recent copies, edits and metadata changes restart the age count. Scan rules are review only.",
                      systemImage: "info.circle").font(.callout).foregroundStyle(.secondary)
                HStack {
                    Text(session.selected.isEmpty ? "No folders selected" : "\(session.selected.count) selected")
                        .font(.headline)
                    Spacer()
                    TextField("Minimum age in days", text: $session.days, prompt: Text("1–365"))
                        .textFieldStyle(.roundedBorder).frame(width: 58)
                        .accessibilityIdentifier("minimumDays")
                    Text("days or older")
                }
                if session.age == nil { Text("Enter 1 to 365 days.").foregroundStyle(.red) }
                HStack {
                    Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                    Button("Rescan") { session.start() }
                        .disabled(manager.review.artifactsBusy)
                    Spacer()
                    Button("Create Plugin…") { session.edit() }
                        .buttonStyle(.borderedProminent)
                        .disabled(session.age == nil || session.selected.isEmpty || !manager.writable)
                }
            }.padding(18)
        }
    }
}
#endif
