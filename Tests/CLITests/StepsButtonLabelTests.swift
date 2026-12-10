import AppKit
import Core
import SwiftUI
import Testing

@testable import AgentBalancerBar

/// A row's Show steps button keeps its short words on screen and says which account it is for, so
/// VoiceOver can tell apart the buttons of several rows. A hosted test cannot read SwiftUI's
/// accessibility tree, so these read the buttons the row's body builds.
@MainActor
@Suite struct StepsButtonLabelTests {
    /// Every value of type `T` in `value`'s stored tree. Class instances are not entered.
    static func found<T>(_ type: T.Type, in value: Any, depth: Int = 0) -> [T] {
        if let hit = value as? T { return [hit] }
        let mirror = Mirror(reflecting: value)
        guard depth < 80, mirror.displayStyle != .class else { return [] }
        return mirror.children.flatMap { found(type, in: $0.value, depth: depth + 1) }
    }

    /// The Show or Hide steps buttons a row draws, its sign-in line's included.
    static func stepsButtons(_ model: RowModel, open: Bool) -> [ChromeButton] {
        let row = RowView(
            model: model, palette: Palette.of(.light), copy: { _ in }, stepsOpen: open)
        var buttons = found(ChromeButton.self, in: row.body)
        for note in found(SignInNoteView.self, in: row.body) {
            buttons += found(ChromeButton.self, in: note.body)
        }
        return buttons.filter {
            $0.title.hasPrefix("Show steps") || $0.title.hasPrefix("Hide steps")
        }
    }

    /// Labels at the edges of what a label can be: one character, the longest, digits, hyphens.
    nonisolated static let labels = [
        "a", "0", "lab", "pool-c", "pool-x5", "a-b-c", String(repeating: "z", count: 32),
    ]

    @Test(arguments: labels, [false, true])
    func theSpokenWordsAreTheVisibleWordsAndTheAccount(label: String, open: Bool) {
        let title = StepsButton.title(open: open)
        #expect(title == (open ? "Hide steps" : "Show steps"))
        #expect(StepsButton.spoken(open: open, label: label) == "\(title) for \(label)")
    }

    static func errorAccount(_ label: String, code: String) -> String {
        """
        { "label": "\(label)", "email": "\(label)@example.com", "role": "pool", "state": "error",
          "error": { "code": "\(code)", "text": "Run `agent-balancer login \(label)` in Terminal." },
          "readingsAge": 60, "inUse": { "count": 0, "sessions": [] } }
        """
    }

    @Test func theSignInLinesButtonNamesItsAccountClosedAndOpen() throws {
        for level in ["notice", "warning", "error"] {
            let model = try SignInRowLookTests.row(SignInRowLookTests.account(level: level))
            for open in [false, true] {
                let buttons = Self.stepsButtons(model, open: open)
                let what = "\(level) \(open ? "open" : "closed")"
                try #require(buttons.count == 1, Comment(rawValue: what))
                let words = open ? "Hide steps" : "Show steps"
                #expect(buttons[0].title == words, Comment(rawValue: what))
                #expect(buttons[0].accessibility == "\(words) for lab", Comment(rawValue: what))
            }
        }
    }

    @Test func anErrorRowsButtonNamesItsAccountClosedAndOpen() throws {
        for code in ["login_rejected", "token_missing", "not_linked", "wrong_account", "other"] {
            for label in ["lab", "pool-c"] {
                let model = try #require(
                    try FiveHourMeterLookTests.models(
                        FiveHourMeterLookTests.status([Self.errorAccount(label, code: code)])
                    ).first)
                guard case .error = model.body else {
                    Issue.record("\(code) is not an error row")
                    continue
                }
                for open in [false, true] {
                    let buttons = Self.stepsButtons(model, open: open)
                    let what = "\(code) \(label) \(open ? "open" : "closed")"
                    try #require(buttons.count == 1, Comment(rawValue: what))
                    let words = open ? "Hide steps" : "Show steps"
                    #expect(buttons[0].title == words, Comment(rawValue: what))
                    #expect(
                        buttons[0].accessibility == "\(words) for \(label)", Comment(rawValue: what)
                    )
                }
            }
        }
    }

    /// Two rows that both show the button say two different things.
    @Test func eachRowsButtonSpeaksItsOwnLabel() throws {
        let rows = try FiveHourMeterLookTests.models(
            FiveHourMeterLookTests.status([
                SignInRowLookTests.account(level: "warning"),
                Self.errorAccount("pool-c", code: "login_rejected"),
            ]))
        try #require(rows.count == 2)
        let spoken = rows.flatMap { Self.stepsButtons($0, open: false) }.compactMap(\.accessibility)
        #expect(spoken.count == 2)
        #expect(Set(spoken) == ["Show steps for lab", "Show steps for pool-c"])
    }

    /// A sign-in line with no command this app accepts draws no button, so it speaks none.
    @Test func aSignInLineWithNoCommandHasNoButtonToSpeak() throws {
        let model = try SignInRowLookTests.row(
            SignInRowLookTests.account(level: "warning", command: "rm -rf /"))
        #expect(Self.stepsButtons(model, open: false).isEmpty)
        #expect(Self.stepsButtons(model, open: true).isEmpty)
    }
}
