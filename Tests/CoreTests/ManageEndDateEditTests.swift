import Foundation
import Testing

@testable import Core

/// The panel's date picker reports each date it passes through while a date is typed. Only the
/// date the edit finishes on is saved, with one command.
extension ManageViewModelTests {
    /// Typing a year passes through dates the person never meant, today among them.
    static let pickerSteps = ["2026-11-09", "2026-11-20", "2027-11-20", "2027-01-20", "2027-01-25"]

    @Test @MainActor func editingTheEndDateRunsOneCommandForTheDateTheEditFinishesOn()
        async throws
    {
        let fake = try Fake()
        let vm = Self.model(fake)
        vm.selection = "tok-ok"
        for date in Self.pickerSteps { vm.stepEndDate(label: "tok-ok", to: date) }
        // Work the steps queued, if any, gets its turn before anything is checked.
        for _ in 0..<200 { await Task.yield() }
        #expect(!vm.busy)
        #expect(fake.calls().isEmpty)
        // The panel shows the date the edit would save.
        #expect(vm.panel?.ends == .on("2027-01-25"))
        await vm.finishEndDate()
        #expect(fake.calls() == ["config set tok-ok ends 2027-01-25"])
        #expect(vm.bar?.command == "agent-balancer config set tok-ok ends 2027-01-25")
        #expect(vm.endDateEdit == nil)
        // An end with no edit under way runs nothing.
        await vm.finishEndDate()
        #expect(fake.calls().count == 1)
    }

    @Test @MainActor func anEditThatEndsWhileACommandRunsIsKeptAndSavedWhenThatCommandIsDone()
        async throws
    {
        let fake = try Fake()
        let vm = Self.model(fake, timeout: MainActorWait.ceiling)
        vm.selection = "tok-ok"
        fake.hold()
        let first = Task { await vm.run(.setEndingSoon(label: "tok-ok", on: true)) }
        await Self.waitUntilBusy(vm)
        #expect(vm.busy)
        vm.stepEndDate(label: "tok-ok", to: "2027-01-25")
        await vm.finishEndDate()
        #expect(vm.endDateEdit == EndDateEdit(label: "tok-ok", date: "2027-01-25"))
        fake.release()
        #expect(await first.value)
        // The end that came while it ran is saved once it is done, with no later end.
        await Self.waitUntil(seconds: MainActorWait.ceiling) {
            Self.commands(fake).count == 2 && !vm.busy
        }
        #expect(
            Self.commands(fake) == [
                "config set tok-ok ending-soon true", "config set tok-ok ends 2027-01-25",
            ])
        #expect(vm.endDateEdit == nil)
    }

    @Test @MainActor func anEndChoiceClickedDuringAnEditReplacesIt() async throws {
        let fake = try Fake()
        let vm = Self.model(fake)
        vm.selection = "fol-ok"
        for date in Self.pickerSteps { vm.stepEndDate(label: "fol-ok", to: date) }
        await vm.changeEnds(label: "fol-ok", to: .soon)
        await vm.finishEndDate()
        #expect(fake.calls() == ["config set fol-ok ending-soon true"])
    }

    /// A step with no day is what the field reports while its text is no real day: the edit is
    /// dropped, nothing is saved and the panel shows the stored date again. A step for another
    /// account leaves this one's edit alone.
    @Test @MainActor func aStepWithNoDayDropsTheEditSoNothingIsSaved() async throws {
        let fake = try Fake()
        let vm = Self.model(fake)
        vm.selection = "tok-date"
        vm.stepEndDate(label: "tok-date", to: "2027-01-25")
        vm.stepEndDate(label: "tok-ok", to: "")
        #expect(vm.endDateEdit == EndDateEdit(label: "tok-date", date: "2027-01-25"))
        vm.stepEndDate(label: "tok-date", to: "")
        #expect(vm.endDateEdit == nil)
        #expect(vm.panel?.ends == .on("2026-11-16"))
        await vm.finishEndDate()
        #expect(fake.calls().isEmpty && vm.bar == nil)
        // Nor does a text that is no real day start an edit.
        for text in ["2027-02-30", "2027-1-5", "soon", "2027-01-25 "] {
            vm.stepEndDate(label: "tok-date", to: text)
            #expect(vm.endDateEdit == nil, "\(text)")
        }
        await vm.finishEndDate()
        #expect(fake.calls().isEmpty && vm.bar == nil)
    }

    /// Every day from three weeks before today to three weeks after, for an account whose stored
    /// end is a week out: an edit is saved exactly when its day is today or later and is not the
    /// stored one. The field has no earliest day, so a day before today can be typed or left
    /// behind once midnight has passed; it is dropped with no command and no new bar.
    @Test @MainActor func anEndSavesADayFromTodayOnThatDiffersFromTheStoredOne() async throws {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd"
        // The tool takes today or later in the zone the app shows times in.
        let today = ManageFormat.localDay(Self.now)
        let fake = try Fake()
        let vm = Self.model(fake)
        vm.selection = "tok-date"
        var saved: [String] = []
        for offset in -21...21 {
            let day = format.string(from: Self.now.addingTimeInterval(Double(offset) * 86_400))
            let bar = vm.bar
            vm.stepEndDate(label: "tok-date", to: day)
            await vm.finishEndDate()
            if day >= today && day != "2026-11-16" {
                saved.append("config set tok-date ends \(day)")
                #expect(vm.bar?.command == "agent-balancer config set tok-date ends \(day)")
            } else {
                #expect(vm.bar == bar, "\(day)")
            }
            #expect(Self.commands(fake) == saved, "\(day)")
            #expect(vm.endDateEdit == nil, "\(day)")
            // The fake tool writes nothing, so the stored day stays the same throughout.
            #expect(vm.panel?.ends == .on("2026-11-16"), "\(day)")
        }
        #expect(saved.count > 15)
    }
}
