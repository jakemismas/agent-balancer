import Foundation
import Testing

@testable import Core

/// Every reader that parses JSON, with a document nested past `BoundedJSON.maxDepth` planted in
/// it: such a document reads exactly as the same document cut short does, and one at the limit
/// reads as the plain document. No deep text reaches a parser except through the bounded door.
@Suite struct BoundedJSONReaderTests {
    static let now = StatusBuilderTests.now
    static let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Fixtures")

    static func fixture(_ path: String) throws -> String {
        try String(contentsOf: fixtures.appendingPathComponent(path), encoding: .utf8)
    }

    /// What a read gave: its value, or the text of what it threw.
    enum Outcome<T: Equatable>: Equatable {
        case value(T)
        case thrown(String)
    }

    static func outcome<T: Equatable>(_ body: () throws -> T) -> Outcome<T> {
        do {
            return .value(try body())
        } catch let error as ToolError {
            return .thrown(error.message)
        } catch {
            let found = error as NSError
            return .thrown("\(found.domain) \(found.code) \(error.localizedDescription)")
        }
    }

    /// The plain document and the one at the limit read alike; the document cut short reads
    /// otherwise; and every document past the limit reads as the one cut short.
    static func check<T: Equatable>(
        _ document: String, _ note: String, _ read: (String) throws -> T
    ) throws {
        let variants = DeepJSON.variants(of: document)
        let plain = try read(document)
        #expect(try read(variants.atLimit) == plain, "\(note): at the limit")
        let cut = try read(variants.truncated)
        #expect(cut != plain, "\(note): the document cut short reads as the plain one")
        for (index, text) in variants.past.enumerated() {
            #expect(try read(text) == cut, "\(note): past the limit, case \(index)")
        }
    }

    static func url(_ t: TestHome, _ folders: [String], _ name: String) -> URL {
        folders.reduce(t.context.dataRoot) { $0.appendingPathComponent($1) }
            .appendingPathComponent(name)
    }

    static func text(_ t: TestHome, _ folders: [String], _ name: String) throws -> String {
        try String(contentsOf: url(t, folders, name), encoding: .utf8)
    }

    static func plant(_ text: String, _ t: TestHome, _ folders: [String], _ name: String) throws {
        try NoFollowWriter(root: t.context.dataRoot).put(
            Data(text.utf8), folders: folders, name: name)
    }

    static func rebuildHome() throws -> TestHome {
        let t = try TestHome()
        try ConfigStore(context: t.context).save(
            Config(accounts: [
                Account(label: "main", kind: Kind.login, role: Role.pool, accountKey: "k-main"),
                Account(label: "spare", kind: Kind.token, role: Role.pool, accountKey: "k-spare"),
            ]))
        try HookRecord(context: t.context).record(.empty)
        return t
    }

    static func historyLine(ago: TimeInterval, five: Bool = false) throws -> String {
        let line = HistoryLine(
            accountKey: "key-main", at: now.addingTimeInterval(-ago), source: ReadingSource.probe,
            state: "ok", weekly: HistoryWindow(usedPercent: 10, resetsAt: nil),
            fiveHour: five ? HistoryWindow(usedPercent: 3, resetsAt: nil) : nil, fable: nil)
        return String(decoding: try EventLog.encoder().encode(line), as: UTF8.self)
    }

    // MARK: Files of the data folder

    @Test func theStatusDocument() throws {
        let document = try Self.fixture("golden/status-ok-main.json")
        guard case .loaded = StatusSnapshot.parse(Data(document.utf8)) else {
            Issue.record("the golden status document does not load")
            return
        }
        try Self.check(document, "status") { StatusSnapshot.parse(Data($0.utf8)) }
    }

    /// The two shapes that ended the reader before: a deep object in an engine's entry, and one
    /// in a field of a Claude account. The app's reader reads the file the same way.
    @Test func aDeepObjectInAnEngineEntryOrAnAccountFieldIsNoStatusDocument() throws {
        let document = try Self.fixture("golden/status-ok-main.json")
        let deep = DeepJSON.value(600)
        let inEngine =
            #"{"engines":{"codex":{"state":"ok","deep":"# + deep + "}},"
            + document.drop { $0 != "{" }.dropFirst()
        let inAccount = document.replacingOccurrences(
            of: #""fable" : {"#, with: #""fable" : {"deep":"# + deep + ",")
        #expect(inAccount != document)
        let t = try TestHome()
        for text in [inEngine, inAccount] {
            let refused = StatusLoad.unreadable("The status file is not a status document.")
            #expect(StatusSnapshot.parse(Data(text.utf8)) == refused)
            try Self.plant(text, t, Layout.stateFolders, "status.json")
            #expect(StatusReader(context: t.context).load() == refused)
        }
    }

    @Test func theConfigFile() throws {
        let t = try Self.rebuildHome()
        let store = ConfigStore(context: t.context)
        let document = try Self.text(t, [], ConfigStore.fileName)
        try Self.check(document, "config") { text in
            try Self.plant(text, t, [], ConfigStore.fileName)
            return Self.outcome { try store.load() }
        }
    }

    /// A save keeps the unknown members of a file that parses. Over a file past the limit it
    /// keeps nothing, as over a file cut short.
    @Test func aConfigSaveOverAFilePastTheLimit() throws {
        let t = try Self.rebuildHome()
        let store = ConfigStore(context: t.context)
        let config = try store.loadRequired()
        let variants = DeepJSON.variants(of: try Self.text(t, [], ConfigStore.fileName))
        func saved(over text: String) throws -> String {
            try Self.plant(text, t, [], ConfigStore.fileName)
            try store.save(config)
            return try Self.text(t, [], ConfigStore.fileName)
        }
        let overCut = try saved(over: variants.truncated)
        #expect(!overCut.contains(#""deep""#))
        for text in variants.past { #expect(try saved(over: text) == overCut) }
        #expect(try saved(over: variants.atLimit).contains(#""deep""#))
    }

    @Test func theEventsFile() throws {
        let t = try Self.rebuildHome()
        try StatusBuilder.rebuild(context: t.context)
        let lines = try Self.text(t, Layout.stateFolders, EventLog.fileName)
            .split(separator: "\n").map(String.init)
        try #require(lines.count >= 3)
        try Self.check(lines[1], "events") { line in
            let all = [lines[0], line] + lines[2...]
            return EventLog.parse(Data((all.joined(separator: "\n") + "\n").utf8))
        }
    }

    struct HistoryRead: Equatable {
        var lines: [HistoryLine]
        var cut: Bool
        var unreadable: Int
    }

    @Test func theHistoryFile() throws {
        let first = try Self.historyLine(ago: 3_600)
        let last = try Self.historyLine(ago: 60)
        try Self.check(try Self.historyLine(ago: 1_800), "history") { line in
            let read = ReadingHistory.parse(
                Data(([first, line, last].joined(separator: "\n") + "\n").utf8))
            return HistoryRead(lines: read.lines, cut: read.cutTail, unreadable: read.unreadable)
        }
    }

    /// The early-stopping scan decodes a line in any other shape in full, and skips one that does
    /// not parse, as the full parse does.
    @Test func theFiveHourAdvicesScanOfTheHistory() throws {
        let account = Account(
            label: "main", kind: Kind.login, role: Role.pool, accountKey: "key-main")
        let old = try Self.historyLine(ago: 10 * 86_400)
        try Self.check(try Self.historyLine(ago: 86_400, five: true), "five-hour advice") { line in
            let data = Data(([old, line].joined(separator: "\n") + "\n").utf8)
            let fast = FiveHourSuggestion.evaluate(account: account, data: data, now: Self.now)
            let full = FiveHourSuggestion.evaluate(
                account: account, lines: ReadingHistory.parse(data).lines, now: Self.now)
            #expect(fast == full)
            return fast
        }
    }

    @Test func aReadingFile() throws {
        let t = try TestHome()
        let store = ReadingStore(context: t.context)
        let week = WindowReading(
            usedPercent: 40, resetsAt: Self.now.addingTimeInterval(86_400), readAt: Self.now)
        try store.save(
            Reading(readAt: Self.now, windows: [WindowName.sevenDay: week]), label: "main")
        let name = Layout.readingName("main")
        let document = try Self.text(t, Layout.readingsFolders, name)
        try Self.check(document, "reading") { text in
            try Self.plant(text, t, Layout.readingsFolders, name)
            return try store.load(label: "main")
        }
    }

    @Test func theLeaseFile() throws {
        let t = try TestHome()
        let store = LeaseStore(context: t.context)
        try store.save([Lease(id: "l1", label: "main", model: "opus", at: Self.now)])
        let document = try Self.text(t, Layout.stateFolders, Layout.leasesName)
        try Self.check(document, "leases") { text in
            try Self.plant(text, t, Layout.stateFolders, Layout.leasesName)
            return [
                "\(Self.outcome { try store.current(now: Self.now, leaseMinutes: 60) })",
                "\(String(describing: store.currentIfReadable(now: Self.now, leaseMinutes: 60)))",
                "\(String(describing: store.newestTime()))",
            ]
        }
    }

    @Test func theSignInNoticeRecord() throws {
        let t = try TestHome()
        let document = #"{"notified":{"main":"2026-12-01T00:00:00Z"},"schemaVersion":1}"#
        try Self.check(document, "sign-in notices") { text in
            try Self.plant(text, t, Layout.stateFolders, SignInNoticeRecord.fileName)
            return SignInNoticeRecord(context: t.context).load()
        }
    }

    /// A rebuild starts over from a carry-over file it cannot read, and logs that it did.
    @Test func theStatusBuildersCarryOverFile() throws {
        let t = try Self.rebuildHome()
        try StatusBuilder.rebuild(context: t.context)
        let name = StatusBuilder.currentName
        let document = try Self.text(t, Layout.stateFolders, name)
        let log = t.context.dataRoot.appendingPathComponent("logs/agent-balancer.log")
        func startedOver() -> Int {
            let text = (try? String(contentsOf: log, encoding: .utf8)) ?? ""
            return text.components(separatedBy: "started over").count - 1
        }
        try Self.check(document, "carry-over file") { text in
            try Self.plant(text, t, Layout.stateFolders, name)
            let before = startedOver()
            try StatusBuilder.rebuild(context: t.context)
            return startedOver() > before
        }
    }

    /// A rejection record that is there but cannot be read keeps the token account out.
    @Test func theTokenRejectionRecord() throws {
        let t = try TestHome()
        let account = Account(label: "tk", kind: Kind.token, role: Role.pool, accountKey: "k-tk")
        var file = StatusBuilder.RejectionsFile()
        file.tokens["tk"] = StatusBuilder.RejectionRecord(accountKey: "k-tk", at: Self.now)
        let document = String(decoding: try EventLog.encoder().encode(file), as: UTF8.self)
        try Self.check(document, "token rejections") { text in
            try Self.plant(text, t, Layout.stateFolders, StatusBuilder.rejectionsName)
            return StatusBuilder.probeRejection(context: t.context, account: account)
        }
    }

    @Test func theHookRecordFile() throws {
        let t = try Self.rebuildHome()
        let hooks = HookRecord(context: t.context)
        let document = try Self.text(t, [], HookRecord.fileName)
        try Self.check(document, "hook record") { text in
            try Self.plant(text, t, [], HookRecord.fileName)
            let recorded = String(describing: hooks.recorded())
            let save = Self.outcome {
                try hooks.record(.empty)
                return true
            }
            return "\(recorded) \(save)"
        }
    }

    @Test func theSettingsVerdict() throws {
        let t = try Self.rebuildHome()
        let hooks = HookRecord(context: t.context)
        let folder = t.context.defaultClaudeFolder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("{}\n".utf8).write(to: folder.appendingPathComponent("settings.json"))
        _ = try hooks.readSettings()
        let document = try Self.text(t, Layout.stateFolders, Layout.settingsSeenName)
        try Self.check(document, "settings verdict") { text in
            try Self.plant(text, t, Layout.stateFolders, Layout.settingsSeenName)
            return hooks.seenVerdict()
        }
    }

    /// The settings file of the default folder throws past the limit what the parser throws for
    /// a file that does not parse, so `init` and `link` print the same text.
    @Test func theDefaultFoldersSettingsFile() throws {
        let document =
            #"{"env":{"MY_FLAG":"1"},"hooks":{"PreToolUse":[{"hooks":[{"command":"echo hi","#
            + #""type":"command"}],"matcher":"Bash"}]}}"#
        try Self.check(document, "settings") { text in
            Self.outcome { try HookRecord.parse(Data(text.utf8)) }
        }
    }

    @Test func aTokenFile() throws {
        let t = try TestHome()
        let secret = Canaries.oauth()
        let url = try t.makeTokenFile(label: "tk", secret: secret)
        let document = try String(contentsOf: url, encoding: .utf8)
        try Self.check(document, "token file") { text in
            try Data(text.utf8).write(to: url)
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o600], ofItemAtPath: url.path)
            return Self.outcome {
                let same = try TokenStore.read(context: t.context, label: "tk").reveal() == secret
                return same
            }
        }
    }

    @Test func aLaunchFile() throws {
        try Self.check(#"{"env":{"MY_FLAG":"1"}}"#, "launch file") { text in
            LaunchFiles.object(Data(text.utf8)).flatMap { $0["env"] as? [String: String] }
        }
    }

    /// Caller settings refuse nesting past their own depth of 8 as nested too deeply, and nesting
    /// past the parser's bound the same way; text that is not JSON keeps its own refusal.
    @Test func callerSettingsPastTheLimitAreNestedTooDeeply() {
        let launch = LaunchSettings(settingsKeys: ["env"], envNames: ["MY_FLAG"])
        func refusal(_ text: String) -> String? {
            do {
                _ = try CallerSettings.validate(text, launch: launch)
                return nil
            } catch let error as ToolError {
                return error.message
            } catch {
                return "other"
            }
        }
        let document = #"{"env":{"MY_FLAG":"1"}}"#
        let variants = DeepJSON.variants(of: document)
        let notJSON = "The caller settings are not one JSON object."
        #expect(refusal(document) == nil)
        #expect(refusal(variants.atLimit) == CallerSettings.nestedTooDeeply)
        for text in variants.past { #expect(refusal(text) == CallerSettings.nestedTooDeeply) }
        #expect(refusal(variants.truncated) == notJSON)
        #expect(refusal(document + "\u{0}") == notJSON)
        #expect(refusal(variants.past[3] + "\u{0}") == notJSON)
    }

    // MARK: Sessions of the default folder

    @Test func aSessionRecordAndAJobRecord() throws {
        let t = try TestHome()
        for (folder, name, document) in [
            ("sessions", "4242.json", #"{"name":"work","pid":4242,"sessionId":"s1"}"#),
            ("jobs/j1", "state.json", #"{"sessionId":"s2","state":"running"}"#),
        ] {
            let base = t.home.appendingPathComponent("records-" + name)
            let dir = base.appendingPathComponent(folder)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try Self.check(document, folder) { text in
                try Data(text.utf8).write(to: dir.appendingPathComponent(name))
                return SessionsReader.readFolder(base, owner: nil, isAlive: { _ in true })
            }
        }
    }

    // MARK: Lines from a child or a client

    @Test func anMCPRequestLine() throws {
        let t = try TestHome()
        let server = MCPServer(context: t.context)
        try Self.check(#"{"id":7,"jsonrpc":"2.0","method":"ping"}"#, "MCP request") {
            server.reply(to: Data($0.utf8))
        }
    }

    @Test func aCodexReplyLine() throws {
        let first = CodexReplies.line(CodexWire.initializeID, result: CodexReplies.initialize)
        let rest = CodexReplies.stdout(now: Self.now).split(separator: "\n").dropFirst()
            .joined(separator: "\n")
        try Self.check(first, "Codex reply") { line in
            CodexContract.read(CodexReplies.output(line + "\n" + rest), now: Self.now)
        }
    }

    @Test func aLineOfAChildsOutput() throws {
        try Self.check(#"{"id":2,"result":{}}"#, "child output") { line in
            let lines = ExchangeLines(
                wanted: [2], totalCap: 1 << 20, lineCap: ChildExchange.lineCap)
            lines.feed(Data((line + "\n").utf8))
            return lines.collected(order: [2]).lines.count
        }
    }

    @Test func theIDOfARequest() throws {
        try Self.check(#"{"id":3,"method":"x"}"#, "request id") {
            ChildExchange.requestID(Data($0.utf8))
        }
    }

    @Test func theAuthStatusOutput() throws {
        try Self.check(try Self.fixture("auth/logged_in.json"), "auth status") {
            AuthStatusReader.parse($0)
        }
    }

    @Test func aLineOfTheProbeStream() throws {
        let t = try TestHome()
        let lines = try t.probeFixture("ok.jsonl", now: Self.now).split(separator: "\n")
            .map(String.init)
        let index = try #require(lines.firstIndex { $0.contains("rate_limit_event") })
        try Self.check(lines[index], "probe") { line in
            var all = lines
            all[index] = line
            return ProbeReader.parse(all.joined(separator: "\n"), readAt: Self.now)
        }
    }

    // MARK: Second readers of a data file

    /// The events file's header past the limit reads as a header that does not parse: the record
    /// has no id, and its events mark it damaged.
    @Test func theEventsFilesHeader() throws {
        let t = try Self.rebuildHome()
        try StatusBuilder.rebuild(context: t.context)
        let lines = try Self.text(t, Layout.stateFolders, EventLog.fileName)
            .split(separator: "\n").map(String.init)
        let whole = EventLog.parse(Data((lines.joined(separator: "\n") + "\n").utf8))
        try #require(whole.recordId != nil && !whole.events.isEmpty)
        try Self.check(lines[0], "events header") { header in
            let all = [header] + lines.dropFirst()
            return EventLog.parse(Data((all.joined(separator: "\n") + "\n").utf8))
        }
    }

    /// A change to the sign-in notices keeps the entries of a file that parses. Over a file past
    /// the limit it keeps none, as over a file cut short.
    @Test func aSignInNoticeChangeOverAFilePastTheLimit() throws {
        let t = try TestHome()
        let record = SignInNoticeRecord(context: t.context)
        let document = #"{"notified":{"main":"2026-12-01T00:00:00Z"},"schemaVersion":1}"#
        try Self.check(document, "sign-in notice change") { text in
            try Self.plant(text, t, Layout.stateFolders, SignInNoticeRecord.fileName)
            try record.record(label: "spare", end: Self.now, keeping: ["main", "spare"])
            return record.load()
        }
    }

    static let tokenAccount = Account(
        label: "tk", kind: Kind.token, role: Role.pool, accountKey: "k-tk")

    /// The rejection records as read, or nil for a file that is there but cannot be read.
    static func rejections(_ t: TestHome) -> [String: StatusBuilder.RejectionRecord]? {
        let loaded = StatusBuilder.loadRecords(
            NoFollowReader(root: t.context.dataRoot), name: StatusBuilder.rejectionsName)
        return loaded.sound ? loaded.file.tokens : nil
    }

    static func encoded(_ value: some Encodable) throws -> String {
        String(decoding: try EventLog.encoder().encode(value), as: UTF8.self)
    }

    /// The records' own read, behind `status`, `doctor`, a rebuild and a kept rejection: a file
    /// past the limit cannot be read, as a file cut short cannot.
    @Test func theTokenRejectionRecordsOwnRead() throws {
        let t = try TestHome()
        var file = StatusBuilder.RejectionsFile()
        file.tokens["tk"] = StatusBuilder.RejectionRecord(accountKey: "k-tk", at: Self.now)
        try Self.check(try Self.encoded(file), "rejection records") { text in
            try Self.plant(text, t, Layout.stateFolders, StatusBuilder.rejectionsName)
            return Self.rejections(t)
        }
    }

    /// A kept rejection is dated no earlier than the reading `state/current.json` saw. A file
    /// past the limit gives no such reading, as a file cut short gives none.
    @Test func aKeptRejectionOverAStatusRecordPastTheLimit() throws {
        let t = try TestHome()
        try ReadingStore(context: t.context).save(Reading(readAt: Self.now), label: "tk")
        var entry = CurrentEntry(
            accountKey: "k-tk", state: "ok", code: nil, since: Self.now, endedByPlan: false)
        entry.lastReadingAt = Self.now.addingTimeInterval(3_600)
        var file = CurrentFile()
        file.accounts["tk"] = entry
        let empty = try Self.encoded(StatusBuilder.RejectionsFile())
        try Self.check(try Self.encoded(file), "kept rejection") { text in
            try Self.plant(empty, t, Layout.stateFolders, StatusBuilder.rejectionsName)
            try Self.plant(text, t, Layout.stateFolders, StatusBuilder.currentName)
            #expect(StatusBuilder.keepRejection(context: t.context, account: Self.tokenAccount))
            return Self.rejections(t)?["tk"]?.at
        }
    }

    /// A rebuild ends a durable rejection that `state/current.json` showed and the rebuild no
    /// longer shows. A file past the limit shows none, as a file cut short shows none, so the
    /// rejection stays.
    @Test func aRebuildsRejectionsOverAStatusRecordPastTheLimit() throws {
        let t = try TestHome()
        var shown = CurrentEntry(
            accountKey: "k-tk", state: "error", code: StateCode.loginRejected.rawValue,
            since: Self.now, endedByPlan: false)
        shown.probeError = IssueRecord(Core.Issue(.loginRejected, .error, "Login rejected."))
        shown.lastReadingAt = Self.now
        var previous = CurrentFile()
        previous.accounts["tk"] = shown
        var current = CurrentFile()
        current.accounts["tk"] = CurrentEntry(
            accountKey: "k-tk", state: "ok", code: nil, since: Self.now, endedByPlan: false)
        var records = StatusBuilder.RejectionsFile()
        records.tokens["tk"] = StatusBuilder.RejectionRecord(accountKey: "k-tk", at: Self.now)
        let kept = try Self.encoded(records)
        try Self.check(try Self.encoded(previous), "a rebuild's rejections") { text in
            try Self.plant(kept, t, Layout.stateFolders, StatusBuilder.rejectionsName)
            try Self.plant(text, t, Layout.stateFolders, StatusBuilder.currentName)
            StatusBuilder.recordRejections(
                context: t.context, config: Config(accounts: [Self.tokenAccount]),
                current: current, observations: StatusObservations())
            return Self.rejections(t)
        }
    }
}
