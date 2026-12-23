import Foundation
import Testing

@testable import Core

/// The session folder rule's literal checks: a job folder must be exactly `<folder>/jobs/<one
/// segment>`, and a chat is confirmed only by an all-digit `CLAUDE_PID` found by name.
extension FolderAccountsTests {
    static let notDefault = "ambient session folder not default"
    static let notConfirmed = "chat folder not confirmed default"

    @Test func aJobFolderUnderTheDefaultFolderButOutsideJobsIsNotTheDefaultFolder() throws {
        let home = try TestHome()
        let base = home.home.path + "/.claude"
        let config = Config(accounts: [])
        for value in [
            base + "/projects/abc", base + "/sessions/abc", base + "/job/abc", base + "/jobsx/abc",
            base + "/Jobs/abc",
        ] {
            let context = home.context(ambient: ["CLAUDE_JOB_DIR": value])
            #expect(SessionFolder.prefixlessReason(context: context) == Self.notDefault, "\(value)")
            #expect(SessionFolder.describe(context: context, config: config) == "not confirmed")
        }
        let inside = home.context(ambient: ["CLAUDE_JOB_DIR": base + "/jobs/abc"])
        #expect(SessionFolder.prefixlessReason(context: inside) == nil)
        #expect(SessionFolder.describe(context: inside, config: config) == "default")
    }

    @Test func aJobsDotOrDotDotPathIsNotTheDefaultFolder() throws {
        let home = try TestHome()
        let base = home.home.path + "/.claude"
        let config = Config(accounts: [])
        for value in [
            base + "/jobs/..", base + "/jobs/.", base + "/./jobs/abc", base + "/jobs/../jobs",
            base + "/jobs/abc/..", base + "/jobs//abc",
        ] {
            let context = home.context(ambient: ["CLAUDE_JOB_DIR": value])
            #expect(SessionFolder.prefixlessReason(context: context) == Self.notDefault, "\(value)")
            #expect(SessionFolder.describe(context: context, config: config) == "not confirmed")
        }
    }

    @Test func aNonNumericPidIsNeverConfirmedEvenWithASessionEntryOfThatName() throws {
        let (t, _) = try setUp(extra: [login()], settings: nil)
        defer { withExtendedLifetime(t) {} }
        let sessions = t.home.appendingPathComponent(".claude/sessions")
        try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
        let config = try ConfigStore(context: t.context).loadRequired()
        func chat(_ pid: String) -> ToolContext {
            t.context(ambient: ["CLAUDE_CODE_CHILD_SESSION": "1", "CLAUDE_PID": pid])
        }
        // Each pid has its own entry in the default folder's sessions and in no folder account's.
        for pid in ["4242", "12a", "4x2", "\u{0664}\u{0662}", "+42", "-42", " 42", "4 2", ""] {
            try "{}".write(
                to: sessions.appendingPathComponent(pid + ".json"), atomically: true,
                encoding: .utf8)
        }
        #expect(SessionFolder.prefixlessReason(context: chat("4242")) == nil)
        #expect(SessionFolder.describe(context: chat("4242"), config: config) == "default")
        for pid in ["12a", "4x2", "\u{0664}\u{0662}", "+42", "-42", " 42", "4 2", ""] {
            #expect(
                SessionFolder.prefixlessReason(context: chat(pid)) == Self.notConfirmed, "\(pid)")
            #expect(SessionFolder.describe(context: chat(pid), config: config) == "not confirmed")
        }
    }

    @Test func doctorNamesAFolderAccountOnlyForItsExactJobFolder() throws {
        let (t, context) = try setUp()
        defer { withExtendedLifetime(t) {} }
        let config = try ConfigStore(context: context).loadRequired()
        let own = try accountFolder(context).path
        func described(_ value: String) -> String {
            SessionFolder.describe(
                context: t.context(ambient: ["CLAUDE_JOB_DIR": value]), config: config)
        }
        #expect(described(own + "/jobs/abc") == "folder spare")
        for value in [
            own + "/jobs/..", own + "/jobs/.", own + "/jobs/../../x", own + "/jobs/./abc",
            own + "/jobs/abc/..", own + "/jobs/../jobs/abc", own + "/jobs/a/b", own + "/jobs/",
            own + "/jobs", own + "/x/abc", own + "/jobs//abc",
        ] {
            #expect(described(value) == "not confirmed", "\(value)")
        }
    }

    // MARK: Who holds a session

    @Test func aFolderHoldsASessionOnlyByAFolderOfItsId() throws {
        let t = try TestHome()
        let base = t.home.appendingPathComponent("config")
        let held = base.appendingPathComponent("session-env")
        let id = "0f8fad5bd9cb-469f-a165-70867728950e"
        #expect(SessionFolder.holds(id, base) == false)
        try FileManager.default.createDirectory(
            at: held.appendingPathComponent(id), withIntermediateDirectories: true)
        #expect(SessionFolder.holds(id, base) == true)
        #expect(SessionFolder.holds("0f8fad5b", base) == false)
        // A file or a link of that name is not the folder Claude Code makes.
        try "x".write(
            to: held.appendingPathComponent("a-file"), atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(
            at: held.appendingPathComponent("a-link"),
            withDestinationURL: held.appendingPathComponent(id))
        for name in ["a-file", "a-link", "..", ".", "", "x/\(id)", "../session-env/\(id)"] {
            #expect(SessionFolder.holds(name, base) == false, "\(name)")
        }
        // A folder that cannot be searched is never taken for a no.
        chmod(held.path, 0o000)
        defer { chmod(held.path, 0o700) }
        #expect(SessionFolder.holds(id, base) == nil)
    }

    // MARK: The sessions link

    /// Points the account's `sessions` at the default folder's and lists it in `links.json`.
    @discardableResult
    func shareSessions(_ context: ToolContext, _ label: String = "spare", listed: Bool = true)
        throws -> LinkEntry
    {
        let source = context.defaultClaudeFolder.appendingPathComponent("sessions")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        let path = try accountFolder(context, label).appendingPathComponent("sessions")
        try FileManager.default.createSymbolicLink(
            atPath: path.path, withDestinationPath: real(source))
        let entry = LinkEntry(path: path.path, target: real(source))
        if listed {
            let old = try manifest(context)["sessionsLinks"] as? [[String: String]] ?? []
            try listSessions(context, old + [["path": entry.path, "target": entry.target]])
        }
        return entry
    }

    /// Replaces the sessions link list of `links.json` and keeps the rest of the file.
    func listSessions(_ context: ToolContext, _ value: Any) throws {
        let url = context.dataRoot.appendingPathComponent("links.json")
        var file = try manifest(context)
        file["sessionsLinks"] = value
        try JSONSerialization.data(withJSONObject: file).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    func manifest(_ context: ToolContext) throws -> [String: Any] {
        let data = try Data(contentsOf: context.dataRoot.appendingPathComponent("links.json"))
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test func anAccountSharesItsSessionsOnlyWhileTheListedLinkIsInPlace() throws {
        let (t, context) = try setUp(folders: ["spare", "other"])
        defer { withExtendedLifetime(t) {} }
        let link = SessionsLink(context: context)
        #expect(link.state("spare") == .off && link.entry(for: "spare") == nil)
        // A link the tool did not record is not one it shares.
        let entry = try shareSessions(context, listed: false)
        #expect(link.state("spare") == .off)
        try listSessions(context, [["path": entry.path, "target": entry.target]])
        #expect(link.state("spare") == .shared && link.isShared("spare"))
        #expect(link.entry(for: "spare") == entry)
        #expect(link.state("other") == .off && !link.isShared("other"))
        // The default folder's sessions moved away, so the link leads nowhere useful.
        let source = context.defaultClaudeFolder.appendingPathComponent("sessions")
        let aside = context.defaultClaudeFolder.appendingPathComponent("aside")
        try FileManager.default.moveItem(at: source, to: aside)
        #expect(link.state("spare") == .broken && !link.isShared("spare"))
        try FileManager.default.moveItem(at: aside, to: source)
        #expect(link.state("spare") == .shared)
        // The default folder's sessions became a link to a folder elsewhere.
        try FileManager.default.moveItem(at: source, to: aside)
        try FileManager.default.createSymbolicLink(at: source, withDestinationURL: aside)
        #expect(link.state("spare") == .broken)
        // It was such a link when sharing began, and leads to another folder now.
        try FileManager.default.removeItem(atPath: entry.path)
        try FileManager.default.createSymbolicLink(
            atPath: entry.path, withDestinationPath: real(aside))
        try listSessions(context, [["path": entry.path, "target": real(aside)]])
        #expect(link.state("spare") == .shared)
        let another = context.defaultClaudeFolder.appendingPathComponent("another")
        try FileManager.default.createDirectory(at: another, withIntermediateDirectories: false)
        try FileManager.default.removeItem(at: source)
        try FileManager.default.createSymbolicLink(at: source, withDestinationURL: another)
        #expect(link.state("spare") == .broken)
        try FileManager.default.removeItem(at: source)
        try FileManager.default.moveItem(at: aside, to: source)
        // A real folder took the link's place.
        try FileManager.default.removeItem(atPath: entry.path)
        #expect(link.state("spare") == .broken)
        try FileManager.default.createDirectory(
            atPath: entry.path, withIntermediateDirectories: false)
        #expect(link.state("spare") == .broken && !link.isShared("spare"))
    }

    @Test func onlyALinkNamedSessionsInTheAccountsOwnFolderIsItsSessionsLink() throws {
        let (t, context) = try setUp(folders: ["spare", "other"])
        defer { withExtendedLifetime(t) {} }
        let link = SessionsLink(context: context)
        let entry = try shareSessions(context, listed: false)
        let folder = try accountFolder(context).path
        for path in [
            folder + "/projects", folder + "/../.claude/sessions", "/elsewhere/sessions",
            try accountFolder(context, "other").path + "/sessions",
        ] {
            try listSessions(context, [["path": path, "target": entry.target]])
            #expect(link.state("spare") == .off, "\(path)")
        }
    }

    @Test func everySaveOfTheManifestKeepsTheSessionsLinks() throws {
        let (t, context) = try setUp()
        defer { withExtendedLifetime(t) {} }
        let entry = try shareSessions(context)
        let hooks = HookRecord(context: context)
        let link = SessionsLink(context: context)
        _ = try self.link(context)
        #expect(link.entry(for: "spare") == entry && hooks.isLinked("spare"))
        try hooks.record(.empty)
        #expect(link.entry(for: "spare") == entry)
        try hooks.saveLinks(label: "spare", entries: [], linked: false)
        #expect(link.entry(for: "spare") == entry)
        try hooks.forgetAllLinks()
        #expect(link.entry(for: "spare") == entry && hooks.listedLinks().isEmpty)
        // An account that shares nothing leaves no such key, as an earlier version wrote the file.
        let (u, plain) = try setUp()
        defer { withExtendedLifetime(u) {} }
        _ = try self.link(plain)
        #expect(try manifest(plain)["sessionsLinks"] == nil)
    }

    @Test func aSessionsListThatDoesNotDecodeStopsSavesAndNothingElse() throws {
        let (t, context) = try setUp()
        defer { withExtendedLifetime(t) {} }
        _ = try link(context)
        try listSessions(context, [["path": 7]])
        let hooks = HookRecord(context: context)
        #expect(SessionsLink(context: context).state("spare") == .off)
        #expect(hooks.isLinked("spare") && hooks.currentState().issue == nil)
        #expect(Verifier.linkFacts(context: context, label: "spare").verdict == .ok)
        #expect(try pick(context).label == "spare")
        let url = context.dataRoot.appendingPathComponent("links.json")
        let before = try Data(contentsOf: url)
        #expect(throws: ToolError.self) { try hooks.record(.empty) }
        #expect(throws: ToolError.self) {
            try hooks.saveLinks(label: "spare", entries: [], linked: false)
        }
        #expect(try Data(contentsOf: url) == before)
    }

    @Test func aSharedAndABrokenSessionsLinkShowOnTheRowAndNeverStopAPick() throws {
        let (t, context) = try setUp(extra: [login()])
        defer { withExtendedLifetime(t) {} }
        _ = try link(context)
        func rows() throws -> (main: AccountStatus, spare: AccountStatus) {
            let document = try #require(try StatusBuilder.rebuild(context: context))
            return (
                try #require(document.accounts.first { $0.label == "main" }),
                try #require(document.accounts.first { $0.label == "spare" })
            )
        }
        var row = try rows()
        #expect(row.main.sessionsShared == nil && row.spare.sessionsShared == false)
        #expect(row.spare.linked == true && row.spare.warnings.isEmpty)

        let entry = try shareSessions(context)
        row = try rows()
        #expect(row.main.sessionsShared == nil && row.spare.sessionsShared == true)
        #expect(row.spare.linked == true && row.spare.warnings.isEmpty)
        #expect(Verifier.linkFacts(context: context, label: "spare").verdict == .ok)

        try FileManager.default.removeItem(atPath: entry.path)
        row = try rows()
        #expect(row.spare.sessionsShared == false && row.spare.linked == true)
        #expect(row.spare.error == nil)
        #expect(row.spare.warnings.map(\.code) == ["sessions_link_broken"])
        #expect(
            row.spare.warnings.first?.text
                == "Session sharing is broken. To share again, press Share sessions in Manage accounts, or run `agent-balancer share-sessions spare on` in Terminal. To stop sharing and put the account's own sessions folder back, press Stop sharing, or run `agent-balancer share-sessions spare off`."
        )
        #expect(row.main.warnings.isEmpty)
        #expect(try pick(context, PickRequest(exclude: ["main"])).label == "spare")

        // A folder the checks refuse shows its own error and no sharing warning beside it.
        let folder = try accountFolder(context).path
        chmod(folder, 0o755)
        defer { chmod(folder, 0o700) }
        row = try rows()
        #expect(!row.spare.warnings.map(\.code).contains("sessions_link_broken"))
        #expect(row.spare.error?.code == "check_failed")
    }

    /// The system still follows a link in a folder the checks refuse, and one that links.json does
    /// not list, so the row never says that such an account shares nothing.
    @Test func aSessionsLinkThatMayStillLeadAwayNeverReadsAsNotShared() throws {
        let (t, context) = try setUp()
        defer { withExtendedLifetime(t) {} }
        _ = try link(context)
        let entry = try shareSessions(context)
        let folder = try accountFolder(context).path
        defer { chmod(folder, 0o700) }
        func row(_ mode: mode_t = 0o700) throws -> AccountStatus {
            chmod(folder, mode)
            return try #require(try StatusBuilder.rebuild(context: context)?.accounts.first)
        }
        #expect(try row().sessionsShared == true)
        let refused = try row(0o755)
        #expect(refused.sessionsShared == nil && refused.error?.code == "check_failed")
        #expect(refused.warnings.isEmpty)

        // Version 1.4.0 saves links.json without this list.
        try listSessions(context, [Any]())
        let unlisted = try row()
        #expect(unlisted.sessionsShared == nil && unlisted.error == nil)
        #expect(unlisted.warnings.isEmpty)
        #expect(try row(0o755).sessionsShared == nil)

        // With a folder of its own there, the account does share nothing.
        chmod(folder, 0o700)
        try FileManager.default.removeItem(atPath: entry.path)
        try FileManager.default.createDirectory(
            atPath: entry.path, withIntermediateDirectories: false)
        #expect(try row().sessionsShared == false)
        #expect(try row(0o755).sessionsShared == false)
    }

    // MARK: Counting a shared sessions folder

    /// One running session of `base`, listed in its `sessions` folder and held by each of `holders`.
    func session(
        _ id: String, in base: URL, heldBy holders: [URL] = [], jobId: String? = nil,
        naming launch: URL? = nil
    ) throws {
        var record: [String: Any] = ["sessionId": id, "pid": Int(getpid()), "name": id]
        if let jobId { record["jobId"] = jobId }
        if let launch { record["args"] = ["--settings", launch.path] }
        let folder = base.appendingPathComponent("sessions")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: record).write(
            to: folder.appendingPathComponent(id + ".json"))
        for holder in holders {
            try FileManager.default.createDirectory(
                at: holder.appendingPathComponent("session-env/\(id)"),
                withIntermediateDirectories: true)
        }
    }

    func job(
        _ id: String, session: String, state: String, in base: URL, naming launch: URL? = nil
    ) throws {
        let folder = base.appendingPathComponent("jobs/\(id)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var record: [String: Any] = ["sessionId": session, "state": state]
        if let launch { record["respawnFlags"] = ["--settings", launch.path] }
        try JSONSerialization.data(withJSONObject: record).write(
            to: folder.appendingPathComponent("state.json"))
    }

    /// The sessions a change to the account's `sessions` folder waits for.
    func waitsFor(_ context: ToolContext, _ label: String = "spare") -> [String] {
        let found = SessionsReader.read(context: context)
        return (found.live + found.ended).filter { $0.mayRun(on: label) }.map(\.id).sorted()
    }

    /// The ids each row of a rebuilt status counts, or nil where in-use is unknown.
    func counted(_ context: ToolContext) throws -> [String: [String]?] {
        let document = try #require(try StatusBuilder.rebuild(context: context))
        for row in document.accounts {
            #expect(row.inUse.unknown || row.inUse.count == row.inUse.sessions.count)
        }
        return Dictionary(
            uniqueKeysWithValues: document.accounts.map {
                ($0.label, $0.inUse.unknown ? nil : $0.inUse.sessions.map(\.id))
            })
    }

    @Test func eachSessionOfASharedFolderCountsOnceForTheAccountThatHoldsIt() throws {
        let (t, context) = try setUp(folders: ["spare", "other", "alone"], extra: [login()])
        defer { withExtendedLifetime(t) {} }
        let main = context.defaultClaudeFolder
        let spare = try accountFolder(context, "spare")
        let other = try accountFolder(context, "other")
        let alone = try accountFolder(context, "alone")
        try shareSessions(context, "spare")
        try shareSessions(context, "other")
        try session("main-1", in: main, heldBy: [main])
        try session("spare-1", in: main, heldBy: [spare])
        try session("spare-2", in: spare, heldBy: [spare])
        try session("other-1", in: main, heldBy: [other])
        try session("lost-1", in: main)
        // A real folder keeps its own rule: its sessions are its account's, held or not.
        try session("alone-1", in: alone)
        try session("alone-2", in: alone, heldBy: [main])
        #expect(
            try counted(context) == [
                "main": ["lost-1", "main-1"], "spare": ["spare-1", "spare-2"],
                "other": ["other-1"], "alone": ["alone-1", "alone-2"],
            ])

        // Each record is read once, whichever accounts list it.
        var asked = 0
        let live = SessionsReader.read(context: context) { _ in
            asked += 1
            return true
        }.live
        #expect(live.count == 7 && asked == 7)
        #expect(live.filter(\.unplaced).map(\.id) == ["lost-1"])
        // A change to one account waits for its own sessions and for one that no account holds.
        #expect(waitsFor(context, "spare") == ["lost-1", "spare-1", "spare-2"])
        #expect(waitsFor(context, "other") == ["lost-1", "other-1"])
        #expect(waitsFor(context, "alone") == ["alone-1", "alone-2"])
    }

    @Test func aChatThatMovedStopsAChangeToItsNewAccountOnceThatAccountHoldsIt() throws {
        let (t, context) = try setUp(extra: [login()])
        defer { withExtendedLifetime(t) {} }
        let main = context.defaultClaudeFolder
        let spare = try accountFolder(context)
        try shareSessions(context)
        // Opened again on the folder account, which has no folder for it yet.
        try session("left-1", in: main, heldBy: [main])
        #expect(try counted(context) == ["main": ["left-1"], "spare": []])
        #expect(waitsFor(context) == [])
        // A job of another account that never ended does not say whose the chat is.
        try job(
            "j1", session: "left-1", state: "running", in: spare,
            naming: LaunchFiles.fileURL(context: context, label: "spare", leaseId: "l-0a0b0c0d"))
        #expect(try counted(context) == ["main": ["left-1"], "spare": []])
        #expect(waitsFor(context) == [])
        // Its first start hook or shell command there makes that folder.
        try FileManager.default.createDirectory(
            at: spare.appendingPathComponent("session-env/left-1"),
            withIntermediateDirectories: true)
        #expect(try counted(context) == ["main": [], "spare": ["left-1"]])
        #expect(waitsFor(context) == ["left-1"])
    }

    /// A session that moves keeps its id, and so its job's, and leaves the old job behind.
    @Test(arguments: ["finished", "stopped", nil])
    func aJobLeftOnAnotherAccountNeverEndsABackgroundSession(state: String?) throws {
        for onSpare in [true, false] {
            for holds in [[], ["main"], ["spare"], ["main", "spare"]] {
                let (t, context) = try setUp(extra: [login()])
                defer { withExtendedLifetime(t) {} }
                let main = context.defaultClaudeFolder
                let spare = try accountFolder(context)
                try shareSessions(context)
                try session(
                    "work-1", in: main, heldBy: holds.map { $0 == "main" ? main : spare },
                    jobId: "j1")
                try job(
                    "j1", session: "work-1", state: "running", in: onSpare ? spare : main)
                if let state {
                    let launch = try LaunchFiles.fileURL(
                        context: context, label: "spare", leaseId: "l-0a0b0c0d")
                    try job(
                        "j1", session: "work-1", state: state, in: onSpare ? main : spare,
                        naming: launch)
                }
                let expected: [String: [String]?] = [
                    "main": onSpare ? [] : ["work-1"], "spare": onSpare ? ["work-1"] : [],
                ]
                #expect(try counted(context) == expected, "\(onSpare) \(holds)")
                let live = SessionsReader.read(context: context).live
                #expect(live.map(\.background) == [true] && live.map(\.refs) == [[]])
                #expect(live.allSatisfy { !$0.unplaced })
                // Its running job says where it runs, whichever account it was on before.
                #expect(waitsFor(context) == (onSpare ? ["work-1"] : []), "\(onSpare) \(holds)")
            }
        }
    }

    /// Only a job of its own id says that a background session ended or where it runs, never one
    /// that an earlier run of the session left under another id.
    @Test(arguments: ["finished", "blocked"])
    func aJobOfAnotherIdSaysNothingOfABackgroundSession(state: String) throws {
        let (t, context) = try setUp(folders: ["spare", "other"], extra: [login()])
        defer { withExtendedLifetime(t) {} }
        for label in ["spare", "other"] { try shareSessions(context, label) }
        try session(
            "work-1", in: context.defaultClaudeFolder, heldBy: [accountFolder(context)],
            jobId: "j2")
        try job("j1", session: "work-1", state: state, in: accountFolder(context, "other"))
        #expect(try counted(context) == ["main": [], "spare": ["work-1"], "other": []])
        #expect(waitsFor(context) == ["work-1"])
        #expect(waitsFor(context, "other") == [])
    }

    /// Two jobs of one id that both never ended name no account, so the folders of the id do. Each
    /// account with such a job may run the session all the same.
    @Test(arguments: [
        ([], "main", ["other", "spare", "third"]), (["main"], "main", ["other", "spare"]),
        (["spare"], "spare", ["other", "spare"]),
        (["main", "spare", "other"], "other", ["other", "spare"]),
        (["third"], "third", ["other", "spare", "third"]),
    ])
    func aSessionWithTwoRunningJobsCountsForTheAccountThatHoldsIt(
        holds: [String], owner: String, waits: [String]
    ) throws {
        let (t, context) = try setUp(folders: ["spare", "other", "third"], extra: [login()])
        defer { withExtendedLifetime(t) {} }
        for label in ["spare", "other", "third"] { try shareSessions(context, label) }
        func folder(_ label: String) throws -> URL {
            label == "main" ? context.defaultClaudeFolder : try accountFolder(context, label)
        }
        try session("work-1", in: folder("main"), heldBy: holds.map(folder), jobId: "j1")
        for label in ["spare", "other"] {
            try job("j1", session: "work-1", state: "running", in: folder(label))
        }
        let rows = try counted(context)
        #expect(rows.keys.filter { rows[$0] == ["work-1"] } == [owner])
        #expect(rows.count == 4 && rows.values.filter { $0 == [] }.count == 3)
        let waiting = ["other", "spare", "third"].filter { waitsFor(context, $0) == ["work-1"] }
        #expect(waiting == waits)
        #expect(SessionsReader.read(context: context).live.map(\.unplaced) == [holds.isEmpty])
    }

    @Test func aSessionWithTwoLiveRecordsCountsOnceAndMayRunWhereEitherDoes() throws {
        let (t, context) = try setUp(extra: [login()])
        defer { withExtendedLifetime(t) {} }
        let main = context.defaultClaudeFolder
        try shareSessions(context)
        try session("work-1", in: main, heldBy: [main, accountFolder(context)], jobId: "j1")
        try job("j1", session: "work-1", state: "running", in: main)
        #expect(waitsFor(context) == [])
        // Opened as a chat too, by a process whose record is read after the job's.
        try JSONSerialization.data(withJSONObject: ["sessionId": "work-1", "pid": Int(getpid())])
            .write(to: main.appendingPathComponent("sessions/z.json"))
        #expect(try counted(context) == ["main": ["work-1"], "spare": []])
        #expect(waitsFor(context) == ["work-1"])
    }

    @Test func aFinishedJobOfAnyAccountInTheSharedFolderCountsNowhere() throws {
        for (state, holds, expected) in [
            ("finished", true, []), ("finished", false, []), ("running", true, ["work-1"]),
        ] {
            let (t, context) = try setUp(extra: [login()])
            defer { withExtendedLifetime(t) {} }
            let spare = try accountFolder(context)
            try shareSessions(context)
            // Its process still runs, and its record is in the default folder's sessions.
            try session(
                "work-1", in: context.defaultClaudeFolder, heldBy: holds ? [spare] : [],
                jobId: "j1")
            try job("j1", session: "work-1", state: state, in: spare)
            #expect(try counted(context) == ["main": [], "spare": expected], "\(state) \(holds)")
        }
    }

    /// A new message goes on in the process of a background session whose job ended. So a change
    /// waits until that process is gone, although the session counts for no account.
    @Test(arguments: ["done", "stopped", "failed"])
    func aBackgroundSessionWhoseJobEndedStopsAChangeWhileItsProcessRuns(state: String) throws {
        let own =
            "'spare' has a live session: background session work-1. End it, then try again. Nothing was changed."
        let either =
            "The tool cannot show that these sessions run on another account than 'spare': background session work-1. Accounts that share sessions are listed together. End them, then try again. Nothing was changed."
        let cases: [(shared: Bool, jobs: [String], text: String?)] = [
            (false, ["spare"], own), (true, ["spare"], own), (true, ["main"], nil),
            (true, ["main", "other", "spare"], either),
        ]
        for (shared, jobs, expected) in cases {
            let (t, context) = try setUp(folders: ["spare", "other"], extra: [login()])
            defer { withExtendedLifetime(t) {} }
            if shared { for label in ["spare", "other"] { try shareSessions(context, label) } }
            let spare = try accountFolder(context)
            try session("work-1", in: spare, heldBy: [spare], jobId: "j1")
            for label in jobs {
                try job(
                    "j1", session: "work-1", state: state,
                    in: label == "main"
                        ? context.defaultClaudeFolder : accountFolder(context, label))
            }
            func refusal(_ sessions: SessionsSnapshot) -> String? {
                do {
                    try SessionsLink(context: context).requireIdle("spare", sessions)
                    return nil
                } catch { return ToolError.text(of: error) }
            }
            #expect(refusal(SessionsReader.read(context: context)) == expected, "\(shared) \(jobs)")
            #expect(refusal(SessionsReader.read(context: context) { _ in false }) == nil)
            #expect(try counted(context) == ["main": [], "spare": [], "other": []])
        }
    }

    @Test(arguments: ["done", "stopped"])
    func aChatOpenedAgainFromAFinishedJobCountsInASharedFolderToo(state: String) throws {
        let tok = Account(label: "tok", kind: Kind.token, role: Role.pool)
        let (t, context) = try setUp(folders: ["spare", "alone"], extra: [login(), tok])
        defer { withExtendedLifetime(t) {} }
        let main = context.defaultClaudeFolder
        let spare = try accountFolder(context, "spare")
        let alone = try accountFolder(context, "alone")
        // The job's launch file named the account it ran on, which the chat does not use.
        let launch = try LaunchFiles.fileURL(
            context: context, label: "tok", leaseId: "l-0a0b0c0d")
        try session("again-0", in: main)
        try job("again-0", session: "again-0", state: state, in: main, naming: launch)
        #expect(
            try counted(context) == ["main": ["again-0"], "spare": [], "alone": [], "tok": []])
        try shareSessions(context, "spare")
        for (id, folder, holders) in [
            ("again-1", spare, [spare]), ("again-2", spare, []), ("again-3", alone, []),
        ] {
            try session(id, in: folder, heldBy: holders)
            try job(id, session: id, state: state, in: folder, naming: launch)
        }
        #expect(
            try counted(context) == [
                "main": ["again-0", "again-2"], "spare": ["again-1"], "alone": ["again-3"],
                "tok": [],
            ])
        let live = SessionsReader.read(context: context).live
        #expect(live.allSatisfy { !$0.background && $0.refs.isEmpty })
        #expect(waitsFor(context) == ["again-0", "again-1", "again-2"])
        #expect(waitsFor(context, "alone") == ["again-3"])
    }

    @Test func aChatThatMovedCountsOnceForAFolderAccountThatHoldsIt() throws {
        let (t, context) = try setUp(extra: [login()])
        defer { withExtendedLifetime(t) {} }
        let main = context.defaultClaudeFolder
        let spare = try accountFolder(context)
        try shareSessions(context)
        // One chat went from the default folder to the folder account, and one the other way. Each
        // account keeps the folder it made first, so nothing shows where either chat is now.
        try session("went-1", in: main, heldBy: [main, spare])
        try session("back-1", in: main, heldBy: [spare, main])
        // The job it left on the folder account names that account's launch file.
        try job(
            "j1", session: "went-1", state: "finished", in: spare,
            naming: LaunchFiles.fileURL(context: context, label: "spare", leaseId: "l-0a0b0c0d"))
        #expect(try counted(context) == ["main": [], "spare": ["back-1", "went-1"]])
        #expect(waitsFor(context) == ["back-1", "went-1"])
    }

    @Test func aChatTwoFolderAccountsHoldCountsForTheFirstLabel() throws {
        let (t, context) = try setUp(folders: ["spare", "other"], extra: [login()])
        defer { withExtendedLifetime(t) {} }
        let main = context.defaultClaudeFolder
        try shareSessions(context, "spare")
        try shareSessions(context, "other")
        let holders = try [main] + ["spare", "other"].map { try accountFolder(context, $0) }
        try session("moved-1", in: main, heldBy: holders)
        #expect(try counted(context) == ["main": [], "spare": [], "other": ["moved-1"]])
    }

    @Test func aHolderThatCannotBeCheckedMakesInUseUnknown() throws {
        let (t, context) = try setUp(extra: [login()])
        defer { withExtendedLifetime(t) {} }
        let spare = try accountFolder(context)
        try shareSessions(context)
        let main = context.defaultClaudeFolder
        try session("chat-1", in: main, heldBy: [spare])
        try session("chat-2", in: main, heldBy: [main])
        #expect(waitsFor(context) == ["chat-1"])
        let folder = spare.appendingPathComponent("session-env").path
        chmod(folder, 0o000)
        defer { chmod(folder, 0o700) }
        #expect(try counted(context) == ["main": nil, "spare": nil])
        #expect(!SessionsReader.read(context: context).clean)
        // An account that may hold a session another one holds may run it too.
        #expect(waitsFor(context) == ["chat-1", "chat-2"])
    }

    /// Its one running job says where a background session is, so no folder of its id is checked.
    @Test func aBackgroundSessionWithOneRunningJobNeedsNoHolder() throws {
        let (t, context) = try setUp(extra: [login()])
        defer { withExtendedLifetime(t) {} }
        let main = context.defaultClaudeFolder
        let spare = try accountFolder(context)
        try shareSessions(context)
        try session("work-1", in: main, heldBy: [spare], jobId: "j1")
        try job("j1", session: "work-1", state: "running", in: main)
        let folder = spare.appendingPathComponent("session-env").path
        chmod(folder, 0o000)
        defer { chmod(folder, 0o700) }
        #expect(try counted(context) == ["main": ["work-1"], "spare": []])
        #expect(waitsFor(context) == [])
    }

    @Test func twoAccountsThatShareAFolderWithoutTheDefaultOneCountOnceEach() throws {
        let (t, context) = try setUp(folders: ["spare", "other"], extra: [login()])
        defer { withExtendedLifetime(t) {} }
        let spare = try accountFolder(context, "spare")
        let other = try accountFolder(context, "other")
        try session("spare-1", in: spare, heldBy: [spare])
        try session("lost-1", in: spare)
        // A link made by hand, which the tool never recorded.
        try FileManager.default.createSymbolicLink(
            at: other.appendingPathComponent("sessions"),
            withDestinationURL: spare.appendingPathComponent("sessions"))
        try session("other-1", in: other, heldBy: [other])
        #expect(
            try counted(context) == [
                "main": ["lost-1"], "spare": ["spare-1"], "other": ["other-1"],
            ])
    }

    @Test func aLaunchFileNamesTheAccountOnlyForASessionNoFolderAccountHolds() throws {
        let tok = Account(label: "tok", kind: Kind.token, role: Role.pool)
        let (t, context) = try setUp(extra: [login(), tok])
        defer { withExtendedLifetime(t) {} }
        let main = context.defaultClaudeFolder
        let launch = try LaunchFiles.fileURL(
            context: context, label: "tok", leaseId: "l-0a0b0c0d")
        try shareSessions(context)
        try session("tok-1", in: main, heldBy: [main], naming: launch)
        try session("spare-1", in: main, heldBy: [try accountFolder(context)], naming: launch)
        #expect(try counted(context) == ["main": [], "tok": ["tok-1"], "spare": ["spare-1"]])
        #expect(
            SessionsReader.read(context: context).named == [
                LaunchRef(label: "tok", leaseId: "l-0a0b0c0d")
            ])
    }

    // MARK: What could not be read

    @Test func whatMakesAPassUncleanIsNamedOnceWithItsAccount() throws {
        let (t, context) = try setUp(extra: [login()])
        defer { withExtendedLifetime(t) {} }
        let spare = try accountFolder(context)
        func unread(_ context: ToolContext) -> [String] {
            let found = SessionsReader.read(context: context)
            #expect(found.clean == found.unread.isEmpty)
            return found.unread
        }
        #expect(unread(context) == [])
        // An id that is not plain, also in a job whose folder name is too long for an id.
        try session("not plain", in: context.defaultClaudeFolder)
        let long = String(repeating: "a", count: 129)
        for id in [long, "j1"] { try job(id, session: "not plain", state: "running", in: spare) }
        let record = "`sessions/not plain.json` of the default folder"
        #expect(
            unread(context) == [
                record, "`jobs/\(long.prefix(115))...` of 'spare'", "`jobs/j1` of 'spare'",
            ])
        // Folders that cannot be listed.
        let jobs = spare.appendingPathComponent("jobs").path
        let accounts = context.dataRoot.appendingPathComponent("accounts").path
        defer { for path in [accounts, jobs] { chmod(path, 0o700) } }
        chmod(jobs, 0o000)
        #expect(unread(context) == [record, "`jobs` of 'spare'"])
        chmod(accounts, 0o000)
        #expect(unread(context) == ["`~/.agent-balancer/accounts`", record])
        // An account folder whose path cannot stand in a command line.
        let odd = ToolContext(home: t.home.appendingPathComponent("a b"), ambient: [:])
        try FileManager.default.createDirectory(
            at: odd.dataRoot.appendingPathComponent("accounts/spare"),
            withIntermediateDirectories: true)
        #expect(unread(odd) == ["`.claude` of 'spare'"])
    }

    @Test func aDamagedRecordHidesTheCountOnlyOfTheAccountsThatReadItsFolder() throws {
        let (t, context) = try setUp(folders: ["spare", "alone"], extra: [login()])
        defer { withExtendedLifetime(t) {} }
        let main = context.defaultClaudeFolder
        let alone = try accountFolder(context, "alone")
        try session("main-1", in: main, heldBy: [main])
        try FileManager.default.createDirectory(
            at: alone.appendingPathComponent("sessions"), withIntermediateDirectories: true)
        try Data("not json".utf8).write(
            to: alone.appendingPathComponent("sessions/damaged.json"))
        #expect(try counted(context) == ["main": ["main-1"], "spare": [], "alone": nil])
        let found = SessionsReader.read(context: context)
        #expect(!found.clean)
        #expect(found.isClean(for: nil) && found.isClean(for: "spare"))
        #expect(!found.isClean(for: "alone"))
    }

    @Test func aDamagedRecordOfTheDefaultFolderHidesItsGroupAndNoOtherAccount() throws {
        let (t, context) = try setUp(folders: ["spare", "alone"], extra: [login()])
        defer { withExtendedLifetime(t) {} }
        let main = context.defaultClaudeFolder
        try shareSessions(context, "spare")
        try session("alone-1", in: try accountFolder(context, "alone"))
        try Data("not json".utf8).write(
            to: main.appendingPathComponent("sessions/damaged.json"))
        #expect(try counted(context) == ["main": nil, "spare": nil, "alone": ["alone-1"]])
        let found = SessionsReader.read(context: context)
        #expect(!found.isClean(for: nil) && !found.isClean(for: "spare"))
        #expect(found.isClean(for: "alone"))
    }

    /// The folder of a removed account can keep a link to the shared `sessions`. It holds no chat.
    @Test func aFolderThatNoAccountOwnsHoldsNoChatOfTheSharedFolder() throws {
        let (t, context) = try setUp(extra: [login()], settings: nil)
        defer { withExtendedLifetime(t) {} }
        let main = context.defaultClaudeFolder
        let gone = try accountFolder(context, "gone")
        try FileManager.default.createDirectory(at: gone, withIntermediateDirectories: true)
        try session("2001", in: main, heldBy: [main, gone])
        try FileManager.default.createSymbolicLink(
            at: gone.appendingPathComponent("sessions"),
            withDestinationURL: main.appendingPathComponent("sessions"))
        #expect(try counted(context) == ["main": ["2001"], "spare": []])
        let chat = t.context(ambient: ["CLAUDE_CODE_CHILD_SESSION": "1", "CLAUDE_PID": "2001"])
        #expect(SessionFolder.prefixlessReason(context: chat) == nil)
        // A config that cannot be read keeps the old rule.
        try Data("not json".utf8).write(to: context.dataRoot.appendingPathComponent("config.json"))
        #expect(SessionFolder.prefixlessReason(context: chat) == Self.notConfirmed)
    }

    // MARK: The chat folder check with a shared folder

    @Test func aChatInASharedFolderIsConfirmedOnlyWhenTheDefaultFolderAloneHoldsIt() throws {
        let (t, context) = try setUp(folders: ["spare", "alone"], extra: [login()], settings: nil)
        defer { withExtendedLifetime(t) {} }
        let main = context.defaultClaudeFolder
        let spare = try accountFolder(context, "spare")
        let alone = try accountFolder(context, "alone")
        try shareSessions(context, "spare")
        let config = try ConfigStore(context: context).loadRequired()
        func reason(_ id: String) -> String? {
            let chat = t.context(ambient: ["CLAUDE_CODE_CHILD_SESSION": "1", "CLAUDE_PID": id])
            let reason = SessionFolder.prefixlessReason(context: chat)
            #expect(
                SessionFolder.describe(context: chat, config: config)
                    == (reason == nil ? "default" : "not confirmed"))
            return reason
        }
        try session("1001", in: main, heldBy: [main])
        try session("1002", in: main, heldBy: [spare])
        try session("1003", in: main, heldBy: [main, spare])
        try session("1004", in: main)
        #expect(reason("1001") == nil)
        for id in ["1002", "1003", "1004", "1005"] {
            #expect(reason(id) == Self.notConfirmed, "\(id)")
        }
        // A background session says its folder in CLAUDE_JOB_DIR, so its record shows nothing.
        try session("1008", in: main, heldBy: [main], jobId: "j1")
        #expect(reason("1008") == Self.notConfirmed)
        // A record without an id shows nothing, as one that does not parse.
        for (name, text) in [("1006", #"{"pid":1006}"#), ("1007", "not json")] {
            try text.write(
                to: main.appendingPathComponent("sessions/\(name).json"), atomically: true,
                encoding: .utf8)
            #expect(reason(name) == Self.notConfirmed, "\(name)")
        }
        // The same entry in an account that keeps its own folder still counts against it.
        try session("1001", in: alone)
        #expect(reason("1001") == Self.notConfirmed)
        try FileManager.default.removeItem(at: alone.appendingPathComponent("sessions"))
        #expect(reason("1001") == nil)
        let folder = spare.appendingPathComponent("session-env").path
        chmod(folder, 0o000)
        defer { chmod(folder, 0o700) }
        #expect(reason("1001") == Self.notConfirmed)
    }
}
