import Foundation
import Testing

@testable import Core

/// `signin-noted <label> --ends-at <instant>` and the `notifiedEndsAt` field, end to end against the fake `claude`.
@Suite struct SignInNotedCLITests {
    func setUp(_ labels: [String] = ["main"]) throws -> CLIHome {
        let cli = try CLIHome()
        try cli.fakeFixture("logged_in")
        try cli.fakeProbe("ok.jsonl")
        let context = ToolContext(home: cli.home, ambient: [:])
        var config = Config(
            accounts: labels.map {
                $0 == "main"
                    ? Account(
                        label: $0, kind: Kind.login, role: Role.pool, email: "\($0)@example.com",
                        expectedPlanTier: "max_20x")
                    : Account(
                        label: $0, kind: Kind.token, role: Role.pool, email: "\($0)@example.com",
                        tokenCreatedAt: ISO8601DateFormatter().string(
                            from: Date().addingTimeInterval(-360 * 86_400)))
            })
        config.fable.probe = false
        try ConfigStore(context: context).save(config)
        for label in labels where label != "main" {
            try TokenStore.save(context: context, label: label, token: Canary.realShapeToken())
        }
        try HookRecord(context: context).record(.empty)
        return cli
    }

    static func iso(_ date: Date) -> String { ISO8601DateFormatter().string(from: date) }

    /// A signed-in answer whose earlier end is `earlier` days away and later end two days after.
    func stage(_ cli: CLIHome, earlier: Double) throws {
        let first = Date().addingTimeInterval(earlier * 86_400)
        let later = first.addingTimeInterval(2 * 86_400)
        try cli.fake(
            "auth.json",
            #"{"loggedIn":true,"email":"main@example.com","planTier":"max_20x","loginExpiresAt":"\#(Self.iso(later))"}"#
        )
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.timeZone = TimeZone(identifier: "UTC")
        day.dateFormat = "yyyy-MM-dd"
        try cli.fake(
            "auth-text.txt",
            "Sign-in ends: between \(day.string(from: first)) and \(day.string(from: later)) "
                + "(\(Self.iso(later)))\n")
    }

    func text(_ out: Support.Output) -> String { String(decoding: out.stdout, as: UTF8.self) }

    func row(_ cli: CLIHome, _ label: String = "main") throws -> [String: Any] {
        let out = try cli.run(["status", "--json", "--cached"])
        let object = try #require(JSONSerialization.jsonObject(with: out.stdout) as? [String: Any])
        let rows = try #require(object["accounts"] as? [[String: Any]])
        return try #require(rows.first { $0["label"] as? String == label })
    }

    /// Runs `signin-noted` for the end the row shows now, as the app does for a sign-in it saw.
    func note(_ cli: CLIHome, _ label: String = "main", env: [String: String] = [:]) throws
        -> Support.Output
    {
        let sign = try #require(try row(cli, label)["signIn"] as? [String: Any])
        let ends = try #require(sign["endsAt"] as? String)
        return try cli.run(["signin-noted", label, "--ends-at", ends], env: env)
    }

    @Test func itRecordsTheGivenEndPrintsTheLineAndShowsItInStatus() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try stage(cli, earlier: 2)
        #expect(try cli.run(["signin-check"]).status == 0)
        let before = try #require(try row(cli)["signIn"] as? [String: Any])
        #expect(before["notifiedEndsAt"] is NSNull)
        let ends = try #require(before["endsAt"] as? String)

        let out = try note(cli)
        #expect(out.status == 0, "\(text(out))")
        #expect(text(out) == "main: sign-in notice recorded for \(ends.prefix(10)).\n")
        // The file the app reads carries it at once, before any later status call rebuilds it.
        #expect(cli.read("state/status.json").contains("\"notifiedEndsAt\" : \"\(ends)\""))
        let after = try #require(try row(cli)["signIn"] as? [String: Any])
        #expect(after["notifiedEndsAt"] as? String == ends)
        // The file the app reads carries it too, and the record holds the label and date only.
        #expect(cli.read("state/status.json").contains("\"notifiedEndsAt\" : \"\(ends)\""))
        let record = cli.read("state/signin-notices.json")
        #expect(record.contains("\"main\":\"\(ends)\""))
        #expect(!record.contains("@") && !record.contains(cli.home.path))
        #expect(cli.expectPrivateModes().isEmpty)
    }

    /// The rebuild after the save can wait a long time for the history lock, and a chat that
    /// opens meanwhile must not wait behind the pick lock for it.
    @Test func itLetsTheLaunchLockGoBeforeTheRebuildWaits() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try stage(cli, earlier: 2)
        #expect(try cli.run(["signin-check"]).status == 0)
        let sign = try #require(try row(cli)["signIn"] as? [String: Any])
        let ends = try #require(sign["endsAt"] as? String)
        let writer = NoFollowWriter(root: ToolContext(home: cli.home, ambient: [:]).dataRoot)
        let history = try #require(
            try writer.acquireLock(folders: Layout.locksFolders, name: "history.lock", wait: 0))
        let child = try TestChild(
            cli.exe, ["signin-noted", "main", "--ends-at", ends],
            env: ["HOME": cli.home.path, "PATH": "/usr/bin:/bin"], in: cli.home,
            input: .bytes(Data()))
        var saved = false
        for _ in 0..<200 where !saved {
            saved = cli.read("state/signin-notices.json").contains("\"main\":\"\(ends)\"")
            if !saved { usleep(50_000) }
        }
        #expect(saved)
        let pick = try writer.acquireLock(
            folders: Layout.locksFolders, name: Layout.pickLockName, wait: 1)
        #expect(pick != nil)
        pick?.release()
        history.release()
        #expect(try child.finish().status == 0)
    }

    @Test func itRunsNoClaudeAndNeedsNoTerminalOrChatShellBypass() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try stage(cli, earlier: 2)
        #expect(try cli.run(["signin-check"]).status == 0)
        try cli.fake("args.log", "")
        let plain = try note(cli)
        #expect(plain.status == 0)
        // A chat shell runs it too, as `refresh` and `signin-check` run there.
        let chat = try note(cli, env: [ProtectedEnv.childSessionVariable: "1"])
        #expect(chat.status == 0, "\(text(chat))")
        #expect(cli.fakeRecord("args.log").isEmpty)
    }

    @Test func anUnknownLabelExitsOneWithAPlainLineAndWritesNothing() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try stage(cli, earlier: 2)
        #expect(try cli.run(["signin-check"]).status == 0)
        let out = try cli.run(["signin-noted", "nobody", "--ends-at", "2027-01-04T00:00:00Z"])
        #expect(out.status == 1)
        #expect(
            String(decoding: out.stderr, as: UTF8.self).contains("No account is labelled 'nobody'.")
        )
        #expect(
            !FileManager.default.fileExists(
                atPath: cli.dataRoot.appendingPathComponent("state/signin-notices.json").path))
    }

    var recordPath: String { "state/signin-notices.json" }

    func recordExists(_ cli: CLIHome) -> Bool {
        FileManager.default.fileExists(atPath: cli.dataRoot.appendingPathComponent(recordPath).path)
    }

    @Test func aMissingEndsAtExitsOneWithTheUsageLineAndWritesNothing() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try stage(cli, earlier: 2)
        #expect(try cli.run(["signin-check"]).status == 0)
        let out = try cli.run(["signin-noted", "main"])
        #expect(out.status == 1)
        #expect(
            String(decoding: out.stderr, as: UTF8.self)
                .contains("Usage: signin-noted <label> --ends-at <ISO 8601 instant>"))
        #expect(!recordExists(cli))
    }

    @Test func anUnreadableEndsAtExitsOneWithTheUsageLineAndWritesNothing() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try stage(cli, earlier: 2)
        #expect(try cli.run(["signin-check"]).status == 0)
        let bad = [
            "", "tomorrow", "2027-01-04", "2027-13-45T00:00:00Z", "1800000000", "2027-01-04T00:00",
            "2027-01-04T00:00:00Z extra",
        ]
        for value in bad {
            let out = try cli.run(["signin-noted", "main", "--ends-at", value])
            #expect(out.status == 1, "\(value)")
            #expect(
                String(decoding: out.stderr, as: UTF8.self).contains("Usage: signin-noted <label>"),
                "\(value)")
            #expect(!recordExists(cli), "\(value)")
        }
    }

    @Test func theGivenEndIsRecordedEvenWhenTheRowsEndHasChangedSince() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try stage(cli, earlier: 2)
        #expect(try cli.run(["signin-check"]).status == 0)
        let seen = try #require(try row(cli)["signIn"] as? [String: Any])["endsAt"] as? String
        // The person signs in again before the record is made: the row now shows a later end.
        try stage(cli, earlier: 30)
        #expect(try cli.run(["signin-check"]).status == 0)
        let now = try #require(try row(cli)["signIn"] as? [String: Any])
        #expect(now["endsAt"] as? String != seen)
        let out = try cli.run(["signin-noted", "main", "--ends-at", try #require(seen)])
        #expect(out.status == 0, "\(text(out))")
        #expect(
            text(out) == "main: sign-in notice recorded for \(try #require(seen).prefix(10)).\n")
        let after = try #require(try row(cli)["signIn"] as? [String: Any])
        #expect(after["notifiedEndsAt"] as? String == seen)
        #expect(after["notifiedEndsAt"] as? String != after["endsAt"] as? String)
    }

    @Test func anInstantWithFractionalSecondsIsRecordedToTheSecond() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let out = try cli.run(["signin-noted", "main", "--ends-at", "2027-01-07T02:29:01.365Z"])
        #expect(out.status == 0, "\(text(out))")
        #expect(text(out) == "main: sign-in notice recorded for 2027-01-07.\n")
        #expect(cli.read(recordPath).contains("\"main\":\"2027-01-07T02:29:01Z\""))
    }

    @Test func aLaterEndIsRecordedByTheNextCallAndOtherLabelsAreUntouched() throws {
        let cli = try setUp(["main", "pool-a"])
        defer { cli.cleanup() }
        try stage(cli, earlier: 2)
        #expect(try cli.run(["signin-check"]).status == 0)
        #expect(try note(cli).status == 0)
        let first = try #require(try row(cli)["signIn"] as? [String: Any])["notifiedEndsAt"]
        // pool-a was checked with the same answer, so it has its own end; it was not noted.
        let other = try #require(try row(cli, "pool-a")["signIn"] as? [String: Any])
        #expect(other["notifiedEndsAt"] is NSNull)
        try stage(cli, earlier: 30)
        #expect(try cli.run(["signin-check"]).status == 0)
        let moved = try #require(try row(cli)["signIn"] as? [String: Any])
        // The end moved, so the old record no longer matches it.
        #expect(moved["notifiedEndsAt"] as? String == first as? String)
        #expect(moved["notifiedEndsAt"] as? String != moved["endsAt"] as? String)
        #expect(try note(cli).status == 0)
        let renoted = try #require(try row(cli)["signIn"] as? [String: Any])
        #expect(renoted["notifiedEndsAt"] as? String == renoted["endsAt"] as? String)
    }

    @Test func anOlderEndNotedAfterALaterOneNeverLowersTheRecordInEitherOrder() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let older = "2027-01-07T02:29:01Z"
        let newer = "2027-01-09T02:29:01Z"
        #expect(try cli.run(["signin-noted", "main", "--ends-at", older]).status == 0)
        #expect(try cli.run(["signin-noted", "main", "--ends-at", newer]).status == 0)
        #expect(cli.read(recordPath).contains("\"main\":\"\(newer)\""))
        #expect(try cli.run(["signin-noted", "main", "--ends-at", older]).status == 0)
        #expect(cli.read(recordPath).contains("\"main\":\"\(newer)\""))
        #expect(!cli.read(recordPath).contains(older))
    }

    @Test func aRemovedAccountLeavesNoEntry() throws {
        let cli = try setUp(["main", "pool-a"])
        defer { cli.cleanup() }
        try stage(cli, earlier: 2)
        #expect(try cli.run(["signin-check"]).status == 0)
        #expect(try note(cli).status == 0)
        #expect(try note(cli, "pool-a").status == 0)
        #expect(try cli.run(["remove", "pool-a"]).status == 0)
        let record = cli.read("state/signin-notices.json")
        #expect(record.contains("\"main\"") && !record.contains("pool-a"), "\(record)")
    }

    @Test func aRenamedAccountKeepsItsNotice() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try stage(cli, earlier: 2)
        #expect(try cli.run(["signin-check"]).status == 0)
        #expect(try note(cli).status == 0)
        let sign = try #require(try row(cli)["signIn"] as? [String: Any])
        let ends = try #require(sign["endsAt"] as? String)
        #expect(try cli.run(["config", "set", "main", "label", "primary"]).status == 0)
        let moved = try #require(try row(cli, "primary")["signIn"] as? [String: Any])
        #expect(moved["notifiedEndsAt"] as? String == ends)
        #expect(!cli.read("state/signin-notices.json").contains("\"main\""))
    }

    @Test func theCommandIsListedWithTheOthers() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let help = text(try cli.run(["--help"]))
        #expect(help.contains("signin-noted") && help.contains("signin-check"))
    }
}
