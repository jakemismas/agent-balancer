import Foundation
import Testing

@testable import Core

/// What the tests of a change that stops at its reading's delete, or after it, share.
enum ReadingDelete {
    /// The readings folder as the texts name it.
    static let folder = "`~/.agent-balancer/state/readings`"

    static func readings(_ cli: CLIHome) -> String {
        cli.dataRoot.appendingPathComponent("state/readings").path
    }

    static func said(_ out: Support.Output) -> String {
        String(decoding: out.stdout + out.stderr, as: UTF8.self)
    }

    static func account(_ cli: CLIHome, _ label: String) throws -> Account? {
        try ConfigStore(context: SignInState.context(cli)).load()?.account(label)
    }

    /// The default folder signed in as main@example.com, as the folder account tests need it.
    static let mainSignedIn =
        #"{"loggedIn":true,"email":"main@example.com","planTier":"max_20x","#
        + #""subscriptionType":"max","loginExpiresAt":"2099-01-01T00:00:00Z"}"#
}

// MARK: a reading the file system keeps stops the change before anything is saved

extension SignInChangeReadingCLITests {
    @Test func anEmailChangeWhoseReadingCannotBeDeletedSavesNoEmailAndThePickStillRefuses()
        throws
    {
        let cli = try setUp(role: Role.main)
        defer { cli.cleanup() }
        // Fresh, so a pick that found it under the new email would judge the account by it.
        try SignInSwitch.storeOld(cli, "main", age: 60, now: Date())
        try cli.fakeFixture("wrong_account")
        let readings = ReadingDelete.readings(cli)
        #expect(chmod(readings, 0o500) == 0)
        defer { _ = chmod(readings, 0o700) }
        let out = try cli.run(["config", "set", "main", "email", "other@example.com"])
        #expect(out.status == 1)
        let said = ReadingDelete.said(out)
        #expect(said.contains(ReadingDelete.folder), "\(said)")
        #expect(said.contains("Nothing was changed."), "\(said)")
        #expect(try SignInState.saved(cli, "main").email == "main@example.com")
        #expect(try SignInSwitch.store(cli).load(label: "main") != nil)

        let pick = try cli.run(["pick", "--json", "--dry-run"])
        #expect(pick.status == 2)
        #expect(
            try SignInSwitch.reason(pick, "main")
                == Messages.wrongAccount("main", kind: Kind.login))
    }

    /// An email change on `main`, whose reading file is at `file` in a readings folder at
    /// `folder`, exits 1, saves no email and keeps the reading.
    func expectAnEmailChangeSavesNothing(file mode: mode_t, folder: mode_t) throws {
        let cli = try setUp(role: Role.pool)
        defer { cli.cleanup() }
        try store(cli, "main", week: 40)
        let readings = ReadingDelete.readings(cli)
        let file = readings + "/main.json"
        defer {
            _ = chmod(readings, 0o700)
            _ = chmod(file, 0o600)
        }
        #expect(chmod(file, mode) == 0)
        #expect(chmod(readings, folder) == 0)
        let out = try cli.run(["config", "set", "main", "email", "other@example.com"])
        #expect(chmod(readings, 0o700) == 0)
        #expect(chmod(file, 0o600) == 0)
        #expect(out.status == 1)
        let said = ReadingDelete.said(out)
        #expect(said.contains(ReadingDelete.folder), "\(said)")
        #expect(said.contains("Nothing was changed."), "\(said)")
        #expect(try SignInState.saved(cli, "main").email == "main@example.com")
        #expect(try SignInSwitch.store(cli).load(label: "main")?.sevenDay?.usedPercent == 40)
    }

    @Test func anEmailChangeWhoseReadingCannotBeReadNowSavesNothing() throws {
        // A file `load` cannot read, in a folder that keeps the unlink from working.
        try expectAnEmailChangeSavesNothing(file: 0o000, folder: 0o500)
    }

    @Test func anEmailChangeWhoseReadingCannotBeCheckedSavesNothing() throws {
        // A folder that lists but cannot be searched, so `lstat` cannot check the name.
        try expectAnEmailChangeSavesNothing(file: 0o600, folder: 0o600)
    }

    @Test func aRenameWhoseReadingsCannotChangeChangesNothing() throws {
        let cli = try setUp(role: Role.pool)
        defer { cli.cleanup() }
        try store(cli, "main", week: 40)
        let readings = ReadingDelete.readings(cli)
        #expect(chmod(readings, 0o500) == 0)
        defer { _ = chmod(readings, 0o700) }
        let out = try cli.run(["config", "set", "main", "label", "primary"])
        #expect(chmod(readings, 0o700) == 0)
        #expect(out.status == 1)
        let said = ReadingDelete.said(out)
        #expect(said.contains(ReadingDelete.folder), "\(said)")
        #expect(said.contains("The label was not changed."), "\(said)")
        #expect(try SignInState.saved(cli, "main").label == "main")
        #expect(try SignInSwitch.store(cli).load(label: "main")?.sevenDay?.usedPercent == 40)
        #expect(try SignInSwitch.store(cli).load(label: "primary") == nil)
    }

    @Test func anAddWhoseLeftReadingCannotBeDeletedAddsNothing() throws {
        let cli = try setUp(role: Role.pool)
        defer { cli.cleanup() }
        try store(cli, "lab", week: 80)
        let readings = ReadingDelete.readings(cli)
        #expect(chmod(readings, 0o500) == 0)
        defer { _ = chmod(readings, 0o700) }
        let out = try cli.run(["add", "lab"])
        #expect(chmod(readings, 0o700) == 0)
        #expect(out.status == 1)
        let said = ReadingDelete.said(out)
        #expect(said.contains(ReadingDelete.folder), "\(said)")
        #expect(said.contains("Nothing was changed."), "\(said)")
        #expect(try ReadingDelete.account(cli, "lab") == nil)
        #expect(try SignInSwitch.store(cli).load(label: "lab") != nil)
        // Once the folder is fixed, the add goes through and the reading goes with it.
        #expect(try cli.run(["add", "lab"]).status == 0)
        #expect(try SignInSwitch.store(cli).load(label: "lab") == nil)
    }

    @Test func anInitWhoseLeftReadingCannotBeDeletedRegistersNothing() throws {
        let cli = try setUp(role: Role.pool)
        defer { cli.cleanup() }
        #expect(try cli.run(["remove", "main"]).status == 0)
        try store(cli, "main", week: 80)
        let readings = ReadingDelete.readings(cli)
        #expect(chmod(readings, 0o500) == 0)
        defer { _ = chmod(readings, 0o700) }
        let out = try cli.run(["init", "--label", "main"], stdin: "")
        #expect(chmod(readings, 0o700) == 0)
        #expect(out.status == 1)
        let said = ReadingDelete.said(out)
        #expect(said.contains(ReadingDelete.folder), "\(said)")
        #expect(said.contains("Nothing was changed."), "\(said)")
        #expect(try ReadingDelete.account(cli, "main") == nil)
        #expect(try SignInSwitch.store(cli).load(label: "main") != nil)
    }
}

extension TokenAccountsCLITests {
    @Test func aTokenSaveWhoseReadingCannotBeDeletedSavesNoToken() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try addLab(cli)
        let first = Canary.realShapeToken()
        try cli.fake("setup-token.out", first + "\n")
        #expect(try cli.run(["login", "lab"]).status == 0)
        try SignInRace.storeLimited(cli, "lab")
        let readings = ReadingDelete.readings(cli)
        defer { _ = chmod(readings, 0o700) }
        // After the checks before the sign-in, so the save itself meets the folder.
        try cli.fake("during-setup-token.sh", "/bin/chmod 500 '\(readings)'\n")
        try cli.fake("setup-token.out", Canary.realShapeToken() + "\n")
        let out = try cli.run(["login", "lab"])
        #expect(chmod(readings, 0o700) == 0)
        #expect(out.status == 1)
        let said = ReadingDelete.said(out)
        #expect(said.contains(ReadingDelete.folder), "\(said)")
        #expect(said.contains("The new token for 'lab' was not saved."), "\(said)")
        #expect(try SignInSwitch.store(cli).load(label: "lab")?.sevenDay?.usedPercent == 97)
        let context = ToolContext(home: cli.home, ambient: [:])
        let kept = (try? TokenStore.read(context: context, label: "lab"))?.reveal() == first
        #expect(kept)
    }

    @Test func aRemoveWhoseReadingCannotBeDeletedKeepsTheAccountUntilARerunFinishesIt() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try addLab(cli)
        try cli.fake("setup-token.out", Canary.realShapeToken() + "\n")
        #expect(try cli.run(["login", "lab"]).status == 0)
        try SignInRace.storeLimited(cli, "lab")
        let readings = ReadingDelete.readings(cli)
        #expect(chmod(readings, 0o500) == 0)
        defer { _ = chmod(readings, 0o700) }
        let out = try cli.run(["remove", "lab"])
        #expect(chmod(readings, 0o700) == 0)
        #expect(out.status == 1)
        let said = ReadingDelete.said(out)
        #expect(said.contains(ReadingDelete.folder), "\(said)")
        // The check before any delete sees the folder, so the token file stays too.
        #expect(said.contains("Nothing was deleted."), "\(said)")
        #expect(try ReadingDelete.account(cli, "lab") != nil)
        #expect(FileManager.default.fileExists(atPath: try tokenFile(cli, "lab").path))

        let rerun = try cli.run(["remove", "lab"])
        #expect(rerun.status == 0, "\(ReadingDelete.said(rerun))")
        #expect(try ReadingDelete.account(cli, "lab") == nil)
        #expect(try SignInSwitch.store(cli).load(label: "lab") == nil)
    }

    @Test func aTokenSaveThatFailsAfterItsReadingDeleteRecordsNoLimitCleared() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try addLab(cli)
        let first = Canary.realShapeToken()
        try cli.fake("setup-token.out", first + "\n")
        #expect(try cli.run(["login", "lab"]).status == 0)
        try SignInRace.storeLimited(cli, "lab")
        #expect(try cli.run(["status", "--json"]).status == 0)
        #expect(try SignInRace.eventTypes(cli).last == "lab:limited")
        let tokens = try tokenFile(cli, "lab").deletingLastPathComponent().path
        defer { _ = chmod(tokens, 0o700) }
        // After the checks before the sign-in and the reading's delete, so only the token file
        // write fails.
        try cli.fake("during-setup-token.sh", "/bin/chmod 500 '\(tokens)'\n")
        try cli.fake("setup-token.out", Canary.realShapeToken() + "\n")
        let out = try cli.run(["login", "lab"])
        #expect(chmod(tokens, 0o700) == 0)
        #expect(out.status == 1)
        let said = ReadingDelete.said(out)
        #expect(said.contains("The new token for 'lab' was not saved."), "\(said)")
        #expect(try SignInSwitch.store(cli).load(label: "lab") == nil)
        let context = ToolContext(home: cli.home, ambient: [:])
        let kept = (try? TokenStore.read(context: context, label: "lab"))?.reveal() == first
        #expect(kept)

        #expect(try cli.run(["status", "--json", "--cached"]).status == 0)
        let types = try SignInRace.eventTypes(cli)
        #expect(!types.contains("lab:limit_cleared"), "\(types)")
    }
}

// MARK: a remove that stops at its reading keeps the account's open leases counted

extension SignInChangeReadingCLITests {
    @Test func aRemoveWhoseReadingCannotBeDeletedKeepsItsOpenLeaseCounted() throws {
        let cli = try setUp(role: Role.pool)
        defer { cli.cleanup() }
        try store(cli, "main", week: 88)
        #expect(try cli.run(["pick", "--json"]).status == 0)
        let line =
            "Only 2.0% of the week is left, and 5% is needed (use 88.0% plus 5 points for 1 open pick). Open picks count; try again in a few minutes."
        #expect(SignInState.reason(try SignInState.pick(cli), "main") == line)
        let readings = ReadingDelete.readings(cli)
        #expect(chmod(readings, 0o500) == 0)
        defer { _ = chmod(readings, 0o700) }
        let out = try cli.run(["remove", "main"])
        #expect(out.status == 1)
        let said = ReadingDelete.said(out)
        #expect(said.contains("Nothing was deleted."), "\(said)")
        #expect(said.contains("`chmod 700 ~/.agent-balancer/state/readings`"), "\(said)")
        #expect(try ReadingDelete.account(cli, "main") != nil)
        #expect(SignInState.reason(try SignInState.pick(cli), "main") == line)

        // The command the text names, then a rerun.
        #expect(chmod(readings, 0o700) == 0)
        let rerun = try cli.run(["remove", "main"])
        #expect(rerun.status == 0, "\(ReadingDelete.said(rerun))")
        #expect(try ReadingDelete.account(cli, "main") == nil)
    }

    @Test func aRemoveWhoseReadingStaysAfterItsChecksKeepsItsLeasesAndItsEntry() throws {
        let cli = try setUp(role: Role.pool)
        defer { cli.cleanup() }
        try store(cli, "main", week: 88)
        #expect(try cli.run(["pick", "--json"]).status == 0)
        let context = SignInState.context(cli)
        let leases = try LeaseStore(context: context).current(now: Date(), leaseMinutes: 10)
        let readings = ReadingDelete.readings(cli)
        defer { _ = chmod(readings, 0o700) }
        let config = try #require(try ConfigStore(context: context).load())
        var said: String?
        do {
            _ = try TokenAccounts.removeAccount(context: context, label: "main", config: config) {
                _ in
                // Once the checks passed, before anything is deleted.
                #expect(chmod(readings, 0o500) == 0)
            }
        } catch {
            said = (error as? ToolError)?.message
        }
        #expect(chmod(readings, 0o700) == 0)
        #expect(
            said?.hasSuffix(
                "The account was kept. Once the reading can be deleted, run `agent-balancer remove main` again to finish the remove."
            ) == true, "\(said ?? "nil")")
        #expect(try LeaseStore(context: context).current(now: Date(), leaseMinutes: 10) == leases)
        #expect(try ReadingDelete.account(cli, "main") != nil)
        #expect(
            SignInState.reason(try SignInState.pick(cli), "main")
                == "Only 2.0% of the week is left, and 5% is needed (use 88.0% plus 5 points for 1 open pick). Open picks count; try again in a few minutes."
        )

        let rerun = try cli.run(["remove", "main"])
        #expect(rerun.status == 0, "\(ReadingDelete.said(rerun))")
        #expect(try ReadingDelete.account(cli, "main") == nil)
    }
}

// MARK: a change that the registry save refuses once it deleted the reading

extension FolderAccountsCLITests {
    @Test func aChangeTheRegistrySaveRefusesAfterItsReadingDeleteRecordsNoLimitCleared() throws {
        for args in [
            ["config", "set", "main", "email", "other@example.com"],
            ["config", "set", "main", "label", "primary"],
        ] {
            let cli = try setUp()
            defer { cli.cleanup() }
            try cli.fake("auth-default.json", ReadingDelete.mainSignedIn)
            try SignInRace.storeLimited(cli, "main")
            #expect(try cli.run(["status", "--json"]).status == 0)
            let before = try SignInRace.eventTypes(cli)
            #expect(before.contains("main:limited"), "\(args): \(before)")
            // Another account's folder wider than 0700 makes the registry save refuse.
            let dir = try folderPath(cli)
            #expect(chmod(dir, 0o755) == 0)
            let out = try cli.run(args)
            #expect(chmod(dir, 0o700) == 0)
            #expect(out.status == 1, "\(args)")
            #expect(ReadingDelete.said(out).contains("Account 'spare':"), "\(args)")
            let main = try #require(try ReadingDelete.account(cli, "main"))
            #expect(main.email == "main@example.com", "\(args)")
            // A save that fails puts back the reading the email change deleted first.
            let kept = args[3] == "email"
            let stored = try SignInSwitch.store(cli).load(label: "main") != nil
            #expect(stored == kept, "\(args)")
            #expect(try SignInSwitch.store(cli).load(label: "primary") == nil, "\(args)")

            #expect(try cli.run(["status", "--json", "--cached"]).status == 0)
            let types = try SignInRace.eventTypes(cli)
            #expect(!types.contains("main:limit_cleared"), "\(args): \(types)")
        }
    }

    @Test func aRemoveTheRegistrySaveRefusesAfterItsReadingDeleteRecordsNoLimitCleared() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try cli.fake("auth-default.json", ReadingDelete.mainSignedIn)
        try SignInRace.storeLimited(cli, "main")
        #expect(try cli.run(["status", "--json"]).status == 0)
        #expect(try SignInRace.eventTypes(cli).contains("main:limited"))
        // Another account's folder wider than 0700 makes the registry save refuse.
        let dir = try folderPath(cli)
        #expect(chmod(dir, 0o755) == 0)
        defer { _ = chmod(dir, 0o700) }
        let out = try cli.run(["remove", "main"])
        #expect(chmod(dir, 0o700) == 0)
        #expect(out.status == 1)
        #expect(ReadingDelete.said(out).contains("Account 'spare':"))
        #expect(try ReadingDelete.account(cli, "main") != nil)
        #expect(try SignInSwitch.store(cli).load(label: "main") == nil)

        #expect(try cli.run(["status", "--json", "--cached"]).status == 0)
        let types = try SignInRace.eventTypes(cli)
        #expect(!types.contains("main:limit_cleared"), "\(types)")
    }
}

// MARK: a rename's leases when a step fails, before its save or after it

extension SignInChangeReadingCLITests {
    @Test func aRenameWhoseLeaseFileCannotBeWrittenChangesNothingAndItsLeaseStillCounts() throws {
        let cli = try setUp(role: Role.pool)
        defer { cli.cleanup() }
        try store(cli, "main", week: 88)
        #expect(try cli.run(["pick", "--json"]).status == 0)
        let line =
            "Only 2.0% of the week is left, and 5% is needed (use 88.0% plus 5 points for 1 open pick). Open picks count; try again in a few minutes."
        #expect(SignInState.reason(try SignInState.pick(cli), "main") == line)

        // No new file can be made in `state/`, so the lease file cannot be written.
        let state = cli.dataRoot.appendingPathComponent("state").path
        #expect(chmod(state, 0o500) == 0)
        defer { _ = chmod(state, 0o700) }
        let out = try cli.run(["config", "set", "main", "label", "primary"])
        #expect(chmod(state, 0o700) == 0)
        #expect(out.status == 1)
        let said = ReadingDelete.said(out)
        #expect(said.contains("`~/.agent-balancer/state`"), "\(said)")
        #expect(said.contains("The label was not changed."), "\(said)")
        #expect(try SignInState.saved(cli, "main").label == "main")
        #expect(try ReadingDelete.account(cli, "primary") == nil)
        #expect(SignInState.reason(try SignInState.pick(cli), "main") == line)
    }

    @Test func aRenameStepAfterItsSaveThatFailsKeepsEveryOpenLeaseCountedForTheNewLabel() throws {
        let cli = try setUp(role: Role.pool)
        defer { cli.cleanup() }
        try store(cli, "main", week: 88)
        #expect(try cli.run(["pick", "--json"]).status == 0)
        let context = SignInState.context(cli)
        let state = cli.dataRoot.appendingPathComponent("state").path
        defer { _ = chmod(state, 0o700) }
        // Once the registry holds the new label, `state/` takes no new file.
        TokenAccounts.beforeLeaseDrop.set(cli.dataRoot.path) { _ = chmod(state, 0o500) }
        defer { TokenAccounts.beforeLeaseDrop.set(cli.dataRoot.path, nil) }
        let changed = try TokenAccounts.changeAccount(context: context, label: "main") { config in
            let index = try #require(config.accounts.firstIndex { $0.label == "main" })
            config.accounts[index].label = "primary"
        }
        for lock in changed.probeLocks { lock.release() }
        TokenAccounts.beforeLeaseDrop.set(cli.dataRoot.path, nil)
        #expect(chmod(state, 0o700) == 0)
        #expect(
            changed.unfinished
                == "Could not write leases.json. \(Messages.folderNotWritable("~/.agent-balancer/state")) The label changed from 'main' to 'primary', and its open picks count for 'primary', but their old entries under 'main' in `~/.agent-balancer/state/leases.json` were not dropped. Until those picks end, an account labelled 'main' counts them too."
        )
        #expect(try SignInState.saved(cli, "primary").label == "primary")
        let leases = try LeaseStore(context: context).current(now: Date(), leaseMinutes: 10)
        #expect(leases.map(\.label).sorted() == ["main", "primary"])
        #expect(Set(leases.map(\.id)).count == 1)
        #expect(
            SignInState.reason(try SignInState.pick(cli), "primary")
                == "Only 2.0% of the week is left, and 5% is needed (use 88.0% plus 5 points for 1 open pick). Open picks count; try again in a few minutes."
        )
    }

    @Test func aRenameWhoseOldReadingStaysTakesBackItsCopiesOrNamesWhatItCouldNot() throws {
        for undoFails in [false, true] {
            let cli = try setUp(role: Role.pool)
            defer { cli.cleanup() }
            try store(cli, "main", week: 88)
            #expect(try cli.run(["pick", "--json"]).status == 0)
            let context = SignInState.context(cli)
            let leases = try LeaseStore(context: context).current(now: Date(), leaseMinutes: 10)
            let readings = ReadingDelete.readings(cli)
            let old = readings + "/main.json"
            let copy = readings + "/undone.json"
            let leaseFile = cli.dataRoot.appendingPathComponent("state/leases.json").path
            defer { for path in [old, copy, leaseFile] { _ = chflags(path, 0) } }
            // A label of its own: the write hook is keyed by file name across the whole run. The
            // old reading locks once the checks passed, so its delete fails after the copies.
            NoFollowWriter.beforeRename.set("undone.json") {
                _ = chflags(old, UInt32(UF_IMMUTABLE))
            }
            defer { NoFollowWriter.beforeRename.set("undone.json", nil) }
            // The failed delete checks the folder again, just before the undo.
            if undoFails {
                NoFollowWriter.afterCheckFileMade.set(readings) {
                    var info = stat()
                    guard lstat(old, &info) == 0, info.st_flags & UInt32(UF_IMMUTABLE) != 0
                    else { return }
                    _ = chflags(copy, UInt32(UF_IMMUTABLE))
                    _ = chflags(leaseFile, UInt32(UF_IMMUTABLE))
                }
            }
            defer { NoFollowWriter.afterCheckFileMade.set(readings, nil) }
            var said: String?
            do {
                let changed = try TokenAccounts.changeAccount(context: context, label: "main") {
                    config in
                    let index = try #require(config.accounts.firstIndex { $0.label == "main" })
                    config.accounts[index].label = "undone"
                }
                for lock in changed.probeLocks { lock.release() }
            } catch {
                said = (error as? ToolError)?.message
            }
            NoFollowWriter.beforeRename.set("undone.json", nil)
            NoFollowWriter.afterCheckFileMade.set(readings, nil)
            for path in [old, copy, leaseFile] { _ = chflags(path, 0) }
            let text = said ?? "nil"
            #expect(text.contains("could not be deleted."), "\(text)")
            #expect(try SignInState.saved(cli, "main").label == "main")
            #expect(try ReadingDelete.account(cli, "undone") == nil)
            #expect(try SignInSwitch.store(cli).load(label: "main") != nil)
            let after = try LeaseStore(context: context).current(now: Date(), leaseMinutes: 10)
            if undoFails {
                #expect(
                    text.hasSuffix(
                        "The label was not changed. The copies of its open picks under 'undone' in `~/.agent-balancer/state/leases.json` were not taken back. Until those picks end, an account labelled 'undone' counts them too. The copy of its reading under 'undone' in `~/.agent-balancer/state/readings` was not deleted. An `add`, `init` or rename that takes 'undone' deletes it first."
                    ), "\(text)")
                #expect(after.map(\.label).sorted() == ["main", "undone"])
                #expect(Set(after.map(\.id)) == Set(leases.map(\.id)))
                #expect(try SignInSwitch.store(cli).load(label: "undone") != nil)
            } else {
                #expect(text.hasSuffix("The label was not changed."), "\(text)")
                #expect(after == leases)
                #expect(try SignInSwitch.store(cli).load(label: "undone") == nil)
            }
            #expect(
                SignInState.reason(try SignInState.pick(cli), "main")
                    == "Only 2.0% of the week is left, and 5% is needed (use 88.0% plus 5 points for 1 open pick). Open picks count; try again in a few minutes."
            )
        }
    }
}
