#if !APP_STORE && !LEGACY_REVIEW
import SwiftUI
import ThoroughlyCore

struct PluginDetail: View {
    let item: PluginStore.Item
    let manager: PluginManager
    @State private var removing = false
    @State private var submission: Data?

    var body: some View {
        if let details = item.details {
            HStack {
                Button("Plugins", systemImage: "chevron.left") { manager.detail = nil }
                Spacer()
                Text(item.enabled ? "Enabled" : "Disabled").foregroundStyle(.secondary)
            }.padding()
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(verbatim: details.title).font(.title.bold())
                    Text(verbatim: "\(PluginListing.label(item.source, item.bundledApplicationID)) · \(item.id) · \(details.version)").textSelection(.enabled)
                    if let value = item.contribution {
                        Text(verbatim: "Community · \(value.author) · \(value.source)")
                        Text(verbatim: value.rationale)
                        if manager.state?.revoked(item.id) == true {
                            Label("Revoked. This version can’t be enabled.", systemImage: "exclamationmark.shield")
                        }
                        if let update = manager.state?.update(for: item.id) {
                            Button("Review Update") { manager.view(update) }
                        }
                    }
                    if let app = item.active?.app {
                        Text(verbatim: app.path).font(.callout).textSelection(.enabled)
                    }
                    ForEach(details.rules.indices, id: \.self) { index in
                        let rule = details.rules[index]
                        GroupBox {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(verbatim: rule.source).bold()
                                Text(verbatim: rule.pattern).textSelection(.enabled)
                                Text(verbatim: rule.purpose)
                                Text(verbatim: rule.impact)
                                if !rule.disclaimer.isEmpty { Text(verbatim: rule.disclaimer).bold() }
                            }.frame(maxWidth: .infinity, alignment: .leading).padding(8)
                        }
                    }
                }.padding(22)
            }
            Divider()
            HStack {
                if let revision = item.active {
                    Button("Remove Plugin…", role: .destructive) { removing = true }.disabled(!manager.writable)
                    Spacer()
                    if item.source == .community {
                        if let rollback = manager.state?.rollback(for: item.id) {
                            Button("Review Previous…") { manager.view(rollback) }
                        }
                        Button("Make Personal Copy") { manager.open(item) }
                            .disabled(!manager.writable || manager.state?.revoked(item.id) == true)
                    } else {
                        Button("Contribute…") {
                            do { submission = try Contribution.redacted(.importing(revision.bytes)) }
                            catch { manager.problem = pluginMessage(error) }
                        }
                        Button("Export JSON…") {
                            do { try PluginHost.export(revision.bytes) }
                            catch { manager.problem = pluginMessage(error) }
                        }
                        if item.previous != nil {
                            Button("Review Previous…") { manager.open(item, previous: true) }.disabled(!manager.writable)
                        }
                        Button("Edit Plugin") { manager.open(item) }
                            .buttonStyle(.borderedProminent).disabled(!manager.writable)
                    }
                } else {
                    Text("Bundled rules can be disabled. Their protections stay in place.")
                }
            }.padding()
            .sheet(isPresented: Binding(get: { submission != nil }, set: { if !$0 { submission = nil } })) {
                if let submission {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("Review contribution template").font(.title2.bold())
                        Text("Only the number of rules and their age thresholds remain. App, author, paths, types and descriptions are fictional examples. Replace them with public details before submitting for review. Nothing is uploaded.")
                        ScrollView { Text(verbatim: String(decoding: submission, as: UTF8.self))
                            .font(.body.monospaced()).textSelection(.enabled) }
                        HStack {
                            Button("Cancel", role: .cancel) { self.submission = nil }
                            Spacer()
                            Button("Save Template…") {
                                do { try PluginHost.export(submission, contribution: true) }
                                catch { manager.problem = pluginMessage(error) }
                                self.submission = nil
                            }
                        }
                    }.padding(20).frame(width: 540, height: 440)
                }
            }
            .confirmationDialog("Remove this plugin configuration?", isPresented: $removing, titleVisibility: .visible) {
                Button("Remove Configuration", role: .destructive) {
                    manager.change { try await $0.remove(item.id, in: $1) }
                }
                Button("Cancel", role: .cancel) {}
            } message: { Text("Only the installed configuration for \(details.title) will be removed. Your files stay in place.") }
        }
    }
}
#endif
