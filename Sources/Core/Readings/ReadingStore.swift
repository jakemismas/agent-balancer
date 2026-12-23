import Foundation

/// The reading cache: one file per account under `state/readings/`, merged by the rule of
/// docs/ARCHITECTURE.md section 6.3. Callers hold the account's lock while they record.
public struct ReadingStore: Sendable {
    public let context: ToolContext
    private let reader: NoFollowReader
    private let writer: NoFollowWriter

    /// Called once after each probe of a token account that gave a reading. The refresher sets it
    /// to the duplicate check of docs/ARCHITECTURE.md section 4A.4; by default it does nothing.
    public var afterProbe: @Sendable (_ label: String, _ reading: Reading) -> Void = { _, _ in }

    public init(context: ToolContext) {
        self.context = context
        self.reader = NoFollowReader(root: context.dataRoot)
        self.writer = NoFollowWriter(root: context.dataRoot)
    }

    /// The saved reading, or nil when there is none, the file does not decode, or it names a
    /// source no reader writes (`ReadingSource.known`). Nil is the fail-safe: the account then
    /// shows no reading and the next good reading replaces the file. A reset time that does not
    /// decode reads as unknown, and a window with a use outside 0 to 100 is dropped, so one bad
    /// value never erases the rest.
    public func load(label: String) throws -> Reading? {
        guard
            let data = try reader.read(
                folders: Layout.readingsFolders, name: Layout.readingName(label))
        else { return nil }
        return Self.reading(in: data)
    }

    /// The reading `data` holds, or nil when it does not decode or names a source no reader
    /// writes.
    static func reading(in data: Data) -> Reading? {
        guard
            let reading = try? BoundedJSON.decode(
                Reading.self, from: data, using: Reading.decoder()),
            ReadingSource.known.contains(reading.source)
        else { return nil }
        return reading.sanitized()
    }

    /// Writes `reading` over the stored file and logs nothing, for a step that only moves or
    /// updates a reading, such as a rename. A reader saves what it read with `saveFromReader`.
    public func save(_ reading: Reading, label: String) throws {
        let data = try Reading.encoder().encode(reading) + Data([0x0A])
        try writer.put(data, folders: Layout.readingsFolders, name: Layout.readingName(label))
    }

    /// A reader's `save` of what it read: when the file it replaces was there and `load` does not
    /// read it as a reading, the tool log gets one line. `load` and `save` log nothing, so neither
    /// a status poll nor a rename adds that line.
    func saveFromReader(_ reading: Reading, label: String) throws {
        let name = Layout.readingName(label)
        let replacesOther: Bool
        do {
            replacesOther =
                try reader.read(folders: Layout.readingsFolders, name: name).map {
                    Self.reading(in: $0) == nil
                } ?? false
        } catch {
            replacesOther = true
        }
        try save(reading, label: label)
        if replacesOther { StatusBuilder.log(context, Self.replacedText(label)) }
    }

    /// The tool log's line for a reader's save that replaced a stored file that was not a reading.
    static func replacedText(_ label: String) -> String {
        "replaced the stored reading of \(label), which was not a reading this tool writes"
    }

    /// Deletes the stored reading of `label`. A missing file counts as deleted, and so does an
    /// entry that `load` never reads as a reading, such as a link. A file still there that `load`
    /// reads, or cannot read now, throws a text that names the readings folder and, when the
    /// writer's checks see it, what keeps the delete, so no change goes on as if the reading were
    /// gone.
    public func delete(label: String) throws {
        let name = Layout.readingName(label)
        if try writer.removeOwnRegularFile(folders: Layout.readingsFolders, name: name) { return }
        guard stays(label: label, name: name) else { return }
        let lead = Messages.readingNotDeleted(
            label, in: NoFollowWriter.place(Layout.readingsFolders))
        do {
            try requireChangeable(labels: [label])
        } catch {
            // The writer's checks name what keeps the delete, with its fix.
            let refusal = ToolError.text(of: error)
            throw ToolError(lead + " " + refusal)
        }
        throw ToolError(lead)
    }

    /// `delete`, for a change that saves nothing when the delete throws: its text then also says
    /// that nothing was changed.
    /// Returns a step that puts the deleted reading back, for a save that then fails; it returns
    /// false when it could not, and never throws.
    @discardableResult
    public func deleteBeforeChange(label: String) throws -> () -> Bool {
        let name = Layout.readingName(label)
        let kept = (try? reader.read(folders: Layout.readingsFolders, name: name))
            .flatMap { $0 }.flatMap { Self.reading(in: $0) == nil ? nil : $0 }
        do {
            try delete(label: label)
        } catch {
            throw ToolError.adding("Nothing was changed.", to: error)
        }
        return {
            guard let kept else { return false }
            return (try? self.writer.put(kept, folders: Layout.readingsFolders, name: name))
                != nil
        }
    }

    /// Whether what is at the reading's name, before a delete or after it, may be read as a
    /// reading: one `load` reads, or a file of the user's or a name `lstat` cannot check that
    /// `load` cannot read now, which may hold one.
    private func stays(label: String, name: String) -> Bool {
        do {
            return try load(label: label) != nil
        } catch {
            do {
                guard let left = try writer.checkedInfo(folders: Layout.readingsFolders, name: name)
                else { return false }
                return left.isRegularFile && left.ownedByUser
            } catch {
                return true
            }
        }
    }

    /// Throws, before a step that saves or deletes the readings of `labels`, the refusal that
    /// step would meet: the writer's checks of `state/readings` and of each reading file there.
    func requireChangeable(labels: [String]) throws {
        try writer.requireWritable(
            folders: Layout.readingsFolders, replacing: labels.map(Layout.readingName))
    }

    /// `requireChangeable` for a step that deletes the reading of `label`, when what is there may
    /// be read as a reading, so a delete that would throw refuses before the step changes anything.
    func requireDeletable(label: String) throws {
        guard stays(label: label, name: Layout.readingName(label)) else { return }
        try requireChangeable(labels: [label])
    }

    /// The refusal of a reply with no 5-hour use while one is stored. It names the setting, which
    /// a person may type at once; a pool account the tool decides is taken off the window without
    /// it once the readings and a witness allow (`NoLimitDetection`). The status keeps the text,
    /// so it holds no label, which a rename would make wrong.
    static let noFiveHourText =
        ProbeReader.noFiveHour
        + " If the plan has no 5-hour limit, run `\(FiveHourSuggestion.command(label: "<label>"))` in Terminal."

    /// Merges a probe reading into the stored one and saves it. `callsHook` is true for a token
    /// account. A reading with no weekly use, or with no 5-hour use while one is stored, is refused
    /// with `check_failed` and nothing is saved (docs/ARCHITECTURE.md section 6.2). When `noLimit`,
    /// the account's setting, lists `five_hour`, the stored 5-hour window goes instead. So it does
    /// when `auto` is given, the readings show a plan without the limit and another account still
    /// shows a window; until then the reply is noted in the history as one more reading without
    /// a window, and refused as before.
    @discardableResult
    public func record(
        _ incoming: Reading, label: String, callsHook: Bool, fable: FableSettings,
        noLimit: [String]? = nil, auto: @autoclosure () -> NoLimitDetection.Auto? = nil,
        now: Date
    ) throws -> Reading {
        var stored = try load(label: label)
        // This is the one place a probe reading is saved, so the check holds for every caller.
        guard incoming.sevenDay != nil else {
            throw ToolError(ProbeReader.noWeekly, code: .checkFailed)
        }
        if stored?.fiveHour != nil && incoming.fiveHour == nil {
            guard
                noLimit?.contains(WindowName.fiveHour) == true
                    || auto().map({ NoLimitDetection.takesWindowOff(incoming, auto: $0, now: now) })
                        == true
            else {
                throw ToolError(Self.noFiveHourText, code: .checkFailed)
            }
            // Out before the merge, which never drops a stored 5-hour window by itself.
            stored?.windows[WindowName.fiveHour] = nil
        }
        let merged = ReadingMerge.merge(
            stored: stored, incoming: incoming, fableSettings: fable, now: now)
        try saveFromReader(merged, label: label)
        if callsHook { afterProbe(label, merged) }
        return merged
    }

    /// Notes when a plain probe that ran failed, beside the reading it did not replace, so the
    /// next picks do not ask again at once.
    public func noteFailedCheck(label: String, at time: Date) throws {
        guard var stored = try load(label: label) else { return }
        stored.plainFailedAt = time
        try save(stored, label: label)
    }

    /// Notes when a Fable probe was tried and how it ended (`FableCheck`), so the once-a-day
    /// limit holds when it fails.
    public func noteFableAttempt(
        label: String, at time: Date, check: String = FableCheck.failed
    ) throws {
        guard var stored = try load(label: label) else { return }
        stored.fableProbedAt = time
        stored.fableCheck = check
        try save(stored, label: label)
    }

}

extension Reading {
    /// True when the plain check that ran after this reading was stored failed.
    var checkFailedAfterRead: Bool { plainFailedAt.map { $0 > readAt } ?? false }
}
