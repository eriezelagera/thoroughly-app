#if canImport(FoundationModels) && compiler(>=6.2)
import FoundationModels
#endif
import Foundation

/// SystemLanguageModel is the local model. No tool list, transcript reuse or fallback service.
public struct AppleInsightProvider: InsightProvider {
    public init() {}

    public var unavailable: InsightFailure? {
        guard InsightPrompts.bundled != nil else { return .unavailable }
        #if canImport(FoundationModels) && compiler(>=6.2)
        if #available(macOS 26, *) {
            let model = SystemLanguageModel.default
            switch model.availability {
            case .available: return model.supportsLocale() ? nil : .locale
            case .unavailable(.deviceNotEligible): return .device
            case .unavailable(.modelNotReady): return .downloading
            case .unavailable(.appleIntelligenceNotEnabled): return .service
            case .unavailable: return .unavailable
            }
        }
        #endif
        return .unavailable
    }

    public func generate(_ input: InsightInput) async throws -> InsightProposal {
        #if canImport(FoundationModels) && compiler(>=6.2)
        if #available(macOS 26, *) {
            if let unavailable { throw unavailable }
            guard let prompts = InsightPrompts.bundled else { throw InsightFailure.unavailable }
            try Task.checkCancellation()
            do {
                if input.task == .explain && !input.usesPluginChoices {
                    guard let context = input.context else { throw InsightFailure.malformed }
                    let schema = try Self.explanationSchema(context)
                    let session = LanguageModelSession(model: SystemLanguageModel.default, tools: [],
                                                       instructions: Instructions(context.instructions))
                    let output = try await session.respond(to: input.prompt, schema: schema,
                        options: .init(temperature: 0.1, maximumResponseTokens: 160)).content
                    try Task.checkCancellation()
                    return try input.generated(purpose: output.value(String.self, forProperty: "purpose"),
                                               impact: output.value(String.self, forProperty: "impact"))
                }
                let choices = input.alternatives
                guard !choices.isEmpty else { throw InsightFailure.malformed }
                let option = DynamicGenerationSchema(name: "Interpretation", anyOf: choices.keys.sorted())
                let schema = try GenerationSchema(root: .init(name: "Answer", properties: [
                    .init(name: "interpretation", schema: option)
                ]), dependencies: [])
                try Task.checkCancellation()
                let session = LanguageModelSession(model: SystemLanguageModel.default, tools: [],
                                                   instructions: Instructions(prompts.interpretation))
                let output = try await session.respond(to: input.prompt, schema: schema).content
                try Task.checkCancellation()
                guard let code = try? output.value(String.self, forProperty: "interpretation"), let proposal = choices[code]
                else { throw InsightFailure.malformed }
                return proposal
            } catch let error as InsightFailure { throw error }
            catch {
                try Task.checkCancellation()
                throw unavailable ?? Self.failure(error)
            }
        }
        #endif
        throw InsightFailure.unavailable
    }

    #if canImport(FoundationModels) && compiler(>=6.2)
    @available(macOS 26, *)
    static func explanationSchema(_ context: ExplanationContext) throws -> GenerationSchema {
        try GenerationSchema(root: .init(name: "Explanation", properties: [
            .init(name: "purpose", description: context.purposeGuide, schema: .init(type: String.self)),
            .init(name: "impact", description: context.impactGuide, schema: .init(type: String.self))
        ]), dependencies: [])
    }

    @available(macOS 26, *)
    private static func failure(_ error: Error) -> InsightFailure {
        #if compiler(>=6.4)
        if #available(macOS 27, *), let error = error as? LanguageModelError {
            switch error {
            case .contextSizeExceeded: return .limit
            case .guardrailViolation, .refusal: return .refused
            case .unsupportedLanguageOrLocale: return .locale
            case .timeout: return .timeout
            default: return .failed
            }
        }
        #endif
        guard let error = error as? LanguageModelSession.GenerationError else { return .failed }
        switch error {
        case .refusal, .guardrailViolation: return .refused
        case .exceededContextWindowSize: return .limit
        case .unsupportedLanguageOrLocale: return .locale
        case .assetsUnavailable: return .downloading
        case .decodingFailure: return .malformed
        default: return .failed
        }
    }
    #endif
}
