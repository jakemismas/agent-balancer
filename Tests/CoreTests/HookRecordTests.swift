import Foundation
import Testing

@testable import Core

@Suite struct HookRecordTests {
    func settings(_ t: TestHome, _ json: String) throws {
        let dir = t.context.defaultClaudeFolder
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try json.write(
            to: dir.appendingPathComponent("settings.json"), atomically: true, encoding: .utf8)
    }

    func hook(_ event: String, _ matcher: String, _ command: String) -> String {
        "\"\(event)\":[{\"matcher\":\"\(matcher)\",\"hooks\":[{\"type\":\"command\",\"command\":\"\(command)\"}]}]"
    }

    @Test func parsesHookEntriesAndHashesTheCommand() throws {
        let command = "/bin/secret-script " + Canaries.tail()
        let json = "{\"hooks\":{\(hook("PreToolUse", "Bash", command))}}"
        let facts = try HookRecord.parse(Data(json.utf8))
        #expect(facts.hooks.count == 1)
        #expect(facts.hooks[0].event == "PreToolUse" && facts.hooks[0].matcher == "Bash")
        #expect(facts.hooks[0].commandHash.count == 64)
        #expect(!String(describing: facts).contains(command))
    }

    @Test func takesNoOtherValueFromTheFile() throws {
        let canary = Canaries.oauth()
        let json = """
            {"model":"\(canary)","permissions":{"allow":["\(canary)"]},"statusLine":{"command":"\(canary)"},
             "env":{"OTHER":"\(canary)","ANTHROPIC_API_KEY":"\(canary)"},"apiKeyHelper":"\(canary)",
             "disableAllHooks":true}
            """
        let facts = try HookRecord.parse(Data(json.utf8))
        #expect(facts.disableAllHooks)
        #expect(facts.apiKeyHelperPresent)
        #expect(facts.keyEnvNames == ["ANTHROPIC_API_KEY"])
        #expect(!String(describing: facts).contains(canary))
    }

    @Test func detectsEachKeyNameByNameOnly() throws {
        let names = [
            "ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", ProtectedEnv.tokenVariable,
            "ANTHROPIC_BASE_URL", "ANTHROPIC_CUSTOM_HEADERS", "CLAUDE_CODE_USE_FOUNDRY",
            "CLAUDE_CODE_GATEWAY_TOKEN", "CLAUDE_CODE_OAUTH_REFRESH_TOKEN",
            "CLAUDE_CODE_API_KEY_FILE_DESCRIPTOR", "ANTHROPIC_PROFILE", "ANTHROPIC_CONFIG_DIR",
            "CLAUDE_SECURESTORAGE_CONFIG_DIR", "CLAUDE_SESSION_INGRESS_TOKEN_FILE",
            "CLAUDE_BRIDGE_OAUTH_TOKEN", "USE_LOCAL_OAUTH", ProtectedEnv.configDirVariable,
        ]
        for name in names {
            let json = "{\"env\":{\"\(name)\":\"v\"}}"
            let facts = try HookRecord.parse(Data(json.utf8))
            #expect(facts.keyEnvNames == [name], "\(name)")
            #expect(facts.carriesKey, "\(name)")
            #expect(!facts.hooksOff, "\(name)")
        }
        #expect(try HookRecord.parse(Data("{\"env\":{\"PATH\":\"v\"}}".utf8)).carriesKey == false)
    }

    @Test func aHarmlessNameInEnvIsNoKeyAndSwitchesNoHooksOff() throws {
        for name in [
            "CLAUDE_CODE_SUBAGENT_MODEL", "ANTHROPIC_MODEL", "ANTHROPIC_SMALL_FAST_MODEL",
            "CLAUDE_CODE_MAX_OUTPUT_TOKENS", "CLAUDE_CODE_SESSIONEND_HOOKS_TIMEOUT_MS",
            "CLAUDE_CODE_SIMPLE_SYSTEM_PROMPT", "CLAUDE_BG_AUTO_MEMORY_OFF",
            "CLAUDE_CODE_RESUME_SESSIONSTART_HOOKS_WAIT_MS", "CLAUDE_CODE_HOOKS_SAME_THREAD",
            "CLAUDE_CODE_ENABLE_FUNCTION_HOOKS", "CLAUDE_CODE_FLEETVIEW_SIMPLE",
        ] {
            let facts = try HookRecord.parse(Data("{\"env\":{\"\(name)\":\"v\"}}".utf8))
            #expect(!facts.carriesKey, "\(name)")
            #expect(!facts.hooksOff, "\(name)")
            #expect(facts.keyEnvNames.isEmpty && facts.hooksOffEnvNames.isEmpty, "\(name)")
        }
    }

    @Test func anEnvNameThatSwitchesHooksOffOrLoadsAnotherSourceReadsAsHooksOff() throws {
        for name in ProtectedEnv.behaviorNames + ProtectedEnv.settingsSourceNames {
            let facts = try HookRecord.parse(Data("{\"env\":{\"\(name)\":\"1\"}}".utf8))
            #expect(facts.hooksOffEnvNames == [name], "\(name)")
            #expect(facts.hooksOff && !facts.disableAllHooks, "\(name)")
        }
        let t = try TestHome()
        let record = HookRecord(context: t.context)
        try record.record(.empty)
        try settings(t, "{\"env\":{\"CLAUDE_CODE_MANAGED_SETTINGS_PATH\":\"/x\"}}")
        guard case .changed = record.status(current: try record.readSettings()) else {
            Issue.record("a settings source in env must read as hooks off")
            return
        }
    }

    /// An unlisted `CLAUDE_CODE_` name of `length` characters, with a hooks-off word or without.
    static func longName(_ length: Int, worded: Bool) -> String {
        worded
            ? "CLAUDE_CODE_" + String(repeating: "X", count: length - 22) + "_HOOKS_OFF"
            : "CLAUDE_CODE_" + String(repeating: "X", count: length - 12)
    }

    /// The settings scan and a typed line judge every name by the one predicate.
    @Test func theSettingsScanAndATypedLineJudgeEveryNameAlike() throws {
        let names =
            ProtectedEnv.behaviorNames + ProtectedEnv.settingsSourceNames
            + ChildEnvironmentTests.namesThatLeaveHooksOn + [
                "CLAUDE_CODE_DISABLE_PERMISSION_PROMPT_NOTIFY_HOOKS", "CLAUDE_CODE_NEW_HOOKS_X",
                "CLAUDE_CODE_NEW_NAME_X", "CLAUDE_CODE_CHILD_SESSION", "CLAUDE_CODE_SUBAGENT_MODEL",
            ]
            + [65, 69, 129].flatMap {
                [Self.longName($0, worded: true), Self.longName($0, worded: false)]
            }
        for name in names {
            let facts = try HookRecord.parse(Data("{\"env\":{\"\(name)\":\"1\"}}".utf8))
            let typed = PickService.AmbientState([name: "1"]).hooksOffName != nil
            #expect(facts.hooksOffEnvNames == (ProtectedEnv.mayDisableHooks(name) ? [name] : []))
            #expect(facts.hooksOff == typed, "\(name)")
        }
        // A name over 64 characters gets the rule a short one gets, in both places.
        for length in [65, 69, 129] {
            for worded in [true, false] {
                let name = Self.longName(length, worded: worded)
                let facts = try HookRecord.parse(Data("{\"env\":{\"\(name)\":\"1\"}}".utf8))
                #expect(name.count == length && facts.hooksOff == worded, "\(length) \(worded)")
                #expect((PickService.AmbientState([name: "1"]).hooksOffName != nil) == worded)
            }
        }
        let key = "CLAUDE_CODE_OAUTH_" + String(repeating: "X", count: 50)
        let keyFacts = try HookRecord.parse(Data("{\"env\":{\"\(key)\":\"1\"}}".utf8))
        #expect(key.count == 68 && keyFacts.keyEnvNames == [key] && keyFacts.carriesKey)
        #expect(PickService.AmbientState([key: "1"]).key)
        let worded = try HookRecord.parse(
            Data(#"{"env":{"CLAUDE_CODE_NEW_HOOKS_X":"1"}}"#.utf8))
        #expect(worded.hooksOffEnvNames == ["CLAUDE_CODE_NEW_HOOKS_X"])
    }

    @Test func signInKeysOtherThanTheKeyHelperAreNeverRead() throws {
        for key in [
            "forceLoginMethod", "forceLoginOrgUUID", "awsAuthRefresh", "awsCredentialExport",
            "gcpAuthRefresh",
        ] {
            let facts = try HookRecord.parse(Data("{\"\(key)\":\"v\"}".utf8))
            #expect(facts == .empty, "\(key)")
        }
        #expect(try HookRecord.parse(Data("{\"apiKeyHelper\":\"v\"}".utf8)).carriesKey)
    }

    @Test func rejectsANonObject() {
        #expect(throws: (any Error).self) { try HookRecord.parse(Data("[1]".utf8)) }
        #expect(throws: (any Error).self) { try HookRecord.parse(Data("nope".utf8)) }
    }

    /// Claude Code reads the file as JavaScript's `JSON.parse` does, which refuses a comma before a
    /// closing brace or bracket, so the hooks in such a file are not in effect.
    @Test func aCommaBeforeAClosingBraceOrBracketIsRefused() {
        let guardHook = hook("PreToolUse", "Bash", "/bin/guard")
        for json in [
            "{\"hooks\":{\(guardHook)},}",
            "{\"hooks\":{\(guardHook)},\n}",
            "{\"hooks\":{\(guardHook),}}",
            "{\"hooks\":{\"PreToolUse\":[{\"matcher\":\"Bash\",\"hooks\":[{\"type\":\"command\",\"command\":\"x\"},]}]}}",
            "{\"model\":[\"a\",]}",
        ] {
            #expect(throws: (any Error).self, "\(json)") { try HookRecord.parse(Data(json.utf8)) }
        }
    }

    /// A hook command can hold `,}` in its own text, and an escaped quote must not end a string.
    @Test func aCommaAndBraceInsideAStringIsNoTrailingComma() throws {
        let command = "echo \\\"a,}\\\" ,] \\\\"
        let json = "{\"hooks\":{\(hook("PreToolUse", "Bash", command))},\"model\":\"x,}\"}"
        #expect(try HookRecord.parse(Data(json.utf8)).hooks.count == 1)
    }

    /// Claude Code keeps the last value of a repeated key and the system parser the first.
    @Test func aRepeatedKeyThatTheCheckReadsIsRefused() {
        let one = hook("PreToolUse", "Bash", "/bin/guard")
        let two = hook("PostToolUse", "Bash", "/bin/other")
        for json in [
            "{\"hooks\":{\(one)},\"model\":\"x\",\"hooks\":{\(two)}}",
            "{\"env\":{\"A\":\"1\"},\"env\":{\"ANTHROPIC_BASE_URL\":\"https://example.com\"}}",
            "{\"disableAllHooks\":false,\"disableAllHooks\":true}",
            "{\"apiKeyHelper\":\"a\",\"apiKeyHelper\":\"b\"}",
            "{\"hooks\":{\(one),\(one)}}",
            "{\"hooks\":{\"PreToolUse\":[{\"matcher\":\"A\",\"matcher\":\"B\",\"hooks\":[]}]}}",
            "{\"hooks\":{\"PreToolUse\":[{\"hooks\":[],\"hooks\":[]}]}}",
            "{\"env\":{\"A\":\"1\",\"A\":\"2\"}}",
            "{\"h\\u006foks\":{},\"hooks\":{}}",
        ] {
            #expect(throws: (any Error).self, "\(json)") { try HookRecord.parse(Data(json.utf8)) }
        }
    }

    @Test func aRepeatedKeyElsewhereStillPasses() throws {
        let one = hook("PreToolUse", "Bash", "/bin/guard")
        let json =
            "{\"model\":\"a\",\"model\":\"b\",\"permissions\":{\"allow\":[],\"allow\":[]},\"hooks\":{\(one)},\"statusLine\":{\"type\":\"a\",\"type\":\"b\"},\"hooksNote\":1,\"hooksNote\":2}"
        #expect(try HookRecord.parse(Data(json.utf8)).hooks.count == 1)
        let nested = "{\"permissions\":{\"hooks\":1,\"hooks\":2,\"env\":1,\"env\":2}}"
        #expect(try HookRecord.parse(Data(nested.utf8)) == .empty)
    }

    @Test func noSettingsFileIsAnEmptySetAndInitStyleRecordIsEmpty() throws {
        let t = try TestHome()
        let record = HookRecord(context: t.context)
        let facts = try record.readSettings()
        #expect(facts == .empty)
        #expect(record.status(current: facts) == .missing)
        try record.record(facts)
        #expect(record.status(current: facts) == .matches(added: 0))
    }

    @Test func removalChangesAndAdditionPasses() throws {
        let t = try TestHome()
        try settings(t, "{\"hooks\":{\(hook("PreToolUse", "Bash", "a")),\(hook("Stop", "", "b"))}}")
        let record = HookRecord(context: t.context)
        try record.record(try record.readSettings())

        try settings(
            t,
            "{\"hooks\":{\(hook("PreToolUse", "Bash", "a")),\(hook("Stop", "", "b")),\(hook("PostToolUse", "", "c"))}}"
        )
        #expect(record.status(current: try record.readSettings()) == .matches(added: 1))

        try settings(t, "{\"hooks\":{\(hook("PreToolUse", "Bash", "a"))}}")
        guard case .changed(let diff) = record.status(current: try record.readSettings()) else {
            Issue.record("expected changed")
            return
        }
        #expect(diff.removed.count == 1 && diff.removed[0].event == "Stop")

        try settings(
            t, "{\"hooks\":{\(hook("PreToolUse", "Bash", "changed")),\(hook("Stop", "", "b"))}}")
        guard case .changed(let edited) = record.status(current: try record.readSettings()) else {
            Issue.record("expected changed")
            return
        }
        #expect(edited.removed.count == 1 && edited.added.count == 1)
    }

    @Test func disableAllHooksChangesTheStatus() throws {
        let t = try TestHome()
        let record = HookRecord(context: t.context)
        try record.record(.empty)
        try settings(t, "{\"disableAllHooks\":true}")
        guard case .changed = record.status(current: try record.readSettings()) else {
            Issue.record("expected changed")
            return
        }
    }

    /// A plain missing file is an empty set; a link to nothing, a link in a circle and a folder
    /// are refused with their own text, never read as an empty set.
    @Test func aSettingsPathThatCannotBeSeenIsRefusedAndAMissingFileIsEmpty() throws {
        let fm = FileManager.default
        let t = try TestHome()
        let dir = t.context.defaultClaudeFolder
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("settings.json")
        let record = HookRecord(context: t.context)
        #expect(try record.readSettings() == .empty)
        try fm.createSymbolicLink(
            atPath: file.path, withDestinationPath: t.context.home.path + "/gone.json")
        func refusal() -> String? {
            do { _ = try record.readSettings() } catch { return (error as? ToolError)?.message }
            return nil
        }
        #expect(refusal() == Messages.settingsLinkGoesNowhere)
        #expect(record.currentState().issue == Messages.settingsLinkGoesNowhere)
        try fm.removeItem(at: file)
        try fm.createSymbolicLink(atPath: file.path, withDestinationPath: file.path)
        #expect(refusal() == Messages.settingsLinkGoesNowhere)
        try fm.removeItem(at: file)
        try fm.createDirectory(at: file, withIntermediateDirectories: false)
        #expect(refusal() == Messages.settingsNotAFile)
        #expect(record.currentState().issue == Messages.settingsNotAFile)
    }

    /// The settings memory in `state/current.json` as 1.5.0 decodes it: three names under `issue`.
    private struct SettingsMemory150: Decodable {
        var issue: String?
        var carriesKey: Bool
    }

    private struct CurrentFile150: Decodable {
        var schemaVersion: Int
        var settings: SettingsMemory150?
    }

    /// A settings problem is saved under the name 1.5.0 knows for it, so a way back shows the
    /// banner for an unreadable file, while 1.6.0 itself still names the cause.
    @Test func aSettingsProblemIsSavedUnderTheNamesThatOneFiveKnows() throws {
        for (link, text) in [
            (true, Messages.settingsLinkGoesNowhere), (false, Messages.settingsNotAFile),
        ] {
            let t = try TestHome()
            try ConfigStore(context: t.context).save(
                Config(accounts: [Account(label: "main", kind: Kind.login, role: Role.main)]))
            let dir = t.context.defaultClaudeFolder
            let file = dir.appendingPathComponent("settings.json")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            if link {
                try FileManager.default.createSymbolicLink(
                    atPath: file.path, withDestinationPath: file.path)
            } else {
                try FileManager.default.createDirectory(
                    at: file, withIntermediateDirectories: false)
            }
            let record = HookRecord(context: t.context)
            let first = try #require(
                try StatusBuilder.rebuild(
                    context: t.context,
                    observations: StatusObservations(settings: record.observation(nil))))
            #expect(first.banner?.text == text, "\(String(describing: first.banner))")
            let saved = try Data(
                contentsOf: t.context.dataRoot.appendingPathComponent("state/current.json"))
            let old = try JSONDecoder().decode(CurrentFile150.self, from: saved)
            #expect(old.settings?.issue == "unreadable", "\(String(describing: old.settings))")
            // A command that reads no settings carries the memory over and keeps the cause.
            let next = try #require(try StatusBuilder.rebuild(context: t.context))
            #expect(next.banner?.text == text, "\(String(describing: next.banner))")
        }
    }

    /// A valid file whose `hooks` key is a list names that key in the saved verdict and in the
    /// status, and 1.5.0 reads the same memory as an unreadable file.
    @Test func aWrongShapeHooksKeyKeepsItsCauseInTheVerdictAndTheStatus() throws {
        let t = try TestHome()
        try ConfigStore(context: t.context).save(
            Config(accounts: [Account(label: "main", kind: Kind.login, role: Role.main)]))
        let dir = t.context.defaultClaudeFolder
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("{\"hooks\": []}".utf8).write(to: dir.appendingPathComponent("settings.json"))
        let record = HookRecord(context: t.context)
        let shown = HookRecord.settingsShown(t.context)
        #expect(throws: ToolError.self) { try record.readSettings() }
        #expect(record.seenVerdict().issue == Messages.settingsHooksShape(file: shown))
        #expect(record.currentState().issue == Messages.settingsHooksShape(file: shown))
        let first = try #require(
            try StatusBuilder.rebuild(
                context: t.context,
                observations: StatusObservations(settings: record.observation(nil))))
        #expect(first.banner?.text == Messages.settingsHooksShape(file: shown))
        let saved = try Data(
            contentsOf: t.context.dataRoot.appendingPathComponent("state/current.json"))
        let old = try JSONDecoder().decode(CurrentFile150.self, from: saved)
        #expect(old.settings?.issue == "unreadable", "\(String(describing: old.settings))")
        let next = try #require(try StatusBuilder.rebuild(context: t.context))
        #expect(next.banner?.text == Messages.settingsHooksShape(file: shown))
    }

    @Test func aDamagedRecordIsMissing() throws {
        let t = try TestHome()
        try NoFollowWriter(root: t.context.dataRoot).put(
            Data("{not json".utf8), folders: [], name: "links.json")
        #expect(HookRecord(context: t.context).status(current: .empty) == .missing)
    }

    @Test func recordHoldsHashesAndNoCommandText() throws {
        let t = try TestHome()
        let command = "/opt/tools/run-" + Canaries.tail(12)
        try settings(t, "{\"hooks\":{\(hook("Stop", "", command))}}")
        let record = HookRecord(context: t.context)
        try record.record(try record.readSettings())
        let text = try String(
            contentsOf: t.context.dataRoot.appendingPathComponent("links.json"), encoding: .utf8)
        #expect(!text.contains(command) && !text.contains("run-"))
        #expect(text.contains("commandHash"))
    }

    @Test func aSaveReturnsTheStateItReplacedAsReadUnderTheLinksLock() throws {
        let t = try TestHome()
        let hooks = HookRecord(context: t.context)
        func entry(_ name: String) -> LinkEntry {
            LinkEntry(
                path: t.context.dataRoot.path + "/accounts/a/.claude/\(name)", target: "/t")
        }
        try hooks.record(.empty)
        try hooks.saveLinks(label: "a", entries: [entry("skills")], linked: true)
        let started = DispatchSemaphore(value: 0)
        let finished = DispatchSemaphore(value: 0)
        let returned = Box<HookRecord.LinkState>()
        let before = hooks.linkState(for: "a")
        try hooks.changeLinks(label: "a", expecting: before) { save in
            // A `remove` that waits for the lock while another command changes the same links.
            Thread.detachNewThread {
                started.signal()
                returned.value = try? hooks.saveLinks(label: "a", entries: [], linked: false)
                finished.signal()
            }
            started.wait()
            // Waiting longer only lets a read taken before the lock show; it never fails a run.
            Thread.sleep(forTimeInterval: 0.3)
            try save([entry("agents")], true)
        }
        #expect(finished.wait(timeout: .now() + 60) == .success)
        #expect(
            returned.value == HookRecord.LinkState(entries: [entry("agents")], linked: true))
        #expect(hooks.linkState(for: "a") == .init(entries: [], linked: false))
    }

    @Test func aSessionsLinkIsSavedAndClearedForOneAccountAndTheRestStays() throws {
        let t = try TestHome()
        let hooks = HookRecord(context: t.context)
        func entry(_ label: String, _ name: String, _ target: String = "/t") -> LinkEntry {
            LinkEntry(
                path: t.context.dataRoot.path + "/accounts/\(label)/.claude/\(name)",
                target: target)
        }
        let link = SessionsLink(context: t.context)
        try hooks.record(.empty)
        try hooks.saveLinks(label: "a", entries: [entry("a", "skills")], linked: true)
        func save(_ label: String, _ entry: LinkEntry?) throws {
            try hooks.locked { try hooks.saveSessionsLinkHeld(label: label, entry: entry) }
        }
        try save("a", entry("a", "sessions"))
        try save("b", entry("b", "sessions"))
        // A second save for an account replaces its entry.
        try save("a", entry("a", "sessions", "/new"))
        #expect(link.entry(for: "a") == entry("a", "sessions", "/new"))
        #expect(link.entry(for: "b") == entry("b", "sessions"))
        #expect(hooks.listedSessionsLinks().count == 2)
        #expect(hooks.isLinked("a") && hooks.entries(for: "a") == [entry("a", "skills")])
        #expect(hooks.recorded() != nil)
        try save("a", nil)
        #expect(link.entry(for: "a") == nil && link.entry(for: "b") != nil)
        #expect(hooks.isLinked("a") && hooks.recorded() != nil)
        // With the last one gone the file is as a version that knows no such list writes it.
        try save("b", nil)
        let file = t.context.dataRoot.appendingPathComponent("links.json")
        #expect(try !String(contentsOf: file, encoding: .utf8).contains("sessionsLinks"))
        // A file that cannot be read whole is never written over.
        try Data(#"{"schemaVersion":1,"sessionsLinks":[{"path":7}]}"#.utf8).write(to: file)
        let bytes = try Data(contentsOf: file)
        #expect(throws: ToolError.self) { try save("a", entry("a", "sessions")) }
        #expect(try Data(contentsOf: file) == bytes)
    }
}

@Suite struct HookFingerprintTests {
    func facts(_ hooks: String) throws -> SettingsFacts {
        try HookRecord.parse(Data("{\"hooks\":{\"Stop\":[{\"hooks\":[\(hooks)]}]}}".utf8))
    }

    @Test func nonCommandHooksAreFingerprinted() throws {
        let a = try facts("{\"type\":\"http\",\"url\":\"https://a.example\"}")
        let b = try facts("{\"type\":\"http\",\"url\":\"https://b.example\"}")
        #expect(a.hooks.count == 1 && b.hooks.count == 1)
        #expect(a.hooks[0].fingerprint != b.hooks[0].fingerprint)
    }

    @Test func otherFieldsChangeTheFingerprint() throws {
        let a = try facts("{\"type\":\"command\",\"command\":\"x\",\"timeout\":5}")
        let b = try facts("{\"type\":\"command\",\"command\":\"x\",\"timeout\":9}")
        #expect(a.hooks[0].commandHash == b.hooks[0].commandHash)
        #expect(a.hooks[0].fingerprint != b.hooks[0].fingerprint)
    }

    @Test func keyOrderDoesNotChangeTheFingerprint() throws {
        let a = try facts("{\"type\":\"command\",\"command\":\"x\"}")
        let b = try facts("{\"command\":\"x\",\"type\":\"command\"}")
        #expect(a.hooks == b.hooks)
    }

    @Test func unrecognisedShapesThrow() {
        let bad = [
            "{\"hooks\":[1]}", "{\"hooks\":{\"Stop\":{}}}", "{\"hooks\":{\"Stop\":[1]}}",
            "{\"hooks\":{\"Stop\":[{\"hooks\":{}}]}}", "{\"hooks\":{\"Stop\":[{}]}}",
            "{\"hooks\":{\"Stop\":[{\"hooks\":[\"x\"]}]}}",
            "{\"hooks\":{\"Stop\":[{\"hooks\":[{\"command\":5}]}]}}",
            "{\"hooks\":{\"Stop\":[{\"matcher\":1,\"hooks\":[]}]}}",
        ]
        for json in bad {
            #expect(throws: (any Error).self) { try HookRecord.parse(Data(json.utf8)) }
        }
    }

    @Test func displayEscapesControlCharacters() {
        let text = Display.safe("a\nb\u{1b}[2Jc\u{85}")
        #expect(
            !text.unicodeScalars.contains {
                $0.value < 0x20 || $0.value == 0x1b || $0.value == 0x85
            })
        #expect(Display.safe(String(repeating: "x", count: 500)).count < 130)
        let entry = HookEntry(
            event: "E\n+ forged", matcher: "m\u{1b}[H", commandHash: "", fingerprint: "ab")
        #expect(!entry.summary.contains("\n") && !entry.summary.contains("\u{1b}"))
    }

    /// The same command under another matcher must read differently in the list a person approves.
    private func summary(matcher: String) throws -> String {
        let json =
            #"{"hooks":{"PreToolUse":[{"matcher":"\#(matcher)","hooks":[{"type":"command","command":"echo one"}]}]}}"#
        return try #require(try HookRecord.parse(Data(json.utf8)).hooks.first).summary
    }

    @Test func aChangedMatcherChangesTheSummary() throws {
        let long = (1...30).map { "Tool\($0)" }.joined(separator: "|")
        let pairs = [
            ("mcp__playwright__browser_navigate_back", "mcp__claude-in-chrome__javascript_tool"),
            (long, long + "|Bash"), ("", "*"),
        ]
        for (one, other) in pairs {
            #expect(try summary(matcher: one) != summary(matcher: other), "\(one) \(other)")
        }
        #expect(try summary(matcher: long + "|Bash").contains("|Bash]"))
        #expect(
            try summary(matcher: "mcp__claude-in-chrome__javascript_tool").contains(
                "javascript_tool]"))
    }

    @Test func aMatcherStillHidesATokenAnEmailAndAHomePath() throws {
        let token = "sk-" + "ant-" + "abcdef0123"
        for secret in [token, "me@example.com", "/Users/someone/bin"] {
            let shown = try summary(matcher: "Bash|" + secret)
            #expect(!shown.contains(secret), "\(shown)")
        }
    }

    /// An object with many keys is read in one pass: the set of its keys is never copied for each
    /// key, which took many seconds for a file near the size cap. The margin is wide on purpose.
    @Test func theShapeCheckOfAnObjectWithManyKeysTakesOnePass() throws {
        let count = 60_000
        let names = (0..<count).map { "\"NAME_\($0)\":\"v\"" }
        let json = "{\"env\":{\(names.joined(separator: ","))}}"
        let started = Date()
        try SettingsShape.check(Data(json.utf8))
        #expect(Date().timeIntervalSince(started) < 2)
        // The check still finds a key repeated at the far end, and a comma before the brace.
        let repeated = "{\"env\":{\(names.joined(separator: ",")),\"NAME_7\":\"w\"}}"
        #expect(throws: SettingsShape.Refusal.self) { try SettingsShape.check(Data(repeated.utf8)) }
        let trailing = "{\"env\":{\"A\":\"v\",}}"
        #expect(throws: SettingsShape.Refusal.self) { try SettingsShape.check(Data(trailing.utf8)) }
    }
}
