import Foundation

/// Volume-local file numbers identify allocations only within this scan.
struct Leaf: Sendable {
    struct ID: Hashable, Sendable {
        let volume: dev_t
        let file: ino_t
    }
    let id: ID
    let url: URL
    let parents: [PathSafety.Identity]
    let fingerprint: String
    let allocated: Int64
}

struct Finding: Sendable {
    let leaf: Leaf
    let app: String
    let category: String
    let impact: String
    let status: Eligibility
    var matches: Set<Rule>
}
