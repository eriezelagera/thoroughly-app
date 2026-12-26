#if !APP_STORE && !LEGACY_REVIEW
import Foundation
import ThoroughlyCore

/// Shared by Settings and every inspector. The private fixture replaces this file.
@MainActor
enum InsightEnvironment {
    static let consent = InsightConsent(domain: "com.prgrnnr.Thoroughly", provider: AppleInsightProvider())
}
#endif
