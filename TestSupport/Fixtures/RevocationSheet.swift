import SwiftUI
import ThoroughlyCore

/// Staged only in the generated UI app. The normal confirmation view and action stay intact.
struct RevocationSheet: View {
    let model: ReviewModel
    @State private var outcome: String?

    var body: some View {
        if CommandLine.arguments.contains("--access"), CommandLine.arguments.contains("--revoke") {
            VStack {
                ConfirmationSheet(model: model)
                if let outcome {
                    Text(verbatim: outcome)
                } else {
                    Button("Replace generated Preview") {
                        guard model.reviewing, let plan = model.plan, plan.entries.count == 1,
                              let target = model.requestedFolder, plan.entries[0].id == target.path
                        else { outcome = "Unexpected review scope"; return }
                        do {
                            try RecoveryFixture.replaceReviewedPreview(target)
                            outcome = "Preview identity changed"
                        } catch {
                            outcome = "Preview replacement failed"
                        }
                    }
                }
            }.padding(.bottom, 12)
        } else {
            ConfirmationSheet(model: model)
        }
    }
}
