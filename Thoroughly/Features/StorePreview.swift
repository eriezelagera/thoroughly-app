#if APP_STORE
import SwiftUI
import ThoroughlyCore

/// No access to Direct recovery, live discovery or dispatch in this channel.
/// Bundled descriptions are informational. They never become filesystem rules.
struct StorePreview: View {
    private let examples = Catalog.examples

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Sandbox preview", systemImage: "lock.fill").font(.title2.bold())
            Text("Scanning and cleanup are locked. This build cannot verify activity or check for an outstanding Direct receipt.")
            Text("Use your original Direct app to review or dismiss any pending receipt. Nothing will be retried.")
            Divider()
            if !examples.isEmpty {
                Text("Bundled examples").font(.headline)
                ForEach(examples) { rule in
                    Text("\(rule.title) · Web cache").help(rule.relativePath)
                }
            } else {
                Text("Catalog unavailable")
            }
        }
        .padding(28)
    }
}
#endif
