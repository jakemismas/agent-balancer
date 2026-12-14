import Foundation

/// The one reader of a stored day written `YYYY-MM-DD`.
package enum CalendarDay {
    /// The parts of a real calendar day, or nil for any other text. `2026-02-30` and `2026-13-45`
    /// are refused. The day is checked in UTC, where every day of the calendar exists.
    package static func parts(_ text: String) -> (year: Int, month: Int, day: Int)? {
        guard text.range(of: #"\A[0-9]{4}-[0-9]{2}-[0-9]{2}\z"#, options: .regularExpression) != nil
        else { return nil }
        let numbers = text.split(separator: "-").compactMap { Int($0) }
        guard numbers.count == 3 else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeFormat.utc
        guard
            let day = calendar.date(
                from: DateComponents(year: numbers[0], month: numbers[1], day: numbers[2]))
        else { return nil }
        let back = calendar.dateComponents([.year, .month, .day], from: day)
        guard back.year == numbers[0], back.month == numbers[1], back.day == numbers[2] else {
            return nil
        }
        return (numbers[0], numbers[1], numbers[2])
    }
}
