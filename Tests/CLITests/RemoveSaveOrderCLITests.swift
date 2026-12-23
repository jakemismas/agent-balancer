import Foundation
import Testing

@testable import Core

private func said(_ data: Data) -> String { String(decoding: data, as: UTF8.self) }

/// `remove` drops an account's leases only once the registry no longer holds it, a refused save
/// names what it could not take back, a change stops on a shared account key, and an open pick
/// counts once.
extension PersonCommandsCLITests {
    /// What stop (g) says of the open picks of `label` that stay, at the default lease time.
    static func picksStay(_ label: String) -> String {
        "Its open picks stay in `~/.agent-balancer/state/leases.json`, where an account labelled '\(label)' counts them until they end on their own within the lease time, 10 minutes. While no account has taken the label, run `agent-balancer remove \(label)` again once the lease file can be saved to drop them sooner."
    }

    /// Whether the events record a `limit_cleared` for `pool-a`.
    func clearedPoolA(_ cli: CLIHome) -> Bool {
        cli.read("state/events.jsonl").split(separator: "\n").contains {
            $0.contains("\"limit_cleared\"") && $0.contains("\"pool-a\"")
        }
    }

    /// `pool-a` with a token, an open pick and a stored reading at its weekly limit.
    func limitedPoolA(secret: String) throws -> CLIHome {
        let cli = try setUp(token: secret)
        _ = try cli.run(["run", "--print-command", "pool-a"])
        try SignInChangeReadingCLITests().store(cli, "pool-a", week: 100)
        _ = try cli.run(["status"])
        #expect(cli.read("state/events.jsonl").contains("\"limited\""))
        return cli
    }

    @Test func aRegistrySaveRefusedAfterTheReadingIsDeletedKeepsTheLeasesAndTheLimit() throws {
        let secret = Canary.realShapeToken()
        let cli = try limitedPoolA(secret: secret)
        defer { cli.cleanup() }
        let store = ConfigStore(context: context(cli))
        var config = try store.loadRequired()
        config.accounts.append(Account(label: "spare", kind: Kind.folder, role: Role.pool))
        try store.save(config)
        // Another folder account's folder wider than 0700 makes the registry refuse every save.
        let accounts = cli.dataRoot.appendingPathComponent("accounts")
        let spare = accounts.appendingPathComponent("spare")
        try FileManager.default.createDirectory(at: spare, withIntermediateDirectories: true)
        #expect(chmod(accounts.path, 0o700) == 0 && chmod(spare.path, 0o755) == 0)
        let token = try removeTokenFile(cli)

        let stopped = try cli.run(["remove", "pool-a"])
        #expect(stopped.status == 1)
        #expect(
            said(stopped.stderr).contains(
                "The token file was deleted and the account was kept. Once the registry can be saved, run `agent-balancer remove pool-a` again to finish the remove."
            ), "\(said(stopped.stderr))")
        #expect(!FileManager.default.fileExists(atPath: token.path))
        #expect(try registryHoldsPoolA(cli))
        // The account it kept still counts its open pick.
        #expect(try poolALeases(cli) == 1)
        #expect(TokenAccounts.openLeaseCount(context: context(cli), leaseMinutes: 60) == 1)
        // Its reading went, marked as dropped, so no rebuild reads the limit as cleared.
        _ = try cli.run(["status"])
        #expect(!clearedPoolA(cli))

        #expect(chmod(spare.path, 0o700) == 0)
        let again = try cli.run(["remove", "pool-a"])
        #expect(again.status == 0, "\(said(again.stderr))")
        #expect(try registryHoldsPoolA(cli) == false)
        #expect(try poolALeases(cli) == 0)
    }

    /// A login account has no token file whose delete shows as an error, so only the dropped mark
    /// keeps its limit from reading as cleared.
    @Test func aLoginAccountTheRegistryKeepsKeepsItsLeasesAndItsLimitNeverReadsAsCleared() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        #expect(try cli.run(["run", "--print-command", "main"]).status == 0)
        try SignInChangeReadingCLITests().store(cli, "main", week: 100)
        _ = try cli.run(["status"])
        let events = { cli.read("state/events.jsonl").split(separator: "\n") }
        #expect(events().contains { $0.contains("\"limited\"") && $0.contains("\"main\"") })
        let store = ConfigStore(context: context(cli))
        var config = try store.loadRequired()
        config.accounts.append(Account(label: "spare", kind: Kind.folder, role: Role.pool))
        try store.save(config)
        let spare = cli.dataRoot.appendingPathComponent("accounts/spare")
        try FileManager.default.createDirectory(at: spare, withIntermediateDirectories: true)
        #expect(chmod(spare.deletingLastPathComponent().path, 0o700) == 0)
        #expect(chmod(spare.path, 0o755) == 0)

        let stopped = try cli.run(["remove", "main"])
        #expect(stopped.status == 1)
        #expect(
            said(stopped.stderr).contains(
                "The account was kept. Once the registry can be saved, run `agent-balancer remove main` again to finish the remove."
            ), "\(said(stopped.stderr))")
        #expect(try store.loadRequired().account("main") != nil)
        let leases = try LeaseStore(context: context(cli)).current(now: Date(), leaseMinutes: 60)
        #expect(leases.filter { $0.label == "main" }.count == 1)
        _ = try cli.run(["status"])
        #expect(!events().contains { $0.contains("\"limit_cleared\"") && $0.contains("\"main\"") })
        #expect(chmod(spare.path, 0o700) == 0)
    }

    /// The registry save removed the account first, so the stop's rebuild has no row to mark.
    @Test func aLeaseSaveThatFailsAfterTheRegistrySaveRebuildsTheStatusAndTheRerunDropsTheLeases()
        throws
    {
        let secret = Canary.realShapeToken()
        let cli = try limitedPoolA(secret: secret)
        defer { cli.cleanup() }
        let leases = cli.dataRoot.appendingPathComponent("state/leases.json")
        defer { _ = chflags(leases.path, 0) }
        let config = try ConfigStore(context: context(cli)).loadRequired()
        do {
            _ = try TokenAccounts.removeAccount(
                context: context(cli), label: "pool-a", config: config
            ) { _ in
                // A lock on the lease file after its check, which only the late save meets.
                #expect(chflags(leases.path, UInt32(UF_IMMUTABLE)) == 0)
            }
            Issue.record("the remove did not stop")
        } catch let error as TokenAccounts.LeasesKept {
            #expect(
                error.message.hasSuffix(
                    "The token file was deleted and the account was removed. "
                        + Self.picksStay("pool-a")
                ), "\(error.message)")
        }
        #expect(chflags(leases.path, 0) == 0)
        #expect(try registryHoldsPoolA(cli) == false)
        #expect(try poolALeases(cli) == 1)
        // The stop's own rebuild ran: the account is gone from the status, and no limit cleared.
        #expect(!cli.read("state/status.json").contains("pool-a"))
        #expect(cli.read("state/events.jsonl").contains("\"account_removed\""))
        #expect(!clearedPoolA(cli))

        let again = try cli.run(["remove", "pool-a"])
        #expect(again.status == 0, "\(said(again.stderr))")
        #expect(said(again.stdout).contains("Removed what was left of 'pool-a'."))
        #expect(try poolALeases(cli) == 0)
    }

    @Test func aLabelWithNoReadingMakesNoReadingsFolderInTheCheck() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let readings = cli.dataRoot.appendingPathComponent("state/readings")
        #expect(!FileManager.default.fileExists(atPath: readings.path))
        try ReadingStore(context: context(cli)).requireDeletable(label: "pool-a")
        #expect(!FileManager.default.fileExists(atPath: readings.path))
    }

    @Test func aChangeStopsWhenItsAccountSharesItsKeyWithAnother() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let store = ConfigStore(context: context(cli))
        var config = try store.loadRequired()
        config.accounts[1].accountKey = config.accounts[0].accountKey
        try store.save(config)
        let before = cli.read("config.json")
        let out = try cli.run(["config", "set", "pool-a", "ends", "2030-01-01"])
        #expect(out.status == 1)
        #expect(
            said(out.stderr).contains(
                "Error: The accounts 'main' and 'pool-a' share one accountKey in `~/.agent-balancer/config.json`, so nothing was changed. Give each its own accountKey there, then try again."
            ), "\(said(out.stderr))")
        #expect(cli.read("config.json") == before)
    }

    @Test func aRemoveWhoseAccountChangesUnderItKeepsTheEntryAndSaysToCheckItFirst() throws {
        let cli = try setUp(token: Canary.realShapeToken())
        defer { cli.cleanup() }
        #expect(try cli.run(["run", "--print-command", "pool-a"]).status == 0)
        let store = ConfigStore(context: context(cli))
        let other = Account(label: "pool-a", kind: Kind.token, role: Role.pool).accountKey
        var text: String?
        do {
            _ = try TokenAccounts.removeAccount(
                context: context(cli), label: "pool-a", config: try store.loadRequired()
            ) { _ in
                // A hand edit of the registry gives the label another account's key.
                var config = try store.loadRequired()
                let index = try #require(config.accounts.firstIndex { $0.label == "pool-a" })
                config.accounts[index].accountKey = other
                try store.save(config)
            }
            Issue.record("the remove did not stop")
        } catch {
            text = (error as? ToolError)?.message
        }
        #expect(
            text
                == "The account labelled 'pool-a' changed while it was being removed. The token file was deleted. The account now labelled 'pool-a' is not the one this remove started with, so its entry was kept. Check it with `agent-balancer status` before you run `agent-balancer remove pool-a` again."
        )
        #expect(try store.loadRequired().account("pool-a")?.accountKey == other)
        #expect(try poolALeases(cli) == 1)
    }

    @Test func anOpenPickThatARenameListsUnderBothLabelsCountsOnce() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let lease = Lease(id: "pick-1", label: "main", model: "other", at: Date())
        var copy = lease
        copy.label = "primary"
        try LeaseStore(context: context(cli)).save([lease, copy])
        #expect(TokenAccounts.openLeaseCount(context: context(cli), leaseMinutes: 60) == 1)
    }
}

extension SignInChangeReadingCLITests {
    @Test func aRenameTheRegistryRefusesNamesTheCopyItsUndoCouldNotTakeBack() throws {
        let cli = try setUp(role: Role.pool)
        defer { cli.cleanup() }
        try store(cli, "main", week: 88)
        #expect(try cli.run(["pick", "--json"]).status == 0)
        let context = SignInState.context(cli)
        let copy = ReadingDelete.readings(cli) + "/kept.json"
        defer { _ = chflags(copy, 0) }
        // The reading's copy is in place before the leases are written, and locks then, so the
        // undo cannot delete it.
        NoFollowWriter.beforeRename.set("leases.json") { _ = chflags(copy, UInt32(UF_IMMUTABLE)) }
        defer { NoFollowWriter.beforeRename.set("leases.json", nil) }
        var text: String?
        do {
            let changed = try TokenAccounts.changeAccount(context: context, label: "main") {
                config in
                let index = try #require(config.accounts.firstIndex { $0.label == "main" })
                config.accounts[index].label = "kept"
                // A value the registry refuses, so its save fails after the copies are made.
                config.accounts[index].endsAt = "not-a-date"
            }
            for lock in changed.probeLocks { lock.release() }
            Issue.record("the registry save was not refused")
        } catch {
            text = (error as? ToolError)?.message
        }
        NoFollowWriter.beforeRename.set("leases.json", nil)
        _ = chflags(copy, 0)
        #expect(
            text
                == "Account 'kept': ends must be a date like 2026-12-31. The label was not changed. The copy of its reading under 'kept' in \(ReadingDelete.folder) was not deleted. An `add`, `init` or rename that takes 'kept' deletes it first."
        )
        #expect(try SignInState.saved(cli, "main").label == "main")
        #expect(try ReadingDelete.account(cli, "kept") == nil)
        let leases = try LeaseStore(context: context).current(now: Date(), leaseMinutes: 10)
        #expect(leases.map(\.label) == ["main"])
    }
}

extension SignInChangeReadingCLITests {
    /// The debug binary's seam fails the lease save that follows the rename's registry save.
    @Test func configSetExitsOneAfterASavedRenameWhoseOldLeaseEntriesWereNotDropped() throws {
        let cli = try setUp(role: Role.pool)
        defer { cli.cleanup() }
        try store(cli, "main", week: 88)
        #expect(try cli.run(["pick", "--json"]).status == 0)
        #expect(cli.read("state/status.json").contains("\"main\""))
        let out = try cli.run(
            ["config", "set", "main", "label", "primary"],
            env: ["AGENT_BALANCER_TEST_FAIL_LEASE_DROP": "1"])
        #expect(out.status == 1)
        #expect(String(decoding: out.stdout, as: UTF8.self) == "Updated label for 'main'.\n")
        #expect(
            String(decoding: out.stderr, as: UTF8.self)
                == "Error: Could not write leases.json. The label changed from 'main' to 'primary', and its open picks count for 'primary', but their old entries under 'main' in `~/.agent-balancer/state/leases.json` were not dropped. Until those picks end, an account labelled 'main' counts them too.\n"
        )
        #expect(try SignInState.saved(cli, "primary").label == "primary")
        let leases = try LeaseStore(context: SignInState.context(cli))
            .current(now: Date(), leaseMinutes: 10)
        #expect(leases.map(\.label).sorted() == ["main", "primary"])
        // The rebuild in the command's `defer` ran: the status lists the new label only.
        let status = cli.read("state/status.json")
        #expect(status.contains("\"primary\"") && !status.contains("\"main\""))
    }
}

extension FolderAccountsCLITests {
    /// Stop (g) comes after the registry save removed the account, so it names the folder that
    /// stays, as a remove that finishes does, and no `link` of a label no account holds.
    @Test func aLinkedFolderAccountsStopAfterTheRegistrySaveSaysItsFolderStays() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try linked(cli)
        #expect(try cli.run(["pick", "--json", "--exclude", "main"]).status == 0)
        let folder = context(cli).display(
            try FolderPaths.configDir(context: context(cli), label: "spare"))
        let stopped = try cli.run(
            ["remove", "spare"], env: ["AGENT_BALANCER_TEST_FAIL_LEASE_DROP": "1"])
        #expect(stopped.status == 1)
        #expect(
            said(stopped.stderr)
                == "Error: Could not write leases.json. The account was removed. "
                + PersonCommandsCLITests.picksStay("spare")
                + " The folder \(folder) stays, with the account's chats and the links in it, and so does its login. Deleting that folder deletes those chats for good. What the links lead to stays.\n"
        )
        #expect(try ConfigStore(context: context(cli)).loadRequired().account("spare") == nil)
        let leases = {
            try LeaseStore(context: self.context(cli)).current(now: Date(), leaseMinutes: 10)
        }
        #expect(try leases().filter { $0.label == "spare" }.count == 1)

        // The rerun the text names drops them.
        let again = try cli.run(["remove", "spare"])
        #expect(again.status == 0, "\(said(again.stderr))")
        #expect(said(again.stdout).contains("Removed what was left of 'spare'."))
        #expect(try leases().filter { $0.label == "spare" }.isEmpty)
    }

    /// The links and the sharing belong to the account that was there. When a token account takes
    /// the label while the remove waits, its stop names no `link` command.
    @Test func aLabelAnotherKindOfAccountTookMeanwhileGetsNoLinkSentence() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try linked(cli)
        let held = try #require(
            try NoFollowWriter(root: cli.dataRoot).acquireLock(
                folders: Layout.locksFolders, name: Layout.linksLockName, wait: 1))
        let run = SignInRace.started(cli, ["remove", "spare"])
        #expect(SignInRace.waitUntil { SignInRace.pickLockHeld(cli) })
        // The remove holds the pick lock and waits for the links lock.
        sleep(2)
        let store = ConfigStore(context: context(cli))
        var config = try store.loadRequired()
        config.accounts.removeAll { $0.label == "spare" }
        config.accounts.append(Account(label: "spare", kind: Kind.token, role: Role.pool))
        try store.save(config)
        held.release()
        #expect(SignInRace.waitUntil { run.isDone })
        let out = try #require(run.value)
        let said = String(decoding: out.stderr, as: UTF8.self)
        #expect(out.status == 1, "\(said)")
        #expect(said.contains("is not the one this remove started with"), "\(said)")
        #expect(!said.contains("agent-balancer link spare"), "\(said)")
    }
}
