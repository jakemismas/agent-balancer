import Foundation

/// A Codex account's limit as one reading shows it, and the one event that records its start or
/// its end.
public struct CodexLimit: Equatable, Sendable {
    public var window: String?
    public var resetsAt: Date?

    /// The limit a reading shows, or nil. The vendor saying ordinary use is closed counts, and so
    /// does a window at or past `limitedAtPercent`, as the picker leaves such an account out.
    public static func judge(_ reading: Reading, limitedAtPercent: Int) -> CodexLimit? {
        var over: [(String, WindowReading)] = []
        for name in [WindowName.sevenDay, WindowName.fiveHour] {
            if let w = reading.windows[name], w.usedPercent >= Double(limitedAtPercent) {
                over.append((name, w))
            }
        }
        let latest = over.max { ($0.1.resetsAt ?? .distantPast) < ($1.1.resetsAt ?? .distantPast) }
        if let latest { return CodexLimit(window: latest.0, resetsAt: latest.1.resetsAt) }
        if reading.allowed == false {
            return CodexLimit(window: nil, resetsAt: reading.sevenDay?.resetsAt)
        }
        return nil
    }

    /// The spelling the events and the Claude path use for a window.
    static func eventWindow(_ name: String) -> String {
        name == WindowName.sevenDay ? "weekly" : name == WindowName.fiveHour ? "fiveHour" : name
    }

    /// Appends `limited` when `limit` is set and the last event of the account is not already a
    /// hit, and `limit_cleared` when it is nil and the last event is a hit. Best effort: a busy
    /// history lock or a file the writer refuses records nothing and never fails the run.
    static func record(account: Account, limit: CodexLimit?, context: ToolContext, now: Date) {
        let plan = NoFollowWriter.Plan(
            step: "limit record",
            targets: [
                .file(Layout.locksFolders, StatusBuilder.lockName, [.lock]),
                .file(
                    Layout.stateFolders, EventLog.fileName, [.read, .replace, .append],
                    readLimit: EventLog.readLimit),
                .folder(Layout.stateFolders, [.create]),
            ])
        let writer = NoFollowWriter(root: context.dataRoot)
        NoFollowWriter.run(context.dataRoot, plan) {
            do {
                guard
                    let lock = try writer.acquireLock(
                        folders: Layout.locksFolders, name: StatusBuilder.lockName, wait: 10)
                else { return }
                defer { lock.release() }
                let log = EventLog(context: context)
                let last = try log.read().events.last {
                    $0.accountKey == account.accountKey
                        && [EventType.limited, EventType.limitCleared].contains($0.type)
                }
                let hit = last?.type == EventType.limited
                func draft(_ type: String, _ window: String?, _ at: Date?, _ text: String)
                    -> EventDraft
                {
                    EventDraft(
                        label: account.label, accountKey: account.accountKey, type: type,
                        code: nil, window: window, resetsAt: at, notBefore: nil, text: text)
                }
                if let limit, !hit {
                    try log.append(
                        [
                            draft(
                                EventType.limited, limit.window.map(eventWindow), limit.resetsAt,
                                "Limited until \(Picker.shortTime(limit.resetsAt, now: now)).")
                        ], now: now)
                } else if limit == nil, hit {
                    try log.append(
                        [
                            draft(
                                EventType.limitCleared, last?.window.map(eventWindow),
                                last?.resetsAt,
                                "Limit cleared.")
                        ], now: now)
                }
            } catch {
                return
            }
        }
    }
}
