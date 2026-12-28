#if !APP_STORE
import SwiftUI
import ThoroughlyCore

struct ConfirmationSheet: View {
    let model: ReviewModel
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let state = model.selection, let plan = model.plan {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Review Selection").font(.title2.bold())
                    HStack(spacing: 4) {
                        if state.fileCount == 1 { Text("1 file") } else { Text("\(state.fileCount) files") }
                        Text("· \(reviewSize(state.selectedBytes)) · \(state.hiddenCount) hidden by filters")
                    }.foregroundStyle(.secondary).monospacedDigit()
                }
                Divider()
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(plan.entries) { row in
                            HStack(alignment: .top) {
                                Toggle("Include \(row.displayName)", isOn: Binding(get: { true },
                                    set: { _ in model.remove(row) })).labelsHidden().toggleStyle(.checkbox)
                                VStack(alignment: .leading, spacing: 5) {
                                    HStack {
                                        Text(verbatim: row.displayName).bold()
                                        Spacer()
                                        Text(reviewSize(row.bytes)).monospacedDigit().fixedSize()
                                    }
                                    Text(verbatim: row.id).font(.callout.monospaced()).textSelection(.enabled)
                                    Text(verbatim: row.rule.note).font(.callout).foregroundStyle(.secondary)
                                    if !row.independent {
                                        DisclosureGroup("Whole folder · \(row.files) items") {
                                            Text("Removing any child deselects the whole folder.").font(.caption)
                                            FileList(files: state.children(of: row)) { model.remove(row) }
                                        }
                                    }
                                }
                            }
                            Divider()
                        }
                    }
                }
                Divider()
                Text("Changed or busy items will be skipped. Moving items to Trash on the same volume may not free space.")
                    .foregroundStyle(.secondary).font(.callout)
                HStack {
                    Spacer()
                    Button("Cancel") { model.cancel() }.keyboardShortcut(.cancelAction)
                    Button("Move to Trash", role: .destructive) { model.confirm(plan.id) }
                        .buttonStyle(.borderedProminent).tint(.red)
                        .disabled(!model.mayChoose || plan.entries.isEmpty || plan.generation != state.snapshot.request.generation)
                }
            }
        }
        .padding(24).frame(width: 555, height: 470)
        .onExitCommand { model.cancel() }
        .accessibilityAction(.escape) { model.cancel() }
    }
}
#endif
