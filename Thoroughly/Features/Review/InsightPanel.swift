#if !APP_STORE && !LEGACY_REVIEW
import SwiftUI
import ThoroughlyCore

/// Shared by Settings, ordinary and Leftovers details, Discovery and personal rule previews.
struct InsightControls: View {
    let consent: InsightConsent
    var inSettings = false
    @State private var about = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ViewThatFits(in: .horizontal) {
                HStack { controls }
                VStack(alignment: .leading) { controls }
            }
            if inSettings {
                if let failure = consent.unavailable {
                    Text(verbatim: failure.message).font(.callout).foregroundStyle(.secondary)
                } else {
                    Text("Applies to all of Thoroughly. Each request runs on this Mac only when you ask.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
        }
        .sheet(isPresented: $about) {
            VStack(alignment: .leading, spacing: 14) {
                Text("Apple Foundation Models").font(.title2.bold())
                Text("On-device AI can explain a result, suggest a type or compare preview patterns. Each request runs on this Mac only when you ask.")
                Text("Thoroughly shares categories, approximate sizes and modification ages. For built-in results, Explain can also use broad file types and approximate file counts. Discovery can share a second verified preview category.")
                Text("Contents, names, app identifiers and full paths stay out. AI can make mistakes. It can’t unlock or remove anything.")
                Text("Only this preference and disclosure version are stored. Turn AI off here or in Settings to clear answers. Rule names you choose to use remain editable.")
                    .foregroundStyle(.secondary)
                Divider()
                HStack {
                    if consent.enabled {
                        Button("Done") { about = false }.keyboardShortcut(.defaultAction)
                    } else {
                        Button("Keep AI Off") { consent.setEnabled(false); about = false }.keyboardShortcut(.cancelAction)
                        Spacer()
                        Button("Enable On-Device AI") { consent.setEnabled(true); about = false }
                            .buttonStyle(.borderedProminent)
                    }
                }
            }.padding(24).frame(width: 460).fixedSize(horizontal: false, vertical: true)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            consent.refresh()
        }
    }

    @ViewBuilder private var controls: some View {
        HStack(spacing: 6) {
            Image(systemName: "sparkles").accessibilityHidden(true)
            Text(verbatim: inSettings ? consent.settingsStatus : consent.status)
                .fixedSize(horizontal: false, vertical: true)
        }.foregroundStyle(.secondary)
        Spacer(minLength: 8)
        Button(inSettings && !consent.enabled ? "Set Up On-Device AI…" : "About on-device AI") { about = true }
            .buttonStyle(.link)
        if consent.enabled {
            Button("Turn Off AI") { consent.setEnabled(false) }.controlSize(.small)
        }
    }
}

/// The inspector owns a transient display ID, never a rule, selection or path identifier.
struct InsightPanel: View {
    let facts: InsightFacts
    /// A summary shares one set of consent controls across its labeled parts.
    var summaryTitle: String?
    var isCurrent: @MainActor () -> Bool = { true }
    var useLabel: ((String) -> Void)?
    var consent = InsightEnvironment.consent
    @State var id = UUID()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if summaryTitle == nil { InsightControls(consent: consent) }
            if let input = facts.input(for: .explain),
               !consent.enabled || consent.unavailable != nil || consent.problem(for: id) != nil || !input.canGenerateExplanation {
                Text(verbatim: input.offlineExplanation).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if consent.enabled && consent.unavailable == nil {
                if consent.running(id) {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text("Checking the scan facts…")
                        Spacer()
                        Button("Cancel request") { consent.clear(id) }
                    }
                } else if let answer = consent.answer(for: id) {
                    annotation(answer)
                } else {
                    let failure = consent.problem(for: id)
                    if let failure {
                        Text(verbatim: failure.message).foregroundStyle(.secondary)
                    }
                    if failure?.retryable != false {
                        ViewThatFits(in: .horizontal) {
                            HStack { actions }
                            VStack(alignment: .leading) { actions }
                        }
                    }
                }
            }
        }
        .font(.callout)
        .onDisappear { consent.clear(id) }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if (consent.running(id) || consent.answer(for: id) != nil) && !isCurrent() { consent.clear(id) }
        }
    }

    @ViewBuilder private var actions: some View {
        if let input = facts.input(for: .explain), input.canGenerateExplanation {
            Button { consent.start(input, for: id, isCurrent: isCurrent) } label: {
                if let summaryTitle { Text("Explain \(summaryTitle)") }
                else { Text("Explain this result") }
            }
        }
        if let input = facts.input(for: .classify) {
            Button("Suggest a type") { consent.start(input, for: id, isCurrent: isCurrent) }
        }
        if let input = facts.input(for: .discover) {
            Button("Explore patterns") { consent.start(input, for: id) }
        }
    }

    private func annotation(_ answer: InsightResult) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Image(systemName: "sparkles").accessibilityHidden(true)
                        Text(verbatim: InsightEnvironment.annotationTitle)
                    }.font(.headline).foregroundStyle(.indigo)
                    Text(verbatim: answer.text)
                    Text(verbatim: answer.typeConfidence).fontWeight(.medium)
                    Text(verbatim: answer.evidence)
                    if let label = answer.label { Text("Suggested rule name · \(label)").bold() }
                    Text("AI can make mistakes. Check the scan facts.")
                }
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("insight.annotation")
                Spacer()
                Button("Dismiss answer", systemImage: "xmark.circle") { consent.clear(id) }
                    .labelStyle(.iconOnly).buttonStyle(.borderless).help("Dismiss answer")
            }
            if let label = answer.label, let useLabel {
                Button("Use name in draft") { useLabel(label); consent.clear(id) }
            }
        }
        .padding(12)
        .background(LinearGradient(colors: [.indigo.opacity(0.09), .purple.opacity(0.07)],
                                   startPoint: .leading, endPoint: .trailing), in: RoundedRectangle(cornerRadius: 10))
    }
}
#endif
