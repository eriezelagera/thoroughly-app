import Foundation

/// Classification and draft suggestions stay closed. Only Explain can carry transient prose.
public struct InsightProposal: Sendable {
    public enum Kind: String, Sendable { case preview, image, web, build, cache, package, unknown }
    public enum Impact: String, Sendable { case rebuild, unknown }
    public enum Reference: String, Sendable { case type, size, age, pair }
    let kind: Kind
    let impact: Impact
    let reference: Reference
    var explanation: (purpose: String, impact: String)?

    public init(kind: Kind, impact: Impact, reference: Reference) {
        self.kind = kind
        self.impact = impact
        self.reference = reference
    }
}

public struct InsightResult: Sendable {
    /// Strength of the evidence for a type suggestion. Never a cleanup decision.
    public let typeConfidence: String
    public let text: String
    public let evidence: String
    public let label: String?
    public let related: Bool
}

extension InsightInput {
    private var supported: InsightProposal.Kind {
        switch type {
        case .thumbnail, .render: .preview
        case .image: .image
        case .web: .web
        case .build: .build
        case .folder where context?.topic == .package: .package
        case .folder where context?.topic == .cache: .cache
        default: .unknown
        }
    }

    public var offlineExplanation: String {
        let kind: InsightProposal.Kind = context == nil ? .unknown : supported
        return localText(.init(kind: kind, impact: kind == .unknown ? .unknown : .rebuild, reference: .type))
    }

    /// The host supplies the kind and evidence. Generated words never become draft labels.
    func generated(purpose: String, impact: String) throws -> InsightProposal {
        guard task == .explain, context != nil else { throw InsightFailure.malformed }
        var proposal = InsightProposal(kind: supported, impact: .rebuild, reference: .type)
        proposal.explanation = (purpose, impact)
        return proposal
    }

    /// Generate a request-specific grammar, including honest abstention citing any present
    /// signal. The provider can choose uncertainty even when a classification is supported.
    var alternatives: [String: InsightProposal] {
        var choices = [String: InsightProposal]()
        if size != nil { choices["uncertainFromSize"] = .init(kind: .unknown, impact: .unknown, reference: .size) }
        if age != nil { choices["uncertainFromAge"] = .init(kind: .unknown, impact: .unknown, reference: .age) }
        guard type != nil else { return choices }
        choices["uncertainFromType"] = .init(kind: .unknown, impact: .unknown, reference: .type)
        let kind = supported
        guard kind != .unknown else { return choices }
        let key = kind.rawValue
        choices[key + "FromType"] = .init(kind: kind, impact: .unknown, reference: .type)
        if task == .explain && kind != .image {
            choices[key + "MayRebuildFromType"] = .init(kind: kind, impact: .rebuild, reference: .type)
        }
        if task == .discover && peer != nil && kind == .preview {
            choices["previewRelatedPair"] = .init(kind: kind, impact: .unknown, reference: .pair)
        }
        return choices
    }

    public func validate(_ proposal: InsightProposal) throws -> InsightResult {
        let pair = proposal.reference == .pair
        guard proposal.kind == .unknown || (proposal.kind == supported && (pair || proposal.reference == .type)),
              proposal.impact == .unknown || ![.unknown, .image].contains(proposal.kind),
              !pair || (task == .discover && peer != nil && proposal.kind == .preview)
        else { throw InsightFailure.malformed }
        let evidence: String
        switch proposal.reference {
        case .pair:
            evidence = String(localized: "Both verified preview patterns are present. They may be related.")
        case .age where age != nil:
            evidence = String(localized: "Modification age alone doesn’t establish last use.")
        case .size where size != nil:
            evidence = String(localized: "Size alone doesn’t establish purpose.")
        case .type where type != nil:
            evidence = String(localized: "Based on the file or folder category shown above.")
        default: throw InsightFailure.malformed
        }
        let text: String
        if let prose = proposal.explanation {
            guard task == .explain, proposal.reference == .type, proposal.kind == supported,
                  proposal.impact == .rebuild, let context else { throw InsightFailure.malformed }
            text = try context.validate(purpose: prose.purpose, impact: prose.impact)
        } else {
            text = localText(proposal)
        }
        let label = task == .discover && proposal.kind == .preview
            ? (type == .thumbnail ? String(localized: "Project thumbnails") : String(localized: "Rendered project previews")) : nil
        let confidence: String
        switch proposal.kind {
        case .unknown: confidence = String(localized: "Type confidence · Unknown")
        case .image: confidence = String(localized: "Type confidence · Limited")
        case .web, .build, .preview, .cache, .package: confidence = String(localized: "Type confidence · Supported by category")
        }
        return InsightResult(typeConfidence: confidence, text: text, evidence: evidence, label: label, related: pair)
    }

    private func localText(_ proposal: InsightProposal) -> String {
        var text = switch proposal.kind {
        case .preview: String(localized: "These may be previews used to display a project.")
        case .web: String(localized: "Web caches can store copies of website images, scripts and other page resources.")
        case .build: String(localized: "This may hold generated build files.")
        case .cache: String(localized: "Apps can keep local copies of resources here for faster access.")
        case .package: String(localized: "This cache can hold downloaded packages for future installations.")
        case .image: String(localized: "This may be an image. Its purpose is uncertain.")
        case .unknown: String(localized: "The type and purpose are uncertain. Check the original app.")
        }
        if task == .explain {
            let impact = switch (proposal.impact, proposal.kind) {
            case (.rebuild, .web): String(localized: "Pages may load more slowly while these resources download again.")
            case (.rebuild, .package): String(localized: "Installing packages may require another download.")
            case (.rebuild, _): String(localized: "Rebuilding these files may take time.")
            case (.unknown, _): String(localized: "The effect of a change is unknown.")
            }
            text += " " + impact
        }
        return text
    }
}
