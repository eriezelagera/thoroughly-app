import Darwin
import Foundation
import Testing
@testable import ThoroughlyCore

/// Fixed workload for a local Release run. Timings are observations, never pass thresholds.
@Test func largeTreeCancellationAndFreshScan() async throws {
    let root = fixtureParent.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let fm = FileManager.default
    try fm.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: root) }
    let rules = try (0..<64).map { index in
        let folder = root.appendingPathComponent(String(format: "Batch%02d", index), isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        for number in 0..<128 {
            let name = String(format: "%032x.cache", number)
            try Data([0x41]).write(to: folder.appendingPathComponent(name), options: .withoutOverwriting)
        }
        return Rule("Sample", "Fixtures", folder, "Generated", reviewOnly: true)
    }

    let coordinator = ScanCoordinator()
    let (events, signal) = AsyncStream.makeStream(of: ContinuousClock.Instant.self)
    let cancelled = await coordinator.scan(ScanRequest()) { request in
        defer { signal.finish() }
        let discovery = Discovery { url in
            if url.path == rules[8].id {
                signal.yield(.now)
                withUnsafeCurrentTask { $0?.cancel() }
            }
            return true
        }
        return ScanSnapshot.build(rules: rules, activity: inactive, discovery: discovery, request: request)
    }
    let stopped = ContinuousClock.now
    var iterator = events.makeAsyncIterator()
    let requested = try #require(await iterator.next())
    #expect(cancelled.cancelled && cancelled.entries.isEmpty && cancelled.findings.isEmpty)

    let request = ScanRequest()
    let start = ContinuousClock.now
    let heartbeat = Task { @MainActor in
        var last = start
        var count = 0
        var longest = Duration.zero
        while !Task.isCancelled {
            do { try await Task.sleep(for: .milliseconds(10)) } catch { break }
            let now = ContinuousClock.now
            longest = max(longest, now - last)
            last = now
            count += 1
        }
        return (count, max(longest, ContinuousClock.now - last))
    }
    let fresh = await coordinator.scan(request) {
        ScanSnapshot.build(rules: rules, activity: inactive, request: $0)
    }
    let elapsed = ContinuousClock.now - start
    heartbeat.cancel()
    let (ticks, gap) = await heartbeat.value
    var usage = rusage()
    try #require(getrusage(RUSAGE_SELF, &usage) == 0)
    print("Rehearsal files=8192 scan=\(elapsed) cancellation=\(stopped - requested) " +
          "mainTicks=\(ticks) longestGap=\(gap) processPeakBytes=\(usage.ru_maxrss)")
    #expect(fresh.request.generation == request.generation && fresh.coverage == .complete)
    #expect(fresh.entries.count == rules.count && fresh.findings.count == 8192)
    #expect(fresh.entries.allSatisfy { $0.block != nil && $0.files == 128 })
    #expect(fresh.totals(selecting: []).selected == 0)
    for rule in rules {
        #expect(try fm.contentsOfDirectory(atPath: rule.id).count == 128)
    }
}
