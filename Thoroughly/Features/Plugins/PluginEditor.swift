#if !APP_STORE && !LEGACY_REVIEW
import SwiftUI
import ThoroughlyCore

/// Only an exact, freshly tested document may be published. Invalid text stays
/// editable. A failed mode change leaves both the last good form and YAML intact.
@MainActor @Observable
final class PluginDraft {
    var document: PluginDocument { didSet { preview = nil } }
    var app: URL? { didSet { preview = nil } }
    let replacing: String?
    let source: PluginDraftBuilder?
    var preview: PluginPreview?
    var yaml = "" { didSet { preview = nil } }
    private(set) var advanced = false
    private var requiredBundleID: String?

    init(_ document: PluginDocument, app: URL? = nil, replacing: String? = nil,
         source: PluginDraftBuilder? = nil) {
        self.document = document
        self.app = app
        self.replacing = replacing
        self.source = source
        let id = document.application.bundleID
        requiredBundleID = id.isEmpty ? nil : id
    }

    func switchMode() throws {
        let text = try TemplateCodec.editorText(document)
        if advanced {
            // An unchanged template can return to its incomplete form without importing anything.
            if !yaml.utf8.elementsEqual(text.utf8) {
                let parsed = try TemplateCodec.decode(yaml)
                if parsed.application.bundleID != document.application.bundleID {
                    app = nil
                    requiredBundleID = parsed.application.bundleID
                }
                document = parsed
            }
        } else { yaml = text }
        advanced.toggle()
    }

    func choose(_ selection: (URL, String)?) throws {
        guard let (url, id) = selection else { return }
        if let requiredBundleID, requiredBundleID != id {
            throw CocoaError(.fileReadCorruptFile)
        }
        if document.name.isEmpty || document.name == app?.deletingPathExtension().lastPathComponent {
            document.name = url.deletingPathExtension().lastPathComponent
        }
        app = url
        document.application.bundleID = id
    }
}

struct PluginEditor: View {
    @Bindable var draft: PluginDraft
    let manager: PluginManager

    var body: some View {
        HStack {
            Text(draft.preview != nil ? "Review Plugin" : draft.replacing == nil ? "New Plugin" : "Edit Plugin")
                .font(.title2.bold())
            Spacer()
            if draft.preview == nil && draft.source == nil {
                if draft.replacing == nil && !draft.advanced {
                    Button("Use Example") {
                        var example = PluginDocument.draft(example: true)
                        example.application.bundleID = ""
                        manager.draft = PluginDraft(example)
                        manager.problem = nil
                    }
                        .buttonStyle(.link)
                }
                Button("Form") { switchMode() }.disabled(!draft.advanced)
                Button("YAML") { switchMode() }.disabled(draft.advanced)
            }
        }.padding()
        Divider()
        if let preview = draft.preview {
            RulePreview(preview: preview, document: draft.document)
        } else if draft.advanced {
            TextEditor(text: $draft.yaml).font(.body.monospaced()).accessibilityLabel("YAML template")
                .autocorrectionDisabled()
                .overlay(alignment: .topLeading) {
                    if draft.yaml.isEmpty {
                        Text("Enter the plugin template here.")
                            .foregroundStyle(.secondary).padding(6)
                            .allowsHitTesting(false).accessibilityHidden(true)
                    }
                }.padding()
            Text("Use the fixed keys and double quotes. Return to Form to validate the template.")
                .foregroundStyle(.secondary).padding(.bottom)
        } else { form }
        Divider()
        HStack {
            Label("Scan only", systemImage: "shield").foregroundStyle(.secondary)
            Spacer()
            Button("Cancel") { manager.draft = nil; manager.problem = nil }
                .keyboardShortcut(.cancelAction).disabled(manager.busy)
            if let preview = draft.preview {
                Button("Back to Editor") { draft.preview = nil }
                Button("Save Plugin") {
                    manager.change { store, _ in
                        try await store.save(draft.document, reviewed: preview, replacing: draft.replacing)
                    }
                }.buttonStyle(.borderedProminent).disabled(!manager.writable)
            } else if !draft.advanced {
                Button("Test Rule") { test() }
                    .buttonStyle(.borderedProminent).disabled(draft.app == nil || !manager.writable)
            }
        }.padding()
    }

    private func switchMode() {
        do { try draft.switchMode(); manager.problem = nil }
        catch { manager.problem = pluginMessage(error) }
    }

    private func test() {
        guard let app = draft.app, let state = manager.state else { return }
        let document = draft.document
        manager.busy = true
        manager.problem = nil
        Task {
            defer { manager.busy = false }
            do {
                let preview = try await manager.store.preview(document, app: app, in: state, source: draft.source)
                guard manager.draft === draft, document == draft.document, draft.app == app, !draft.advanced else { return }
                draft.preview = preview
            } catch {
                manager.problem = pluginMessage(error)
                manager.state = await manager.store.load()
                if draft.source != nil && !(error is PluginIssue) { manager.draft = nil }
            }
        }
    }

    private var form: some View {
        Form {
            Section("Application") {
                HStack {
                    VStack(alignment: .leading) {
                        if let app = draft.app { Text(verbatim: app.path).lineLimit(1).truncationMode(.middle) }
                        else { Text("Select the matching installed app.") }
                        if !draft.document.application.bundleID.isEmpty {
                            Text(verbatim: draft.document.application.bundleID).foregroundStyle(.secondary)
                                .lineLimit(1).truncationMode(.middle)
                        }
                    }
                    Spacer()
                    if draft.source == nil {
                        Button("Choose App…") {
                            do {
                                guard let selection = try PluginHost.chooseApp() else { return }
                                try draft.choose(selection)
                                manager.problem = nil
                            }
                            catch { manager.problem = String(localized: "Choose the installed app with the matching bundle ID.") }
                        }
                    }
                }
                TextField("Plugin name", text: $draft.document.name, prompt: Text("e.g. Paper Studio"))
                TextField("Version", text: $draft.document.version, prompt: Text(verbatim: "1.0.0"))
                Text(verbatim: draft.document.id).font(.caption.monospaced()).textSelection(.enabled)
                if let summary = draft.document.intelligenceSummary { Text(verbatim: summary) }
            }
            ForEach($draft.document.rules, id: \.id) { $rule in
                Section {
                    RuleForm(rule: $rule, appID: draft.document.application.bundleID, pinned: draft.source != nil)
                    if draft.source == nil && draft.document.rules.count > 1 {
                        Button("Remove Rule") { draft.document.rules.removeAll { $0.id == rule.id } }
                    }
                } header: { Text("Cache rule") }
            }
            if draft.source == nil {
                Button("Add Rule", systemImage: "plus") { draft.document.rules.append(.blank()) }
                    .disabled(draft.document.rules.count >= 32)
            }
            Text("Confirm the exact folders above by choosing Test Rule. Only direct files with the listed extensions are checked.")
                .foregroundStyle(.secondary)
        }.formStyle(.grouped)
    }
}

private struct RuleForm: View {
    @Binding var rule: PluginDocument.Pattern
    let appID: String
    let pinned: Bool

    var body: some View {
        TextField("Rule name", text: $rule.label, prompt: Text("Page previews"))
        TextField("Purpose", text: $rule.purpose, prompt: Text("What does the app store here?"), axis: .vertical)
        TextField("Possible impact", text: $rule.impact, prompt: Text("What might change after removal?"), axis: .vertical)
        if !pinned {
            TextField("Cache subfolder", text: Binding(
                get: { rule.components.joined(separator: "/") },
                set: { rule.components = $0.components(separatedBy: "/") }), prompt: Text("Thumbnails"))
        }
        if appID.isEmpty {
            Text("Choose an app to preview the cache location.").font(.callout).foregroundStyle(.secondary)
        } else if rule.components.isEmpty || rule.components.contains(where: { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            Text("Enter a cache subfolder to preview the location.").font(.callout).foregroundStyle(.secondary)
        } else {
            Text(verbatim: "~/Library/Caches/" + appID + "/" + rule.components.joined(separator: "/"))
                .font(.callout.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
        }
        if pinned {
            Text("Direct files only · \(rule.extensions.joined(separator: ", "))")
        } else {
            TextField("Extensions, comma separated", text: Binding(
                get: { rule.extensions.joined(separator: ",") },
                set: { rule.extensions = $0.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) } }),
                      prompt: Text(verbatim: "heic, png"))
        }
        Stepper("At least \(rule.minimumAgeDays) days old", value: $rule.minimumAgeDays, in: 1...365)
        Text("Recent copies, edits and metadata changes restart the age count.")
            .font(.caption).foregroundStyle(.secondary)
    }
}
#endif
