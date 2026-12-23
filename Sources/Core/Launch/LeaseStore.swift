import Foundation

/// One open pick: an internal id, the label, the model and the time.
public struct Lease: Codable, Equatable, Sendable {
    public var id: String
    public var label: String
    public var model: String
    public var at: Date

    public init(id: String, label: String, model: String, at: Date) {
        self.id = id
        self.label = label
        self.model = model
        self.at = at
    }
}

struct LeaseFile: Codable {
    var schemaVersion: Int
    var leases: [Lease]
}

/// The leases the last `LeaseStore.current` left out because they are older than its
/// `leaseMinutes`, and the time it judged them at.
private final class EndedLeases: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: (leases: [Lease], at: Date) = ([], .distantPast)
    var value: (leases: [Lease], at: Date) {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}

/// `state/leases.json`. Callers hold `locks/pick.lock` while they load and save. A store that saves
/// is the one that loaded: `save` keeps the ended leases a pick still counts (`counted`), which
/// `current` left out of its answer.
public struct LeaseStore: Sendable {
    public let context: ToolContext
    private let reader: NoFollowReader
    private let writer: NoFollowWriter
    private let ended = EndedLeases()

    public init(context: ToolContext) {
        self.context = context
        self.reader = NoFollowReader(root: context.dataRoot)
        self.writer = NoFollowWriter(root: context.dataRoot)
    }

    /// The open leases: those younger than `leaseMinutes`. One dated in the future is kept open
    /// when it is within `leaseMinutes` ahead, so a clock set back does not drop it. A lease file
    /// that is there but does not decode, or has another schema version, throws: reading it as no
    /// leases would let picks pile onto one account.
    public func current(now: Date, leaseMinutes: Int) throws -> [Lease] {
        guard let data = try reader.read(folders: Layout.stateFolders, name: Layout.leasesName)
        else { return [] }
        guard
            let file = try? BoundedJSON.decode(
                LeaseFile.self, from: data, using: Reading.decoder()),
            file.schemaVersion == 1
        else {
            throw ToolError(
                "state/leases.json cannot be read, so the open picks are unknown. Fix or remove it, then try again."
            )
        }
        let span = Double(leaseMinutes) * 60
        ended.value = (
            file.leases.filter {
                now.timeIntervalSince($0.at) >= span && ConfigValidator.isValidLabel($0.label)
            }, now
        )
        return Self.openOnes(file.leases, now: now, leaseMinutes: leaseMinutes)
    }

    /// The leases a pick counts against their accounts: `open`, and each one the last `current`
    /// left out as ended that is no older than its account's stored `reading`, because that reading
    /// cannot show what its launch used. Only picks count those; an ended lease holds no launch
    /// file.
    func counted(_ open: [Lease], reading: (String) -> Reading?) -> [Lease] {
        open
            + ended.value.leases.filter { lease in
                reading(lease.label).map { lease.at >= $0.readAt } ?? false
            }
    }

    /// The open leases as `current` reads them, or nil when the lease file is there but cannot be
    /// read, does not decode or has another schema version. `uninstall` then keeps every launch
    /// file, since it cannot tell which leases are open.
    public func currentIfReadable(now: Date, leaseMinutes: Int) -> [Lease]? {
        let data: Data?
        do {
            data = try reader.read(folders: Layout.stateFolders, name: Layout.leasesName)
        } catch {
            return nil
        }
        guard let data else { return [] }
        guard
            let file = try? BoundedJSON.decode(
                LeaseFile.self, from: data, using: Reading.decoder()),
            file.schemaVersion == 1
        else { return nil }
        return Self.openOnes(file.leases, now: now, leaseMinutes: leaseMinutes)
    }

    /// The time of the newest lease the file holds, open or not, or nil when it holds none or
    /// cannot be read or decoded.
    public func newestTime() -> Date? {
        guard let data = try? reader.read(folders: Layout.stateFolders, name: Layout.leasesName),
            let file = try? BoundedJSON.decode(
                LeaseFile.self, from: data, using: Reading.decoder()),
            file.schemaVersion == 1
        else { return nil }
        return file.leases.map(\.at).max()
    }

    private static func openOnes(_ leases: [Lease], now: Date, leaseMinutes: Int) -> [Lease] {
        let span = Double(leaseMinutes) * 60
        return leases.filter {
            abs(now.timeIntervalSince($0.at)) < span && ConfigValidator.isValidLabel($0.label)
        }
    }

    /// Saves `leases`, with the ended ones the last `current` left out for as long as a reading can
    /// count, so a caller that knows only the open leases loses none that a pick still counts.
    public func save(_ leases: [Lease]) throws {
        let (left, at) = ended.value
        var kept: [Lease] = []
        if !left.isEmpty {
            let config = try? ConfigStore(context: context).load()
            let picker = config?.picker ?? PickerSettings()
            // A pick reads a Claude account again, but not one of another engine.
            let minutes = (config?.accounts ?? []).filter { $0.resolvedEngine != Engine.claude }
                .compactMap {
                    EngineTable.spec(for: $0.resolvedEngine)?.pickAgeMinutes(
                        readingMaxMinutes: picker.maxReadingAgeMinutes)
                }.max()
            let span = Double(max(minutes ?? 0, picker.maxReadingAgeMinutes)) * 60
            kept = left.filter { at.timeIntervalSince($0.at) < span }
        }
        let file = LeaseFile(schemaVersion: 1, leases: kept + leases)
        let data = try Reading.encoder().encode(file) + Data([0x0A])
        try writer.put(data, folders: Layout.stateFolders, name: Layout.leasesName)
    }

    /// Throws, before a step that saves the lease file runs, the refusal that save would meet:
    /// the writer's checks of `state/` and of the lease file there.
    func requireSaveable() throws {
        try writer.requireWritable(folders: Layout.stateFolders, replacing: [Layout.leasesName])
    }

    /// Open leases per label.
    public static func counts(_ leases: [Lease]) -> [String: Int] {
        var out: [String: Int] = [:]
        for lease in leases { out[lease.label, default: 0] += 1 }
        return out
    }
}
