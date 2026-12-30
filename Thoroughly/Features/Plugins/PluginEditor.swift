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
    let base: PluginStore.Revision?
    var json = "" { didSet { preview = nil } }
    private(set) var editingJSON = false
    let source: PluginDraftBuilder?
    let clonedFrom: PluginStore.Item.Source?
    var preview: PluginPreview?
    var yaml = "" { didSet { preview = nil } }
    private(set) var advanced = false
    private var requiredBundleID: String?

    init(_ document: PluginDocument, app: URL? = nil, replacing: String? = nil,
         source: PluginDraftBuilder? = nil, clonedFrom: PluginStore.Item.Source? = nil,
         base: PluginStore.Revision? = nil) {
        self.base = base
        self.clonedFrom = clonedFrom
        self.document = document
        self.app = app
        self.replacing = replacing
        self.source = source
        let id = document.application.bundleID
        requiredBundleID = id.isEmpty ? nil : id
    }

    func current(in state: PluginStore.State?) -> Bool {
        guard let replacing else { return true }
        guard let base else { return false }
        return state?.items.first(where: { $0.id == replacing })?.active == base
    }

    func switchJSON() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let text = String(decoding: try encoder.encode(document), as: UTF8.self)
        if editingJSON {
            if !json.utf8.elementsEqual(text.utf8) {
                let parsed = try PluginDocument.importing(Data(json.utf8))
                guard parsed.id == document.id,
                      replacing == nil || parsed.application.bundleID == document.application.bundleID
                else { throw CocoaError(.fileReadCorruptFile) }
                if parsed.application.bundleID != document.application.bundleID {
                    app = nil
                    requiredBundleID = parsed.application.bundleID
                }
                document = parsed
            }
        } else { json = text }
        editingJSON.toggle()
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
                if draft.replacing == nil && !draft.advanced && !draft.editingJSON {
                    Button("Use Example") {
                        var example = PluginDocument.draft(example: true)
                        example.application.bundleID = ""
                        manager.draft = PluginDraft(example)
                        manager.problem = nil
                    }
                        .buttonStyle(.link)
                }
                Picker("Editor", selection: Binding(get: {
                    draft.editingJSON ? 1 : draft.advanced ? 2 : 0
                }, set: { target in
                    do {
                        if draft.editingJSON { try draft.switchJSON() }
                        if draft.advanced { try draft.switchMode() }
                        if target == 1 { try draft.switchJSON() }
                        if target == 2 { try draft.switchMode() }
                        manager.problem = nil
                    } catch { manager.problem = pluginMessage(error) }
                })) {
                    Text("Form").tag(0)
                    Text("JSON").tag(1)
                    Text("YAML").tag(2)
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
            }
        }.padding()
        Divider()
        if let source = draft.clonedFrom, draft.preview == nil {
            if source == .builtin {
                Text("Personal scan only. Rule descriptions were copied. Choose an app and enter its cache subfolders and file extensions. Native locations, commands and cleanup stay with the original.")
                    .fixedSize(horizontal: false, vertical: true).padding(.horizontal)
            } else {
                Text("This personal copy starts without AI or a previous test. Customize it and test before saving.")
                    .fixedSize(horizontal: false, vertical: true).padding(.horizontal)
            }
        }
        if let preview = draft.preview {
            RulePreview(preview: preview, document: draft.document)
        } else if draft.editingJSON {
            TextEditor(text: $draft.json).font(.body.monospaced()).accessibilityLabel("Plugin JSON")
                .autocorrectionDisabled().padding()
            Text("Return to Form to validate your JSON before testing.").foregroundStyle(.secondary)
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
        if !draft.current(in: manager.state) {
            Text("The saved plugin changed. Copy any edits you want to keep and reopen the plugin.")
        }
        Divider()
        HStack {
            Label("Scan only", systemImage: "shield").foregroundStyle(.secondary)
            Spacer()
            Button("Cancel") { manager.draft = nil; manager.problem = nil }
                .keyboardShortcut(.cancelAction).disabled(manager.busy)
            if let preview = draft.preview {
                Button("Back to Editor") { draft.preview = nil }
                Button("Save Plugin") {
                    guard draft.current(in: manager.state) else { return }
                    manager.change { store, _ in
                        try await store.save(draft.document, reviewed: preview, replacing: draft.replacing)
                    }
                }.buttonStyle(.borderedProminent).disabled(!manager.writable || !draft.current(in: manager.state))
            } else if !draft.advanced && !draft.editingJSON {
                Button("Test Rule") { test() }
                    .buttonStyle(.borderedProminent).disabled(draft.app == nil || !manager.writable || !draft.current(in: manager.state))
            }
        }.padding()
    }

    private func test() {
        guard let app = draft.app, let state = manager.state, draft.current(in: state), manager.writable else { return }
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
                if let detail = manager.detail, manager.state?.items.contains(detail) != true {
                    manager.detail = nil
                }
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
