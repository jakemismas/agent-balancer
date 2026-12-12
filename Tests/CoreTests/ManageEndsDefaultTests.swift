import Foundation
import Testing

@testable import Core

/// The date the "On" end choice offers is never before today, however long the app has run.
extension ManageViewModelTests {
    /// A clock the test moves forward between calls.
    final class SteppingClock: @unchecked Sendable {
        private let lock = NSLock()
        private var value: Date
        init(_ start: Date) { value = start }
        var now: Date { lock.withLock { value } }
        func advance(days: Int) {
            lock.withLock { value = value.addingTimeInterval(Double(days) * 86_400) }
        }
    }

    @MainActor private static func steppingModel(_ fake: Fake, _ clock: SteppingClock)
        -> ManageViewModel
    {
        ManageViewModel(
            context: fake.context, runner: fake.runner, clock: { clock.now })
    }

    @Test @MainActor func openingTheWindowOnALaterDayOffersThatDay() throws {
        let fake = try Fake()
        let clock = SteppingClock(Self.now)
        let vm = Self.steppingModel(fake, clock)
        let day1 = ManageFormat.isoDay(clock.now)
        #expect(vm.endsDate == day1)
        clock.advance(days: 2)
        let day3 = ManageFormat.isoDay(clock.now)
        #expect(day3 > day1)
        vm.windowOpened()
        #expect(vm.endsDate == day3)
    }

    @Test @MainActor func selectingAnAccountOnALaterDayOffersThatDay() throws {
        let fake = try Fake()
        let clock = SteppingClock(Self.now)
        let vm = Self.steppingModel(fake, clock)
        clock.advance(days: 2)
        vm.select("tok-ok")
        #expect(vm.endsDate == ManageFormat.isoDay(clock.now))
    }

    @Test @MainActor func choosingOnForAnAccountWithNoEndSendsTodayAfterTheDayChanged()
        async throws
    {
        let fake = try Fake()
        let clock = SteppingClock(Self.now)
        let vm = Self.steppingModel(fake, clock)
        let stale = vm.endsDate
        clock.advance(days: 2)
        let today = ManageFormat.isoDay(clock.now)
        // The panel offers the value it holds, as the "On" button does.
        await vm.changeEnds(label: "tok-ok", to: .on(stale))
        #expect(fake.calls() == ["config set tok-ok ends \(today)"])
        #expect(vm.endsDate == today)
        #expect(vm.bar?.ok == true)
    }

    @Test @MainActor func choosingOnForAnAccountWithAnEndKeepsTheHeldDateAndIsRejected()
        async throws
    {
        let fake = try Fake()
        let clock = SteppingClock(Self.now)
        let vm = Self.steppingModel(fake, clock)
        let stale = vm.endsDate
        clock.advance(days: 2)
        await vm.changeEnds(label: "tok-date", to: .on(stale))
        // The account already has an end date, so the stale value is not swapped for today.
        #expect(fake.calls().isEmpty)
        #expect(vm.bar?.ok == false)
        #expect(vm.endsDate == ManageFormat.isoDay(clock.now))
    }

    @Test @MainActor func aPastDateTheCallerNamesIsStillRejected() async throws {
        let fake = try Fake()
        let clock = SteppingClock(Self.now)
        let vm = Self.steppingModel(fake, clock)
        clock.advance(days: 2)
        await vm.changeEnds(label: "tok-ok", to: .on("2020-01-01"))
        #expect(fake.calls().isEmpty)
        #expect(vm.bar?.ok == false)
    }

    @Test @MainActor func aDatePickedInTheWindowSurvivesReopeningAndSelectingTheSameDay() throws {
        let fake = try Fake()
        let clock = SteppingClock(Self.now)
        let vm = Self.steppingModel(fake, clock)
        vm.windowOpened()
        vm.endsDate = "2027-03-01"
        vm.windowClosed()
        vm.windowOpened()
        vm.select("tok-ok")
        #expect(vm.endsDate == "2027-03-01")
    }

    @Test @MainActor func aPickedDateSurvivesTheDayChangingWhileItIsStillAhead() throws {
        let fake = try Fake()
        let clock = SteppingClock(Self.now)
        let vm = Self.steppingModel(fake, clock)
        vm.endsDate = "2027-03-01"
        clock.advance(days: 2)
        vm.windowOpened()
        #expect(vm.endsDate == "2027-03-01")
    }
}
