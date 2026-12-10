import Foundation
import Testing

@testable import Core

/// Fixed statuses for the sign-in and five-hour rows: one account per call, any kind and level.
enum SignInFixtures {
    static let now = ISO8601DateFormatter().date(from: "2026-12-09T12:00:00Z")!

    static func account(
        label: String = "main", kind: String = "login", level: String?,
        command: String? = "claude auth login", endsAt: String = "2027-01-04T00:00:00Z",
        warning: String? = "Login expires Jan 3.", suggestion: String? = nil,
        state: String = "ok", notified: String? = nil, latest: String? = nil,
        source: String = "auth-text"
    ) -> String {
        let sign =
            level.map {
                """
                "signIn": { "endsAt": "\(endsAt)", "latestEndsAt": \(latest.map { "\"\($0)\"" } ?? "null"),
                  "endsSource": "\(source)",
                  "level": "\($0)", "command": \(command.map { "\"\($0)\"" } ?? "null"),
                  "notifiedEndsAt": \(notified.map { "\"\($0)\"" } ?? "null") },
                """
            } ?? ""
        let warn =
            warning.map { #""warnings": [ { "code": "login_expiring", "text": "\#($0)" } ],"# }
            ?? ""
        let hint =
            suggestion.map {
                #""fiveHourSuggestion": { "since": "2026-11-20T10:00:00Z", "command": "\#($0)" },"#
            } ?? ""
        return """
            { "label": "\(label)", "role": "main", "kind": "\(kind)", "state": "\(state)",
              \(sign) \(warn) \(hint)
              "weekly": { "usedPercent": 40, "resetsAt": "2026-12-12T00:00:00Z", "source": "probe" },
              "readingsAge": 60 }
            """
    }

    static func status(_ accounts: [String], showFable: Bool = false) -> StatusSnapshot {
        let text = """
            { "schemaVersion": 1, "generatedAt": "2026-12-09T11:59:00Z", "banner": null,
              "settings": { "showFable": \(showFable) },
              "accounts": [ \(accounts.joined(separator: ",")) ] }
            """
        guard case .loaded(let snapshot) = StatusSnapshot.parse(Data(text.utf8)) else {
            fatalError("fixture does not parse")
        }
        return snapshot
    }

    static func row(_ account: String) -> RowModel {
        let snapshot = status([account])
        return MenuBuilder.row(snapshot.accounts[0], staleAfter: 7200, now: now)
    }
}

@Suite(.localZone("America/Los_Angeles")) struct SignInRowTests {
    typealias F = SignInFixtures

    static let levels: [(String?, SignInShown)] = [
        ("ok", .notice), ("notice", .notice), ("warning", .warning), ("error", .error),
        (nil, .notice), ("odd", .notice),
    ]

    @Test func theStepsForAnExpiringSignInNameTheCommandAndTheRefresh() {
        let steps = MenuBuilder.steps(
            code: "login_expiring", label: "main", kind: "login",
            signInCommand: "claude auth login")
        #expect(
            steps.steps == [
                "Open Terminal.", "Run the command below and sign in.", "Choose Refresh now.",
            ])
        #expect(steps.command == "claude auth login")
    }

    /// Every command shape a status could carry, for an account named main.
    static let commands: [(String?, String?)] = [
        ("claude auth login", "claude auth login"),
        ("agent-balancer login main", "agent-balancer login main"),
        ("agent-balancer login other", nil),
        ("agent-balancer login main --browser", nil),
        ("agent-balancer login main; echo", nil),
        ("agent-balancer login main && ls", nil),
        ("agent-balancer login", nil), ("agent-balancer link main", nil),
        ("claude auth login --sso", nil), ("claude auth logout", nil),
        (" claude auth login", nil), ("claude auth login ", nil), ("Claude auth login", nil),
        ("claude  auth login", nil), ("claude auth login\n", nil), ("`claude auth login`", nil),
        ("", nil), (nil, nil),
    ]

    @Test(arguments: commands)
    func theCommandIsShownOnlyWhenItIsExactlyOneOfTheTwoAllowedShapes(
        command: String?, expected: String?
    ) {
        #expect(MenuBuilder.allowedSignInCommand(command, label: "main") == expected)
        let steps = MenuBuilder.steps(
            code: "login_expiring", label: "main", kind: "folder", signInCommand: command)
        #expect(steps.command == expected)
        #expect(steps.steps.count == 3)
    }

    @Test func aLabelThatFailsTheSafeLabelCheckGetsNoLoginCommand() {
        for label in ["Bad Label", "-lead", "a;b", "", String(repeating: "a", count: 65), "é"] {
            #expect(
                MenuBuilder.allowedSignInCommand("agent-balancer login \(label)", label: label)
                    == nil, "\(label)")
        }
        // Claude Code's own command carries no label, so it stays whatever the label is.
        #expect(
            MenuBuilder.allowedSignInCommand("claude auth login", label: "a;b")
                == "claude auth login"
        )
    }

    @Test(arguments: ["login", "folder", "token"], levels)
    func aRowShowsTheSignInWarningAtTheLevelTheStatusGives(
        kind: String, level: (String?, SignInShown)
    ) {
        let command = kind == "login" ? "claude auth login" : "agent-balancer login main"
        let row = F.row(F.account(kind: kind, level: level.0, command: command))
        let note = row.signIn
        #expect(note?.level == level.1, "\(kind) \(level.0 ?? "nil")")
        #expect(note?.text == "Login expires Jan 3.")
        #expect(note?.steps.command == (level.0 == nil ? nil : command))
        // The warning is the sign-in note alone, so it is not drawn twice.
        #expect(row.notes.isEmpty)
    }

    @Test func aRowWithoutAWarningShowsNoSignInNote() {
        for level in ["ok", "notice", "warning", "error", nil] {
            #expect(F.row(F.account(level: level, warning: nil)).signIn == nil)
        }
    }

    @Test func aWarningWithoutAnAcceptableCommandShowsNoStepsAndNoCommand() {
        for command in [nil, "rm -rf /", "agent-balancer login other"] {
            let row = F.row(F.account(kind: "folder", level: "warning", command: command))
            #expect(row.signIn?.level == .warning)
            #expect(row.signIn?.steps == StepsModel(steps: [], command: nil))
        }
    }

    @Test func otherWarningsStillShowAsNotes() {
        let json = """
            { "label": "main", "role": "main", "kind": "login", "state": "ok",
              "warnings": [ { "code": "login_expiring", "text": "Login expires Jan 3." },
                            { "code": "possible_duplicate", "text": "Same reset times as lab." } ],
              "weekly": { "usedPercent": 40, "resetsAt": "2026-12-12T00:00:00Z", "source": "probe" } }
            """
        let row = F.row(json)
        #expect(row.signIn?.text == "Login expires Jan 3.")
        #expect(row.notes.map(\.text) == ["Same reset times as lab."])
    }

    @Test func theLevelWordsMapOneToOne() {
        #expect(SignInShown(level: "warning") == .warning)
        #expect(SignInShown(level: "error") == .error)
        #expect(SignInShown(level: "notice") == .notice)
        #expect(SignInShown(level: "ok") == .notice)
        #expect(SignInShown(level: nil) == .notice)
    }

    @Test(arguments: ["login", "folder", "token"], ["notice", "warning", "error"])
    func theManagePanelShowsTheSameWarningAndCommand(kind: String, level: String) {
        let command = kind == "login" ? "claude auth login" : "agent-balancer login main"
        let snapshot = F.status([F.account(kind: kind, level: level, command: command)])
        let panel = ManageBuilder.panel(
            snapshot.accounts[0], settings: ManageSettings(), now: F.now, checked: nil)
        #expect(panel.expiring?.level == SignInShown(level: level))
        #expect(panel.expiring?.steps.command == command)
        #expect(panel.expiring?.text == "Login expires Jan 3.")
    }

    @Test func theManagePanelWithoutTheWarningShowsNothing() {
        let snapshot = F.status([F.account(level: "ok", warning: nil)])
        let panel = ManageBuilder.panel(
            snapshot.accounts[0], settings: ManageSettings(), now: F.now, checked: nil)
        #expect(panel.expiring == nil)
        #expect(panel.fiveHour == nil)
    }

    // MARK: The five-hour suggestion

    static let goodCommand = "agent-balancer config set main no-limit five_hour"

    @Test func aSuggestionShowsAShortLineAndTheFullSentenceWithItsCommand() throws {
        let row = F.row(F.account(level: nil, warning: nil, suggestion: Self.goodCommand))
        let hint = try #require(row.fiveHourHint)
        #expect(hint.rowText == "No 5-hour limit seen since Nov 20")
        #expect(hint.command == Self.goodCommand)
        #expect(
            hint.sentence
                == "No five-hour window seen since Nov 20. If this plan has none, run: "
                + Self.goodCommand)
    }

    @Test func noSuggestionMeansNoLine() {
        #expect(F.row(F.account(level: nil, warning: nil)).fiveHourHint == nil)
    }

    @Test(arguments: [
        "agent-balancer config set main no-limit five_hour --force",
        "agent-balancer config set other no-limit five_hour",
        "agent-balancer config set main no-limit seven_day",
        "agent-balancer config set main ends none",
        "agent-balancer config set main no-limit five_hour; ls",
        "agent-balancer  config set main no-limit five_hour",
        " agent-balancer config set main no-limit five_hour", "",
    ])
    func aCommandThatIsNotExactlyTheNoLimitCommandForThisAccountShowsNothing(command: String) {
        let row = F.row(F.account(level: nil, warning: nil, suggestion: command))
        #expect(row.fiveHourHint == nil)
        let snapshot = F.status([F.account(level: nil, warning: nil, suggestion: command)])
        let panel = ManageBuilder.panel(
            snapshot.accounts[0], settings: ManageSettings(), now: F.now, checked: nil)
        #expect(panel.fiveHour == nil)
    }

    @Test func theManagePanelCarriesTheSameHint() throws {
        let snapshot = F.status([
            F.account(level: nil, warning: nil, suggestion: Self.goodCommand)
        ])
        let panel = ManageBuilder.panel(
            snapshot.accounts[0], settings: ManageSettings(), now: F.now, checked: nil)
        #expect(panel.fiveHour?.command == Self.goodCommand)
        #expect(panel.fiveHour?.text.hasSuffix("If this plan has none, run:") == true)
    }

    @Test func theHintFollowsTheStatusAndNothingSetsTheSetting() throws {
        // The hint is a view of the status: building it changes no snapshot and runs nothing.
        let snapshot = F.status([
            F.account(level: nil, warning: nil, suggestion: Self.goodCommand)
        ])
        let before = snapshot
        _ = MenuBuilder.fiveHourHint(snapshot.accounts[0])
        #expect(snapshot == before)
        #expect(snapshot.accounts[0].noLimit == nil)
    }
}
