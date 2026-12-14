import Foundation

public enum MenuFormat {
    /// "Wed 9:00 AM"
    public static func when(_ date: Date) -> String {
        TimeFormat.weekdayClock(date, in: LocalTime.zone)
    }

    /// "2026-11-16" becomes "Nov 16". Anything else, which can come from a rewritten status file,
    /// goes through the display-safe pass.
    public static func day(_ isoDate: String) -> String {
        dayIfDate(isoDate) ?? Display.safe(isoDate, limit: 32)
    }

    /// "Nov 16" for a real day written `YYYY-MM-DD`, or nil for anything else.
    static func dayIfDate(_ isoDate: String) -> String? {
        guard let parts = dateParts(isoDate) else { return nil }
        let months = [
            "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec",
        ]
        return "\(months[parts.month - 1]) \(parts.day)"
    }

    static func dateParts(_ isoDate: String) -> (year: Int, month: Int, day: Int)? {
        CalendarDay.parts(isoDate)
    }

    /// How many days before an end date its badge starts to carry the warning mark.
    static let endWarningDays = 3

    /// An account's end date as the menu and the Manage list show it: "Dec 10", or "Dec 10,
    /// 2027" once it is a year or more from today either way, or with no clock, since the month
    /// and day alone would then read as a nearer day.
    public static func endDay(_ isoDate: String, now: Date?) -> String {
        guard let short = dayIfDate(isoDate), let parts = dateParts(isoDate) else {
            return day(isoDate)
        }
        if let now, let days = daysUntil(isoDate, now: now), abs(days) < 365 { return short }
        return "\(short), \(parts.year)"
    }

    /// True from 3 days before an end date on, judged by the whole date, and for a date that
    /// cannot be read or with no clock.
    public static func endWarns(_ isoDate: String, now: Date?) -> Bool {
        guard let now, let days = daysUntil(isoDate, now: now) else { return true }
        return days <= endWarningDays
    }

    /// Days from the local day of `now` to the day `isoDate` names: 0 on that day, 1 on the day
    /// before, negative once it has passed. Nil for anything but a real day.
    static func daysUntil(_ isoDate: String, now: Date) -> Int? {
        guard let end = dateParts(isoDate) else { return nil }
        var local = Calendar(identifier: .gregorian)
        local.timeZone = LocalTime.zone
        let today = local.dateComponents([.year, .month, .day], from: now)
        // Both days as UTC midnights, so a daylight saving change never moves the count.
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        guard
            let from = utc.date(
                from: DateComponents(year: today.year, month: today.month, day: today.day)),
            let to = utc.date(from: DateComponents(year: end.year, month: end.month, day: end.day))
        else { return nil }
        return utc.dateComponents([.day], from: from, to: to).day
    }

    /// "just now", "2 min ago", "2 h ago", "3 d ago"
    public static func ago(seconds: Int) -> String {
        let s = max(0, seconds)
        if s < 90 { return "just now" }
        if s < 3600 { return "\(Int((Double(s) / 60).rounded())) min ago" }
        if s < 48 * 3600 { return "\(Int((Double(s) / 3600).rounded())) h ago" }
        return "\(Int((Double(s) / 86400).rounded())) d ago"
    }

    /// How long until a moment: "45 min" under an hour, else whole hours, "5 h". Counted in
    /// seconds, so a daylight saving change or a zone change never moves it.
    public static func span(seconds: Double) -> String {
        let s = min(max(0, seconds), 1e12)
        let minutes = Int((s / 60).rounded())
        if minutes < 60 { return "\(max(1, minutes)) min" }
        return "\(Int((s / 3600).rounded())) h"
    }

    /// The time of a reset that comes within a day: "3:00 PM" on the day of `now`, else `when`.
    public static func resetWhen(_ date: Date, now: Date?) -> String {
        guard let now else { return when(date) }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = LocalTime.zone
        guard calendar.isDate(date, inSameDayAs: now) else { return when(date) }
        return TimeFormat.clock(date, in: LocalTime.zone)
    }

    /// 41.0 becomes "41%", 12.5 stays "12.5%".
    public static func percent(_ value: Double) -> String {
        let rounded = (value * 10).rounded() / 10
        if let whole = Int(exactly: rounded) { return "\(whole)%" }
        return "\(rounded)%"
    }
}
