import Foundation
import Testing

@testable import Core

/// A button or a question never acts for an account that the files no longer list: the Add
/// sheet's sign-in step stays off, and a sheet that asks about one closes once a read shows it
/// is gone or taken by another account.
extension ManageViewModelTests {
    @Test @MainActor func theTokenSignInStepStaysOffForAnAccountTheFilesDoNotList() async throws {
        let fake = try Fake()
        let vm = Self.model(fake, settings: ManageSettings(tokenSignIn: .run))
        vm.openAdd()
        vm.add?.label = "tok-out"
        vm.add?.kind = Kind.token
        vm.add?.stage = .added
        let draft = try #require(vm.add)
        let step = try #require(vm.addSteps(draft).first { $0.id == 2 })
        #expect(step.actionEnabled)
        try fake.status(changing: "tok-out", nil)
        await vm.runStep(step)
        #expect(fake.calls().isEmpty)
        // A label that no read lists offers no sign-in either.
        var ghost = draft
        ghost.label = "ghost"
        #expect(try #require(vm.addSteps(ghost).first { $0.id == 2 }).actionEnabled == false)
    }

    /// Opens the window on `label` with one of the three questions open.
    @MainActor static func askQuestion(
        _ name: String, _ fake: Fake, _ vm: ManageViewModel, label: String
    ) async throws {
        vm.windowOpened()
        vm.selection = label
        switch name {
        case "remove":
            vm.openRemove()
            _ = try #require(vm.removeSheet)
        case "sharing":
            vm.openSharing(true)
            _ = try #require(vm.sharing)
        default:
            try fake.listing(Self.linkList)
            await vm.openLink(label)
            _ = try #require(vm.review)
        }
    }

    @MainActor static func open(_ name: String, _ vm: ManageViewModel) -> Bool {
        switch name {
        case "remove": vm.removeSheet != nil
        case "sharing": vm.sharing != nil
        default: vm.review != nil
        }
    }

    @Test @MainActor func aQuestionClosesOnceAReadNoLongerListsItsAccount() async throws {
        let changes: [(String, [String: Any]?, String)] = [
            ("gone", nil, "fol-ok is no longer listed, so its question closed."),
            (
                "another email", ["email": "other@example.com"],
                "fol-ok is another account now, so its question closed."
            ),
            (
                "another kind", ["kind": "token"],
                "fol-ok is another account now, so its question closed."
            ),
        ]
        for name in ["remove", "sharing", "review"] {
            for (place, fields, said) in changes {
                let fake = try Fake()
                let vm = Self.model(fake)
                try await Self.askQuestion(name, fake, vm, label: "fol-ok")
                vm.statusMayHaveChanged()
                #expect(Self.open(name, vm), "\(name) \(place): still the same account")
                try fake.status(changing: "fol-ok", fields)
                vm.statusMayHaveChanged()
                #expect(!Self.open(name, vm), "\(name) \(place)")
                #expect(vm.bar?.ok == false && vm.bar?.text == said, "\(name) \(place)")
                #expect(
                    Self.commands(fake).filter { $0 != "--version" }.allSatisfy {
                        $0.hasPrefix("link")
                    }, "\(name) \(place): no command ran")
            }
        }
    }

    @Test @MainActor func aReadThatFailsOrFindsNoStatusFileClosesNoQuestion() async throws {
        for name in ["remove", "sharing", "review"] {
            let fake = try Fake()
            let vm = Self.model(fake)
            try await Self.askQuestion(name, fake, vm, label: "fol-ok")
            let barBefore = vm.bar
            try fake.status("{ not json")
            vm.statusMayHaveChanged()
            #expect(Self.open(name, vm), "\(name): unreadable")
            try FileManager.default.removeItem(
                at: fake.context.dataRoot.appendingPathComponent("state/status.json"))
            vm.statusMayHaveChanged()
            #expect(Self.open(name, vm), "\(name): missing")
            #expect(vm.bar == barBefore, "\(name)")
        }
    }

    @Test @MainActor func theCheckAfterTheClickStaysForAWindowThatIsNotOpen() async throws {
        let fake = try Fake()
        let vm = Self.model(fake)
        try Self.typedRemoveSheet(vm, "tok-ok")
        try fake.status(changing: "tok-ok", nil)
        vm.statusMayHaveChanged()
        #expect(vm.removeSheet != nil)
        await vm.confirmRemove()
        #expect(vm.removeSheet == nil && fake.calls().isEmpty)
        #expect(vm.bar?.text == "Nothing was removed: tok-ok is no longer listed.")
    }

    /// A remove that went through reads the files again while its sheet is still up; the bar keeps
    /// the tool's answer.
    @Test @MainActor func aRemoveThatWentThroughKeepsItsOwnAnswerInTheBar() async throws {
        let fake = try Fake()
        let vm = Self.model(fake, timeout: MainActorWait.ceiling)
        vm.windowOpened()
        try Self.typedRemoveSheet(vm, "tok-ok")
        try fake.answer("Removed tok-ok.")
        fake.hold()
        let running = Task { await vm.confirmRemove() }
        await Self.waitUntil { vm.busy }
        try fake.status(changing: "tok-ok", nil)
        fake.release()
        await running.value
        #expect(vm.removeSheet == nil)
        #expect(vm.bar?.ok == true && vm.bar?.text == "Removed tok-ok.")
    }
}
