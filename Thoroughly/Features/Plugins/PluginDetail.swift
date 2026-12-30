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
                Button("Clone Plugin…") { manager.clone(item) }
                    .disabled(!manager.writable || manager.state?.items.contains(item) != true ||
                              manager.state?.revoked(item.id) != false)
            }.padding()
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(verbatim: details.title).font(.title.bold())
                    PluginAppWarning(message: manager.appWarnings[item.id])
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
                    if item.source != .personal {
                        if manager.state?.items.contains(item) == true, let json = try? item.configurationJSON() {
                            if item.source == .builtin {
                                Text("Bundled plugin · Selected rule \(item.id)").foregroundStyle(.secondary)
                            }
                            PluginConfiguration(json: json).id(item.id)
                        } else {
                            Text("Configuration unavailable. Reopen the plugin to check its current version.")
                        }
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
                    manager.change { store, state in
                        guard state.items.contains(item) else { throw CancellationError() }
                        return try await store.remove(item.id, in: state)
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: { Text("Only the installed configuration for \(details.title) will be removed. Your files stay in place.") }
        }
    }
}

private struct PluginConfiguration: View {
    let json: String
    @State private var raw = false

    var body: some View {
        Picker("Configuration", selection: $raw) {
            Text("Form").tag(false)
            Text("JSON").tag(true)
        }.pickerStyle(.segmented)
        if raw {
            ScrollView([.horizontal, .vertical]) {
                Text(verbatim: json).font(.body.monospaced()).textSelection(.enabled)
                    .fixedSize().padding(8)
            }.frame(height: 300).background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
        } else if let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] {
            ForEach(object.keys.sorted(), id: \.self) { key in
                if let value = object[key] {
                    GroupBox {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(Array(Self.fields(value).enumerated()), id: \.offset) { _, field in
                                LabeledContent {
                                    Text(verbatim: field.1).textSelection(.enabled).multilineTextAlignment(.trailing)
                                } label: { Text(verbatim: field.0).foregroundStyle(.secondary) }
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    } label: { Text(verbatim: key) }
                }
            }
        }
    }

    static func fields(_ value: Any, path: [String] = []) -> [(String, String)] {
        if let map = value as? [String: Any], !map.isEmpty {
            return map.keys.sorted().flatMap { key in fields(map[key]!, path: path + [key]) }
        }
        if let list = value as? [Any], !list.isEmpty {
            return list.enumerated().flatMap { fields($0.element, path: path + [String($0.offset + 1)]) }
        }
        return [(path.joined(separator: " › "), String(describing: value))]
    }
}
#endif
