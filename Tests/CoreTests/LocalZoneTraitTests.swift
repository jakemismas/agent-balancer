import Foundation
import Testing

@testable import Core

@Suite(.localZone("Asia/Tokyo")) struct LocalZoneTraitTests {
    @Test func eachTestRunsHoldingTheGateWithItsZone() async {
        #expect(await ZoneGate.shared.isHeld)
        #expect(LocalTime.zone.identifier == "Asia/Tokyo")
        async let child = LocalTime.zone.identifier
        #expect(await child == "Asia/Tokyo")
    }

    /// Two zones bound at once, taking turns line by line: each task reads only its own.
    @Test func twoZonesBoundAtOnceNeverMix() async throws {
        let monday = try #require(ISO8601DateFormatter().date(from: "2026-11-16T17:00:00Z"))
        let expected = ["UTC": "Mon 5:00 PM", "America/Los_Angeles": "Mon 9:00 AM"]
        let wrong = await withTaskGroup(of: Int.self) { group in
            for (identifier, text) in expected {
                let zone = TimeZone(identifier: identifier)
                group.addTask {
                    await LocalTime.$taskZone.withValue(zone) {
                        var misses = 0
                        for _ in 0..<500 {
                            if MenuFormat.when(monday) != text { misses += 1 }
                            await Task.yield()
                        }
                        return misses
                    }
                }
            }
            return await group.reduce(0, +)
        }
        #expect(wrong == 0)
    }
}

/// The zone with nothing bound, as the shipped app reads it.
@Suite struct LocalTimeUnboundTests {
    @Test func withNoZoneBoundItIsTheSystemZone() {
        #expect(LocalTime.$taskZone.get() == nil)
        #expect(LocalTime.zone == TimeZone.current)
        #expect(LocalTime.zone.identifier == TimeZone.current.identifier)
    }
}
