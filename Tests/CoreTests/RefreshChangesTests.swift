import Foundation
import Testing

@testable import Core

/// Which values of a row a refresh changed: each meter's fill and words and the reset line, and
/// nothing else. A row that appears, goes or changes what its body is never counts.
@Suite(.localZone("America/Los_Angeles")) struct RefreshChangesTests {
    /// One meter's value in the grid: a used percent, or the Fable estimate.
    enum Value: Hashable {
        case used(Double)
        case estimate
    }

    /// The ends, a fraction, two values that read alike ("41%"), two that round to "100%", one
    /// past the cap that fills the same bar with other words ("105%"), and the estimate.
    static let values: [Value] = [
        .used(0), .used(12.5), .used(41), .used(41.04), .used(99.96), .used(100), .used(105),
        .estimate,
    ]

    static let resets: [String?] = [nil, "Resets Wed 9:00 AM", "Resets Thu 9:00 AM"]

    static let names: [MeterSlot: String] = [
        .fiveHour: "5 hours", .all: "All models", .fable: "Fable",
    ]

    static func meter(_ slot: MeterSlot, _ value: Value) -> MeterModel {
        let name = names[slot] ?? ""
        switch value {
        case .used(let used):
            let words = MenuFormat.percent(used) + " used"
            return MeterModel(
                name: name, kind: .solid(MenuBuilder.clamp(used) / 100),
                tone: MenuBuilder.tone(used, limitedAt: 95), valueText: words,
                accessibilityLabel: "lab, \(name)",
                accessibilityValue: words)
        case .estimate:
            let words = "up to 59% used (est.)"
            return MeterModel(
                name: name, kind: .estimate(free: 0.41, possible: 0.59), tone: .normal,
                valueText: words, accessibilityLabel: "lab, \(name), estimate",
                accessibilityValue: words + " of the Fable cap")
        }
    }

    /// The meters every grid row starts from: all three, so each slot can change alone.
    static let base: [MeterSlot: Value] = [
        .fiveHour: .used(20), .all: .used(41), .fable: .used(12),
    ]

    static func row(_ values: [MeterSlot: Value] = base, reset: String? = resets[1]) -> RowModel {
        let meters = MetersModel(
            fiveHour: values[.fiveHour].map { meter(.fiveHour, $0) },
            all: meter(.all, values[.all] ?? .used(41)),
            fable: values[.fable].map { meter(.fable, $0) }, resetText: reset)
        return RowModel(
            label: "lab", email: "lab@example.com", roleBadge: "pool", isMain: false,
            endBadge: nil, inUseText: nil, body: .meters(meters), notes: [], dimmed: false)
    }

    static func change(_ old: RowModel, _ new: RowModel) -> RowChange {
        RowChange.between(RowValues.of(old), RowValues.of(new))
    }

    @Test func eachMeterCountsAsChangedExactlyWhenItsValueDiffers() {
        var cases = 0
        for slot in MeterSlot.allCases {
            for a in Self.values {
                for b in Self.values {
                    for reset in Self.resets {
                        var old = Self.base
                        var new = Self.base
                        old[slot] = a
                        new[slot] = b
                        let seen = Self.change(
                            Self.row(old, reset: reset), Self.row(new, reset: reset))
                        let expected =
                            a == b ? RowChange.none : RowChange(meters: [slot], reset: false)
                        #expect(
                            seen == expected,
                            "\(slot) \(a) to \(b), reset \(String(describing: reset))")
                        #expect(seen.changed == (a != b), "\(slot) \(a) to \(b)")
                        cases += 1
                    }
                }
            }
        }
        #expect(cases == 3 * Self.values.count * Self.values.count * 3)
    }

    /// The grid holds a pair whose fill differs under the same words and one whose words differ
    /// over the same fill, so each half of a meter's value is tested on its own.
    @Test func theGridHoldsFillOnlyAndWordsOnlyChanges() {
        let fill = (Self.meter(.all, .used(41)), Self.meter(.all, .used(41.04)))
        #expect(fill.0.valueText == fill.1.valueText && fill.0.kind != fill.1.kind)
        let words = (Self.meter(.all, .used(100)), Self.meter(.all, .used(105)))
        #expect(words.0.kind == words.1.kind && words.0.valueText != words.1.valueText)
        for (a, b) in [(Value.used(41), Value.used(41.04)), (.used(100), .used(105))] {
            var old = Self.base
            var new = Self.base
            old[.all] = a
            new[.all] = b
            #expect(
                Self.change(Self.row(old), Self.row(new)) == RowChange(meters: [.all], reset: false)
            )
        }
    }

    @Test func theResetLineCountsWhenItsWordsDifferOrItComesOrGoes() {
        for old in Self.resets {
            for new in Self.resets {
                let seen = Self.change(Self.row(reset: old), Self.row(reset: new))
                #expect(
                    seen == RowChange(meters: [], reset: old != new),
                    "\(String(describing: old)) to \(String(describing: new))")
                #expect(seen.changed == (old != new))
            }
        }
    }

    /// Every pair of All models values and reset lines: changed exactly when one differs, and the
    /// change names exactly what differs.
    @Test func aValueAndTheResetChangeTogetherOrAlone() {
        for a in Self.values {
            for b in Self.values {
                for r1 in Self.resets {
                    for r2 in Self.resets {
                        var old = Self.base
                        var new = Self.base
                        old[.all] = a
                        new[.all] = b
                        let seen = Self.change(Self.row(old, reset: r1), Self.row(new, reset: r2))
                        #expect(seen.meters == (a == b ? [] : [.all]), "\(a) to \(b)")
                        #expect(seen.reset == (r1 != r2))
                        #expect(seen.changed == (a != b || r1 != r2), "\(a) to \(b)")
                    }
                }
            }
        }
    }

    @Test func severalMetersChangeAtOnceAndEachIsNamed() {
        for five in Self.values {
            for fable in Self.values {
                var new = Self.base
                new[.fiveHour] = five
                new[.fable] = fable
                let seen = Self.change(Self.row(), Self.row(new))
                var expected: Set<MeterSlot> = []
                if five != Self.base[.fiveHour] { expected.insert(.fiveHour) }
                if fable != Self.base[.fable] { expected.insert(.fable) }
                #expect(seen.meters == expected, "\(five) and \(fable)")
                #expect(!seen.reset)
            }
        }
    }

    /// The fields around the values: the label, email, badges, notes, sign-in note, in-use
    /// count, dim, five-hour hint and each meter's spoken words.
    static let otherFields: [(String, @Sendable (inout RowModel) -> Void)] = [
        ("label", { $0.label = "spare" }),
        ("email", { $0.email = "other@example.com" }),
        ("no email", { $0.email = nil }),
        (
            "main badge",
            {
                $0.roleBadge = "main"
                $0.isMain = true
            }
        ),
        (
            "end badge",
            {
                $0.endBadge = "ends Dec 10"
                $0.endWarns = true
            }
        ),
        ("in use", { $0.inUseText = "2 in use" }),
        ("warning note", { $0.notes = [RowNote(text: "Last read 3 h ago.", style: .warning)] }),
        ("limit note", { $0.notes = [RowNote(text: "Limited.", style: .limit)] }),
        ("dim", { $0.dimmed = true }),
        (
            "sign-in",
            {
                $0.signIn = SignInNoteModel(
                    level: .warning, text: "Sign-in ends soon.",
                    steps: StepsModel(steps: [], command: nil))
            }
        ),
        (
            "five-hour hint",
            {
                $0.fiveHourHint = FiveHourHintModel(
                    rowText: "No 5-hour limit seen since Nov 2", text: "t", command: "c")
            }
        ),
        (
            "spoken words",
            {
                guard case .meters(var m) = $0.body else { return }
                m.all.accessibilityLabel = "lab, all models, resets Fri 9:00 AM"
                m.all.accessibilityValue = "said differently"
                m.fiveHour?.accessibilityLabel = "lab, 5 hours, resets 3:00 PM"
                $0.body = .meters(m)
            }
        ),
    ]

    @Test func noFieldAroundTheValuesEverCounts() {
        var cases = 0
        for (name, vary) in Self.otherFields {
            for value in Self.values {
                for reset in Self.resets {
                    var values = Self.base
                    values[.all] = value
                    let row = Self.row(values, reset: reset)
                    var varied = row
                    vary(&varied)
                    #expect(varied != row, "\(name) changes nothing to test")
                    #expect(Self.change(row, varied) == .none, "\(name) at \(value)")
                    #expect(Self.change(varied, row) == .none, "\(name) back at \(value)")
                    cases += 1
                }
            }
        }
        #expect(cases == Self.otherFields.count * Self.values.count * 3)
    }

    /// A field around the values neither hides a value's change nor adds to it.
    @Test func aFieldChangedWithAValueLeavesExactlyTheValuesChange() {
        for (name, vary) in Self.otherFields {
            for a in Self.values {
                for b in Self.values {
                    var old = Self.base
                    var new = Self.base
                    old[.all] = a
                    new[.all] = b
                    var varied = Self.row(new, reset: Self.resets[2])
                    vary(&varied)
                    let plain = Self.change(Self.row(old), Self.row(new, reset: Self.resets[2]))
                    #expect(Self.change(Self.row(old), varied) == plain, "\(name): \(a) to \(b)")
                }
            }
        }
    }

    static var gridRows: [RowModel] {
        var rows: [RowModel] = []
        for slot in MeterSlot.allCases {
            for value in values {
                for reset in resets {
                    var v = base
                    v[slot] = value
                    rows.append(row(v, reset: reset))
                }
            }
        }
        return rows
    }

    @Test func aRowThatAppearsOrGoesChangesNothing() {
        #expect(RowChange.between(nil, nil) == .none)
        for row in Self.gridRows {
            let values = RowValues.of(row)
            #expect(values != nil)
            #expect(RowChange.between(nil, values) == .none)
            #expect(RowChange.between(values, nil) == .none)
        }
    }

    static let error = ErrorModel(
        title: "Login rejected", text: "Sign in again.",
        steps: StepsModel(steps: ["Open Terminal."], command: "agent-balancer login lab"))

    @Test func anErrorOrANoteHasNoValuesAndASwitchOfBodyChangesNothing() {
        var errorRow = Self.row()
        errorRow.body = .error(Self.error)
        var noteRow = Self.row()
        noteRow.body = .note("Reading accounts")
        #expect(RowValues.of(errorRow) == nil)
        #expect(RowValues.of(noteRow) == nil)
        let others = [errorRow, noteRow]
        for row in Self.gridRows {
            for other in others {
                #expect(Self.change(row, other) == .none)
                #expect(Self.change(other, row) == .none)
            }
        }
        #expect(Self.change(errorRow, noteRow) == .none)
        var otherError = errorRow
        otherError.body = .error(
            ErrorModel(title: "Token missing", text: "", steps: Self.error.steps))
        #expect(Self.change(errorRow, otherError) == .none)
    }

    /// A meter that only one side draws, such as a five-hour meter a refresh first shows, never
    /// counts itself; the meters both sides draw still do.
    @Test func aMeterOnlyOneSideDrawsNeverCountsButTheOthersStillDo() {
        for slot in [MeterSlot.fiveHour, .fable] {
            for shown in Self.values {
                for all in Self.values {
                    var with = Self.base
                    with[slot] = shown
                    var without = Self.base
                    without[slot] = nil
                    without[.all] = all
                    let expected: Set<MeterSlot> = all == Self.base[.all] ? [] : [.all]
                    #expect(Self.change(Self.row(with), Self.row(without)).meters == expected)
                    #expect(Self.change(Self.row(without), Self.row(with)).meters == expected)
                }
            }
        }
    }

    @Test func theChangeIsTheSameBothWaysAndNoneFromARowToItself() {
        let rows = Self.gridRows
        for a in rows {
            #expect(Self.change(a, a) == .none)
            for b in rows {
                #expect(Self.change(a, b) == Self.change(b, a))
            }
        }
    }

    @Test func theValuesAreEachMetersFillAndWordsAndTheResetLine() throws {
        let values = try #require(RowValues.of(Self.row()))
        #expect(Set(values.meters.keys) == Set(MeterSlot.allCases))
        for slot in MeterSlot.allCases {
            let meter = Self.meter(slot, Self.base[slot] ?? .estimate)
            #expect(
                values.meters[slot] == RowValues.Meter(kind: meter.kind, valueText: meter.valueText)
            )
        }
        #expect(values.resetText == Self.resets[1])
        var allOnly = Self.base
        allOnly[.fiveHour] = nil
        allOnly[.fable] = nil
        let one = try #require(RowValues.of(Self.row(allOnly, reset: nil)))
        #expect(Set(one.meters.keys) == [.all])
        #expect(one.resetText == nil)
    }

    // MARK: Rows the menu builds

    static func status(
        used: Double, five: Double = 20, reset: String = "2026-11-13T17:00:00Z",
        generated: String = "2026-11-09T21:11:00Z", age: Int = 120, inUse: Int = 0,
        email: String = "lab@example.com", fiveReset: String = "2026-11-09T23:00:00Z"
    ) -> String {
        """
        { "schemaVersion": 1, "generatedAt": "\(generated)", "banner": null,
          "settings": { "showFable": true },
          "next": { "all": { "label": "lab", "reason": "r" }, "fable": { "label": null, "reason": "r" } },
          "accounts": [
            { "label": "lab", "email": "\(email)", "role": "pool", "state": "ok",
              "weekly": { "usedPercent": \(used), "resetsAt": "\(reset)", "source": "probe" },
              "fiveHour": { "usedPercent": \(five), "resetsAt": "\(fiveReset)" },
              "fable": { "usedPercent": 12.0, "resetsAt": "\(reset)", "source": "probe" },
              "readingsAge": \(age), "inUse": { "count": \(inUse), "sessions": [] } } ] }
        """
    }

    /// The header's "Updated" words and the row the menu builds from `json`.
    static func built(_ json: String, minutesLater: Double = 0) throws -> (
        updated: String?, row: RowModel
    ) {
        let now = ISO8601DateFormatter().date(from: "2026-11-09T21:13:00Z")!
        let screen = MenuBuilder.screen(
            MenuInputs(
                configExists: true, cliFound: true, cliTried: ["/x/agent-balancer"],
                status: StatusSnapshot.parse(Data(json.utf8)),
                now: now.addingTimeInterval(minutesLater * 60), backgroundMinutes: 60))
        guard case .accounts(let accounts) = screen else {
            throw RowsUnavailable(screen: "\(screen)")
        }
        return (accounts.updatedText, try #require(accounts.rows.first))
    }

    struct RowsUnavailable: Error {
        let screen: String
    }

    /// The same check on rows the menu builds from a status file: a new reading changes its
    /// meter and a later reset time the reset line, while the header's "Updated" words, a stale
    /// reading's dim, the in-use count and the email change nothing.
    @Test func rowsTheMenuBuildsChangeOnlyByTheirValues() throws {
        let before = try Self.built(Self.status(used: 41))
        #expect(RowValues.of(before.row)?.meters.count == 3)
        let reading = try Self.built(Self.status(used: 44.5)).row
        #expect(Self.change(before.row, reading) == RowChange(meters: [.all], reset: false))
        let five = try Self.built(Self.status(used: 41, five: 35)).row
        #expect(Self.change(before.row, five) == RowChange(meters: [.fiveHour], reset: false))
        let later = try Self.built(Self.status(used: 41, reset: "2026-11-14T17:00:00Z")).row
        #expect(Self.change(before.row, later) == RowChange(meters: [], reset: true))
        for header in [
            try Self.built(Self.status(used: 41), minutesLater: 3),
            try Self.built(Self.status(used: 41, generated: "2026-11-09T21:05:00Z")),
        ] {
            #expect(header.updated != before.updated, "\(String(describing: header.updated))")
            #expect(Self.change(before.row, header.row) == .none)
        }
        for same in [
            try Self.built(Self.status(used: 41, age: 8000)).row,
            try Self.built(Self.status(used: 41, inUse: 2)).row,
            try Self.built(Self.status(used: 41, email: "new@example.com")).row,
        ] {
            #expect(same != before.row, "a variation that changes nothing")
            #expect(Self.change(before.row, same) == .none)
        }
        #expect(try Self.built(Self.status(used: 41, age: 8000)).row.dimmed)
    }

    /// A reset that only changes its words because the day turned keeps the row still: at local
    /// midnight "5 hours resets Tue 12:30 AM" becomes "5 hours resets 12:30 AM". A reset that
    /// moves to another time still counts, in the words or not.
    @Test func aResetLineThatOnlyChangesBecauseTheDayTurnedIsNoChange() throws {
        let reset = "2026-11-10T08:30:00Z"
        // 11:50 PM and 12:10 AM in Los Angeles, either side of midnight.
        let before = try Self.built(Self.status(used: 41, fiveReset: reset), minutesLater: 637)
        let after = try Self.built(Self.status(used: 41, fiveReset: reset), minutesLater: 657)
        #expect(RowValues.of(before.row)?.resetText?.contains("Tue 12:30 AM") == true)
        #expect(RowValues.of(after.row)?.resetText?.contains("Tue") == false)
        #expect(Self.change(before.row, after.row) == .none)
        #expect(Self.change(after.row, before.row) == .none)
        let moved = try Self.built(
            Self.status(used: 41, fiveReset: "2026-11-10T08:45:00Z"), minutesLater: 657)
        #expect(Self.change(after.row, moved.row) == RowChange(meters: [], reset: true))
        // A reset that comes or goes is a change.
        var bare = Self.base
        bare[.fiveHour] = nil
        #expect(Self.change(before.row, Self.row(bare, reset: nil)).reset)
    }
}
