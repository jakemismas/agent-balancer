import Foundation
import Testing

@testable import Core

/// The replies of a fake `codex app-server`, built the way its schema shapes them with made-up
/// values. Every reply carries an account id, a user id, an email, a plan name and a folder path, so
/// a test can show none of them survives.
enum CodexReplies {
    static let accountId = "acct_" + "Qx7LmPz93KdW2"
    static let userId = "user-" + "Zt4Bn8Vc61Hs"
    static let email = "someone.private@example.com"
    static let plan = "plus-" + "Mq5Rj"
    static let folder = "/Users/someone/.codex"

    static func window(_ percent: Int, minutes: Int?, reset: Int?) -> String {
        let length = minutes.map(String.init) ?? "null"
        let end = reset.map(String.init) ?? "null"
        return "{\"usedPercent\":\(percent),\"windowDurationMins\":\(length),\"resetsAt\":\(end)}"
    }

    /// The `result` of `account/rateLimits/read`, with the two windows in `windows` order.
    static func limits(
        _ windows: [String], allowed: String = "true", extra: String = ""
    ) -> String {
        let primary = windows.first ?? "null"
        let secondary = windows.count > 1 ? windows[1] : "null"
        return
            "{\"ordinaryUsageAllowed\":\(allowed),\"rateLimits\":{\"limitId\":\"codex\","
            + "\"primary\":\(primary),\"secondary\":\(secondary),\"planType\":\"\(plan)\","
            + "\"credits\":null,\"individualLimit\":null,\"newKey\":{\"deep\":[1,2,3]}},"
            + "\"accountId\":\"\(accountId)\",\"rateLimitResetCredits\":null\(extra)}"
    }

    static let account =
        "{\"account\":{\"type\":\"chatgpt\",\"email\":\"\(email)\",\"planType\":\"\(plan)\"},"
        + "\"userId\":\"\(userId)\",\"requiresOpenaiAuth\":true}"

    static let initialize =
        "{\"userAgent\":\"codex/0.177.4\",\"codexHome\":\"\(folder)\",\"platformFamily\":\"unix\","
        + "\"platformOs\":\"macos\"}"

    /// The two windows of a plain account, five hours and a week from `now`.
    static func windows(now: Date, five: Int = 12, week: Int = 34) -> [String] {
        let at = Int(now.timeIntervalSince1970)
        return [
            window(five, minutes: 300, reset: at + 10_000),
            window(week, minutes: 10080, reset: at + 400_000),
        ]
    }

    static func line(_ id: Int, result: String) -> String { "{\"id\":\(id),\"result\":\(result)}" }

    /// The lines an exchange keeps, joined as `RunOutput.stdout` holds them.
    static func stdout(
        now: Date, limits: String? = nil, account: String = account,
        initialize: String = initialize
    ) -> String {
        [
            line(CodexWire.initializeID, result: initialize),
            line(CodexWire.accountID, result: account),
            line(CodexWire.rateLimitsID, result: limits ?? self.limits(windows(now: now))),
        ].joined(separator: "\n")
    }

    static func output(
        _ stdout: String, status: Int32 = 0, timedOut: Bool = false, truncated: Bool = false
    ) -> RunOutput {
        RunOutput(
            status: status, stdout: stdout, stderr: "", timedOut: timedOut, truncated: truncated)
    }
}

@Suite struct CodexContractTests {
    static let now = Date(timeIntervalSince1970: 1_900_000_000)
    static let provider = CodexProvider()
    static let account: Account = {
        var account = Account(label: "cx", kind: Kind.login, role: Role.pool)
        account.engine = Engine.codex
        return account
    }()

    func parse(_ text: String, timedOut: Bool = false, truncated: Bool = false) -> ReadOutcome {
        Self.provider.parse(
            CodexReplies.output(text, timedOut: timedOut, truncated: truncated), for: Self.account,
            now: Self.now)
    }

    func reading(_ text: String) throws -> Reading {
        guard case .reading(let found) = parse(text) else {
            Issue.record("no reading")
            throw ToolError("no reading")
        }
        return found
    }

    // MARK: the wire

    @Test func theFourRequestsAreConstantsAndNothingElse() throws {
        let sent = try CodexWire.requests.map {
            try #require(try JSONSerialization.jsonObject(with: $0) as? [String: Any])
        }
        #expect(
            sent.compactMap { $0["method"] as? String } == [
                "initialize", "initialized", "account/read", "account/rateLimits/read",
            ])
        #expect(sent.map { $0["id"] as? Int } == [1, nil, 2, 3])
        #expect(sent.allSatisfy { $0["jsonrpc"] == nil })
        let account = try #require(sent[2]["params"] as? [String: Any])
        #expect(account as NSDictionary == ["refreshToken": false] as NSDictionary)
        let limits = try #require(sent[3]["params"] as? [String: Any])
        #expect(limits as NSDictionary == ["excludeResetCreditDetails": true] as NSDictionary)
        let start = try #require(sent[0]["params"] as? [String: Any])
        let capabilities = try #require(start["capabilities"] as? [String: Any])
        #expect(
            capabilities as NSDictionary
                == ["experimentalApi": false, "requestAttestation": false] as NSDictionary)
        let text = CodexWire.requests.map { String(decoding: $0, as: UTF8.self) }.joined()
        let reserve = "supports" + "LunaReserve"
        #expect(!text.contains(reserve))
        #expect(CodexWire.requests.count == 4)
        #expect(
            Self.provider.readCommand(for: Self.account)
                == .exchange(
                    .codex, arguments: ["app-server"], requests: CodexWire.requests,
                    responseID: CodexWire.rateLimitsID))
    }

    @Test func aTokenAccountHasNoReadAndNoRecipeAndAFolderAccountReadsTheSameExchange() {
        var token = Self.account
        token.kind = Kind.token
        #expect(Self.provider.readCommand(for: token) == nil)
        #expect(throws: ToolError.self) { try Self.provider.recipe(for: token, caller: nil) }
        var folder = Self.account
        folder.kind = Kind.folder
        // The same constant exchange: only the folder the runner sets differs.
        #expect(
            Self.provider.readCommand(for: folder) == Self.provider.readCommand(for: Self.account))
        // A provider with no data folder cannot name the account's folder, so it gives no recipe.
        #expect(throws: ToolError.self) { try Self.provider.recipe(for: folder, caller: nil) }
    }

    @Test func theRecipeIsTheProgramAloneWithNoSettingsAndNoHome() throws {
        let recipe = try Self.provider.recipe(for: Self.account, caller: nil)
        #expect(recipe.program == .codex && recipe.arguments.isEmpty)
        #expect(recipe.environment.isEmpty)
        try EnginePick.checkRecipe(recipe, spec: EngineTable.codex)
        #expect(
            recipe.unsetNames == [
                "CLAUDE_CONFIG_DIR", "CODEX_HOME", "OPENAI_API_KEY", "CODEX_API_KEY",
            ])
    }

    // MARK: readings

    @Test func aPlainReplyGivesTwoWindowsMatchedByLength() throws {
        let found = try reading(CodexReplies.stdout(now: Self.now))
        #expect(found.source == ReadingSource.appServer && found.engine == Engine.codex)
        #expect(found.fiveHour?.usedPercent == 12 && found.sevenDay?.usedPercent == 34)
        #expect(found.allowed == true)
        #expect(found.fiveHour?.resetsAt == Self.now.addingTimeInterval(10_000))
        #expect(found.sevenDay?.resetsAt == Self.now.addingTimeInterval(400_000))
        #expect(Set(found.windows.keys) == ["five_hour", "seven_day"])
    }

    @Test func theWindowsInReverseOrderGiveTheSameReading() throws {
        let windows = CodexReplies.windows(now: Self.now)
        let forward = try reading(
            CodexReplies.stdout(now: Self.now, limits: CodexReplies.limits(windows)))
        let reverse = try reading(
            CodexReplies.stdout(now: Self.now, limits: CodexReplies.limits(windows.reversed())))
        #expect(forward == reverse)
        // One window alone, in either place, is the same window.
        let week = windows[1]
        let first = try reading(
            CodexReplies.stdout(now: Self.now, limits: CodexReplies.limits([week])))
        let second = try reading(
            CodexReplies.stdout(
                now: Self.now,
                limits: CodexReplies.limits(["null", week]).replacingOccurrences(
                    of: "\"primary\":null", with: "\"primary\":null")))
        #expect(first.sevenDay == second.sevenDay && first.fiveHour == nil)
    }

    @Test(arguments: [299, 300, 301, 10079, 10080, 10081])
    func aWindowIsKnownOnlyByItsExactLength(minutes: Int) throws {
        let at = Int(Self.now.timeIntervalSince1970)
        let week = CodexReplies.window(34, minutes: 10080, reset: at + 400_000)
        let other = CodexReplies.window(20, minutes: minutes, reset: at + 10_000)
        let text = CodexReplies.stdout(now: Self.now, limits: CodexReplies.limits([week, other]))
        // A second window of the weekly length cannot be told from the first.
        guard minutes != 10080 else {
            #expect(parse(text) == .unavailable(.vendorChanged(field: "secondary length")))
            return
        }
        let found = try reading(text)
        #expect(found.sevenDay?.usedPercent == 34)
        #expect((found.fiveHour != nil) == (minutes == 300))
        #expect(found.windows.count == (minutes == 300 ? 2 : 1))
    }

    @Test func twoWindowsOfOneLengthAreNotTrusted() {
        let at = Int(Self.now.timeIntervalSince1970)
        let one = CodexReplies.window(1, minutes: 10080, reset: at + 400_000)
        let two = CodexReplies.window(2, minutes: 10080, reset: at + 400_000)
        let outcome = parse(
            CodexReplies.stdout(now: Self.now, limits: CodexReplies.limits([one, two])))
        #expect(outcome == .unavailable(.vendorChanged(field: "secondary length")))
    }

    @Test func unknownKeysAndWindowsOfOtherLengthsAreDropped() throws {
        let at = Int(Self.now.timeIntervalSince1970)
        let monthly = CodexReplies.window(77, minutes: 43200, reset: at + 1_000_000)
        let week = CodexReplies.window(34, minutes: 10080, reset: at + 400_000)
        let found = try reading(
            CodexReplies.stdout(
                now: Self.now,
                limits: CodexReplies.limits(
                    [week, monthly], extra: ",\"somethingNew\":{\"a\":[true]}")))
        #expect(Set(found.windows.keys) == ["seven_day"])
    }

    @Test func ordinaryUsageAllowedFalseReadsAsLimited() throws {
        let windows = CodexReplies.windows(now: Self.now)
        let found = try reading(
            CodexReplies.stdout(
                now: Self.now, limits: CodexReplies.limits(windows, allowed: "false")))
        #expect(found.allowed == false)
        var stored = found
        stored.vendorVersion = "0.177.4"
        let skip = EnginePick.skipReason(
            spec: EngineTable.codex, account: Self.account, reading: stored, exclude: [],
            ambient: [:], caller: .launcher, hasProvider: true, health: .ok, now: Self.now)
        #expect(skip?.hasPrefix("Limited until") == true)
        // True and null leave the account in the running.
        for allowed in ["true", "null"] {
            var open = try reading(
                CodexReplies.stdout(
                    now: Self.now, limits: CodexReplies.limits(windows, allowed: allowed)))
            open.vendorVersion = "0.177.4"
            let skipped = EnginePick.skipReason(
                spec: EngineTable.codex, account: Self.account, reading: open, exclude: [],
                ambient: [:], caller: .launcher, hasProvider: true, health: .ok, now: Self.now)
            #expect(skipped == nil, "\(allowed)")
        }
    }

    // MARK: what never survives

    @Test func noAccountIdUserIdEmailPlanOrFolderSurvivesInTheReading() throws {
        let found = try reading(CodexReplies.stdout(now: Self.now))
        let data = try Reading.encoder().encode(found)
        let text = String(decoding: data, as: UTF8.self)
        for secret in [
            CodexReplies.accountId, CodexReplies.userId, CodexReplies.email, CodexReplies.plan,
            CodexReplies.folder,
        ] {
            #expect(!text.contains(secret))
        }
        #expect(!text.contains("someone"))
    }

    @Test func aFailureNamesAFieldAndNeverHoldsVendorText() {
        let bad = CodexReplies.stdout(
            now: Self.now,
            limits: CodexReplies.limits(
                [CodexReplies.window(500, minutes: 300, reset: 5)],
                extra: ",\"leak\":\"\(CodexReplies.accountId)\""))
        let outcome = parse(bad)
        #expect(outcome == .unavailable(.vendorChanged(field: "primary.usedPercent")))
        #expect(!"\(outcome)".contains(CodexReplies.accountId))
    }

    // MARK: schema drift, a missing field, an out-of-range field, a timeout

    func drift(
        limits: String? = nil, account: String = CodexReplies.account,
        initialize: String = CodexReplies.initialize
    ) -> ReadOutcome {
        parse(
            CodexReplies.stdout(
                now: Self.now, limits: limits, account: account, initialize: initialize))
    }

    func broken(_ outcome: ReadOutcome, _ field: String? = nil) -> Bool {
        guard case .unavailable(.vendorChanged(let named)) = outcome else { return false }
        return field.map { $0 == named } ?? true
    }

    @Test func aMissingFieldIsUnavailableAndNeverZero() {
        let at = Int(Self.now.timeIntervalSince1970)
        let week = "{\"windowDurationMins\":10080,\"resetsAt\":\(at + 400_000)}"
        #expect(broken(drift(limits: CodexReplies.limits([week])), "primary.usedPercent"))
        #expect(broken(drift(limits: "{\"ordinaryUsageAllowed\":true}"), "rateLimits"))
        #expect(
            broken(
                drift(limits: "{\"rateLimits\":{\"primary\":null,\"secondary\":null}}"), "seven_day"
            ))
        #expect(broken(drift(account: "{\"account\":null}"), "requiresOpenaiAuth"))
        #expect(broken(parse(""), "initialize"))
        #expect(
            broken(parse(CodexReplies.line(1, result: CodexReplies.initialize)), "account/read"))
    }

    @Test func anOutOfRangeFieldIsUnavailable() {
        let at = Int(Self.now.timeIntervalSince1970)
        func with(_ window: String) -> ReadOutcome {
            let week = CodexReplies.window(10, minutes: 10080, reset: at + 400_000)
            return drift(limits: CodexReplies.limits([week, window]))
        }
        for percent in [-1, 101, 1000] {
            #expect(
                broken(
                    with(CodexReplies.window(percent, minutes: 300, reset: at + 100)),
                    "secondary.usedPercent"), "\(percent)")
        }
        for minutes in [0, -300] {
            #expect(
                broken(
                    with(CodexReplies.window(1, minutes: minutes, reset: at + 100)),
                    "secondary.windowDurationMins"), "\(minutes)")
        }
        // A reset time before the window began, or past its end, cannot be this window's.
        for reset in [-1, at - 1000, at + 20_000] {
            #expect(
                broken(
                    with(CodexReplies.window(1, minutes: 300, reset: reset)),
                    "secondary.resetsAt"), "\(reset)")
        }
    }

    @Test func aMistypedFieldIsUnavailable() {
        let at = Int(Self.now.timeIntervalSince1970)
        let week = CodexReplies.window(10, minutes: 10080, reset: at + 400_000)
        let mistyped = [
            "{\"usedPercent\":\"10\",\"windowDurationMins\":300,\"resetsAt\":\(at + 100)}",
            "{\"usedPercent\":true,\"windowDurationMins\":300,\"resetsAt\":\(at + 100)}",
            "{\"usedPercent\":10,\"windowDurationMins\":\"300\",\"resetsAt\":\(at + 100)}",
            "{\"usedPercent\":10,\"windowDurationMins\":300.5,\"resetsAt\":\(at + 100)}",
            "{\"usedPercent\":10,\"windowDurationMins\":300,\"resetsAt\":\"soon\"}",
            "{\"usedPercent\":10,\"windowDurationMins\":300,\"resetsAt\":false}",
            "[1,2,3]", "7", "\"x\"",
        ]
        for window in mistyped {
            #expect(broken(drift(limits: CodexReplies.limits([week, window]))), "\(window)")
        }
        #expect(
            broken(
                drift(limits: CodexReplies.limits([week], allowed: "\"yes\"")),
                "ordinaryUsageAllowed"))
        #expect(
            broken(drift(limits: CodexReplies.limits([week], allowed: "1")), "ordinaryUsageAllowed")
        )
        #expect(broken(drift(account: "{\"account\":7,\"requiresOpenaiAuth\":true}"), "account"))
        #expect(broken(drift(account: "{\"account\":null,\"requiresOpenaiAuth\":\"yes\"}")))
        #expect(broken(drift(limits: "{\"rateLimits\":[1]}"), "rateLimits"))
    }

    @Test func anErrorAnswerAndGarbageAreUnavailable() {
        let errored = [
            "{\"id\":1,\"error\":{\"code\":-1,\"message\":\"x\"}}\n"
                + CodexReplies.line(2, result: CodexReplies.account) + "\n"
                + CodexReplies.line(
                    3, result: CodexReplies.limits(CodexReplies.windows(now: Self.now))),
            CodexReplies.line(1, result: CodexReplies.initialize) + "\n{\"id\":2,\"error\":{}}\n"
                + CodexReplies.line(
                    3, result: CodexReplies.limits(CodexReplies.windows(now: Self.now))),
            CodexReplies.line(1, result: CodexReplies.initialize) + "\n"
                + CodexReplies.line(2, result: CodexReplies.account) + "\n{\"id\":3,\"error\":{}}",
            "not json at all", "[]", "{}", "{\"id\":\"1\",\"result\":{}}",
        ]
        for text in errored { #expect(broken(parse(text)), "\(text)") }
    }

    @Test func aSignedOutAccountIsUnavailableAsSignedOut() {
        for account in [
            "{\"account\":null,\"userId\":null,\"requiresOpenaiAuth\":true}",
            "{\"requiresOpenaiAuth\":true}",
        ] {
            #expect(drift(account: account) == .unavailable(.signedOut))
        }
    }

    @Test func aTimeoutAndATruncatedReplyAreUnavailable() {
        #expect(parse(CodexReplies.stdout(now: Self.now), timedOut: true) == .unavailable(.timeout))
        #expect(parse("", timedOut: true) == .unavailable(.timeout))
        #expect(
            parse(CodexReplies.stdout(now: Self.now), truncated: true)
                == .unavailable(.vendorChanged(field: "reply size")))
    }

    @Test func healthIsOkOnlyForAReading() throws {
        let found = try reading(CodexReplies.stdout(now: Self.now))
        #expect(Self.provider.health(from: .reading(found)) == .ok)
        #expect(Self.provider.health(from: .unavailable(.signedOut)) == .signedOut)
        for reason in [
            Unavailable.timeout, .notInstalled, .personOnly, .versionUntested("1"),
            .vendorChanged(field: "x"),
        ] {
            #expect(Self.provider.health(from: .unavailable(reason)) == .unknown)
        }
    }

    // MARK: bounds

    @Test func aOneMebibyteAdversarialReplyIsBoundedAndRejected() {
        let size = 1_048_576
        let shapes: [String] = [
            String(repeating: "[", count: size),
            "{\"id\":3,\"result\":{\"rateLimits\":\"" + String(repeating: "a", count: size)
                + "\"}}",
            String(repeating: "{\"id\":9}\n", count: size / 9),
            String(repeating: "\"\\u0000\"", count: size / 8),
            CodexReplies.line(1, result: "{\"x\":" + String(repeating: "[", count: 100_000) + "}"),
        ]
        for shape in shapes {
            let start = Date()
            let outcome = parse(shape)
            let took = Date().timeIntervalSince(start)
            #expect(took < 5, "took \(took) seconds")
            guard case .unavailable = outcome else {
                Issue.record("a reading came out of an adversarial reply")
                continue
            }
        }
    }

    // MARK: the recorded fixtures

    static let fixtures = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/codex")

    func recorded(_ name: String) throws -> String {
        let at = Int(Self.now.timeIntervalSince1970)
        return try String(
            contentsOf: Self.fixtures.appendingPathComponent(name), encoding: .utf8
        )
        .replacingOccurrences(of: "@RESET_5H@", with: "\(at + 10_000)")
        .replacingOccurrences(of: "@RESET_7D@", with: "\(at + 400_000)")
        .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func schema(_ name: String) throws -> [String: Any] {
        let data = try Data(
            contentsOf: Self.fixtures.appendingPathComponent("schema/" + name))
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    /// Every key of every object in `value`, at any depth.
    static func keys(in value: Any) -> Set<String> {
        if let map = value as? [String: Any] {
            return Set(map.keys).union(map.values.flatMap { keys(in: $0) })
        }
        if let list = value as? [Any] { return Set(list.flatMap { keys(in: $0) }) }
        return []
    }

    @Test func theRecordedRepliesGiveTheTwoWindowsAndAnAccountThatIsSignedIn() throws {
        let text = try [
            recorded("initialize_reply_0_177_4.json"), recorded("account_reply_0_177_4.json"),
            recorded("rate_limits_reply_0_177_4.json"),
        ].joined(separator: "\n")
        let found = try reading(text)
        #expect(found.fiveHour?.usedPercent == 12 && found.sevenDay?.usedPercent == 34)
        #expect(found.allowed == true)
        let data = try Reading.encoder().encode(found)
        let stored = String(decoding: data, as: UTF8.self)
        #expect(!stored.contains("acct_example") && !stored.contains("person@example.com"))
    }

    @Test func everyFieldTheContractReadsIsInTheRecordedSchema() throws {
        let limits = try schema("json_v2_GetAccountRateLimitsResponse.json")
        let names = Self.keys(in: limits)
        for field in [
            "rateLimits", "ordinaryUsageAllowed", "primary", "secondary", "usedPercent",
            "windowDurationMins", "resetsAt",
        ] {
            #expect(names.contains(field), "\(field) is not in the schema")
        }
        let definitions = try #require(limits["definitions"] as? [String: Any])
        let window = try #require(definitions["RateLimitWindow"] as? [String: Any])
        #expect((window["required"] as? [String]) == ["usedPercent"])
        #expect((limits["required"] as? [String]) == ["rateLimits"])
        let account = try schema("json_v2_GetAccountResponse.json")
        #expect(Self.keys(in: account).isSuperset(of: ["account", "requiresOpenaiAuth"]))
        #expect((account["required"] as? [String]) == ["requiresOpenaiAuth"])
    }

    @Test func theRequestsCarryOnlyParamsTheRecordedSchemaNamesAndNeverTheReserveFlag() throws {
        let read = Self.keys(in: try schema("json_v2_GetAccountParams.json"))
        #expect(read.contains("refreshToken"))
        let usage = Self.keys(in: try schema("json_v2_NullableGetAccountRateLimitsParams.json"))
        let reserve = "supports" + "LunaReserve"
        // The flag exists in the schema, in the object that holds the one the tool sends.
        #expect(usage.contains("excludeResetCreditDetails") && usage.contains(reserve))
        let start = Self.keys(in: try schema("json_v1_InitializeParams.json"))
        #expect(
            start.isSuperset(of: [
                "clientInfo", "capabilities", "experimentalApi", "requestAttestation",
            ]))
        let sent = CodexWire.requests.map { String(decoding: $0, as: UTF8.self) }.joined()
        #expect(!sent.contains(reserve))
        let notification = try String(
            contentsOf: Self.fixtures.appendingPathComponent("schema/json_ClientNotification.json"),
            encoding: .utf8)
        #expect(notification.contains("\"initialized\""))
    }
}
