import Foundation

/// The merge rule of docs/ARCHITECTURE.md section 6.3.
public enum ReadingMerge {
    /// True when two reset times are the same window: equal to the minute, or both unknown.
    static func sameWindow(_ a: Date?, _ b: Date?) -> Bool {
        switch (a, b) {
        case (nil, nil): return true
        case (let x?, let y?):
            return (x.timeIntervalSince1970 / 60).rounded(.down)
                == (y.timeIntervalSince1970 / 60).rounded(.down)
        default: return false
        }
    }

    /// The windows a pick judges an account by: `five_hour`, `seven_day` and the Fable window.
    static let readByPick: Set<String> = WindowName.picker.union([WindowName.fable])

    /// Within one window a single reading never lowers the stored use. A reading with the stored
    /// use or a higher one gives the window its own `readAt`; a lower one changes neither. A
    /// reading of another window replaces the stored one only when the stored window's reset time
    /// has passed and the new reset time is later. A claim that the window reset early is
    /// discarded, except that a window in `readByPick` takes the stored use or a higher one, with
    /// its `readAt`, and the reply's reset time when that is still ahead. A reply whose reset time
    /// had passed changes nothing in a stored window with a later one. The second low reading in a
    /// row replaces the window (`held`). A stored reset time beyond what the window allows
    /// (`ResetBounds`) is not trusted, so a later valid reading replaces it.
    public static func window(
        stored: WindowReading?, incoming: WindowReading, now: Date, name: String
    ) -> WindowReading {
        guard let stored else { return incoming }
        if let reset = stored.resetsAt, reset > ResetBounds.storedCeiling(window: name, now: now) {
            return incoming
        }
        if sameWindow(stored.resetsAt, incoming.resetsAt) {
            return incoming.usedPercent >= stored.usedPercent
                ? incoming : held(stored, after: incoming)
        }
        guard let storedReset = stored.resetsAt else { return incoming }
        if storedReset <= now, (incoming.resetsAt ?? .distantFuture) > storedReset {
            return incoming
        }
        // An ended window's use says nothing about the window after it.
        if let ended = incoming.resetsAt, ended <= now, ended < storedReset { return stored }
        // A held window never shows a pick less use than the newest reply gives, and a reply with
        // the same use keeps it fresh. A reset time that is still ahead and comes from a later
        // reading moves the window's day, because a higher use cannot free a full account.
        if readByPick.contains(name), incoming.usedPercent >= stored.usedPercent {
            let ahead = incoming.resetsAt.flatMap { $0 > now ? $0 : nil }
            let moved = incoming.readAt > stored.readAt ? ahead : nil
            return WindowReading(
                usedPercent: incoming.usedPercent, resetsAt: moved ?? storedReset,
                readAt: incoming.readAt)
        }
        return held(stored, after: incoming)
    }

    /// How long after the first low reading in a row another one proves an early reset.
    static let earlyResetGap: TimeInterval = 5 * 60

    /// The stored window after a reading that the rules of `window` do not take. The service can
    /// put a use back before its reset time, but one low reading can also be its mistake. So the
    /// first one in a row leaves only its time, and a later one replaces the window.
    private static func held(_ stored: WindowReading, after reading: WindowReading)
        -> WindowReading
    {
        if resetEarly(stored, shownBy: reading) { return reading }
        var kept = stored
        if reading.usedPercent >= stored.usedPercent {
            kept.lowerSince = nil
        } else if reading.readAt != stored.readAt {
            // Two entries of one reply share one time, so they never count as two readings. A
            // stored time ahead of this one came from a clock that was set back since.
            kept.lowerSince = min(stored.lowerSince ?? .distantFuture, reading.readAt)
        }
        return kept
    }

    /// True when `reading` shows less use than `stored` holds, as every reading has since one at
    /// least `earlyResetGap` before it.
    private static func resetEarly(_ stored: WindowReading, shownBy reading: WindowReading) -> Bool
    {
        guard let since = stored.lowerSince, reading.usedPercent < stored.usedPercent else {
            return false
        }
        return reading.readAt.timeIntervalSince(since) >= earlyResetGap
    }

    /// The points of weekly use that only an early reset takes back. A smaller fall that leaves
    /// half of the use or more can also be a correction by the service.
    static let earlyResetFall = 5.0

    /// Drops the Fable reading of the week that `reply` replaced early, and makes a Fable probe
    /// due. Fable use counts in the week, so a reading from before the first low one is of the old
    /// week. A later one is too, but only when the weekly use fell again after it. A fall that can
    /// be a correction leaves the reading as it is: one mistaken Fable reply after a small dip of
    /// the week must not free an account that is at its Fable limit.
    private static func dropFable(
        of week: WindowReading, replacedBy reply: WindowReading, from result: inout Reading
    ) {
        guard let fable = result.fable, fable.source == ReadingSource.probe,
            let since = week.lowerSince
        else { return }
        let before = (fable.readAt ?? .distantPast) < since
        let used = before ? week.usedPercent : (fable.weeklyUsedPercentAtRead ?? week.usedPercent)
        if used - reply.usedPercent >= earlyResetFall || reply.usedPercent < used / 2
            || (before && !sameWindow(week.resetsAt, reply.resetsAt))
        {
            result.fable = nil
            result.fableProbedAt = nil
            result.fableCheck = nil
        }
    }

    /// The reading to save after `incoming`, given what was stored. `fableSettings` decides
    /// whether a Fable probe reading is kept or the section 7.4 estimate takes its place. Stored
    /// windows that `incoming` does not carry are evicted by `evict`. The store calls this only to
    /// save a probe reading that passed its checks.
    public static func merge(
        stored: Reading?, incoming: Reading, fableSettings: FableSettings, now: Date
    ) -> Reading {
        var result = Reading(
            source: incoming.source, readAt: incoming.readAt,
            windows: stored?.windows ?? [:], fable: stored?.fable,
            fableProbedAt: stored?.fableProbedAt)
        result.fableCheck = stored?.fableCheck
        // The token the probe ran with, never one the stored reading was made with.
        result.tokenStamp = incoming.tokenStamp
        for (name, window) in incoming.windows {
            result.windows[name] = Self.window(
                stored: result.windows[name], incoming: window, now: now, name: name)
        }
        result.windows = evict(result.windows, carried: Set(incoming.windows.keys), now: now)
        if let week = stored?.sevenDay, let reply = incoming.sevenDay,
            resetEarly(week, shownBy: reply)
        {
            dropFable(of: week, replacedBy: reply, from: &result)
        }
        if let probed = incoming.fable, probed.source == ReadingSource.probe {
            result.fable = mergeFable(stored: result.fable, incoming: probed, now: now)
        }
        if let at = incoming.fableProbedAt { result.fableProbedAt = at }
        return withFableFallback(result, settings: fableSettings)
    }

    /// How long a stored window that no reading carries stays: longer than the longest window a
    /// reset time may span (31 days plus the slack), so a window whose reset may still be ahead
    /// is never dropped.
    static let evictAfter: TimeInterval = WindowName.otherLength + 86_400

    /// The most stored window names kept besides `five_hour` and `seven_day`.
    static let maxStoredOtherWindows = WindowName.maxOthers

    /// The stored windows minus those `carried` leaves out whose value a reading last showed more
    /// than `evictAfter` before `now`, or more than 60 seconds after it. Of the rest, at most
    /// `maxStoredOtherWindows` names other than `five_hour` and `seven_day` stay: the carried
    /// names first, then the newest `readAt`, then name order.
    static func evict(_ windows: [String: WindowReading], carried: Set<String>, now: Date)
        -> [String: WindowReading]
    {
        var kept = windows.filter { name, window in
            if carried.contains(name) { return true }
            // Every saved probe reading carries seven_day and any stored five_hour, so this never
            // decides anything; it keeps a later change from evicting a window the picker reads.
            if WindowName.picker.contains(name) { return true }
            let age = now.timeIntervalSince(window.readAt)
            return age <= evictAfter && age >= -60
        }
        let others = kept.keys.filter { !WindowName.picker.contains($0) }
        guard others.count > maxStoredOtherWindows else { return kept }
        let order = others.sorted { a, b in
            let (carriedA, carriedB) = (carried.contains(a), carried.contains(b))
            if carriedA != carriedB { return carriedA }
            let (readA, readB) = (kept[a]?.readAt ?? .distantPast, kept[b]?.readAt ?? .distantPast)
            if readA != readB { return readA > readB }
            return a < b
        }
        for name in order.dropFirst(maxStoredOtherWindows) { kept[name] = nil }
        return kept
    }

    /// The Fable reading follows `window`. The reply that gives it its use gives it its time and
    /// weekly use too, which the Fable age and rise rules of a pick count from (section 7.4).
    static func mergeFable(stored: FableReading?, incoming: FableReading, now: Date)
        -> FableReading
    {
        guard let stored, stored.source == ReadingSource.probe, let storedUsed = stored.usedPercent,
            let used = incoming.usedPercent
        else { return incoming }
        var old = WindowReading(
            usedPercent: storedUsed, resetsAt: stored.resetsAt,
            readAt: stored.readAt ?? .distantPast)
        old.lowerSince = stored.lowerSince
        let new = WindowReading(
            usedPercent: used, resetsAt: incoming.resetsAt, readAt: incoming.readAt ?? now)
        let kept = window(stored: old, incoming: new, now: now, name: WindowName.fable)
        old.lowerSince = kept.lowerSince
        if kept == old {
            // The stored reading stands; only the time of a low reading may have come or gone.
            var held = stored
            held.lowerSince = kept.lowerSince
            return held
        }
        // A held window keeps its reset time; the use, its time and the weekly use come from the
        // reply.
        var merged = incoming
        merged.resetsAt = kept.resetsAt
        return merged
    }

    /// An account with no Fable probe reading, or with `fable.probe` off, carries the estimate
    /// from its weekly reading, with `source` `estimate`.
    static func withFableFallback(_ reading: Reading, settings: FableSettings) -> Reading {
        var out = reading
        let hasProbe = out.fable?.source == ReadingSource.probe
        if hasProbe && settings.probe { return out }
        if let weekly = out.sevenDay {
            out.fable = FableReading.estimate(
                weeklyUsedPercent: weekly.usedPercent,
                capPercentOfWeekly: settings.capPercentOfWeekly)
        } else {
            out.fable = nil
        }
        return out
    }
}
