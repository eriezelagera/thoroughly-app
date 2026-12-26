#if !APP_STORE
import SwiftUI
import ThoroughlyCore

/// Finder recovery is manual so a recreated original is never overwritten by the app.
struct ReceiptView: View {
    let record: Receipt
    let close: () -> Void
    let dismiss: () -> Void
    @State private var confirming = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Cleanup receipt").font(.title2.bold())
            if record.stagingBlocked == true {
                Text(Review.stagingHelp).font(.callout).foregroundStyle(.orange).textSelection(.enabled)
            }
            if record.persistenceFailed {
                Label("Saving stopped. Keep these details before closing. Some results may be missing after restart.",
                      systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
            Text("Check Trash in Finder. Use Put Back only if the original is missing. If it was recreated, compare both copies first.")
                .foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(record.items) { item in
                        Text(item.message).bold()
                        Text(verbatim: item.id).textSelection(.enabled)
                        if let path = item.destination {
                            Text("Trash location  \(path.path)").foregroundStyle(.secondary).textSelection(.enabled)
                        }
                        Divider()
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            if record.stagingBlocked != true {
                Text("Dismiss this receipt before the next cleanup. Nothing will be retried.").font(.callout)
            }
            HStack {
                Button("Dismiss receipt…", role: .destructive) { confirming = true }
                    .disabled(record.stagingBlocked == true)
                Spacer()
                Button("Keep receipt", action: close).keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 580, height: 410)
        .alert("Remove this local receipt?", isPresented: $confirming) {
            Button("Cancel", role: .cancel) {}
            Button("Dismiss receipt", role: .destructive, action: dismiss)
        } message: {
            Text("This removes the recovery details only. Files in Trash and original folders stay where they are.")
        }
    }
}
#endif
