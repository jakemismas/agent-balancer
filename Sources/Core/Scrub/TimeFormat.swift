import Foundation

/// The fixed date and time patterns the app writes, in one place. Every call names its zone:
/// `LocalTime.zone` for what a person reads, `TimeFormat.system` where the machine's own zone is
/// the rule, and `TimeFormat.utc` for stored days.
public enum TimeFormat {
    /// The machine's zone, read at each call.
    public static var system: TimeZone { TimeZone.current }

    public static var utc: TimeZone { TimeZone(identifier: "UTC") ?? .gmt }

    /// "3:00 PM"
    public static func clock(_ date: Date, in zone: TimeZone) -> String {
        string(date, "h:mm a", in: zone)
    }

    /// "Wed 3:00 PM"
    public static func weekdayClock(_ date: Date, in zone: TimeZone) -> String {
        string(date, "EEE h:mm a", in: zone)
    }

    /// "2026-11-16"
    public static func day(_ date: Date, in zone: TimeZone) -> String {
        string(date, "yyyy-MM-dd", in: zone)
    }

    /// A Gregorian, English-digit formatter for `pattern` in `zone`.
    package static func formatter(_ pattern: String, in zone: TimeZone) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = zone
        formatter.dateFormat = pattern
        return formatter
    }

    package static func string(_ date: Date, _ pattern: String, in zone: TimeZone) -> String {
        formatter(pattern, in: zone).string(from: date)
    }
}
