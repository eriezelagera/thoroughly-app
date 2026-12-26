import Foundation

public protocol InsightProvider: Sendable {
    var unavailable: InsightFailure? { get }
    func generate(_ input: InsightInput) async throws -> InsightProposal
}

/// No framework diagnostics or generated text in errors.
public enum InsightFailure: Error, Sendable, CaseIterable {
    case unavailable, device, service, downloading, locale, refused, limit, timeout, malformed, failed
    public var retryable: Bool { self == .timeout || self == .failed || self == .malformed }

    public var message: String {
        switch self {
        case .unavailable: String(localized: "Unavailable on this Mac")
        case .device: String(localized: "This Mac doesn’t support the on-device model.")
        case .service: String(localized: "Apple Intelligence is turned off.")
        case .downloading: String(localized: "The model isn’t ready. It may still be downloading.")
        case .locale: String(localized: "The current language or region isn’t supported.")
        case .refused: String(localized: "The model declined this request.")
        case .limit: String(localized: "The model’s context limit was reached.")
        case .timeout: String(localized: "The request timed out.")
        case .malformed: String(localized: "The answer couldn’t be verified against the scan facts.")
        case .failed: String(localized: "The request couldn’t be completed.")
        }
    }
}
