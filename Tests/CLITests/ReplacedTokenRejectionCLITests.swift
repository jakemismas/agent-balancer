import Foundation
import Testing

@testable import Core

/// A probe's rejection of a token ends once a probe of the token that replaced it works, as its
/// stored reading shows, also when the rebuild of `login`'s first check saved nothing; a rejection
/// of the new token stands; and a record that cannot be read never lets a rejected token run.
extension TokenAccountsCLITests {
    /// Puts a folder in place of `relative` under the data folder now. Returns how to undo it.
    func breakNow(_ cli: CLIHome, _ relative: String) throws -> () throws -> Void {
        let path = cli.dataRoot.appendingPathComponent(relative)
        let aside = cli.home.appendingPathComponent("now-" + path.lastPathComponent)
        try #require(rename(path.path, aside.path) == 0)
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: false)
        return {
            try FileManager.default.removeItem(at: path)
            try #require(rename(aside.path, path.path) == 0)
        }
    }

    /// Has the next sign-in put a folder in place of `relative` under the data folder, after the
    /// checks before it, so the rebuild of the first check meets it. Returns how to undo it.
    func breakDuringSignIn(_ cli: CLIHome, _ relative: String) throws -> () throws -> Void {
        let path = cli.dataRoot.appendingPathComponent(relative)
        let aside = cli.home.appendingPathComponent("aside-" + path.lastPathComponent)
        try cli.fake(
            "during-setup-token.sh",
            """
            mv "\(path.path)" "\(aside.path)"
            mkdir "\(path.path)"

            """)
        return {
            try FileManager.default.removeItem(at: path)
            if FileManager.default.fileExists(atPath: aside.path) {
                try #require(rename(aside.path, path.path) == 0)
            }
        }
    }

    /// lab signed in, with a reading stored while the clock ran an hour ahead that a rebuild saw,
    /// and then a probe's rejection of its token; the next sign-in's token works.
    func labRejectedAheadOfTheClock(_ cli: CLIHome) throws {
        try addLab(cli)
        try loginLab(cli)
        let ahead = secondNow().addingTimeInterval(3600)
        try dateLabReading(cli, ahead)
        #expect(try cli.run(["status", "--cached", "--json"]).status == 0)
        try cli.fake("probe-for-lab.jsonl", try probeAnswer(cli, "auth_error.jsonl"))
        #expect(try cli.run(["refresh", "--label", "lab", "--force"]).status == 1)
        try #require(try #require(try labRejectionTime(cli)) >= ahead)
        try cli.fake("probe-for-lab.jsonl", try probeText(cli, week: 450_000, five: 15_000))
        try cli.fake("setup-token.out", Canary.realShapeToken() + "\n")
    }

    /// lab's record in `state/token-rejections.json`, read with no rebuild.
    func labDurableRecord(_ cli: CLIHome) -> StatusBuilder.RejectionRecord? {
        let loaded = StatusBuilder.loadRecords(
            NoFollowReader(root: cli.dataRoot), name: StatusBuilder.rejectionsName)
        return loaded.file.tokens["lab"]
    }

    @Test(arguments: ["history lock held", "events record", "history lock broken"])
    func aNewTokensFirstCheckEndsTheOldRejectionWhenItsOwnRebuildSavedNoState(how: String)
        throws
    {
        let cli = try setUp()
        defer { cli.cleanup() }
        try labRejectedAheadOfTheClock(cli)
        var undo: (() throws -> Void)?
        var held: FileLock?
        defer { held?.release() }
        switch how {
        case "history lock held": held = try holdHistoryLock(cli)
        case "events record": undo = try breakDuringSignIn(cli, "state/events.jsonl")
        default: undo = try breakDuringSignIn(cli, "locks/\(StatusBuilder.lockName)")
        }
        let skipped = logLines(cli, holding: "status rebuild skipped")
        let login = try cli.run(["login", "lab"])
        #expect(login.status == 0)
        #expect(String(decoding: login.stdout, as: UTF8.self).contains("First check: read"))
        if how == "history lock held" {
            #expect(logLines(cli, holding: "status rebuild skipped") == skipped + 1)
        }
        // The first check's rebuild saved no state, so the state still holds the old rejection.
        #expect(try recordedEntry(cli, "lab")?.probeError?.code == "login_rejected")
        held?.release()
        held = nil
        try undo?()
        #expect(try cli.run(["status", "--cached", "--json"]).status == 0)
        #expect(labDurableRecord(cli) == nil)
        try expectLabCompetesAgain(cli)
        #expect(try cli.run(["run", "lab", "--print-command"]).status == 0)
        try expectNoNewField(cli)
    }

    /// The replacing token's own first check was rejected; the refresh that reads fine ends the
    /// rejection, with or without `--force`.
    @Test(arguments: [true, false])
    func aRefreshThatReadsFineEndsTheRejectionOfTheReplacingTokensFirstCheck(forced: Bool) throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try addLab(cli)
        try loginLab(cli)
        // The service rejects the old token, and then the token that replaces it.
        try cli.fake("probe-for-lab.jsonl", try probeAnswer(cli, "auth_error.jsonl"))
        #expect(try cli.run(["refresh", "--label", "lab", "--force"]).status == 1)
        #expect(try cli.run(["status", "--json"]).status == 0)
        // Times are kept in whole seconds, and a working probe in the second of a rejection does not
        // end it, since an older probe that waited for a lock looks the same; a person's refresh
        // comes later than this.
        Thread.sleep(forTimeInterval: 1.2)
        try cli.fake("setup-token.out", Canary.realShapeToken() + "\n")
        #expect(try cli.run(["login", "lab"]).status == 1)
        // The person looks at the state before the refresh the text names.
        #expect(try cli.run(["status", "--json"]).status == 0)
        _ = try cli.run(["doctor"])
        _ = try cli.run(["pick", "--json", "--caller", "launcher"])
        #expect(try recordedEntry(cli, "lab")?.probeError?.code == "login_rejected")
        try cli.fake("probe-for-lab.jsonl", try probeText(cli, week: 450_000, five: 15_000))
        Thread.sleep(forTimeInterval: 1.2)
        let refresh = try cli.run(["refresh", "--label", "lab"] + (forced ? ["--force"] : []))
        #expect(refresh.status == 0)
        #expect(try cli.run(["status", "--cached", "--json"]).status == 0)
        let entry = try recordedEntry(cli, "lab")
        #expect(entry?.probeError?.code == nil)
        #expect(labDurableRecord(cli) == nil)
        try expectLabCompetesAgain(cli)
    }

    @Test(arguments: ["refresh", "refresh saving no state", "pick", "check read ahead"])
    func aRejectionAProbeRecordsAfterTheNewTokensFirstCheckStillStands(how: String) throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try labRejectedAheadOfTheClock(cli)
        let undo = try breakDuringSignIn(cli, "state/events.jsonl")
        #expect(try cli.run(["login", "lab"]).status == 0)
        try undo()
        switch how {
        // A first check made while the clock ran two hours ahead, set right since.
        case "check read ahead": try dateLabReading(cli, secondNow().addingTimeInterval(7200))
        case "pick":
            // An hour old, so a pick probes lab once the old rejection has ended; the first pick
            // still skips lab before any probe, and its rebuild ends that rejection.
            try ageReading(cli, "lab")
            #expect(try labInPick(cli, ["--caller", "launcher"]).reason == "login rejected")
            #expect(try labRejectionRecorded(cli) == false)
        default: break
        }
        // The new token goes bad too.
        try cli.fake("probe-for-lab.jsonl", try probeAnswer(cli, "auth_error.jsonl"))
        switch how {
        case "pick":
            let lab = try labInPick(cli, ["--caller", "launcher"])
            #expect(lab.eligible == false && lab.reason == "login rejected")
        case "refresh saving no state":
            // Once its probe began, `state/current.json` is a folder until the refresh ends, so only
            // the durable record keeps this rejection, and no rebuild after the login saves the
            // state before it.
            try cli.fake("hold-lab", "")
            defer { try? cli.fake("go-lab", "") }
            let refresh = try EndableCommand(cli, ["refresh", "--label", "lab", "--force"])
            try #require(heldProbe(cli, "lab"))
            let again = try breakNow(cli, "state/\(StatusBuilder.currentName)")
            try cli.fake("go-lab", "")
            #expect(refresh.wait() == 1)
            try again()
            let entry = try recordedEntry(cli, "lab")
            #expect(entry?.probeError?.code == "login_rejected")
            #expect(entry?.rejectedTokenStamp != labDurableRecord(cli)?.tokenStamp)
        default:
            #expect(try cli.run(["refresh", "--label", "lab", "--force"]).status == 1)
        }
        #expect(try cli.run(["status", "--cached", "--json"]).status == 0)
        #expect(labDurableRecord(cli) != nil)
        try expectLabKeptOut(cli)
        try expectNoNewField(cli)
    }

    @Test(arguments: [
        "rejections folder", "rejections damaged", "state damaged", "reading damaged",
    ])
    func aPicksRejectionKeepsTheTokenOutWhenARecordCannotBeRead(file: String) throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try addLab(cli)
        try loginLab(cli)
        // An hour old, so the pick probes lab; the status sees that reading.
        try ageReading(cli, "lab")
        #expect(try cli.run(["status", "--cached", "--json"]).status == 0)
        try cli.fakeProbe("auth_error.jsonl")
        let state = cli.dataRoot.appendingPathComponent("state")
        let target =
            file.hasPrefix("rejections")
            ? state.appendingPathComponent(StatusBuilder.rejectionsName)
            : file == "state damaged"
                ? state.appendingPathComponent(StatusBuilder.currentName)
                : state.appendingPathComponent("readings/lab.json")
        if FileManager.default.fileExists(atPath: target.path) {
            try FileManager.default.removeItem(at: target)
        }
        let damaged = Data("not a record\n".utf8)
        if file == "rejections folder" {
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
        } else {
            try #require(
                FileManager.default.createFile(
                    atPath: target.path, contents: damaged,
                    attributes: [.posixPermissions: 0o600]))
        }
        let lab = try labInPick(cli, ["--caller", "launcher"])
        #expect(lab.eligible == false && lab.reason == "login rejected")
        if !file.hasPrefix("rejections") {
            // The pick's own rebuild kept the rejection its probe found apart from the damage.
            #expect(labDurableRecord(cli) != nil)
        }
        #expect(try cli.run(["run", "lab", "--print-command"]).status == 1)
        let doctor = String(decoding: try cli.run(["doctor"]).stdout, as: UTF8.self)
        let status = try cli.run(["status", "--cached"])
        #expect(status.status == 0)
        let shown = String(decoding: status.stdout, as: UTF8.self)
        if file.hasPrefix("rejections") {
            // Left as found, and named with its fix.
            if file == "rejections damaged" {
                #expect(FileManager.default.contents(atPath: target.path) == damaged)
            } else {
                var isFolder: ObjCBool = false
                #expect(FileManager.default.fileExists(atPath: target.path, isDirectory: &isFolder))
                #expect(isFolder.boolValue)
            }
            #expect(doctor.contains(Messages.tokenRejectionsUnreadable))
            #expect(shown.contains(Messages.tokenRejectionsUnreadable))
            #expect(try cli.run(["doctor"]).status == 1)
        } else {
            #expect(!doctor.contains(Messages.tokenRejectionsUnreadable))
            #expect(!shown.contains(Messages.tokenRejectionsUnreadable))
        }
        #expect(try cli.run(["run", "lab", "--print-command"]).status == 1)
    }

    @Test(arguments: ["damaged", "newer schema"])
    func statusJsonNamesARejectionsFileItCannotReadWithItsFix(file: String) throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try addLab(cli)
        try loginLab(cli)
        let target = cli.dataRoot.appendingPathComponent("state/" + StatusBuilder.rejectionsName)
        let text = file == "damaged" ? "not a record\n" : "{\"schemaVersion\":2,\"tokens\":{}}\n"
        try? FileManager.default.removeItem(at: target)
        try #require(
            FileManager.default.createFile(
                atPath: target.path, contents: Data(text.utf8),
                attributes: [.posixPermissions: 0o600]))
        for args in [["status", "--json"], ["status", "--cached", "--json"]] {
            let out = try cli.run(args)
            #expect(out.status == 0, "\(args)")
            let banner = try #require(try object(out)["banner"] as? [String: Any], "\(args)")
            #expect(banner["text"] as? String == Messages.tokenRejectionsUnreadable, "\(args)")
        }
        // The fix says to repeat the refresh, and what a newer version's file costs.
        #expect(
            Messages.tokenRejectionsUnreadable.contains("and again until it checks every account"))
        #expect(Messages.tokenRejectionsUnreadable.contains("drops that version's records"))
        // A readable file leaves the banner empty again.
        try FileManager.default.removeItem(at: target)
        #expect(try object(cli.run(["status", "--json"]))["banner"] is NSNull)
    }

    @Test func aRejectionOnlyTheDurableFileKeepsShowsOnTheRowAsLoginRejected() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try addLab(cli)
        try loginLab(cli)
        try ageReading(cli, "lab")
        #expect(try cli.run(["status", "--cached", "--json"]).status == 0)
        try cli.fake("probe-for-lab.jsonl", try probeAnswer(cli, "auth_error.jsonl"))
        #expect(try cli.run(["refresh", "--label", "lab", "--force"]).status == 1)
        // With `state/current.json` gone the durable file alone holds the rejection, and `pick`
        // keeps the token out; the row says so too.
        try FileManager.default.removeItem(
            at: cli.dataRoot.appendingPathComponent("state/" + StatusBuilder.currentName))
        // The rebuild writes what the cached reads show.
        #expect(try cli.run(["status", "--json"]).status == 0)
        let shown = try row(cli, "lab")
        let code = (shown["error"] as? [String: Any])?["code"] as? String
        #expect(code == "login_rejected", "\(shown["error"] ?? "nil")")
        #expect(shown["state"] as? String == "error")
        #expect(try labInPick(cli, ["--caller", "launcher"]).reason == "login rejected")
    }

    /// The row shows the kept rejection, so Next launch must not name the account that `pick`
    /// leaves out for it, whether a record keeps it or the record file cannot be read. No real
    /// token account is used: the fake `claude` and a made-up token only.
    @Test(arguments: ["a record", "an unreadable file"])
    func theNextLaunchNamesNoTokenAccountThatAKeptRejectionKeepsOut(kept: String) throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try addLab(cli)
        try loginLab(cli)
        try ageReading(cli, "lab")
        #expect(try cli.run(["status", "--cached", "--json"]).status == 0)
        try cli.fake("probe-for-lab.jsonl", try probeAnswer(cli, "auth_error.jsonl"))
        #expect(try cli.run(["refresh", "--label", "lab", "--force"]).status == 1)
        let state = cli.dataRoot.appendingPathComponent("state")
        try FileManager.default.removeItem(
            at: state.appendingPathComponent(StatusBuilder.currentName))
        if kept == "an unreadable file" {
            let target = state.appendingPathComponent(StatusBuilder.rejectionsName)
            try FileManager.default.removeItem(at: target)
            try #require(
                FileManager.default.createFile(
                    atPath: target.path, contents: Data("not a record\n".utf8),
                    attributes: [.posixPermissions: 0o600]))
        }
        for args in [["status", "--json"], ["status", "--cached", "--json"]] {
            let shown = try object(cli.run(args))
            let next = try #require(shown["next"] as? [String: Any], "\(args)")
            for model in ["all", "fable"] {
                let choice = try #require(next[model] as? [String: Any], "\(args)")
                #expect(choice["label"] as? String != "lab", "\(kept) \(args) \(model): \(choice)")
            }
        }
        #expect(try labInPick(cli, ["--caller", "launcher"]).reason == "login rejected")
    }

    @Test func aDamagedTokenRecordsLockRefusesTheStatusWithItsPlaceAndItsFix() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try addLab(cli)
        try loginLab(cli)
        let lock = cli.dataRoot.appendingPathComponent("locks/" + StatusBuilder.recordsLockName)
        try? FileManager.default.removeItem(at: lock)
        try FileManager.default.createDirectory(at: lock, withIntermediateDirectories: false)
        for args in [["status", "--json"], ["status"]] {
            let out = try cli.run(args)
            #expect(out.status == 1, "\(args)")
            let said = String(decoding: out.stderr, as: UTF8.self)
            #expect(said.contains("`~/.agent-balancer/locks/token-records.lock`"), "\(said)")
            #expect(said.contains("Move it out of the way."), "\(said)")
        }
    }

    @Test func aTokenFileMovedAwayAndBackEndsNoLaterRejection() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try addLab(cli)
        try loginLab(cli)
        #expect(try cli.run(["status", "--cached", "--json"]).status == 0)
        // The stored reading was made with this file; a copy of it, a new file, is rejected.
        let token = try tokenFile(cli, "lab")
        let first = cli.home.appendingPathComponent("first-lab.json")
        try #require(rename(token.path, first.path) == 0)
        try FileManager.default.copyItem(at: first, to: token)
        try cli.fake("probe-for-lab.jsonl", try probeAnswer(cli, "auth_error.jsonl"))
        #expect(try cli.run(["refresh", "--label", "lab", "--force"]).status == 1)
        // A move keeps the file's number and modification time, and sets its change time.
        try #require(rename(token.path, cli.home.appendingPathComponent("copy-lab.json").path) == 0)
        try #require(rename(first.path, token.path) == 0)
        #expect(try cli.run(["status", "--cached", "--json"]).status == 0)
        try expectLabKeptOut(cli)
    }

    @Test func theFixPrintedForAnUnreadableRejectionsFileKeepsTheRejectedTokenOutAtEveryStep()
        throws
    {
        let cli = try setUp()
        defer { cli.cleanup() }
        try addLab(cli)
        try loginLab(cli)
        try ageReading(cli, "lab")
        #expect(try cli.run(["status", "--cached", "--json"]).status == 0)
        try cli.fake("probe-for-lab.jsonl", try probeAnswer(cli, "auth_error.jsonl"))
        #expect(try cli.run(["refresh", "--label", "lab", "--force"]).status == 1)
        // A rebuild with `state/current.json` gone leaves the rejection in the durable file only,
        // and then that file is damaged.
        let state = cli.dataRoot.appendingPathComponent("state")
        let aside = cli.home.appendingPathComponent("current-aside.json")
        try #require(
            rename(state.appendingPathComponent(StatusBuilder.currentName).path, aside.path) == 0)
        #expect(try cli.run(["status", "--cached", "--json"]).status == 0)
        #expect(try recordedEntry(cli, "lab")?.probeError == nil)
        try #require(labDurableRecord(cli) != nil)
        let target = state.appendingPathComponent(StatusBuilder.rejectionsName)
        try FileManager.default.removeItem(at: target)
        try #require(
            FileManager.default.createFile(
                atPath: target.path, contents: Data("not a record\n".utf8),
                attributes: [.posixPermissions: 0o600]))
        #expect(try labInPick(cli, ["--caller", "launcher"]).reason == "login rejected")
        // `run` names the file's fix, since signing in again would change nothing.
        let refused = try cli.run(["run", "lab", "--print-command"])
        #expect(refused.status == 1)
        let said = String(decoding: refused.stderr, as: UTF8.self)
        #expect(said.contains(Messages.tokenRejectionsUnreadable))
        #expect(!said.contains(Messages.probeLoginRejected))
        // The fix's steps, in the order `doctor` prints them.
        let doctor = String(decoding: try cli.run(["doctor"]).stdout, as: UTF8.self)
        let fix = Messages.tokenRejectionsUnreadable
        try #require(doctor.contains(fix))
        let refresh = try #require(fix.range(of: "`agent-balancer refresh --force`"))
        let move = try #require(fix.range(of: "move it out", options: .caseInsensitive))
        let refreshFirst = refresh.lowerBound < move.lowerBound
        for step in refreshFirst ? ["refresh", "move"] : ["move", "refresh"] {
            if step == "refresh" {
                #expect(try cli.run(["refresh", "--force"]).status == 1)
            } else {
                let moved = cli.home.appendingPathComponent("moved-rejections.json")
                try #require(rename(target.path, moved.path) == 0)
            }
            #expect(try cli.run(["run", "lab", "--print-command"]).status == 1, "\(step)")
        }
        // The next rebuild writes the file anew with lab's record.
        #expect(try cli.run(["status", "--cached", "--json"]).status == 0)
        let loaded = StatusBuilder.loadRecords(
            NoFollowReader(root: cli.dataRoot), name: StatusBuilder.rejectionsName)
        #expect(loaded.sound && loaded.file.tokens["lab"] != nil)
    }
}
