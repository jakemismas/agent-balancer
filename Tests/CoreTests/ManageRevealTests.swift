import Foundation
import Testing

@testable import Core

/// The menu's fix action, on a row signed out, with no token or not linked, opens Manage
/// accounts on that account and asks the panel to bring its Sign-in group into view, once. The
/// window asks exactly when the menu offers that action, and nothing else asks.
extension ManageViewModelTests {
    /// Over every code, state and kind a row can carry: `select`, the menu's way in, asks for
    /// the Sign-in group exactly when the menu's row offers "Open Manage accounts".
    @Test @MainActor func theWindowRevealsSignInExactlyWhenTheMenuOffersItsFix() throws {
        let codes: [String?] = [
            nil, "login_rejected", "token_missing", "not_linked", "wrong_account",
            "check_failed", "settings_changed", "plan_changed", "account_ended",
            "duplicate_login",
        ]
        var revealed = 0
        var checked = 0
        for kind in [Kind.login, Kind.token, Kind.folder] {
            for state in ["ok", "error", "ended", "limited"] {
                for code in codes {
                    let error =
                        code.map { #", "error": { "code": "\#($0)", "text": "Fix it." }"# } ?? ""
                    let row =
                        #"{ "label": "lab", "role": "pool", "kind": "\#(kind)", "state": "\#(state)""#
                        + error + " }"
                    let fake = try Fake(
                        statusJson: #"{ "schemaVersion": 1, "accounts": [ \#(row) ] }"#)
                    let vm = Self.model(fake)
                    vm.selection = nil
                    vm.select("lab")
                    let place = "\(kind) \(state) \(code ?? "none")"
                    guard
                        case .loaded(let snapshot) = StatusSnapshot.parse(
                            Data(#"{ "schemaVersion": 1, "accounts": [ \#(row) ] }"#.utf8)),
                        let account = snapshot.accounts.first
                    else {
                        Issue.record("\(place) did not load")
                        continue
                    }
                    let menu = MenuBuilder.row(account, staleAfter: 7200)
                    var offered = false
                    if case .error(let e) = menu.body { offered = e.manageable }
                    #expect(vm.selection == "lab", "\(place)")
                    #expect((vm.revealSignIn == "lab") == offered, "\(place)")
                    if offered { revealed += 1 }
                    checked += 1
                }
            }
        }
        #expect(checked == 3 * 4 * 10)
        // login_rejected, token_missing and not_linked, on a token and a folder account in error.
        #expect(revealed == 6)
    }

    /// The panel says when it has revealed the group, which clears the ask; a click in the list
    /// asks nothing; another account opened from the menu replaces the ask; closing the window
    /// clears it.
    @Test @MainActor func theRevealIsAskedOnceAndClearedWhenDone() throws {
        let fake = try Fake()
        let vm = Self.model(fake)
        vm.select("fol-out")
        #expect(vm.selection == "fol-out" && vm.revealSignIn == "fol-out")
        vm.signInRevealed()
        #expect(vm.revealSignIn == nil && vm.selection == "fol-out")
        vm.reload()
        #expect(vm.revealSignIn == nil)
        // A click in the list sets the selection and nothing more.
        vm.selection = "tok-out"
        #expect(vm.revealSignIn == nil)
        vm.select("tok-out")
        #expect(vm.revealSignIn == "tok-out")
        // The menu opens the window on another account, one with nothing to fix.
        vm.select("tok-ok")
        #expect(vm.selection == "tok-ok" && vm.revealSignIn == nil)
        vm.select("fol-unlinked")
        #expect(vm.revealSignIn == "fol-unlinked")
        vm.windowOpened()
        vm.windowClosed()
        #expect(vm.revealSignIn == nil)
        // An account the status no longer lists opens nothing and asks nothing.
        vm.select("nobody")
        #expect(vm.revealSignIn == nil && vm.selection == "fol-unlinked")
        #expect(fake.calls().isEmpty)
    }
}
