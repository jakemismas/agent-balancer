import Foundation

/// The places a row draws a meter in, top to bottom.
public enum MeterSlot: CaseIterable, Hashable, Sendable {
    case fiveHour, all, fable
}

/// The values of a row that a refresh can change: each meter's fill and its words, and the reset
/// line. The label, email, badges, notes, sign-in note, in-use count and dim are not among them.
public struct RowValues: Equatable, Sendable {
    /// One meter's fill and the words beside it.
    public struct Meter: Equatable, Sendable {
        public var kind: MeterModel.Kind
        public var valueText: String

        public init(kind: MeterModel.Kind, valueText: String) {
            self.kind = kind
            self.valueText = valueText
        }
    }

    public var meters: [MeterSlot: Meter]
    public var resetText: String?
    /// The instants the reset line names; empty for a line given only as words.
    public var resetMoments: [Date?]

    public init(meters: [MeterSlot: Meter], resetText: String?, resetMoments: [Date?] = []) {
        self.meters = meters
        self.resetText = resetText
        self.resetMoments = resetMoments
    }

    /// The values of a row that draws meters, or nil for an error or a note, which have none.
    public static func of(_ row: RowModel) -> RowValues? {
        guard case .meters(let m) = row.body else { return nil }
        let drawn: [(MeterSlot, MeterModel?)] = [
            (.fiveHour, m.fiveHour), (.all, m.all), (.fable, m.fable),
        ]
        var meters: [MeterSlot: Meter] = [:]
        for case (let slot, let meter?) in drawn {
            meters[slot] = Meter(kind: meter.kind, valueText: meter.valueText)
        }
        return RowValues(meters: meters, resetText: m.resetText, resetMoments: m.resetMoments)
    }
}

/// Which values of a row a refresh changed.
public struct RowChange: Equatable, Sendable {
    /// The meters whose fill or words changed.
    public var meters: Set<MeterSlot>
    /// True when the reset line's instants changed, or the line came or went. A line whose words
    /// changed with the same instants, as at midnight, did not change.
    public var reset: Bool

    public init(meters: Set<MeterSlot>, reset: Bool) {
        self.meters = meters
        self.reset = reset
    }

    public static let none = RowChange(meters: [], reset: false)

    /// True when any value changed.
    public var changed: Bool { !meters.isEmpty || reset }

    /// What changed from `old` to `new`. A row that appears or goes, or that has no meters on
    /// either side, changes nothing, and neither does a meter that only one side draws: each
    /// draws without motion.
    public static func between(_ old: RowValues?, _ new: RowValues?) -> RowChange {
        guard let old, let new else { return .none }
        let meters = MeterSlot.allCases.filter { slot in
            guard let before = old.meters[slot], let after = new.meters[slot] else { return false }
            return before != after
        }
        let reset =
            old.resetMoments.isEmpty && new.resetMoments.isEmpty
            ? old.resetText != new.resetText
            : old.resetMoments != new.resetMoments
                || (old.resetText == nil) != (new.resetText == nil)
        return RowChange(meters: Set(meters), reset: reset)
    }
}
