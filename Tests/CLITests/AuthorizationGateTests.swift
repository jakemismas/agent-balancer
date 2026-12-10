import Foundation
import Testing

@testable import AgentBalancerBar

/// Two notices due at once while permission is undecided ask the system once: the second waits
/// for the first request's answer.
@MainActor
@Suite struct AuthorizationGateTests {
    /// A request that stays open until the test answers it.
    @MainActor final class Pending {
        var asked = 0
        private var waiting: [CheckedContinuation<Bool, Never>] = []

        func request() async -> Bool {
            asked += 1
            return await withCheckedContinuation { waiting.append($0) }
        }

        func answer(_ value: Bool) {
            for continuation in waiting { continuation.resume(returning: value) }
            waiting = []
        }
    }

    static func settle() async { for _ in 0..<20 { await Task.yield() } }

    @Test(arguments: [true, false])
    func aSecondAskWhileOneIsOpenWaitsForItsAnswerAndAsksNothing(answer: Bool) async {
        let gate = AuthorizationGate()
        let pending = Pending()
        let second = Pending()
        let first = Task { await gate.ask { await pending.request() } }
        await Self.settle()
        let later = Task { await gate.ask { await second.request() } }
        await Self.settle()
        #expect(pending.asked == 1)
        #expect(second.asked == 0)
        pending.answer(answer)
        // Answered too, so a gate that asks twice cannot leave the test waiting.
        await Self.settle()
        second.answer(!answer)
        #expect(await first.value == answer)
        #expect(await later.value == answer)
        #expect(second.asked == 0)
    }

    @Test func manyAsksAtOnceMakeOneRequest() async {
        let gate = AuthorizationGate()
        let pending = Pending()
        let tasks = (0..<5).map { _ in Task { await gate.ask { await pending.request() } } }
        await Self.settle()
        #expect(pending.asked == 1)
        pending.answer(true)
        for task in tasks { #expect(await task.value) }
    }

    @Test func anAskAfterTheAnswerMakesANewRequest() async {
        let gate = AuthorizationGate()
        let one = Pending()
        let a = Task { await gate.ask { await one.request() } }
        await Self.settle()
        one.answer(false)
        #expect(await a.value == false)
        let two = Pending()
        let b = Task { await gate.ask { await two.request() } }
        await Self.settle()
        #expect(two.asked == 1)
        two.answer(true)
        #expect(await b.value)
    }
}
