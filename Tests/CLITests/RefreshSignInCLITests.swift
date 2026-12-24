import Core
import Foundation
import Testing

@testable import Core

/// `refresh` checks the sign-in of each login and folder account every time it runs, and probes
/// again an account whose last probe found its sign-in rejected, so a sign-in that is back clears
/// `login_rejected` while the readings are still fresh. No other account is probed early, and a
/// recorded plan is never changed.
extension FolderAccountsCLITests {
    /// Stages both sign-ins: the login account `main` in the default folder and the folder account
    /// `spare` in its own folder.
    func stageBothSignIns(_ cli: CLIHome, loggedIn: Bool, tier: String = "max_20x") throws {
        try cli.fake(
            "auth-default.json",
            #"{"loggedIn":\#(loggedIn),"email":"main@example.com","planTier":"\#(tier)"}"#)
        try cli.fake(
            "auth.json",
            #"{"loggedIn":\#(loggedIn),"email":"\#(Self.email)","planTier":"\#(tier)","configDirectory":"\#(try folderPath(cli))"}"#
        )
        try cli.fake("auth.exit", "0")
    }

    /// How many probes the fake `claude` has run.
    func probeRuns(_ cli: CLIHome) -> Int {
        cli.fakeRecord("args.log").split(separator: "\n").filter { $0.hasPrefix("-p ") }.count
    }

    /// A home whose login account `main` and linked folder account `spare` are both signed in,
    /// each with a recorded plan and a fresh reading from one plain `refresh`.
    func freshPair() throws -> CLIHome {
        let cli = try setUp()
        try linked(cli)
        try stageBothSignIns(cli, loggedIn: true)
        #expect(try cli.run(["refresh"]).status == 0)
        #expect(probeRuns(cli) == 2)
        return cli
    }

    /// Dates the stored reading of `label` two minutes back, still fresh, and lets the status see
    /// it, so a probe after a rejection stores a newer one than the status saw with it.
    func ageFreshReading(_ cli: CLIHome, _ label: String) throws {
        let store = ReadingStore(context: context(cli))
        var reading = try #require(try store.load(label: label))
        reading.readAt = Date().addingTimeInterval(-120)
        try store.save(reading, label: label)
        #expect(try cli.run(["status", "--cached", "--json"]).status == 0)
    }

    func errorCode(_ row: [String: Any]) -> String? {
        (row["error"] as? [String: Any])?["code"] as? String
    }

    /// `events --json`, after `cursor` when one is given.
    func eventsJSON(_ cli: CLIHome, after cursor: Int? = nil) throws -> [String: Any] {
        let out = try cli.run(["events", "--json"] + (cursor.map { ["--after", "\($0)"] } ?? []))
        #expect(out.status == 0)
        return try json(out)
    }

    /// The type and code of each event of `label`, oldest first.
    func eventTrail(_ document: [String: Any], _ label: String) throws -> [[String?]] {
        let list = try #require(document["events"] as? [[String: Any]])
        return list.filter { $0["label"] as? String == label }
            .map { [$0["type"] as? String, $0["code"] as? String] }
    }

    @Test func refreshClearsACheckRejectionOfALoginAndAFolderAccountSignedBackIn() throws {
        let cli = try freshPair()
        defer { cli.cleanup() }
        try stageBothSignIns(cli, loggedIn: false)
        #expect(try cli.run(["status", "--json"]).status == 0)
        for label in ["main", "spare"] {
            #expect(errorCode(try row(cli, label)) == "login_rejected", "\(label)")
        }

        // Signed back in. The readings are fresh, so only the sign-in checks can clear it.
        try stageBothSignIns(cli, loggedIn: true)
        let probes = probeRuns(cli)
        #expect(try cli.run(["refresh"]).status == 0)
        #expect(probeRuns(cli) == probes)
        let events = try eventsJSON(cli)
        for label in ["main", "spare"] {
            let trail = try eventTrail(events, label)
            #expect(
                Array(trail.suffix(2)) == [["error", "login_rejected"], ["recovered", nil]],
                "\(label)")
        }
        let cursor = try #require(events["cursor"] as? Int)
        #expect((try eventsJSON(cli, after: cursor)["events"] as? [Any])?.isEmpty == true)
        for label in ["main", "spare"] {
            #expect(try row(cli, label)["error"] is NSNull, "\(label)")
        }
    }

    @Test func aPlainRefreshExitsOneWhenASignInCheckFindsAnError() throws {
        let cli = try freshPair()
        defer { cli.cleanup() }
        try stageBothSignIns(cli, loggedIn: false)
        let out = try cli.run(["refresh"])
        #expect(String(decoding: out.stdout, as: UTF8.self).contains("Error login_rejected"))
        #expect(out.status == 1)
        try stageBothSignIns(cli, loggedIn: true)
        #expect(try cli.run(["refresh"]).status == 0)
    }

    @Test func refreshProbesAgainOnlyTheAccountWhoseLastProbeFoundItsSignInRejected() throws {
        let cli = try freshPair()
        defer { cli.cleanup() }
        // A probe finds the sign-in rejected while the stored reading is still fresh.
        try ageFreshReading(cli, "spare")
        try cli.fakeProbe("auth_error.jsonl")
        #expect(try cli.run(["refresh", "--label", "spare", "--force"]).status == 1)
        #expect(errorCode(try statusRow(cli)) == "login_rejected")

        // The sign-in is fixed. A plain refresh probes `spare` again, and no other account.
        try cli.fakeProbe("ok.jsonl")
        let probes = probeRuns(cli)
        #expect(try cli.run(["refresh"]).status == 0)
        #expect(probeRuns(cli) == probes + 1)
        #expect(try statusRow(cli)["error"] is NSNull)
        let trail = try eventTrail(try eventsJSON(cli), "spare")
        #expect(Array(trail.suffix(2)) == [["error", "login_rejected"], ["recovered", nil]])
    }

    @Test func refreshProbesAgainALoginAccountWhoseLastProbeFoundItsSignInRejected() throws {
        let cli = try freshPair()
        defer { cli.cleanup() }
        try ageFreshReading(cli, "main")
        try cli.fakeProbe("auth_error.jsonl")
        #expect(try cli.run(["refresh", "--label", "main", "--force"]).status == 1)
        #expect(errorCode(try row(cli, "main")) == "login_rejected")
        try cli.fakeProbe("ok.jsonl")
        let probes = probeRuns(cli)
        #expect(try cli.run(["refresh"]).status == 0)
        #expect(probeRuns(cli) == probes + 1)
        #expect(try row(cli, "main")["error"] is NSNull)
    }

    @Test func refreshKeepsTheFreshnessRuleOnceAProbeThatWorkedStoredANewerReading() throws {
        let cli = try freshPair()
        defer { cli.cleanup() }
        let store = ReadingStore(context: context(cli))
        var reading = try #require(try store.load(label: "spare"))
        reading.readAt = Date().addingTimeInterval(-120)
        try store.save(reading, label: "spare")
        #expect(try cli.run(["status", "--cached", "--json"]).status == 0)
        try cli.fakeProbe("auth_error.jsonl")
        #expect(try cli.run(["refresh", "--label", "spare", "--force"]).status == 1)
        #expect(errorCode(try statusRow(cli)) == "login_rejected")

        // Another command's probe worked and stored a newer reading before that command rebuilt
        // the status. The newer reading is fresh, so this refresh starts no probe.
        reading.readAt = Date().addingTimeInterval(-60)
        try store.save(reading, label: "spare")
        try cli.fakeProbe("ok.jsonl")
        let probes = probeRuns(cli)
        #expect(try cli.run(["refresh"]).status == 0)
        #expect(probeRuns(cli) == probes)
    }

    @Test func refreshOverFreshReadingsStartsNoProbeAndStillChecksEachSignIn() throws {
        let cli = try freshPair()
        defer { cli.cleanup() }
        func lines(_ name: String) -> [String] {
            cli.fakeRecord(name).split(separator: "\n").map(String.init)
        }
        let probes = probeRuns(cli)
        let calls = lines("args.log").count
        let folders = lines("config-dirs.log").count
        #expect(try cli.run(["refresh"]).status == 0)
        #expect(probeRuns(cli) == probes)
        let newCalls = lines("args.log").dropFirst(calls)
        #expect(newCalls.count == 2, "\(newCalls)")
        #expect(newCalls.allSatisfy { $0.hasPrefix("auth status") }, "\(newCalls)")
        // One check in the default folder for `main`, one in the folder of `spare`.
        let checked = Set(lines("config-dirs.log").dropFirst(folders))
        #expect(checked == ["unset", try folderPath(cli)])
    }

    @Test func refreshKeepsARecordedPlanAndReportsAChangedOneAsStatusDoes() throws {
        let cli = try freshPair()
        defer { cli.cleanup() }
        try stageBothSignIns(cli, loggedIn: true, tier: "pro")
        // The row waits for the person's decision, so the readings that worked keep the exit at 0.
        #expect(try cli.run(["refresh"]).status == 0)
        var reported: [String: [String: String]] = [:]
        for label in ["main", "spare"] {
            let error = try #require(try row(cli, label)["error"] as? [String: String], "\(label)")
            #expect(error["code"] == "plan_changed", "\(label)")
            reported[label] = error
        }
        let config = try ConfigStore(context: context(cli)).loadRequired()
        #expect(config.accounts.map(\.expectedPlanTier) == ["max_20x", "max_20x"])

        // `status` reports the same change in the same words.
        #expect(try cli.run(["status", "--json"]).status == 0)
        for label in ["main", "spare"] {
            let error = try row(cli, label)["error"] as? [String: String]
            #expect(error == reported[label], "\(label)")
        }
    }

    @Test func refreshPrintsTheErrorItsSignInCheckFound() throws {
        let cli = try freshPair()
        defer { cli.cleanup() }
        func refreshed() throws -> (lines: [String], status: Int32) {
            let out = try cli.run(["refresh"])
            let shown = String(decoding: out.stdout, as: UTF8.self)
            return (shown.split(separator: "\n").map(String.init), out.status)
        }
        func errors(_ lines: [String]) -> [String] { lines.filter { $0.contains(": Error ") } }
        let probes = probeRuns(cli)
        #expect(errors(try refreshed().lines).isEmpty)

        // Signed out while the readings are fresh: the readings stand, and the check says so.
        try stageBothSignIns(cli, loggedIn: false)
        let out = try refreshed()
        #expect(out.status == 1)
        #expect(out.lines.filter { $0.contains(": fresh (") }.count == 2)
        let found = errors(out.lines)
        #expect(found.count == 2 && found == Array(out.lines.suffix(2)))
        #expect(found.first?.hasPrefix("main: Error login_rejected: ") == true)
        #expect(found.last?.hasPrefix("spare: Error login_rejected: ") == true)

        try stageBothSignIns(cli, loggedIn: true, tier: "pro")
        let changed = "Error plan_changed: " + Messages.planChanged
        let plan = try refreshed()
        #expect(plan.status == 0)
        #expect(errors(plan.lines) == ["main: " + changed, "spare: " + changed])
        #expect(probeRuns(cli) == probes)

        // A plan that dropped ends an account marked as ending soon, and its row says that.
        #expect(try cli.run(["config", "set", "spare", "ending-soon", "true"]).status == 0)
        #expect(errors(try refreshed().lines) == ["main: " + changed])
        #expect(errorCode(try statusRow(cli)) == "account_ended")

        // The row still says it has ended while another account is signed in, and says a rejected
        // sign-in in the words of an account that is ending.
        try cli.fake(
            "auth.json", try authJSON(cli, loggedIn: true, email: "other@example.com"))
        #expect(errors(try refreshed().lines) == ["main: " + changed])
        #expect(errorCode(try statusRow(cli)) == "account_ended")
        try stageBothSignIns(cli, loggedIn: false)
        #expect(
            errors(try refreshed().lines).last
                == "spare: Error login_rejected: " + Messages.loginRejectedEnding)
        let error = try #require(try statusRow(cli)["error"] as? [String: Any])
        #expect(error["text"] as? String == Messages.loginRejectedEnding)
        #expect(probeRuns(cli) == probes)
    }

    /// An account that is ending and has not ended keeps its other errors.
    @Test func refreshPrintsAnotherAccountsSignInOfAnAccountThatIsEnding() throws {
        let cli = try freshPair()
        defer { cli.cleanup() }
        #expect(try cli.run(["config", "set", "spare", "ending-soon", "true"]).status == 0)
        try cli.fake(
            "auth.json", try authJSON(cli, loggedIn: true, email: "other@example.com"))
        let out = try cli.run(["refresh"])
        #expect(
            String(decoding: out.stdout, as: UTF8.self).contains(
                "spare: Error wrong_account: " + Messages.wrongAccount("spare", kind: Kind.folder)))
        #expect(errorCode(try statusRow(cli)) == "wrong_account")
    }

    /// The email changes while the refresh waits for the account's lock, so its check compares the
    /// old one and says nothing true of the account.
    @Test func refreshPrintsNoErrorForAnAccountThatChangedMeanwhile() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try linked(cli)
        try stageBothSignIns(cli, loggedIn: true)
        try cli.fake("auth.json", try authJSON(cli, loggedIn: true, email: "new@example.com"))
        let held = try #require(
            try NoFollowWriter(root: cli.dataRoot).acquireLock(
                folders: Layout.locksFolders, name: Layout.lockName("spare"), wait: 5))
        defer { held.release() }
        let refresh = SignInRace.started(cli, ["refresh"])
        // The probe of `main` shows that the refresh has read the registry.
        #expect(SignInRace.waitUntil { probeRuns(cli) == 1 })
        let store = ConfigStore(context: context(cli))
        var config = try store.loadRequired()
        let index = try #require(config.accounts.firstIndex { $0.label == "spare" })
        config.accounts[index].email = "new@example.com"
        try store.save(config)
        held.release()
        #expect(SignInRace.waitUntil { refresh.isDone })
        let out = try #require(refresh.value)
        let shown = String(decoding: out.stdout, as: UTF8.self)
        #expect(out.status == 0 && shown.contains("spare: " + Messages.refreshNotChecked))
        #expect(!shown.contains("Error"), "\(shown)")
    }

    @Test func refreshPrintsOneErrorForAnAccountWhoseProbeFailed() throws {
        let cli = try freshPair()
        defer { cli.cleanup() }
        try stageBothSignIns(cli, loggedIn: false)
        let out = try cli.run(["refresh", "--force"])
        #expect(out.status == 1)
        let shown = String(decoding: out.stdout, as: UTF8.self)
        for label in ["main", "spare"] {
            #expect(shown.components(separatedBy: "\(label): Error ").count == 2, "\(shown)")
        }
    }

    @Test func refreshExitsZeroForAnAccountWithNoRecordedEmail() throws {
        let cli = try freshPair()
        defer { cli.cleanup() }
        try stageBothSignIns(cli, loggedIn: true)
        let store = ConfigStore(context: context(cli))
        var config = try store.loadRequired()
        let index = try #require(config.accounts.firstIndex { $0.label == "main" })
        config.accounts[index].email = nil
        try store.save(config)
        let out = try cli.run(["refresh"])
        let shown = String(decoding: out.stdout, as: UTF8.self)
        let line = "main: Error check_failed: " + Messages.emailNotRecorded
        #expect(shown.contains(line), "\(shown)")
        #expect(out.status == 0, "\(shown)")
    }

    @Test func aForcedRefreshReadsALoginAccountWithNoRecordedEmailAndExitsZero() throws {
        let cli = try freshPair()
        defer { cli.cleanup() }
        try stageBothSignIns(cli, loggedIn: true)
        let store = ConfigStore(context: context(cli))
        var config = try store.loadRequired()
        let index = try #require(config.accounts.firstIndex { $0.label == "main" })
        config.accounts[index].email = nil
        try store.save(config)
        for arguments in [["refresh", "--force"], ["refresh", "--force", "--label", "main"]] {
            let out = try cli.run(arguments)
            let shown = String(decoding: out.stdout, as: UTF8.self)
            #expect(shown.contains(Messages.emailNotRecorded), "\(shown)")
            #expect(out.status == 0, "\(shown)")
        }
    }

    @Test func refreshRecordsTheExpectedPlanOfASignedInLoginAccount() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try stageBothSignIns(cli, loggedIn: true)
        let store = ConfigStore(context: context(cli))
        var config = try store.loadRequired()
        let index = try #require(config.accounts.firstIndex { $0.label == "main" })
        config.accounts[index].expectedPlanTier = nil
        try store.save(config)
        #expect(try cli.run(["refresh", "--label", "main"]).status == 0)
        #expect(try store.loadRequired().account("main")?.expectedPlanTier == "max_20x")
    }

    @Test func refreshPlacesAgainTheChecksACurrentFileWithoutDigestsLost() throws {
        let cli = try freshPair()
        defer { cli.cleanup() }
        #expect(try cli.run(["status", "--json"]).status == 0)
        #expect(try statusRow(cli)["signInCheck"] as? String == "signed_in")

        // `state/current.json` as a writer from before the email-bound check left it.
        var root = try #require(
            try JSONSerialization.jsonObject(with: Data(cli.read("state/current.json").utf8))
                as? [String: Any])
        var entries = try #require(root["accounts"] as? [String: Any])
        for (label, value) in entries {
            var entry = try #require(value as? [String: Any], "\(label)")
            #expect(entry.removeValue(forKey: "emailDigest") != nil, "\(label)")
            entries[label] = entry
        }
        root["accounts"] = entries
        try NoFollowWriter(root: cli.dataRoot).put(
            try JSONSerialization.data(withJSONObject: root), folders: Layout.stateFolders,
            name: "current.json")

        // The next rebuild drops the checks that file carried.
        for label in ["main", "spare"] {
            #expect(try row(cli, label)["planTier"] is NSNull, "\(label)")
        }
        #expect(try statusRow(cli)["signInCheck"] is NSNull)

        // One refresh over fresh readings places a check of each again, with no probe.
        let probes = probeRuns(cli)
        #expect(try cli.run(["refresh"]).status == 0)
        #expect(probeRuns(cli) == probes)
        for label in ["main", "spare"] {
            #expect(try row(cli, label)["planTier"] as? String == "max_20x", "\(label)")
        }
        #expect(try statusRow(cli)["signInCheck"] as? String == "signed_in")
    }

    @Test func refreshKeepsTheFreshnessRuleAfterAProbeErrorThatIsNoRejection() throws {
        let cli = try freshPair()
        defer { cli.cleanup() }
        try cli.fakeProbe("no_event.jsonl")
        #expect(try cli.run(["refresh", "--label", "spare", "--force"]).status == 1)
        #expect(errorCode(try statusRow(cli)) != "login_rejected")
        try cli.fakeProbe("ok.jsonl")
        let probes = probeRuns(cli)
        #expect(try cli.run(["refresh"]).status == 0)
        #expect(probeRuns(cli) == probes)
    }

    @Test func refreshKeepsTheFreshnessRuleWhenTheRejectionRecordsNoReading() throws {
        let cli = try freshPair()
        defer { cli.cleanup() }
        try cli.fakeProbe("auth_error.jsonl")
        #expect(try cli.run(["refresh", "--label", "spare", "--force"]).status == 1)
        #expect(errorCode(try statusRow(cli)) == "login_rejected")

        // The rejection as a rebuild that saw no stored reading records it: the fresh reading
        // stored now is newer than any the status saw, so only a probe that worked stored it.
        var root = try #require(
            try JSONSerialization.jsonObject(with: Data(cli.read("state/current.json").utf8))
                as? [String: Any])
        var entries = try #require(root["accounts"] as? [String: Any])
        var entry = try #require(entries["spare"] as? [String: Any])
        #expect(entry.removeValue(forKey: "lastReadingAt") != nil)
        entries["spare"] = entry
        root["accounts"] = entries
        try NoFollowWriter(root: cli.dataRoot).put(
            try JSONSerialization.data(withJSONObject: root), folders: Layout.stateFolders,
            name: "current.json")
        let config = try ConfigStore(context: context(cli)).loadRequired()
        let spare = try #require(config.account("spare"))
        #expect(StatusBuilder.probeFoundSignInRejected(context: context(cli), account: spare))

        try cli.fakeProbe("ok.jsonl")
        let probes = probeRuns(cli)
        #expect(try cli.run(["refresh"]).status == 0)
        #expect(probeRuns(cli) == probes)
    }
}
