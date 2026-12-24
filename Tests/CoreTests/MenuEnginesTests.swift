import Foundation
import Testing

@testable import Core

/// The menu by engine: one section per engine, the Expiring soon lines, an unreadable engine's
/// reason and fix, and each section's reading age under a moving clock. Made-up accounts only.
@Suite(.localZone("America/Los_Angeles")) struct MenuEnginesTests {
    static let written = date("2026-11-09T21:11:00Z")
    static let now = written.addingTimeInterval(120)

    static func date(_ text: String) -> Date {
        ISO8601DateFormatter().date(from: text) ?? .distantPast
    }
    static func stamp(_ date: Date) -> String { ISO8601DateFormatter().string(from: date) }

    /// `"name": "<date>", ` for a date, or nothing, so a row can leave the field out.
    static func dated(_ name: String, _ date: Date?) -> String {
        date.map { #""\#(name)": "\#(stamp($0))", "# } ?? ""
    }

    /// A Claude row with this weekly use, its reset this many seconds after `now`, and the age the
    /// status stored. A nil reset leaves it out and a nil age writes null.
    static func claude(
        _ label: String, used: Double = 41, resetsIn: TimeInterval? = 3 * 86_400,
        age: Int? = 60, state: String = "ok", fields: String = ""
    ) -> String {
        let reset = dated("resetsAt", resetsIn.map { now.addingTimeInterval($0) })
        let stored = age.map { String($0) } ?? "null"
        return """
            { "label": "\(label)", "email": "\(label)@example.com", "role": "pool", "kind": "token",
              "state": "\(state)", \(fields)
              "weekly": { "usedPercent": \(used), \(reset)"source": "probe" },
              "readingsAge": \(stored), "inUse": { "count": 0, "sessions": [] } }
            """
    }

    /// A Codex row as `status` writes it: both windows read `readBefore` seconds before the file
    /// was written, the weekly one at this use, resetting this many seconds after `now`. A nil
    /// reset or read time leaves it out.
    static func codex(
        _ label: String, used: Double = 34, resetsIn: TimeInterval? = 3 * 86_400,
        readBefore: TimeInterval? = 600, allowed: String = "true", unavailable: String = "null",
        limited: String? = nil
    ) -> String {
        let limit = limited.map { #""limited": \#($0), "# } ?? ""
        let read = dated("readAt", readBefore.map { written.addingTimeInterval(-$0) })
        let reset = dated("resetsAt", resetsIn.map { now.addingTimeInterval($0) })
        return """
            { "label": "\(label)", "kind": "login", "signIn": "ok", \(limit)
              "windows": [
                { "name": "five_hour", "usedPercent": 12.0, "resetsAt": "\(stamp(now.addingTimeInterval(3_600)))", \(read)"source": "app_server" },
                { "name": "seven_day", "usedPercent": \(used), \(reset)\(read)"source": "app_server" } ],
              "allowed": \(allowed), "plan": null, "vendorVersion": "0.177.4", "unavailable": \(unavailable) }
            """
    }

    static func unavailable(_ code: String, _ command: String) -> String {
        #"{ "code": "\#(code)", "command": "\#(command)" }"#
    }

    /// A status of these Claude rows and these Codex rows, or this raw `engines` value.
    static func status(_ claude: [String], codex: [String]? = nil, engines: String? = nil) -> String
    {
        var others = ""
        if let codex {
            others =
                #", "engines": { "codex": { "accounts": [ "# + codex.joined(separator: ", ")
                + #" ] } }, "tasks": {}"#
        } else if let engines {
            others = #", "engines": "# + engines
        }
        return """
            { "schemaVersion": 1, "generatedAt": "\(stamp(written))", "banner": null,
              "settings": { "showFable": false },
              "next": { "all": { "label": "a", "reason": "r" }, "fable": { "label": null, "reason": "r" } },
              "accounts": [ \(claude.joined(separator: ", ")) ]\(others) }
            """
    }

    static func screen(_ text: String, now: Date = now, minutes: Int = 60) -> AccountsScreen? {
        let inputs = MenuInputs(
            configExists: true, configAccounts: 1, cliFound: true, cliTried: [],
            status: StatusSnapshot.parse(Data(text.utf8)), now: now, backgroundMinutes: minutes)
        guard case .accounts(let a) = MenuBuilder.screen(inputs) else { return nil }
        return a
    }

    static func section(_ a: AccountsScreen?, _ engine: String) -> EngineSectionModel? {
        a?.sections.first { $0.engine == engine }
    }

    /// The processor time `body` takes on the calling thread, which time spent waiting for a
    /// processor leaves out.
    static func threadSeconds(_ body: () -> Void) -> Double {
        let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        body()
        return Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start) / 1e9
    }

    /// The account each line names, the text before its colon.
    static func named(_ lines: [String]) -> [String] {
        lines.map { String($0.prefix { $0 != ":" }) }
    }

    // MARK: sections

    @Test func oneSectionPerEngineEachWithItsAccountsMetersAndReadingAge() throws {
        let a = try #require(
            Self.screen(Self.status([Self.claude("main")], codex: [Self.codex("cx")])))
        #expect(a.sections.map(\.engine) == [Engine.claude, Engine.codex])
        #expect(a.sections.map(\.title) == ["Claude", "Codex"])
        #expect(a.sections[0].rows == a.rows)
        let row = try #require(a.sections[1].rows.first)
        #expect(row.label == "cx" && row.email == nil && row.roleBadge.isEmpty && !row.isMain)
        guard case .meters(let m) = row.body else {
            Issue.record("no meters")
            return
        }
        #expect(m.ordered.map(\.name) == ["5 hours", "Weekly"])
        #expect(m.all.valueText == "34% used" && m.fiveHour?.valueText == "12% used")
        #expect(m.fable == nil)
        #expect(m.resetText?.hasPrefix("5 hours resets ") == true)
        #expect(m.resetText?.contains(" \u{00B7} Weekly resets ") == true)
        // Claude: 60 seconds stored plus the file's 120; Codex: read 600 seconds before the file.
        #expect(a.sections.map(\.ageText) == ["Read 3 min ago", "Read 12 min ago"])
        #expect(!row.dimmed && row.notes.isEmpty)
    }

    @Test func aClaudeOnlySetupLooksAsItAlwaysDid() throws {
        // `soon` resets within a day with room left, yet a menu of Claude alone names nothing.
        let rows = [
            Self.claude("main", age: 9_000), Self.claude("soon", used: 47, resetsIn: 5 * 3_600),
        ]
        let plain = try #require(Self.screen(Self.status(rows)))
        #expect(plain.sections.isEmpty && plain.expiring.isEmpty && plain.next != nil)
        // Only the fields that existed before carry anything, so the panel draws its old path.
        let before = AccountsScreen(
            updatedText: plain.updatedText, next: plain.next, banner: plain.banner,
            rows: plain.rows, notice: plain.notice, setup: plain.setup)
        #expect(before == plain)
        // An empty, malformed or unknown engines object reads as Claude alone.
        let alone = [
            "{}", "5", #"{ "codex": { "accounts": [] } }"#, #"{ "codex": { "accounts": 7 } }"#,
            #"{ "grok": { "accounts": [ { "label": "g" } ] } }"#,
            #"{ "claude": { "accounts": [ { "label": "c" } ] } }"#,
        ]
        for engines in alone {
            #expect(Self.screen(Self.status(rows, engines: engines)) == plain, "\(engines)")
        }
    }

    @Test func aCodexReadingWithOrdinaryUseClosedKeepsItsMetersAndShowsTheLimit() throws {
        let a = try #require(
            Self.screen(
                Self.status([Self.claude("main")], codex: [Self.codex("cx", allowed: "false")])))
        let row = try #require(Self.section(a, Engine.codex)?.rows.first)
        let limit = RowNote(text: "Limited: the vendor says ordinary use is closed.", style: .limit)
        #expect(row.notes == [limit])
        guard case .meters = row.body else {
            Issue.record("the limited row lost its meters")
            return
        }
    }

    @Test func aCodexOnlySetupShowsItsSectionAndNoNextLaunch() throws {
        let a = try #require(Self.screen(Self.status([], codex: [Self.codex("cx")])))
        #expect(a.rows.isEmpty && a.next == nil)
        #expect(a.sections.map(\.engine) == [Engine.codex])
    }

    @Test func aSectionsAgeIsItsOldestReadingBehindAMeter() throws {
        let error = #""error": { "code": "login_rejected", "text": "Login rejected." },"#
        let rows = [
            Self.claude("fresh", age: 60), Self.claude("older", age: 1_800),
            Self.claude("broken", age: 90_000, state: "error", fields: error),
        ]
        let unread = Self.codex(
            "cx", unavailable: Self.unavailable("no_reading", "agent-balancer refresh"))
        let a = try #require(Self.screen(Self.status(rows, codex: [unread])))
        // 1800 stored plus 120: the error row draws no meter, so its old reading does not count.
        #expect(Self.section(a, Engine.claude)?.ageText == "Read 32 min ago")
        // The one Codex row cannot be read, so its section names no age.
        #expect(Self.section(a, Engine.codex)?.ageText == nil)
    }

    @Test func aMalformedEngineRowLeavesTheRestOfTheStatus() throws {
        let rows = [
            #"{ "windows": [] }"#, #"{ "label": 5 }"#,
            #"{ "label": "odd", "windows": 7, "allowed": "yes", "unavailable": 3 }"#,
            Self.codex("over", used: 140), Self.codex("cx"),
        ]
        let a = try #require(Self.screen(Self.status([Self.claude("main")], codex: rows)))
        let shown = try #require(Self.section(a, Engine.codex)?.rows)
        #expect(shown.map(\.label) == ["odd", "over", "cx"])
        // A field of the wrong type and a percent past 100 read as missing.
        #expect(shown[0].body == .note("Reading accounts"))
        #expect(shown[1].body == .note("Reading accounts"))
        guard case .meters = shown[2].body else {
            Issue.record("the good row lost its meters")
            return
        }
        // A malformed entry of a third engine leaves the good Codex entry, with Claude and alone.
        let good = Self.codex("cx")
        for bad in ["{}", "null", #"{ "accounts": 7 }"#] {
            let engines = #"{ "antigravity": \#(bad), "codex": { "accounts": [ \#(good) ] } }"#
            let mixed = try #require(
                Self.screen(Self.status([Self.claude("main")], engines: engines)), "\(bad)")
            #expect(mixed.sections.map(\.engine) == [Engine.claude, Engine.codex], "\(bad)")
            #expect(Self.section(mixed, Engine.codex)?.rows.map(\.label) == ["cx"], "\(bad)")
            let alone = try #require(Self.screen(Self.status([], engines: engines)), "\(bad)")
            #expect(alone.sections.map(\.engine) == [Engine.codex], "\(bad)")
        }
    }

    // MARK: Expiring soon

    @Test func aLimitedCodexAccountIsNotNamedAsExpiringAndItsRowSaysLimited() throws {
        let soon = 5 * 3_600.0
        let until = Self.now.addingTimeInterval(2 * 3_600)
        let limited = #"{ "window": "fiveHour", "resetsAt": "\#(Self.stamp(until))" }"#
        let row = Self.codex("cx", used: 60, resetsIn: soon, limited: limited)
        let a = try #require(Self.screen(Self.status([Self.claude("main")], codex: [row])))
        #expect(a.expiring.isEmpty)
        let shown = try #require(Self.section(a, Engine.codex)?.rows.first)
        let words = "Limited until " + MenuFormat.when(until, now: Self.now) + "."
        #expect(shown.notes == [RowNote(text: words, style: .limit)])
        guard case .meters = shown.body else {
            Issue.record("the limited row lost its meters")
            return
        }
        // Without a reset time the note has no time, and a value that is not an object is ignored.
        let open = Self.codex("cx", used: 60, resetsIn: soon, limited: #"{ "window": "sevenDay" }"#)
        let b = try #require(Self.screen(Self.status([Self.claude("main")], codex: [open])))
        #expect(Self.section(b, Engine.codex)?.rows.first?.notes.map(\.text) == ["Limited."])
        // A limit whose reset has passed since the file was written is over.
        let over =
            #"{ "window": "fiveHour", "resetsAt": "\#(Self.stamp(Self.now.addingTimeInterval(-60)))" }"#
        let past = Self.codex("cx", used: 60, resetsIn: soon, limited: over)
        let d = try #require(Self.screen(Self.status([Self.claude("main")], codex: [past])))
        #expect(Self.named(d.expiring) == ["Codex cx"])
        #expect(Self.section(d, Engine.codex)?.rows.first?.notes.isEmpty == true)
        for bad in ["7", #""x""#, "[]", #"{ "window": 3 }"#] {
            let odd = Self.codex("cx", used: 60, resetsIn: soon, limited: bad)
            let c = try #require(Self.screen(Self.status([Self.claude("main")], codex: [odd])))
            #expect(Self.named(c.expiring) == ["Codex cx"], "\(bad)")
        }
    }

    @Test func theRowOfAnEndedCodexAccountSaysSoAndNamesNoRefresh() throws {
        let ended = Self.unavailable("account_ended", "agent-balancer config set cx ends none")
        let a = try #require(
            Self.screen(
                Self.status([Self.claude("main")], codex: [Self.codex("cx", unavailable: ended)])))
        let row = try #require(Self.section(a, Engine.codex)?.rows.first)
        guard case .error(let error) = row.body else {
            Issue.record("no error body")
            return
        }
        #expect(error.title == "Account ended")
        #expect(error.text == "The end date of this account has passed.")
        #expect(error.steps.steps.isEmpty && error.steps.command == nil)
    }

    @Test func expiringSoonNamesAtMostTwoAccountsSoonestResetFirstInTheirOwnTerms() throws {
        let claude = [
            Self.claude("pool-a", used: 50, resetsIn: 10 * 3_600),
            Self.claude("pool-b", used: 30, resetsIn: 20 * 3_600),
        ]
        let codex = [Self.codex("work", used: 40, resetsIn: 5 * 3_600)]
        let a = try #require(Self.screen(Self.status(claude, codex: codex)))
        #expect(
            a.expiring == [
                "Codex work: 60% of this week resets in 5 h",
                "Claude pool-a: 50% of this week resets in 10 h",
            ])
    }

    /// Each bound, one step before and one past: a reset after now and within 24 hours, and at
    /// least 20 percent left. A weekly window with no reset is never named. A Claude row and a
    /// Codex row follow the same rule.
    @Test func theExpiringSoonBoundsHoldForEachEngine() throws {
        let day = 86_400.0
        let cases: [(used: Double, resetsIn: TimeInterval?, named: Bool)] = [
            (50, day - 1, true), (50, day, true), (50, day + 1, false),
            (50, 1, true), (50, 0, false), (50, -1, false),
            (79.9, 3_600, true), (80, 3_600, true), (80.1, 3_600, false),
            (50, nil, false),
        ]
        for c in cases {
            let claude = try #require(
                Self.screen(
                    Self.status(
                        [Self.claude("pool-a", used: c.used, resetsIn: c.resetsIn)],
                        codex: [Self.codex("cx", resetsIn: 3 * day)])))
            #expect(claude.expiring.count == (c.named ? 1 : 0), "Claude \(c)")
            let codex = try #require(
                Self.screen(
                    Self.status(
                        [Self.claude("pool-a", resetsIn: 3 * day)],
                        codex: [Self.codex("cx", used: c.used, resetsIn: c.resetsIn)])))
            #expect(codex.expiring.count == (c.named ? 1 : 0), "Codex \(c)")
        }
    }

    /// Only an account the menu shows as usable is named: no error, limit, stale reading or
    /// unreadable reason. The stale bound is two refresh intervals, 7200 seconds here.
    @Test func expiringSoonLeavesOutAnAccountTheMenuDoesNotShowAsUsable() throws {
        let soon = 5 * 3_600.0
        let error = #""error": { "code": "login_rejected", "text": "Login rejected." },"#
        let stale = #""warnings": [ { "code": "stale", "text": "Reading is old." } ],"#
        let claudeOut = [
            Self.claude("x", resetsIn: soon, state: "limited"),
            Self.claude("x", resetsIn: soon, state: "error", fields: error),
            Self.claude("x", resetsIn: soon, state: "ended"),
            Self.claude("x", resetsIn: soon, fields: stale),
            // 7081 stored plus the file's 120 is one second past the bound.
            Self.claude("x", resetsIn: soon, age: 7_081),
        ]
        for row in claudeOut {
            let a = try #require(Self.screen(Self.status([row], codex: [Self.codex("cx")])))
            #expect(a.expiring.isEmpty, "\(row)")
        }
        let claudeIn = try #require(
            Self.screen(
                Self.status(
                    [Self.claude("x", resetsIn: soon, age: 7_080)], codex: [Self.codex("cx")])))
        #expect(Self.named(claudeIn.expiring) == ["Claude x"])
        let codexOut = [
            Self.codex("cx", resetsIn: soon, allowed: "false"),
            Self.codex(
                "cx", resetsIn: soon,
                unavailable: Self.unavailable("version_untested", "agent-balancer doctor")),
            // A Codex row's bound is the pick's 75 minutes: 4381 plus the file's 120 is one second past.
            Self.codex("cx", resetsIn: soon, readBefore: 4_381),
        ]
        for row in codexOut {
            let a = try #require(Self.screen(Self.status([Self.claude("main")], codex: [row])))
            #expect(a.expiring.isEmpty, "\(row)")
        }
        let codexIn = try #require(
            Self.screen(
                Self.status(
                    [Self.claude("main")],
                    codex: [Self.codex("cx", resetsIn: soon, readBefore: 4_380)]
                )))
        #expect(Self.named(codexIn.expiring) == ["Codex cx"])
    }

    /// A reading of unknown age may be stale, so its account is never named: a Codex row whose
    /// windows carry no read time and a Claude row with no stored age. Dated, both are named.
    @Test func expiringSoonLeavesOutAnAccountOfUnknownAge() throws {
        let soon = 5 * 3_600.0
        let codexUndated = try #require(
            Self.screen(
                Self.status(
                    [Self.claude("main")],
                    codex: [Self.codex("cx", resetsIn: soon, readBefore: nil)])))
        #expect(codexUndated.expiring.isEmpty)
        let claudeUndated = try #require(
            Self.screen(
                Self.status([Self.claude("x", resetsIn: soon, age: nil)], codex: [Self.codex("cx")])
            ))
        #expect(claudeUndated.expiring.isEmpty)
        let known = try #require(
            Self.screen(
                Self.status(
                    [Self.claude("x", resetsIn: soon)], codex: [Self.codex("cx", resetsIn: soon)])))
        #expect(Self.named(known.expiring) == ["Claude x", "Codex cx"])
    }

    /// Changing any account's percent while it keeps 20 percent left never changes which accounts
    /// are named or their order, and each line carries its own account's percent alone: no sum,
    /// average or comparison of percentages, across engines or within one.
    @Test func expiringSoonNeverSumsAveragesOrComparesPercentages() throws {
        let uses: [Double] = [0, 12.5, 33.3, 50, 79.9, 80]
        var orders: Set<[String]> = []
        for useA in uses {
            for useB in uses {
                for useCodex in uses {
                    // Codex resets first; the two Claude accounts tie on a later reset.
                    let text = Self.status(
                        [
                            Self.claude("pool-a", used: useA, resetsIn: 9 * 3_600),
                            Self.claude("pool-b", used: useB, resetsIn: 9 * 3_600),
                        ],
                        codex: [Self.codex("cx", used: useCodex, resetsIn: 2 * 3_600)])
                    let lines = try #require(Self.screen(text)).expiring
                    orders.insert(Self.named(lines))
                    let codexLeft = MenuFormat.percent(100 - useCodex)
                    let claudeLeft = MenuFormat.percent(100 - useA)
                    #expect(
                        lines == [
                            "Codex cx: \(codexLeft) of this week resets in 2 h",
                            "Claude pool-a: \(claudeLeft) of this week resets in 9 h",
                        ], "\(useA) \(useB) \(useCodex)")
                    for line in lines { #expect(line.filter { $0 == "%" }.count == 1, "\(line)") }
                }
            }
        }
        #expect(orders == [["Codex cx", "Claude pool-a"]])
    }

    @Test func aTieOnTheResetGoesByMenuOrderWhateverThePercents() throws {
        for (claudeUse, codexUse) in [(10.0, 70.0), (70.0, 10.0), (50.0, 50.0)] {
            let a = try #require(
                Self.screen(
                    Self.status(
                        [Self.claude("pool-a", used: claudeUse, resetsIn: 4 * 3_600)],
                        codex: [Self.codex("cx", used: codexUse, resetsIn: 4 * 3_600)])))
            #expect(
                Self.named(a.expiring) == ["Claude pool-a", "Codex cx"], "\(claudeUse) \(codexUse)")
        }
    }

    @Test func theTimeLeftReadsInMinutesUnderAnHourThenInWholeHours() {
        let cases: [(Double, String)] = [
            (-5, "1 min"), (0, "1 min"), (89, "1 min"), (90, "2 min"), (3_569, "59 min"),
            (3_570, "1 h"), (5_399, "1 h"), (5_400, "2 h"), (86_400, "24 h"),
            (1e300, "277777778 h"),
        ]
        for (seconds, shown) in cases {
            #expect(MenuFormat.span(seconds: seconds) == shown, "\(seconds)")
        }
    }

    // MARK: an engine that cannot be read

    @Test func anUnreadableEngineShowsItsReasonAndTheCommandThatFixesIt() throws {
        let follow = "Run the command below and follow what it says."
        let cases = [
            (
                "no_reading", "agent-balancer refresh", "No reading",
                "Not read yet, or the last read failed.", "Run the command below to see why."
            ),
            (
                "signed_out", "codex login", "Signed out", "Codex is signed out.",
                "Run the command below and sign in."
            ),
            (
                "version_untested", "agent-balancer doctor", "Version untested",
                "This Codex version is outside the tested versions.", follow
            ),
            (
                "unknown", "agent-balancer doctor", "Sign-in unknown",
                "The last read could not tell the sign-in.", follow
            ),
        ]
        for (code, command, title, text, step) in cases {
            let row = Self.codex("cx", unavailable: Self.unavailable(code, command))
            let a = try #require(Self.screen(Self.status([Self.claude("main")], codex: [row])))
            let shown = try #require(Self.section(a, Engine.codex)?.rows.first)
            let steps = StepsModel(
                steps: ["Open Terminal.", step, "Choose Refresh now."], command: command)
            #expect(
                shown.body == .error(ErrorModel(title: title, text: text, steps: steps)), "\(code)")
        }
    }

    /// A command the menu does not show leaves the reason with no command, and a code it does not
    /// know shows as a title through the display-safe pass.
    @Test func aCommandTheMenuDoesNotShowLeavesTheReasonAlone() throws {
        let refused = [
            "agent-balancer login", "agent-balancer uninstall", "codex login --with-api-key",
            "agent-balancer refresh && agent-balancer uninstall", "",
        ]
        for command in refused {
            let row = Self.codex("cx", unavailable: Self.unavailable("signed_out", command))
            let a = try #require(Self.screen(Self.status([Self.claude("main")], codex: [row])))
            let steps = StepsModel(steps: ["Choose Refresh now."], command: nil)
            #expect(
                Self.section(a, Engine.codex)?.rows.first?.body
                    == .error(
                        ErrorModel(title: "Signed out", text: "Codex is signed out.", steps: steps)),
                "\(command)")
        }
        let long = "vendor_changed_" + String(repeating: "x", count: 200)
        let odd = Self.codex("cx", unavailable: Self.unavailable(long, "agent-balancer doctor"))
        let a = try #require(Self.screen(Self.status([Self.claude("main")], codex: [odd])))
        guard case .error(let e) = Self.section(a, Engine.codex)?.rows.first?.body else {
            Issue.record("no reason shown")
            return
        }
        // The display-safe pass keeps 64 characters of the code and marks the cut.
        #expect(e.title == "Vendor changed " + String(repeating: "x", count: 49) + "...")
        #expect(e.steps.command == "agent-balancer doctor")
    }

    /// A provider whose sign-in check gives one fixed answer.
    struct FixedHealth: Provider {
        let answer: SignInHealth
        var spec: EngineSpec { EngineTable.codex }
        func readCommand(for account: Account) -> ChildCommand? { nil }
        func parse(_ output: RunOutput, for account: Account, now: Date) -> ReadOutcome {
            .unavailable(.timeout)
        }
        func health(from outcome: ReadOutcome) -> SignInHealth { answer }
        func recipe(for account: Account, caller: CallerSettings?) throws -> LaunchRecipe {
            throw ToolError("no launch")
        }
    }

    /// Every command `status` names for an unreadable account of another engine is one the menu
    /// shows, and one that runs: `login` takes a label and refuses an account of another engine,
    /// so a signed-out row names the vendor's own sign-in, or `agent-balancer login <label>` for a
    /// Codex folder account.
    @Test func everyFixTheStatusNamesForCodexIsOneTheMenuShows() throws {
        var account = Account(label: "cx", kind: Kind.login, role: Role.pool)
        account.engine = Engine.codex
        let week = WindowReading(
            usedPercent: 34, resetsAt: Self.written.addingTimeInterval(3 * 86_400),
            readAt: Self.written)
        var tested = Reading(
            source: ReadingSource.appServer, readAt: Self.written,
            windows: [WindowName.sevenDay: week])
        tested.engine = Engine.codex
        tested.vendorVersion = "0.177.4"
        var untested = tested
        untested.vendorVersion = "0.176.0"
        let codex = EngineTable.codex
        let rows = [
            EngineStatus.row(account, reading: nil, spec: codex, provider: CodexProvider()),
            EngineStatus.row(account, reading: untested, spec: codex, provider: CodexProvider()),
            EngineStatus.row(
                account, reading: tested, spec: codex, provider: FixedHealth(answer: .signedOut)),
            EngineStatus.row(
                account, reading: tested, spec: codex, provider: FixedHealth(answer: .unknown)),
        ]
        #expect(
            rows.compactMap(\.unavailable?.code) == [
                "no_reading", "version_untested", "signed_out", "unknown",
            ])
        for row in rows {
            let json = String(decoding: try StatusDocument.encoder().encode(row), as: UTF8.self)
            let a = try #require(Self.screen(Self.status([Self.claude("main")], codex: [json])))
            guard case .error(let e) = Self.section(a, Engine.codex)?.rows.first?.body else {
                Issue.record("no reason for \(row.unavailable?.code ?? "none")")
                continue
            }
            #expect(e.steps.command == row.unavailable?.command)
            #expect(e.steps.command != nil)
        }
        // A Codex folder account signs in through this tool's own login, with its label.
        var folder = account
        folder.kind = Kind.folder
        let own = EngineStatus.row(
            folder, reading: tested, spec: codex, provider: FixedHealth(answer: .signedOut))
        #expect(own.unavailable?.command == "agent-balancer login cx")
        let ownJSON = String(decoding: try StatusDocument.encoder().encode(own), as: UTF8.self)
        let b = try #require(Self.screen(Self.status([Self.claude("main")], codex: [ownJSON])))
        let ownRow = try #require(Self.section(b, Engine.codex)?.rows.first)
        #expect(
            ownRow.body
                == .error(
                    ErrorModel(
                        title: "Signed out", text: "Codex is signed out.",
                        steps: StepsModel(
                            steps: [
                                "Open Terminal.", "Run the command below and sign in.",
                                "Choose Refresh now.",
                            ], command: "agent-balancer login cx"))))
        // Antigravity, with the window a recorded reply will give it, signs in with its own
        // program, and its own refresh button reads it again.
        let antigravity = AntigravityReaderTests.windowed
        var agyAccount = account
        agyAccount.engine = Engine.antigravity
        let signedOut = EngineStatus.row(
            agyAccount, reading: tested, spec: antigravity,
            provider: FixedHealth(answer: .signedOut))
        #expect(signedOut.unavailable?.command == "agy login")
        let json = String(decoding: try StatusDocument.encoder().encode(signedOut), as: UTF8.self)
        let engines = #"{ "antigravity": { "accounts": [ \#(json) ] } }"#
        let a = try #require(Self.screen(Self.status([Self.claude("main")], engines: engines)))
        let section = try #require(Self.section(a, Engine.antigravity))
        #expect(section.refreshesOnClick)
        let steps = StepsModel(
            steps: [
                "Open Terminal.", "Run the command below and sign in.",
                "Choose the refresh button beside Antigravity.",
            ], command: "agy login")
        #expect(
            section.rows.first?.body
                == .error(
                    ErrorModel(
                        title: "Signed out", text: "Antigravity is signed out.", steps: steps)))
        // Never read: the command that reads it is the one only a person runs.
        let unread = EngineStatus.row(
            agyAccount, reading: nil, spec: antigravity, provider: AntigravityProvider())
        #expect(unread.unavailable?.command == "agent-balancer refresh --engine antigravity")
        // With the table's entry, no window yet, every row waits, with doctor, and no step leads
        // to the refresh, which refuses until then.
        for stored in [nil, tested] as [Reading?] {
            let waiting = EngineStatus.row(
                agyAccount, reading: stored, spec: EngineTable.antigravity,
                provider: FixedHealth(answer: .signedOut))
            #expect(
                waiting.unavailable
                    == EngineUnavailable(
                        code: "no_tested_version", command: "agent-balancer doctor"))
            let row = String(decoding: try StatusDocument.encoder().encode(waiting), as: UTF8.self)
            let shown = try #require(
                Self.screen(
                    Self.status(
                        [Self.claude("main")],
                        engines: #"{ "antigravity": { "accounts": [ \#(row) ] } }"#)))
            #expect(
                Self.section(shown, Engine.antigravity)?.rows.first?.body
                    == .error(
                        ErrorModel(
                            title: "Not tested yet",
                            text: "Antigravity waits for a tested version of its program.",
                            steps: StepsModel(
                                steps: [
                                    "Open Terminal.",
                                    "Run the command below and follow what it says.",
                                ], command: "agent-balancer doctor"))))
        }
        // An engine the table does not name gets doctor, which runs and says what it can.
        let other = EngineStatus.row(
            agyAccount, reading: tested, spec: FakeEngine.spec("fakea"),
            provider: FixedHealth(answer: .signedOut))
        #expect(other.unavailable?.command == "agent-balancer doctor")
    }

    /// The Antigravity section: its own refresh button, rows that name the model group their
    /// meters show, and a named group the reading lacks shown with the command that judges the
    /// most used group again.
    @Test func theAntigravitySectionNamesItsGroupAndItsOwnRefresh() throws {
        var account = Account(label: "ag", kind: Kind.login, role: Role.pool)
        account.engine = Engine.antigravity
        account.freePersonal = true
        func window(_ used: Double) -> WindowReading {
            WindowReading(
                usedPercent: used, resetsAt: Self.written.addingTimeInterval(3 * 86_400),
                readAt: Self.written)
        }
        var reading = Reading(source: ReadingSource.usageCommand, readAt: Self.written)
        reading.engine = Engine.antigravity
        reading.vendorVersion = "1.5.22"
        reading.groups = [
            "Gemini models": [WindowName.fiveHour: window(12), WindowName.sevenDay: window(34)]
        ]
        func shown(_ group: String?) throws -> EngineSectionModel {
            account.modelGroup = group
            let row = EngineStatus.row(
                account, reading: reading, spec: AntigravityReaderTests.windowed,
                provider: AntigravityProvider())
            let json = String(decoding: try StatusDocument.encoder().encode(row), as: UTF8.self)
            let engines = #"{ "antigravity": { "accounts": [ \#(json) ] } }"#
            let a = try #require(Self.screen(Self.status([Self.claude("main")], engines: engines)))
            return try #require(Self.section(a, Engine.antigravity))
        }
        let read = try shown(nil)
        #expect(read.refreshesOnClick && read.title == "Antigravity")
        #expect(read.ageText != nil)
        guard case .meters = read.rows.first?.body else {
            Issue.record("no meters")
            return
        }
        #expect(read.rows.first?.notes.map(\.text) == ["Model group: Gemini models."])
        let missing = try shown("Gemini Ultra").rows.first
        #expect(
            missing?.body
                == .error(
                    ErrorModel(
                        title: "Model group missing",
                        text: "The model group named for this account is not in its last reading.",
                        steps: StepsModel(
                            steps: [
                                "Open Terminal.",
                                "Run the command below to judge the most used group.",
                                "Choose the refresh button beside Antigravity.",
                            ], command: "agent-balancer config set ag model-group none"))))
        // Claude's and Codex's sections keep the menu's own Refresh now.
        #expect(!MenuBuilder.refreshesOnClick(Engine.codex))
        #expect(!MenuBuilder.refreshesOnClick(Engine.claude))
    }

    /// Another label's login, or a login with more after the label, is not shown on a row.
    @Test func onlyTheRowsOwnLabelsLoginIsShown() throws {
        for (command, shown) in [
            ("agent-balancer login cx", true), ("agent-balancer login other", false),
            ("agent-balancer login cx --browser", false), ("agent-balancer login", false),
            ("agent-balancer login cx; agent-balancer uninstall", false),
            ("agent-balancer config set cx model-group none", true),
            ("agent-balancer config set other model-group none", false),
            ("agent-balancer config set cx model-group Gemini", false),
            ("agent-balancer config set cx email none", false),
        ] {
            let u = try JSONDecoder().decode(
                SnapshotUnavailable.self,
                from: Data(#"{ "code": "signed_out", "command": "\#(command)" }"#.utf8))
            #expect((MenuBuilder.fixCommand(u, label: "cx") != nil) == shown, "\(command)")
        }
        // A label the status file could hold but no account may have shows no command.
        let bad = try JSONDecoder().decode(
            SnapshotUnavailable.self,
            from: Data(#"{ "code": "signed_out", "command": "agent-balancer login ../x" }"#.utf8))
        #expect(MenuBuilder.fixCommand(bad, label: "../x") == nil)
    }

    // MARK: reading age under a moving clock

    /// Each section's age follows the clock forward, and a clock set back before the file was
    /// written leaves the age the file gave, never a younger or negative one.
    @Test func eachSectionsReadingAgeFollowsTheClockForwardAndBack() throws {
        let text = Self.status(
            [Self.claude("main", age: 60)], codex: [Self.codex("cx", readBefore: 600)])
        func ages(_ now: Date) throws -> [String?] {
            try #require(Self.screen(text, now: now)).sections.map(\.ageText)
        }
        #expect(try ages(Self.now) == ["Read 3 min ago", "Read 12 min ago"])
        // Three hours on, both readings are past the stale bound and their rows dim.
        let later = Self.now.addingTimeInterval(3 * 3_600)
        #expect(try ages(later) == ["Read 3 h ago", "Read 3 h ago"])
        let forward = try #require(Self.screen(text, now: later))
        #expect(forward.sections.allSatisfy { $0.rows.allSatisfy(\.dimmed) })
        #expect(forward.sections[1].rows[0].notes.map(\.text) == ["Last read 3 h ago."])
        // An hour before the file was written: the stored ages stand.
        let earlier = Self.written.addingTimeInterval(-3_600)
        #expect(try ages(earlier) == ["Read just now", "Read 10 min ago"])
        let back = try #require(Self.screen(text, now: earlier))
        #expect(back.sections.allSatisfy { $0.rows.allSatisfy { !$0.dimmed } })
        #expect(try ages(Self.now) == ["Read 3 min ago", "Read 12 min ago"])
    }

    /// A row of another engine goes stale at the age a pick refuses it, not at twice the refresh
    /// interval: 75 minutes with the defaults, and the status's own `maxReadingAgeMinutes` moves
    /// it. A Claude row keeps its own bound of 120 minutes.
    @Test func aRowOfAnotherEngineGoesStaleWhereAPickRefusesIt() throws {
        func dimmed(_ text: String) throws -> [Bool] {
            try #require(Self.screen(text, now: Self.written)).sections.flatMap(\.rows).map(
                \.dimmed)
        }
        func status(_ readBefore: TimeInterval, settings: String? = nil) -> String {
            let text = Self.status(
                [Self.claude("main", age: 80 * 60)],
                codex: [Self.codex("cx", readBefore: readBefore)])
            guard let settings else { return text }
            return text.replacingOccurrences(
                of: #""settings": { "showFable": false }"#, with: settings)
        }
        // Claude at 80 minutes is fresh in both; Codex turns stale just past 75 minutes.
        #expect(try dimmed(status(74 * 60)) == [false, false])
        #expect(try dimmed(status(76 * 60)) == [false, true])
        let wider = #""settings": { "showFable": false, "maxReadingAgeMinutes": 30 }"#
        #expect(try dimmed(status(76 * 60, settings: wider)) == [false, false])
        #expect(try dimmed(status(91 * 60, settings: wider)) == [false, true])
        // A value outside the setting's range reads as the default of 15.
        let odd = #""settings": { "showFable": false, "maxReadingAgeMinutes": 0 }"#
        #expect(try dimmed(status(76 * 60, settings: odd)) == [false, true])
        #expect(SnapshotSettings.readingMaxMinutes(nil) == 15)
        #expect(SnapshotSettings.readingMaxMinutes(10_081) == 15)
    }

    /// A status written at `written` with one Claude row of this stored age, which expires late,
    /// and one Codex row read at `read` whose weekly window resets at `resets`.
    static func timed(written: String, claudeAge: Int, read: String, resets: String) -> String {
        """
        { "schemaVersion": 1, "generatedAt": "\(written)", "banner": null,
          "settings": { "maxReadingAgeMinutes": 60 },
          "next": { "all": { "label": "main", "reason": "r" }, "fable": { "label": null, "reason": "r" } },
          "accounts": [ { "label": "main", "role": "main", "kind": "login", "state": "ok",
            "weekly": { "usedPercent": 90, "resetsAt": "2026-11-20T00:00:00Z", "source": "probe" },
            "readingsAge": \(claudeAge) } ],
          "engines": { "codex": { "accounts": [ { "label": "cx", "kind": "login", "signIn": "ok",
            "windows": [ { "name": "seven_day", "usedPercent": 40, "resetsAt": "\(resets)", "readAt": "\(read)", "source": "app_server" } ],
            "allowed": true, "plan": null, "vendorVersion": "0.177.4", "unavailable": null } ] } } }
        """
    }

    /// Ages and the time left to a reset count seconds: across local midnight, across the end of
    /// daylight saving time and in three zones they read the same.
    @Test func agesAndTimesLeftCountSecondsAcrossMidnightDaylightSavingAndZones() throws {
        // Daylight saving time ended in Los Angeles at 09:00 UTC on 2026-11-01, so 01:20 PDT at
        // 08:20 and 01:20 PST at 09:20 read alike on the wall an hour apart.
        let dst = Self.timed(
            written: "2026-11-01T08:10:00Z", claudeAge: 300, read: "2026-11-01T07:40:00Z",
            resets: "2026-11-01T10:20:00Z")
        let before = try #require(Self.screen(dst, now: Self.date("2026-11-01T08:20:00Z")))
        #expect(before.sections.map(\.ageText) == ["Read 15 min ago", "Read 40 min ago"])
        #expect(before.expiring == ["Codex cx: 60% of this week resets in 2 h"])
        let after = try #require(Self.screen(dst, now: Self.date("2026-11-01T09:20:00Z")))
        #expect(after.sections.map(\.ageText) == ["Read 1 h ago", "Read 2 h ago"])
        #expect(after.expiring == ["Codex cx: 60% of this week resets in 1 h"])
        // Midnight in Los Angeles is 08:00 UTC on 2026-11-10: a minute either side.
        let midnight = Self.timed(
            written: "2026-11-10T07:50:00Z", claudeAge: 60, read: "2026-11-10T07:30:00Z",
            resets: "2026-11-10T13:00:00Z")
        let lateNight = try #require(Self.screen(midnight, now: Self.date("2026-11-10T07:59:00Z")))
        let pastMidnight = try #require(
            Self.screen(midnight, now: Self.date("2026-11-10T08:01:00Z")))
        #expect(lateNight.sections.map(\.ageText) == ["Read 10 min ago", "Read 29 min ago"])
        #expect(pastMidnight.sections.map(\.ageText) == ["Read 12 min ago", "Read 31 min ago"])
        #expect(lateNight.expiring == ["Codex cx: 60% of this week resets in 5 h"])
        #expect(pastMidnight.expiring == ["Codex cx: 60% of this week resets in 5 h"])
        for zone in ["America/Los_Angeles", "Asia/Kolkata", "Pacific/Chatham"] {
            let tz = try #require(TimeZone(identifier: zone))
            let shown = try LocalTime.$taskZone.withValue(tz) {
                try #require(Self.screen(dst, now: Self.date("2026-11-01T08:20:00Z")))
            }
            #expect(shown.sections.map(\.ageText) == before.sections.map(\.ageText), "\(zone)")
            #expect(shown.expiring == before.expiring, "\(zone)")
        }
    }

    /// A long-lived controller reads the clock at each rebuild: its sections' ages move with the
    /// clock forward and back, and none is kept from an earlier read.
    @Test @MainActor func theMenuControllerRereadsEachSectionsAgeFromTheClock() throws {
        let fake = try MenuControllerTests.Fake()
        let text = Self.status(
            [Self.claude("main", age: 60)], codex: [Self.codex("cx", readBefore: 600)])
        try NoFollowWriter(root: fake.context.dataRoot)
            .put(Data(text.utf8), folders: ["state"], name: "status.json")
        let clock = ClockBox(Self.now)
        let controller = MenuController(
            context: fake.context, runner: fake.runner, clock: { clock.now })
        func ages() -> [String?] {
            guard case .accounts(let a) = controller.screen else { return [] }
            return a.sections.map(\.ageText)
        }
        #expect(ages() == ["Read 3 min ago", "Read 12 min ago"])
        clock.advance(3 * 3_600)
        controller.reload()
        #expect(ages() == ["Read 3 h ago", "Read 3 h ago"])
        clock.advance(-(3 * 3_600 + 120 + 3_600))
        controller.reload()
        #expect(ages() == ["Read just now", "Read 10 min ago"])
    }

    // MARK: bounds

    /// A rewritten status within the reader's 1 MiB cap: a row with a 40,000-character label and
    /// 18,000 windows beside 2,000 rows that all expire soon. The menu builds in bounded time,
    /// cuts the label and names two accounts.
    @Test func anAdversarialEngineStatusIsBounded() throws {
        let long = String(repeating: "x", count: 40_000)
        let windows = (0..<18_000).map { #"{ "name": "w\#($0)", "usedPercent": 1 }"# }
            .joined(separator: ",")
        let soon = Self.stamp(Self.now.addingTimeInterval(3_600))
        let read = Self.stamp(Self.written)
        let window =
            #"{"name":"seven_day","usedPercent":10,"resetsAt":"\#(soon)","readAt":"\#(read)"}"#
        let row = #"{"label":"r","windows":[\#(window)]}"#
        let rows =
            [#"{ "label": "\#(long)", "windows": [ \#(windows) ] }"#]
            + Array(repeating: row, count: 2_000)
        let text = Self.status([Self.claude("main")], codex: rows)
        let bytes = Data(text.utf8)
        #expect(bytes.count <= NoFollowReader.defaultLimit)
        // Processor time leaves out waiting for a processor. The unit, Foundation reading the
        // same bytes on this thread just before and after, scales the bound to its speed.
        func reads() -> Double {
            Self.threadSeconds {
                for _ in 0..<20 { _ = try? JSONSerialization.jsonObject(with: bytes) }
            }
        }
        let before = reads()
        var screen: AccountsScreen?
        let clock = ContinuousClock()
        let started = clock.now
        let used = Self.threadSeconds { screen = Self.screen(text) }
        let wall = started.duration(to: clock.now)
        let unit = max(before, reads())
        #expect(used < 60 * unit, "\(used) s to build against \(unit) s for 20 reads")
        // A build that waits or works on another thread spends little processor time here; two
        // minutes is eight times the slowest build seen under load, so load alone stays under it.
        #expect(wall < .seconds(120), "\(wall) on the clock to build")
        let a = try #require(screen)
        let shown = try #require(Self.section(a, Engine.codex)?.rows)
        #expect(shown.count == 2_001)
        #expect(shown[0].label == String(repeating: "x", count: 64) + "...")
        #expect(a.expiring.count == 2)
    }
}
