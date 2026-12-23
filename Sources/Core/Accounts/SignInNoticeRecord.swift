import Foundation

/// `state/signin-notices.json`: for each account label, the sign-in end the menu app last gave a
/// notice for. It holds labels and dates only. The app never writes it; `agent-balancer
/// signin-noted <label> --ends-at <instant>` does, under the pick lock like every other per-label change.
public struct SignInNoticeRecord: Sendable {
    public static let fileName = "signin-notices.json"

    struct File: Codable {
        var schemaVersion = 1
        var notified: [String: Date] = [:]
    }

    let context: ToolContext

    public init(context: ToolContext) { self.context = context }

    private var reader: NoFollowReader { NoFollowReader(root: context.dataRoot) }
    private var writer: NoFollowWriter { NoFollowWriter(root: context.dataRoot) }

    /// What a sign-in change under the data folder does for this record.
    static var targets: [NoFollowWriter.Target] {
        [
            .file(Layout.locksFolders, Layout.pickLockName, [.lock]),
            .file(Layout.stateFolders, fileName, [.read, .replace]),
            .folder(Layout.stateFolders, [.create]),
        ]
    }

    /// The recorded ends by label. A file that is missing or cannot be read as a record gives
    /// none, so a notice may repeat but is never lost to a damaged file.
    public func load() -> [String: Date] {
        guard let data = try? reader.read(folders: Layout.stateFolders, name: Self.fileName),
            let file = try? BoundedJSON.decode(File.self, from: data, using: EventLog.decoder()),
            file.schemaVersion == 1
        else { return [:] }
        return file.notified
    }

    /// Whole seconds, as the status document carries them.
    static func whole(_ date: Date) -> Date {
        Date(timeIntervalSince1970: floor(date.timeIntervalSince1970))
    }

    /// Changes the record under the plan above. Callers hold the pick lock. Writes nothing when
    /// `change` leaves the entries as they were.
    private func update(_ change: (inout [String: Date]) -> Void) throws {
        try NoFollowWriter.run(
            context.dataRoot,
            NoFollowWriter.Plan(step: "sign-in notice save", targets: Self.targets)
        ) {
            var file = File()
            if let data = try? reader.read(folders: Layout.stateFolders, name: Self.fileName),
                let found = try? BoundedJSON.decode(
                    File.self, from: data, using: EventLog.decoder()),
                found.schemaVersion == 1
            {
                file = found
            }
            let before = file.notified
            change(&file.notified)
            guard file.notified != before else { return }
            try writer.put(
                try EventLog.encoder().encode(file) + Data([0x0A]), folders: Layout.stateFolders,
                name: Self.fileName)
        }
    }

    /// Records that a notice was given for `end` on `label`, and drops entries of labels the
    /// registry no longer holds. It keeps the later of that and the stored end, unless `end` is
    /// the notice key of the sign-in the account has now: a person who signed in again with a
    /// sign-in that ends sooner has an older end stored, and this one replaces it. The caller
    /// holds the pick lock.
    public func record(
        label: String, end: Date, keeping labels: Set<String>, current: Date? = nil
    ) throws {
        try update { notified in
            let isCurrent = current.map { Self.whole($0) == Self.whole(end) } ?? false
            notified[label] =
                isCurrent ? Self.whole(end) : max(notified[label] ?? .distantPast, Self.whole(end))
            for key in Array(notified.keys) where !labels.contains(key) { notified[key] = nil }
        }
    }

    /// Drops the entry of `label`. The caller holds the pick lock.
    public func drop(label: String) throws {
        try update { $0[label] = nil }
    }

    /// Carries the entry of `old` to `new`, replacing one there. The caller holds the pick lock.
    public func move(from old: String, to new: String) throws {
        try update { notified in
            let end = notified[old]
            notified[old] = nil
            notified[new] = end
        }
    }
}

extension SignInNoticeRecord {
    /// Reads `--ends-at` as the instant status.json writes: ISO 8601, whole or fractional
    /// seconds. Anything else gives nil.
    public static func parseEndsAt(_ text: String) -> Date? {
        // The formatter ignores text after a valid prefix, so the shape is checked first.
        let shape =
            #"^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]+)?(Z|[+-][0-9]{2}:[0-9]{2})$"#
        guard text.range(of: shape, options: .regularExpression) != nil else { return nil }
        return SnapshotDates.parse(text)
    }

    /// `signin-noted`: records `end`, the instant the notice was given for, as the label's noticed
    /// end and rebuilds the status. The record keeps the later of the stored end and `end`, never
    /// the row's current end, so a sign-in made after the notice is not marked and an older end
    /// never lowers a newer one. The one exception is an `end` that is the notice key of the
    /// sign-in the account has now, which replaces a later end stored for an earlier sign-in. The
    /// return value is `end` to the second, even when the record keeps a later one. It starts no
    /// process and reads no credential. Throws a plain text for a label no account holds.
    public static func markNoticed(context: ToolContext, label: String, endsAt end: Date) throws
        -> Date
    {
        let config = try ConfigStore(context: context).loadRequired()
        guard config.account(label) != nil else {
            throw ToolError(Messages.noAccountLabelled(label))
        }
        let lock = try TokenAccounts.takeLock(context)
        defer { lock.release() }
        // The registry is read again under the lock, so a label removed meanwhile gets no entry.
        let held = try ConfigStore(context: context).loadRequired()
        guard held.account(label) != nil else {
            throw ToolError(Messages.noAccountLabelled(label))
        }
        var current: Date?
        if case .loaded(let snapshot) = StatusReader(context: context).load() {
            current = snapshot.accounts.first { $0.label == label }?.signIn?.noticeKey
        }
        try SignInNoticeRecord(context: context).record(
            label: label, end: end, keeping: Set(held.accounts.map(\.label)), current: current)
        // The rebuild can wait long for the history lock, and a launch waits for this one.
        lock.release()
        StatusBuilder.rebuildQuietly(context: context)
        return whole(end)
    }
}
