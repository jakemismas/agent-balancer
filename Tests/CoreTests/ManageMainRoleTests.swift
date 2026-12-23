import Foundation
import Testing

@testable import Core

/// Add main role on a pool account's Role row: it runs `config set-main <label>` through the
/// window's own command path, after a fresh read still lists the account in the pool, with the
/// busy state and the bar every change has. It adds the role and takes it from no other account:
/// a second click on another account leaves two main accounts. An account that is gone or main
/// already runs nothing, and a main account offers no button; it shows the Terminal command that
/// takes the role off, which the window never runs.
extension ManageViewModelTests {
    @Test @MainActor func addMainRoleRunsSetMainOnceForAPoolAccountAndTheBarNamesIt() async throws {
        for label in ["tok-ok", "tok-out", "fol-ok", "fol-unlinked"] {
            let fake = try Fake()
            let vm = Self.model(fake)
            vm.selection = label
            #expect(vm.panel?.addMainRole == AddMainRoleControl(enabled: true), "\(label)")
            await vm.addMainRole(label)
            #expect(fake.calls() == ["config set-main \(label)"], "\(label)")
            #expect(vm.bar?.command == "agent-balancer config set-main \(label)", "\(label)")
            #expect(vm.bar?.ok == true && vm.bar?.text == "Fine: config", "\(label)")
            #expect(!vm.busy && vm.canAct, "\(label)")
        }
    }

    @Test @MainActor func addMainRoleRunsNothingForTheMainAccountOrOneThatIsGone() async throws {
        let fake = try Fake()
        let vm = Self.model(fake)
        vm.selection = "main"
        #expect(vm.panel?.addMainRole == nil)
        await vm.addMainRole("main")
        await vm.addMainRole("nobody")
        await vm.addMainRole("Bad Label")
        #expect(fake.calls().isEmpty)
        #expect(vm.bar == nil)
    }

    /// The role and the listing are read again before the command runs: an account made main
    /// in Terminal, or removed, since the panel was drawn runs nothing.
    @Test @MainActor func addMainRoleReadsTheStatusAgainBeforeItRuns() async throws {
        let fake = try Fake()
        let vm = Self.model(fake)
        vm.selection = "tok-ok"
        #expect(vm.panel?.addMainRole != nil)
        try fake.status(changing: "tok-ok", ["role": "main"])
        await vm.addMainRole("tok-ok")
        #expect(fake.calls().isEmpty)
        #expect(vm.panel?.addMainRole == nil && vm.panel?.account.role.value == "Main")
        try fake.status(changing: "tok-ok", nil)
        await vm.addMainRole("tok-ok")
        #expect(fake.calls().isEmpty)
        // A role this app does not know is neither, so nothing runs for it either.
        try fake.status(changing: "tok-ok", ["role": "reserve"])
        await vm.addMainRole("tok-ok")
        #expect(fake.calls().isEmpty)
        try fake.status(changing: "tok-ok", ["role": "pool"])
        await vm.addMainRole("tok-ok")
        #expect(fake.calls() == ["config set-main tok-ok"])
    }

    @Test @MainActor func aFailedAddMainRoleShowsTheToolsErrorLine() async throws {
        let fake = try Fake()
        try fake.failOn("config set-main tok-ok")
        let vm = Self.model(fake)
        vm.selection = "tok-ok"
        await vm.addMainRole("tok-ok")
        #expect(fake.calls() == ["config set-main tok-ok"])
        #expect(vm.bar?.ok == false && vm.bar?.text == "Could not save that.")
        #expect(vm.bar?.command == "agent-balancer config set-main tok-ok")
        #expect(vm.canAct)
    }

    /// While a command runs the button is off and a click runs nothing; it is on again after.
    @Test @MainActor func addMainRoleIsOffWhileACommandRuns() async throws {
        let fake = try Fake()
        let vm = Self.model(fake, timeout: MainActorWait.ceiling)
        vm.selection = "tok-ok"
        fake.hold()
        let change = Task { await vm.addMainRole("tok-ok") }
        await Self.waitUntilBusy(vm)
        #expect(vm.busy && vm.panel?.addMainRole == AddMainRoleControl(enabled: false))
        await vm.addMainRole("fol-ok")
        fake.release()
        await change.value
        #expect(fake.calls() == ["config set-main tok-ok"])
        #expect(vm.panel?.addMainRole == AddMainRoleControl(enabled: true))
    }

    @Test @MainActor func inAChatShellAddMainRoleIsOffAndRunsNothing() async throws {
        let fake = try Fake(ambient: ["CLAUDE_CODE_CHILD_SESSION": "1"])
        let vm = Self.model(fake)
        vm.selection = "tok-ok"
        #expect(vm.panel?.addMainRole == AddMainRoleControl(enabled: false))
        await vm.addMainRole("tok-ok")
        #expect(fake.calls().isEmpty)
    }

    /// Over every role a row can carry and every kind: only a pool account offers Add main role.
    @Test @MainActor func onlyAPoolAccountOffersAddMainRole() throws {
        for role in [Role.pool, Role.main, "", "reserve"] {
            for kind in [Kind.login, Kind.token, Kind.folder] {
                let text =
                    #"{ "schemaVersion": 1, "accounts": [ { "label": "lab", "role": "\#(role)", "kind": "\#(kind)", "state": "ok" } ] }"#
                guard case .loaded(let snapshot) = StatusSnapshot.parse(Data(text.utf8)),
                    let account = snapshot.accounts.first
                else {
                    Issue.record("\(role) \(kind) did not load")
                    continue
                }
                for canAct in [true, false] {
                    let panel = ManageBuilder.panel(
                        account, settings: ManageSettings(), now: Self.now, checked: nil,
                        canAct: canAct)
                    let expected = role == Role.pool ? AddMainRoleControl(enabled: canAct) : nil
                    #expect(panel.addMainRole == expected, "\(role) \(kind) \(canAct)")
                }
            }
        }
    }

    /// Over every role and kind: only a main account shows the command that takes its role off,
    /// `agent-balancer config clear-main <label>`, and the window builds no command that runs it.
    @Test @MainActor func onlyAMainAccountShowsTheClearMainCommand() throws {
        for role in [Role.pool, Role.main, "", "reserve"] {
            for kind in [Kind.login, Kind.token, Kind.folder] {
                for label in ["lab", "main-2"] {
                    let text =
                        #"{ "schemaVersion": 1, "accounts": [ { "label": "\#(label)", "role": "\#(role)", "kind": "\#(kind)", "state": "ok" } ] }"#
                    guard case .loaded(let snapshot) = StatusSnapshot.parse(Data(text.utf8)),
                        let account = snapshot.accounts.first
                    else {
                        Issue.record("\(role) \(kind) did not load")
                        continue
                    }
                    for canAct in [true, false] {
                        let panel = ManageBuilder.panel(
                            account, settings: ManageSettings(), now: Self.now, checked: nil,
                            canAct: canAct)
                        let expected =
                            role == Role.main ? "agent-balancer config clear-main \(label)" : nil
                        #expect(panel.clearMainCommand == expected, "\(role) \(kind) \(label)")
                        // One or the other: a role to add, or the command that takes it off.
                        #expect(
                            panel.addMainRole == nil || panel.clearMainCommand == nil,
                            "\(role) \(kind)")
                    }
                }
            }
        }
        // A label the tool refuses gets no command to copy.
        let odd = ManageBuilder.panel(
            try ManageDetailTests.account(#""label": "Me Too", "role": "main", "state": "ok""#),
            settings: ManageSettings(), now: Self.now, checked: nil)
        #expect(odd.clearMainCommand == nil)
    }

    /// Two clicks on two pool accounts leave both main beside the first: the window runs
    /// `config set-main` for each and nothing that takes the role from another account.
    @Test @MainActor func addMainRoleAddsTheRoleAndMovesItFromNoAccount() async throws {
        let fake = try Fake()
        let vm = Self.model(fake)
        await vm.addMainRole("tok-ok")
        try fake.status(changing: "tok-ok", ["role": "main"])
        await vm.addMainRole("fol-ok")
        #expect(fake.calls() == ["config set-main tok-ok", "config set-main fol-ok"])
        #expect(!fake.calls().contains { $0.contains("clear-main") })
        // The first main account keeps its role and shows how to take it off in Terminal.
        vm.selection = "main"
        #expect(vm.panel?.clearMainCommand == "agent-balancer config clear-main main")
        vm.selection = "tok-ok"
        #expect(vm.panel?.clearMainCommand == "agent-balancer config clear-main tok-ok")
        #expect(vm.panel?.addMainRole == nil)
    }
}
