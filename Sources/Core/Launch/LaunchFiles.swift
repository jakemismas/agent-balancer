import Foundation

/// One launch file a session record names: the label and the lease id from its path.
public struct LaunchRef: Hashable, Sendable {
    public let label: String
    public let leaseId: String

    public init(label: String, leaseId: String) {
        self.label = label
        self.leaseId = leaseId
    }
}

/// Launch files: `launch/<label>/<leaseId>.json`, mode 0600, one per pick (docs/ARCHITECTURE.md
/// section 4A.2). This module and `Tokens` are the only code that opens the `launch` folder.
public enum LaunchFiles {
    /// The config key that holds `LaunchSettings`.
    public static let configKey = "launch"
    static let folder = "launch"

    public static let accountVariable = "AGENT_BALANCER_ACCOUNT"
    static let accountVariablePrefix = "AGENT_BALANCER_"

    static func folders(label: String) -> [String] { [folder, label] }

    static func fileName(leaseId: String) -> String { leaseId + ".json" }

    static func isValidLeaseId(_ id: String) -> Bool {
        id.range(of: #"\Al-[0-9a-f]{8}\z"#, options: .regularExpression) != nil
    }

    /// Whether `name` is the name `fileName` gives a lease id, `l-<8 hex>.json`.
    static func isFileName(_ name: String) -> Bool {
        name.hasSuffix(".json") && isValidLeaseId(String(name.dropLast(5)))
    }

    static func makeLeaseId() -> String { "l-" + Paths.randomHex(4) }

    /// The folder that holds every launch folder. No file is opened.
    public static func rootURL(context: ToolContext) -> URL {
        context.dataRoot.appendingPathComponent(folder, isDirectory: true)
    }

    /// The absolute path of a launch file. No file is opened.
    public static func fileURL(context: ToolContext, label: String, leaseId: String) throws -> URL {
        guard ConfigValidator.isValidLabel(label), isValidLeaseId(leaseId) else {
            throw ToolError("Label or lease id is not valid.")
        }
        return context.dataRoot.appendingPathComponent(folder, isDirectory: true)
            .appendingPathComponent(label, isDirectory: true)
            .appendingPathComponent(fileName(leaseId: leaseId))
    }

    /// Writes the launch file of one pick and returns its path. The file holds the account label,
    /// the token for a token account, and the caller's checked settings. A token account whose
    /// token file cannot be used throws `token_missing` and nothing is written.
    public static func create(
        context: ToolContext, account: Account, leaseId: String, caller: CallerSettings
    ) throws -> URL {
        let url = try fileURL(context: context, label: account.label, leaseId: leaseId)
        var extra = [accountVariable: account.label]
        if account.kind == Kind.token {
            extra[ProtectedEnv.tokenVariable] = try TokenStore.read(
                context: context, label: account.label
            ).reveal()
        }
        let data = try caller.merged(extraEnv: extra)
        let writer = NoFollowWriter(root: context.dataRoot)
        try writer.prepare(folders: [folder])
        try writer.markExcludedFromBackup(folders: [folder])
        try writer.put(
            data, folders: folders(label: account.label), name: fileName(leaseId: leaseId),
            holding: account.kind == Kind.token ? "the token of '\(account.label)'" : nil)
        return url
    }

    /// What `lstat` shows at the launch file of one lease.
    public enum Presence: Equatable, Sendable {
        case there
        case missing
        /// `lstat` cannot check it, such as a file whose access list denies you `readattr`, one in
        /// a folder you cannot search, or one in a folder the folder checks refuse. It may be
        /// there and hold a token.
        case unchecked
    }

    /// Whether the launch file of that lease is there, from `lstat` alone. Nothing is read.
    static func presence(context: ToolContext, label: String, leaseId: String) -> Presence {
        do {
            let info = try NoFollowWriter(root: context.dataRoot).checkedInfo(
                folders: folders(label: label), name: fileName(leaseId: leaseId))
            return info == nil ? .missing : .there
        } catch {
            return .unchecked
        }
    }
}

/// What `pick` and `run` do with the launch file of a pick that did not finish
/// (docs/ARCHITECTURE.md section 4A.2): it is deleted, and when it is still there or cannot be
/// checked, the command's error names it and the commands that let the tool check or delete it.
extension LaunchFiles {
    /// Deletes the launch file of a pick that did not finish. Only a regular file owned by the
    /// user goes, through the no-follow writer. Returns what `command` adds to its error when the
    /// file is still there or `lstat` cannot check it, or nil when it is gone. `holdsToken` says
    /// whether the file was written with a token, and `rerun` is the command the person ran, which
    /// the text names to run again.
    static func discard(
        context: ToolContext, label: String, leaseId: String, holdsToken: Bool, command: String,
        rerun: String
    ) -> String? {
        let writer = NoFollowWriter(root: context.dataRoot)
        let dir = folders(label: label)
        let name = fileName(leaseId: leaseId)
        _ = try? writer.removeOwnRegularFile(folders: dir, name: name)
        let info: OwnFileInfo?
        do {
            info = try writer.checkedInfo(folders: dir, name: name)
        } catch {
            return notDiscardedText(
                label: label, leaseId: leaseId, holdsToken: holdsToken, checked: false,
                command: command, rerun: rerun)
        }
        guard let info, info.isRegularFile, info.ownedByUser else { return nil }
        return notDiscardedText(
            label: label, leaseId: leaseId, holdsToken: holdsToken, checked: true,
            command: command, rerun: rerun)
    }

    /// The launch file of `label` and `leaseId` as a person types it.
    static func typedFile(label: String, leaseId: String) -> String {
        typedFolder(label: label) + "/" + fileName(leaseId: leaseId)
    }

    /// What `command` adds to its error when the launch file it wrote is still there after its
    /// delete, with `checked`, or cannot be checked with `lstat`, such as one that took an entry
    /// from its folder that denies you `readattr`. The file may be a link by then, so `-h` keeps
    /// `chmod` on the entry itself, and `chmod -N` clears one whose list also denies you `read`.
    /// The folder passed the folder checks, so `chmod -h -N` opens it and clears an entry it
    /// passes on to each file written in it. A lock, an append-only flag, a folder that is not
    /// writable or a list that denies you `delete` keeps the file from being deleted. The file
    /// holds no lease, so upkeep deletes it once the tool can check and delete it (4A.6).
    static func notDiscardedText(
        label: String, leaseId: String, holdsToken: Bool, checked: Bool, command: String,
        rerun: String
    ) -> String {
        let place = typedFolder(label: label)
        let file = typedFile(label: label, leaseId: leaseId)
        let start = "The launch file `\(file)` that `\(command)` wrote"
        let end =
            " Then run your `\(rerun)` command again. The upkeep that `agent-balancer pick` and `agent-balancer refresh` run deletes the file later, as it deletes the file of any pick that holds no lease."
        guard checked else {
            let holds = holdsToken ? " and may still hold the token of '\(label)'" : ""
            return
                "\(start) could not be checked, so it was not deleted\(holds). Run `chmod -h -N \(place)` and `chmod -h -N \(file)`, or `chmod -N \(file)` if that says Permission denied. Run `chflags -h nouchg,nouappnd \(place)` first if it is locked."
                + end
        }
        let holds = holdsToken ? ", so it still holds the token of '\(label)'" : ""
        return
            "\(start) could not be deleted\(holds). Run `chmod -h -N \(place)`, `chmod -h 700 \(place)` and `chmod -h -N \(file)`, or `chmod -N \(file)` if that says Permission denied. Run `chflags -h nouchg,nouappnd \(place)` and `chflags -h nouchg,nouappnd \(file)` first if either is locked."
            + end
    }
}

extension LaunchFiles {
    private static let referencePattern = try? NSRegularExpression(
        pattern: "launch/([a-z0-9][a-z0-9-]{0,31})/(l-[0-9a-f]{8})\\.json")

    /// The launch files a piece of record text names, by the shape `launch/<label>/l-<8 hex>.json`
    /// after `\/` is unescaped. The label comes from the path, never from anything else, and the
    /// text is never kept.
    public static func references(in text: String) -> [LaunchRef] {
        guard text.contains("launch"), let pattern = referencePattern else { return [] }
        let plain = text.replacingOccurrences(of: "\\/", with: "/")
        let whole = NSRange(plain.startIndex..., in: plain)
        var found: [LaunchRef] = []
        for match in pattern.matches(in: plain, range: whole) {
            guard let label = Range(match.range(at: 1), in: plain),
                let id = Range(match.range(at: 2), in: plain)
            else { continue }
            found.append(LaunchRef(label: String(plain[label]), leaseId: String(plain[id])))
        }
        return found
    }

    /// What `lstat` shows at the named launch file. Nothing is read.
    public static func presence(context: ToolContext, ref: LaunchRef) -> Presence {
        presence(context: context, label: ref.label, leaseId: ref.leaseId)
    }
}

extension LaunchFiles {
    /// The names of the launch files this tool made for `label`: `l-<8 hex>.json`, a regular file
    /// owned by the user, directly under the label's folder. Anything else there is not ours.
    static func ownFileNames(context: ToolContext, label: String) throws -> [String] {
        guard ConfigValidator.isValidLabel(label) else { throw ToolError("Label is not valid.") }
        let writer = NoFollowWriter(root: context.dataRoot)
        let dir = folders(label: label)
        return try writer.listNames(folders: dir).filter { name in
            guard isFileName(name), let info = try? writer.info(folders: dir, name: name)
            else { return false }
            return info.isRegularFile && info.ownedByUser
        }
    }

    /// The value a tombstone holds in place of a token. It is not a token, so a session that reads
    /// the file fails to sign in instead of falling back to the stored login.
    static let tombstoneValue = "invalid"

    /// The most bytes of a launch file the tool reads.
    static let launchFileLimit = 65_536

    /// The bytes of one launch file, or nil when it cannot be read.
    private static func contents(context: ToolContext, label: String, name: String) -> Data? {
        try? NoFollowReader(root: context.dataRoot).read(
            folders: folders(label: label), name: name, limit: launchFileLimit)
    }

    /// The JSON object of launch file bytes, or nil when they do not parse or hold a zero byte,
    /// which no file the tool writes holds and another text encoding does; such a file is never
    /// parsed.
    static func object(_ data: Data) -> [String: Any]? {
        guard !data.contains(0) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    /// How the tool writes a launch file it rewrites, and a tombstone: compact JSON with sorted
    /// keys, so the same object gives the same bytes on every run, and a newline.
    static func encoded(_ object: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) + Data([0x0A])
    }

    /// The bytes `writeTombstone` writes for a launch file of `label`: the launch file's shape with
    /// the token variable set to `invalid`, the account label, and nothing else.
    static func tombstone(label: String) throws -> Data {
        try encoded(["env": [ProtectedEnv.tokenVariable: tombstoneValue, accountVariable: label]])
    }

    /// Whether `data` is byte for byte the tombstone the tool writes for a launch file of `label`.
    /// A file that only reads as one, such as one with a repeated key or another name beside the
    /// token variable, may hold a token.
    static func isTombstone(_ data: Data, label: String) -> Bool {
        (try? tombstone(label: label)) == data
    }

    private static func put(
        _ object: [String: Any], context: ToolContext, label: String, name: String
    ) throws {
        try NoFollowWriter(root: context.dataRoot).put(
            encoded(object), folders: folders(label: label), name: name)
    }

    /// Overwrites one launch file with a tombstone (`tombstone`).
    private static func writeTombstone(context: ToolContext, label: String, name: String) throws {
        try NoFollowWriter(root: context.dataRoot).put(
            tombstone(label: label), folders: folders(label: label), name: name)
    }

    /// Whether `object` has the shape of a launch file that a pick of a `login` account labelled
    /// `label` writes (`create`, `CallerSettings.merged`): no top-level key but the caller
    /// settings keys and the hooks key, the hooks key `false`, `crossSessionInbound` a string
    /// where it is there, and an `env` of strings with the account variable `label` and no other
    /// name that caller settings may not hold, so no credential name.
    static func hasPickShape(_ object: [String: Any], label: String) -> Bool {
        let keys = CallerSettings.allowedSettingsKeys.union([CallerSettings.hooksKey])
        guard Set(object.keys).isSubset(of: keys), isFalse(object[CallerSettings.hooksKey]),
            object["crossSessionInbound"].map({ $0 is String }) ?? true,
            let env = object["env"] as? [String: Any], env[accountVariable] as? String == label
        else { return false }
        return env.allSatisfy { name, value in
            value is String && (name == accountVariable || CallerSettings.mayBeEnvName(name))
        }
    }

    /// Whether `value` is the JSON `false` that `merged` writes; the number 0 is not.
    private static func isFalse(_ value: Any?) -> Bool {
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else {
            return false
        }
        return !number.boolValue
    }

    /// The object of `data` when its bytes are exactly a launch file that a pick of a `login`
    /// account labelled `label` writes: a pick's shape (`hasPickShape`) and, byte for byte, what
    /// the pick's writer gives for that object. A repeated key, another text encoding, a zero
    /// byte, other spacing or escapes, or a byte more or less makes it nil.
    static func pickAsWritten(_ data: Data, label: String) -> [String: Any]? {
        guard let object = object(data), hasPickShape(object, label: label),
            (try? CallerSettings.launchText(object)) == data
        else { return nil }
        return object
    }

    /// True when a session record names the file, or when the records could not be read cleanly.
    private static func isNamed(_ name: String, label: String, snapshot: SessionsSnapshot) -> Bool {
        !snapshot.clean
            || snapshot.named.contains(LaunchRef(label: label, leaseId: String(name.dropLast(5))))
    }

    /// What one pass of `rewriteToken` did.
    struct RewritePass: Equatable {
        /// Every file the pass looked at, so a caller that lists again stops.
        var handled = Set<String>()
        /// Files that now carry the new token.
        var rewritten = 0
        /// Files still there that the pass could not rewrite, turn into a tombstone or delete, or
        /// could no longer check. Each may keep the old token.
        var left = Set<String>()
    }

    /// Writes `token`, the one the token store just saved for `label`, into every live launch file
    /// of the label that is not in `skipping`. A tombstone is never revived, and a file that
    /// carries no token, such as one a renamed `login` account's pick left under its old label,
    /// never gains one; each is left only while its bytes are exactly what the tool wrote
    /// (`isTombstone`, `pickAsWritten`). A file that does not parse, holds a zero byte, or reads
    /// as a tombstone or as one without a token but has other bytes never keeps the old token
    /// unsaid: one a session record names (or any, when the records cannot be read cleanly)
    /// becomes a tombstone, and any other is deleted. A file the pass cannot rewrite, turn into a
    /// tombstone or delete, such as one a lock or an access list keeps, goes into `left` while it
    /// is still there, and the pass goes on with the others. Callers hold the pick lock.
    static func rewriteToken(
        context: ToolContext, label: String, token secret: TokenSecret, skipping: Set<String>,
        snapshot: SessionsSnapshot
    ) throws -> RewritePass {
        let token = secret.reveal()
        let writer = NoFollowWriter(root: context.dataRoot)
        let dir = folders(label: label)
        var pass = RewritePass()
        for name in try ownFileNames(context: context, label: label) where !skipping.contains(name)
        {
            pass.handled.insert(name)
            do {
                let data = contents(context: context, label: label, name: name)
                // A file with no token belongs to a session that runs on another sign-in.
                if let data,
                    isTombstone(data, label: label) || pickAsWritten(data, label: label) != nil
                {
                    continue
                }
                guard let data, var object = object(data),
                    var env = object["env"] as? [String: Any],
                    env[ProtectedEnv.tokenVariable] != nil,
                    env[ProtectedEnv.tokenVariable] as? String != tombstoneValue
                else {
                    if isNamed(name, label: label, snapshot: snapshot) {
                        try writeTombstone(context: context, label: label, name: name)
                    } else if !(try writer.removeOwnRegularFile(folders: dir, name: name)),
                        mayStillHold(writer, dir, name)
                    {
                        pass.left.insert(name)
                    }
                    continue
                }
                env[ProtectedEnv.tokenVariable] = token
                object["env"] = env
                try put(object, context: context, label: label, name: name)
                pass.rewritten += 1
            } catch {
                if mayStillHold(writer, dir, name) { pass.left.insert(name) }
            }
        }
        return pass
    }

    /// Whether `name` in `dir` may still hold what the tool wrote there: a regular file of the
    /// user's, or a name `lstat` cannot check. A name that is gone, or that is a link or another
    /// user's entry by now, holds no file of the tool's.
    private static func mayStillHold(_ writer: NoFollowWriter, _ dir: [String], _ name: String)
        -> Bool
    {
        do {
            guard let info = try writer.checkedInfo(folders: dir, name: name) else { return false }
            return info.isRegularFile && info.ownedByUser
        } catch {
            return true
        }
    }

    /// The names of a launch file's shape in the label's folder that are not in `handled` and
    /// may hold a token: one `lstat` cannot check, or a regular file of the user's, which a pass
    /// could not check when it listed the folder. One listing decides each name.
    static func unhandledFileNames(context: ToolContext, label: String, handled: Set<String>)
        -> [String]
    {
        let writer = NoFollowWriter(root: context.dataRoot)
        let dir = folders(label: label)
        let names = (try? writer.listNames(folders: dir)) ?? []
        return names.filter { name in
            isFileName(name) && !handled.contains(name) && mayStillHold(writer, dir, name)
        }
    }

    /// What `removeAll` did with the launch files of one label.
    struct RemovalCount: Equatable {
        var deleted = 0
        /// Files kept as tombstones: a session record names them, their lease is open, or the
        /// records could not be read cleanly. Upkeep removes them once nothing needs them.
        var tombstoned = 0
        /// Entries in the label's folder that the tool did not make. They are left alone.
        var skipped = 0
        /// Names of the writer's temporary shape still in the label's folder after the delete.
        var temporariesLeft = 0
        /// The files the writer refused to overwrite with a tombstone, each with its refusal. Each
        /// may still hold a token, whatever it reads as.
        var refused: [String: ToolError] = [:]
        /// Files of another label's open pick, such as a renamed `login` account's, left as their
        /// pick wrote them. Upkeep removes them once nothing needs them.
        var othersKept = 0
    }

    /// Deletes the temporary files the no-follow writer left in the label's folder when a write
    /// stopped before its rename; one may hold a whole launch file, token included. Callers hold
    /// the pick lock, which every writer of launch files holds. Returns how many names of that
    /// shape are still there.
    @discardableResult
    static func deleteWriterLeftovers(context: ToolContext, label: String) throws -> Int {
        guard ConfigValidator.isValidLabel(label) else { throw ToolError("Label is not valid.") }
        return try NoFollowWriter(root: context.dataRoot).removeLeftoverTemporaries(
            folders: folders(label: label))
    }

    /// How many temporary files the writer left in the launch folders of every label. Names only.
    static func writerLeftoverCount(context: ToolContext) -> Int {
        let writer = NoFollowWriter(root: context.dataRoot)
        guard let labels = try? writer.listNames(folders: [folder]) else { return 0 }
        return labels.filter(ConfigValidator.isValidLabel).reduce(0) { sum, label in
            sum + ((try? writer.leftoverTemporaries(folders: folders(label: label)).count) ?? 0)
        }
    }

    /// Clears every launch file of `label` (docs/ARCHITECTURE.md section 4A.4, Removing). A file
    /// whose lease is in `othersLeased`, the open picks of other labels, is never changed: the
    /// caller stops on one that may hold a token (`requireOthersAsWritten`), before and after
    /// this call. A file that a session record names, or whose lease in `leased` is open, or any
    /// file when the records cannot be read cleanly, becomes a tombstone and is kept; every
    /// other file is deleted. A file that cannot be overwritten or deleted stays as it is for the
    /// caller's read-back: one it could not overwrite is in `refused` with the writer's refusal,
    /// so the read-back stops on it whatever it holds, and one it could not delete stops it
    /// unless its bytes are exactly a tombstone's. The folder is listed again after each pass, so
    /// a file written meanwhile is handled too. The writer's leftover temporary files go, entries
    /// the tool did not make are counted and left alone, and the label's folder goes when nothing
    /// else is in it. A name of a launch file's shape that `lstat` cannot check is not counted as
    /// one the tool did not make: it may be a launch file, and the caller's read-back stops on
    /// it. Callers hold the pick lock.
    static func removeAll(
        context: ToolContext, label: String, snapshot: SessionsSnapshot, leased: Set<String>,
        othersLeased: Set<String> = [], keepModifiedAfter: Date? = nil
    ) throws -> RemovalCount {
        let writer = NoFollowWriter(root: context.dataRoot)
        var count = try clearFiles(
            context: context, label: label, snapshot: snapshot, leased: leased,
            othersLeased: othersLeased, keepModifiedAfter: keepModifiedAfter, keepAll: false,
            readBack: true)
        count.temporariesLeft = try deleteWriterLeftovers(context: context, label: label)
        count.skipped = try strayCount(context: context, label: label, leavingOutUnchecked: true)
        try writer.removeEmptyFolder(parent: [folder], name: label)
        return count
    }

    /// The pass of `removeAll` over the launch files themselves: each is deleted or kept as a
    /// tombstone, and with `keepAll` every one is kept. A file of `othersLeased` is never changed
    /// and counts in `othersKept`. The folder is listed again after each pass, so a file written
    /// meanwhile is handled too. With `readBack`, a file the writer refuses to overwrite with a
    /// tombstone stays as it is for the caller's read-back, and its name goes in `refused` with
    /// the refusal; otherwise the error is thrown.
    private static func clearFiles(
        context: ToolContext, label: String, snapshot: SessionsSnapshot, leased: Set<String>,
        othersLeased: Set<String> = [], keepModifiedAfter: Date?, keepAll: Bool,
        readBack: Bool = false
    ) throws -> RemovalCount {
        let writer = NoFollowWriter(root: context.dataRoot)
        var count = RemovalCount()
        var handled = Set<String>()
        let dir = folders(label: label)
        for _ in 0..<5 {
            let names = try ownFileNames(context: context, label: label).filter {
                !handled.contains($0)
            }
            if names.isEmpty { break }
            for name in names {
                handled.insert(name)
                // A renamed account's session may still start from the file its pick left here.
                if othersLeased.contains(String(name.dropLast(5))) {
                    count.othersKept += 1
                    continue
                }
                let young =
                    keepModifiedAfter.map { limit in
                        ((try? writer.info(folders: dir, name: name))?.modified ?? .distantFuture)
                            > limit
                    } ?? false
                if keepAll || isNamed(name, label: label, snapshot: snapshot)
                    || leased.contains(String(name.dropLast(5))) || young
                {
                    do {
                        try writeTombstone(context: context, label: label, name: name)
                        count.tombstoned += 1
                    } catch let error as ToolError where readBack {
                        // The read-back stops on the file while it is there, whatever it holds.
                        count.refused[name] = error
                    }
                } else if try writer.removeOwnRegularFile(
                    folders: folders(label: label), name: name)
                {
                    count.deleted += 1
                }
            }
        }
        return count
    }

    /// Entries in the label's folder that the tool did not make: neither a launch file of its own
    /// nor a name of the writer's temporary shape. With `leavingOutUnchecked`, a name of a launch
    /// file's shape that `lstat` cannot check is not counted either.
    private static func strayCount(
        context: ToolContext, label: String, leavingOutUnchecked: Bool = false
    ) throws -> Int {
        let writer = NoFollowWriter(root: context.dataRoot)
        let dir = folders(label: label)
        let own = Set(try ownFileNames(context: context, label: label))
        let unchecked = Set(
            leavingOutUnchecked ? writer.uncheckedNames(folders: dir, of: isFileName) : [])
        return try writer.listNames(folders: dir).filter {
            !own.contains($0) && !unchecked.contains($0) && !NoFollowWriter.isTemporaryName($0)
        }.count
    }

    /// How many launch files of `label` may still carry a token: every one whose bytes are not
    /// exactly a tombstone's, a file that cannot be read included, except a file of
    /// `othersLeased`, the open picks of other labels, which `requireOthersAsWritten` judges.
    /// Nothing but the count leaves this call.
    static func filesHoldingAToken(
        context: ToolContext, label: String, othersLeased: Set<String> = []
    ) throws -> Int {
        try ownFileNames(context: context, label: label).filter { name in
            if othersLeased.contains(String(name.dropLast(5))) { return false }
            guard let data = contents(context: context, label: label, name: name) else {
                return true
            }
            return !isTombstone(data, label: label)
        }.count
    }

    /// The token of a label, which `remove` deletes, for the check of the launch files of other
    /// labels' open picks in the label's folder.
    enum RemovedToken {
        /// No token file is there.
        case absent
        /// A token file is there that gives no token, such as one its mode or an access list
        /// keeps you from reading, so no such file can be checked.
        case unread
        /// The token, which such a file must not hold.
        case token(TokenSecret)
    }

    /// The token of `label` from its token file, held in memory for the check alone.
    static func removedToken(context: ToolContext, label: String) -> RemovedToken {
        switch try? TokenStore.checkFile(context: context, label: label) {
        case .there(false)?: return .absent
        case .there(true)?:
            guard let token = try? TokenStore.read(context: context, label: label) else {
                return .unread
            }
            return .token(token)
        default: return .unread
        }
    }

    /// Whether `data`, the bytes of a launch file of another label's open pick in the folder of
    /// `label`, may hold a token: it is not byte for byte a tombstone or a pick's launch file as
    /// the tool writes them for `label` (`isTombstone`, `pickAsWritten`), it holds `token` in a
    /// key or a string, or `token` cannot be read to compare. Nil data, a file that cannot be
    /// read, may hold one too.
    static func otherMayHoldAToken(_ data: Data?, label: String, token: RemovedToken) -> Bool {
        guard let data else { return true }
        switch token {
        case .unread: return true
        case .absent:
            return !isTombstone(data, label: label) && pickAsWritten(data, label: label) == nil
        case .token(let secret):
            if isTombstone(data, label: label) { return false }
            guard let object = pickAsWritten(data, label: label) else { return true }
            return holds(object, secret)
        }
    }

    /// Whether a key or a string of `object`, a pick's launch file as the tool wrote it, holds
    /// `token` anywhere. Its bytes are what the writer gives for `object`, so nothing else in the
    /// file can hold it.
    private static func holds(_ object: [String: Any], _ token: TokenSecret) -> Bool {
        let needle = Data(token.reveal().utf8)
        let env = object["env"] as? [String: Any] ?? [:]
        let texts =
            Array(object.keys) + Array(env.keys)
            + (Array(env.values) + Array(object.values)).compactMap { $0 as? String }
        return texts.contains { Data($0.utf8).range(of: needle) != nil }
    }

    /// Throws when a launch file of `othersLeased`, the open picks of other labels, in the
    /// label's folder may hold a token (`otherMayHoldAToken`). `remove` never changes the file of
    /// another label's open pick, so it stops there, and the stop names each such file and
    /// `leaseMinutes`, the length of a pick's lease. `kept` says what the stop kept. Callers hold
    /// the pick lock.
    static func requireOthersAsWritten(
        context: ToolContext, label: String, othersLeased: Set<String>, leaseMinutes: Int,
        kept: TokenAccounts.Kept
    ) throws {
        guard !othersLeased.isEmpty else { return }
        let others = try ownFileNames(context: context, label: label).filter {
            othersLeased.contains(String($0.dropLast(5)))
        }
        guard !others.isEmpty else { return }
        let token = removedToken(context: context, label: label)
        let names = others.filter { name in
            otherMayHoldAToken(
                contents(context: context, label: label, name: name), label: label, token: token)
        }
        if !names.isEmpty {
            throw ToolError(
                othersNotAsWrittenText(
                    label: label, names: names, kept: kept, token: token,
                    leaseMinutes: leaseMinutes))
        }
    }

    /// How many names of a launch file's shape in the label's folder `lstat` cannot check, such
    /// as a file whose access list denies its owner `readattr`. Each may hold a token. Nothing is
    /// opened.
    static func uncheckedFileCount(context: ToolContext, label: String) -> Int {
        uncheckedFileNames(context: context, label: label).count
    }

    /// The names of a launch file's shape in the label's folder that `lstat` cannot check.
    /// Nothing is opened.
    static func uncheckedFileNames(context: ToolContext, label: String) -> [String] {
        NoFollowWriter(root: context.dataRoot).uncheckedNames(
            folders: folders(label: label), of: isFileName)
    }

    /// What a token save says about `names`, launch files of the label that its rewrite could not
    /// check, rewrite or delete: each by its path, since each may keep the old token, with the
    /// commands that clear each cause. A lock or an append-only flag on the folder or the file
    /// goes first; `chmod -h -N` on the folder clears an entry it passes on to each file written
    /// in it, and `chmod -h 700` a mode that keeps a delete out; on the file, `chmod -h -N`
    /// clears its list, `chmod -N` one that also denies `read`, and `chmod -h 600` a mode that
    /// keeps the tool from reading it.
    static func notRewrittenText(label: String, names: [String]) -> String {
        let place = typedFolder(label: label)
        let one = names.count == 1
        let paths = names.map { "`" + place + "/" + $0 + "`" }
        let what = one ? "1 launch file" : "\(names.count) launch files"
        let keeps =
            one
            ? "It may keep the old token, and a session that uses the file keeps that token until it ends."
            : "Each may keep the old token, and a session that uses one keeps that token until it ends."
        let each = one ? "that file" : "each of these files"
        return
            "\(what) of '\(label)' could not be checked, rewritten or deleted: \(Messages.listed(paths)). \(keeps) Run `chflags -h nouchg,nouappnd` first on `\(place)` and on \(one ? "that file if either is locked" : "each of these files that is locked"). Then run `chmod -h -N \(place)` and `chmod -h 700 \(place)`, and on \(each) `chmod -h -N`, or `chmod -N` \(one ? "if" : "where") that says Permission denied, then `chmod -h 600`."
    }

    /// The writer's temporary files in the label's folder that may still hold a launch file, by
    /// name: those it could not delete, and names of their shape `lstat` cannot check.
    static func temporariesLeft(context: ToolContext, label: String) -> [String] {
        NoFollowWriter(root: context.dataRoot).temporariesThatMayHold(
            folders: folders(label: label))
    }

    /// What a token save says about `names`, the writer's temporary files it could not delete in
    /// the label's folder.
    static func temporariesNotDeletedText(label: String, names: [String]) -> String {
        Messages.temporariesNotDeleted(place: typedFolder(label: label), names: names)
    }

    /// Whether the label's launch folder still holds a launch file that may carry a token, one
    /// that `remove` cannot check included, or a temporary file the writer left behind.
    static func hasLeftovers(context: ToolContext, label: String) throws -> Bool {
        if uncheckedForRemove(context: context, label: label, kept: .nothingDeleted) != nil {
            return true
        }
        if try filesHoldingAToken(context: context, label: label) > 0 { return true }
        let writer = NoFollowWriter(root: context.dataRoot)
        return !(try writer.leftoverTemporaries(folders: folders(label: label)).isEmpty)
    }
}

/// What `remove` does with launch files it cannot check (docs/ARCHITECTURE.md section 4A.4,
/// Removing): each may hold the token, so the remove stops before it deletes the token file, and
/// its text names the label's launch folder and the command that lets the tool check it again.
extension LaunchFiles {
    /// The label's launch folder as a person types it.
    static func typedFolder(label: String) -> String { "~/.agent-balancer/" + folder + "/" + label }

    /// What `remove` stops with when it cannot check the launch files of `label`, or nil when it
    /// can: the label's launch folder cannot be listed or searched, or a name of a launch file's
    /// shape in it cannot be checked with `lstat`. A label folder `lstat` cannot check, such as
    /// one whose access list denies you `readattr`, fails the folder checks, since that list
    /// cannot be read either, so it gets the cannot-be-checked text. Any other trouble with the
    /// launch folders stops the remove with the writer's refusal, as before. `kept` says what the
    /// stop kept.
    static func uncheckedForRemove(context: ToolContext, label: String, kept: TokenAccounts.Kept)
        -> String?
    {
        guard ConfigValidator.isValidLabel(label) else { return nil }
        let writer = NoFollowWriter(root: context.dataRoot)
        guard writer.opensForSearch(folders: [folder]) else { return nil }
        if !writer.opensForSearch(folders: folders(label: label)) {
            switch writer.placeEntry(parent: [folder], name: label) {
            case .problem(.cannotOpen): return folderCannotOpenText(label: label, kept: kept)
            case .problem(.cannotCheck): return folderCannotCheckText(label: label, kept: kept)
            default: break
            }
        }
        let count = uncheckedFileCount(context: context, label: label)
        return count > 0 ? uncheckedFilesText(label: label, count: count, kept: kept) : nil
    }

    /// Throws `uncheckedForRemove`'s text, so `remove` stops while a launch file it cannot check
    /// may hold the token. Callers hold the pick lock.
    static func requireCheckedForRemove(
        context: ToolContext, label: String, kept: TokenAccounts.Kept
    ) throws {
        if let stop = uncheckedForRemove(context: context, label: label, kept: kept) {
            throw ToolError(stop)
        }
    }

    /// What `remove` stops with when its label's launch folder is a real folder of the user's
    /// that cannot be opened or searched, such as one at 0600 or one whose access list denies its
    /// owner `list` or `search`. `lstat` showed it is not a link, so its commands take no `-h`,
    /// and `chmod -N` clears its list without opening it. A lock on it keeps `chmod` from
    /// changing it.
    static func folderCannotOpenText(label: String, kept: TokenAccounts.Kept) -> String {
        let place = typedFolder(label: label)
        return
            "The launch folder `\(place)` cannot be opened or searched, so `remove` cannot check whether a launch file in it holds a token.\(kept.sentence) Run `chmod -N \(place)`, then `chmod 700 \(place)`, and `chflags nouchg,nouappnd \(place)` first if it is locked, then run `agent-balancer remove \(label)` again."
    }

    /// What `remove` stops with when `lstat` cannot check its label's launch folder and the
    /// folder does not open to be searched. It may be a link, so `-h` keeps each command on the
    /// entry itself; `chmod -h -N` opens the entry, so `chmod -N` clears one whose list also
    /// denies its owner `list`, and `-N` goes first because `chmod -h 700` fails while `lstat`
    /// does.
    static func folderCannotCheckText(label: String, kept: TokenAccounts.Kept) -> String {
        let place = typedFolder(label: label)
        return
            "The launch folder `\(place)` cannot be checked, so `remove` cannot tell what it is or whether a launch file in it holds a token.\(kept.sentence) Run `chmod -h -N \(place)`, or `chmod -N \(place)` if that says Permission denied, then `chmod -h 700 \(place)`, then run `agent-balancer remove \(label)` again."
    }

    /// What `remove` stops with when names of a launch file's shape in its label's launch folder
    /// cannot be checked with `lstat`, such as a file whose access list denies its owner
    /// `readattr`. Each may be a link, so `-h` keeps `chmod` on the entry itself, and `chmod -N`
    /// clears one whose list also denies its owner `read`. The folder passed the folder checks,
    /// so `chmod -h -N` opens it and clears an entry it would pass on to a file written in it,
    /// and a lock on it would keep the rerun from deleting the files.
    static func uncheckedFilesText(label: String, count: Int, kept: TokenAccounts.Kept) -> String {
        let place = typedFolder(label: label)
        return
            "\(count) launch files of '\(label)' could not be checked and may hold a token.\(kept.sentence) Run `chmod -h -N \(place)`, and run `chmod -h -N` on each file directly in it, or `chmod -N` where that says Permission denied. Run `chflags -h nouchg,nouappnd \(place)` first if it is locked. Then run `agent-balancer remove \(label)` again."
    }

    /// What `remove` stops with at its read-back when a launch file of `label` it can check is
    /// still there and may hold a token: it could not be overwritten with a tombstone or deleted,
    /// as a lock or an append-only flag on the label's launch folder or on the file, an entry that
    /// denies you `delete_child` on the folder or `delete` on the file, or a folder at 0500 makes
    /// it, or it cannot be read. A lock or an append-only flag keeps `chmod` off an entry, so
    /// `chflags` goes first; the folder passed the folder checks, so `chmod -h -N` opens it. For
    /// a file it could not overwrite, the text follows the writer's refusal
    /// (`notOverwrittenForRemove`).
    static func notClearedForRemoveText(label: String, kept: TokenAccounts.Kept) -> String {
        let place = typedFolder(label: label)
        return
            "A launch file of '\(label)' could not be cleared.\(kept.sentence) Run `chflags -h nouchg,nouappnd \(place)` first if it is locked, and `chflags -h nouchg,nouappnd` on each file directly in it that is locked. Then run `chmod -h -N \(place)` and `chmod -h 700 \(place)`, and run `chmod -h -N` on each file directly in it, or `chmod -N` where that says Permission denied. Then run `agent-balancer remove \(label)` again."
    }

    /// What `remove` stops with at its read-back while a file of `refused`, which the writer
    /// refused to overwrite with a tombstone, is still there, whatever it holds: the refusal of
    /// the first such file by name with `notClearedForRemoveText` added, so a cause that text does
    /// not list, such as a full disk, is named too. One that `lstat` cannot check counts as there.
    /// Nil when each one is gone.
    static func notOverwrittenForRemove(
        context: ToolContext, label: String, refused: [String: ToolError],
        kept: TokenAccounts.Kept
    ) -> ToolError? {
        let there = refused.keys.sorted().first {
            presence(context: context, label: label, leaseId: String($0.dropLast(5))) != .missing
        }
        guard let there, let refusal = refused[there] else { return nil }
        return ToolError.adding(notClearedForRemoveText(label: label, kept: kept), to: refusal)
    }

    /// What `remove` stops with when launch files of other labels' open picks in its label's
    /// folder, `names`, may hold a token (`otherMayHoldAToken`). Each belongs to another
    /// account's open pick, so the text names no command that changes it and no move out of the
    /// private folder: once that pick's lease ends, `leaseMinutes` after the pick, a rerun clears
    /// the file as one of the label's own. No part of a file or of the token is in it.
    static func othersNotAsWrittenText(
        label: String, names: [String], kept: TokenAccounts.Kept, token: RemovedToken,
        leaseMinutes: Int
    ) -> String {
        let place = typedFolder(label: label)
        let paths = Messages.listed(names.map { "`" + place + "/" + $0 + "`" })
        let one = names.count == 1
        let why: String
        if case .unread = token {
            let files =
                one
                ? "a launch file of another account's open pick holds it"
                : "\(names.count) launch files of other accounts' open picks hold it"
            why =
                "`remove` cannot read the token of '\(label)' from its token file, so it cannot check whether \(files): \(paths)."
        } else {
            var holds = ""
            if case .token = token {
                holds = (one ? "holds" : "hold") + " the token of '\(label)', "
            }
            why =
                one
                ? "A launch file of another account's open pick may hold a token: \(paths) is not byte for byte what the tool writes for a pick or a tombstone, \(holds)or cannot be read."
                : "\(names.count) launch files of other accounts' open picks may hold a token: \(paths) are not byte for byte what the tool writes for a pick or a tombstone, \(holds)or cannot be read."
        }
        let left =
            one
            ? " `remove` left it as it is.\(kept.sentence) Once that pick's lease ends, \(leaseMinutes) minutes after the pick, run `agent-balancer remove \(label)` again."
            : " `remove` left them as they are.\(kept.sentence) Once those picks' leases end, \(leaseMinutes) minutes after each pick, run `agent-balancer remove \(label)` again."
        return why + left
    }
}

/// Whole-tree calls for `doctor` and `uninstall`. They return counts, ages and the launch folders
/// the tool cannot check, never a name, a path or any content of a launch file.
extension LaunchFiles {
    /// What the launch folders hold right now.
    public struct Inventory: Equatable, Sendable {
        /// Launch files the tool made, across every label's launch folder it can list.
        public var files = 0
        /// Of those, the files a session record still names. Zero when the records cannot be read.
        public var named = 0
        /// Age in seconds of the oldest launch file, or nil with no file.
        public var oldestAge: TimeInterval?
        /// Launch files the tool cannot check, not counted in `files`: each name of a launch
        /// file's shape that `lstat` cannot check, each such name in a launch folder the folder
        /// checks refuse, and each launch file a session record names in a launch folder that
        /// cannot be listed. Each may hold a token.
        public var unchecked = 0
        /// The launch folders the folder checks refuse, as a person types them. Each launch file
        /// in one counts in `unchecked`.
        public var refusedFolders: [String] = []
        /// The launch folders that cannot be listed, or that `lstat` cannot check, as a person
        /// types them. A launch file in one counts in `unchecked` only when a session record
        /// names it.
        public var unlistedFolders: [String] = []
    }

    /// The labels that have a launch folder: real folders the user owns, never a link.
    static func labels(context: ToolContext) -> [String] {
        let writer = NoFollowWriter(root: context.dataRoot)
        return ((try? writer.listFolders(folders: [folder])) ?? []).filter(
            ConfigValidator.isValidLabel)
    }

    /// What the launch folders hold, from one listing of each folder. A launch folder the folder
    /// checks refuse is read as `doctor` reads it, so each launch file in it counts as one the
    /// tool cannot check; in one that cannot be listed, each launch file a session record names
    /// counts so.
    public static func inventory(
        context: ToolContext, snapshot: SessionsSnapshot, now: Date
    ) -> Inventory {
        let writer = NoFollowWriter(root: context.dataRoot)
        let reader = NoFollowWriter.forDoctor(root: context.dataRoot)
        var result = Inventory()
        let labelNames: [String]
        if let names = try? writer.listNames(folders: [folder]) {
            labelNames = names
        } else if let names = try? reader.listNames(folders: [folder]) {
            result.refusedFolders.append("~/.agent-balancer/" + folder)
            labelNames = names
        } else {
            result.unlistedFolders.append("~/.agent-balancer/" + folder)
            result.unchecked = snapshot.named.count
            return result
        }
        let rootRefused = !result.refusedFolders.isEmpty
        for label in labelNames where ConfigValidator.isValidLabel(label) {
            let dir = folders(label: label)
            if !rootRefused, let names = try? writer.listNames(folders: dir) {
                for name in names where isFileName(name) {
                    count(name, label: label, writer: writer, snapshot: snapshot, now: now, &result)
                }
            } else if let names = try? reader.listNames(folders: dir) {
                if !rootRefused { result.refusedFolders.append(typedFolder(label: label)) }
                result.unchecked += names.filter(isFileName).count
            } else {
                result.unlistedFolders.append(typedFolder(label: label))
                result.unchecked += snapshot.named.filter { $0.label == label }.count
            }
        }
        return result
    }

    /// Counts the launch file `name` of `label` into `result` from one `lstat`: a regular file of
    /// the user's as a file, a name `lstat` cannot check as unchecked, and anything else not.
    private static func count(
        _ name: String, label: String, writer: NoFollowWriter, snapshot: SessionsSnapshot,
        now: Date, _ result: inout Inventory
    ) {
        let info: OwnFileInfo?
        do {
            info = try writer.checkedInfo(folders: folders(label: label), name: name)
        } catch {
            result.unchecked += 1
            return
        }
        guard let info, info.isRegularFile, info.ownedByUser else { return }
        result.files += 1
        if snapshot.named.contains(LaunchRef(label: label, leaseId: String(name.dropLast(5)))) {
            result.named += 1
        }
        result.oldestAge = max(result.oldestAge ?? 0, max(0, now.timeIntervalSince(info.modified)))
    }

    /// Throws, so `uninstall` refuses before it removes anything, when the launch folder is there
    /// but is not a real folder of the user's that passes the folder checks (a link, a file or
    /// another user's folder), or a label's folder in it is a real folder of the user's that
    /// fails them. A link, a file or another user's folder where a label's folder belongs is not
    /// refused: `clearForUninstall` counts it.
    static func requireCheckableForUninstall(context: ToolContext) throws {
        let writer = NoFollowWriter(root: context.dataRoot)
        let place = "~/.agent-balancer/" + folder
        let entry = writer.placeEntry(parent: [], name: folder)
        if let refusal = Messages.uninstallRefusal("The launch folder", place, entry) {
            throw ToolError(refusal)
        }
        for label in labels(context: context) {
            if let problem = writer.folderProblem(parent: [folder], name: label) {
                throw ToolError(
                    Messages.uninstallFolderRefused(
                        "The launch folder", place + "/" + label, problem))
            }
        }
    }

    /// Throws the refusal of the launch folder or the label's folder in it when either is there
    /// and fails the folder checks. A missing one passes, since a token save only rewrites the
    /// launch files that are there.
    static func requireOpenable(context: ToolContext, label: String) throws {
        guard ConfigValidator.isValidLabel(label) else { throw ToolError("Label is not valid.") }
        let dir = try NoFollowWriter.openFolder(
            root: context.dataRoot, folders: folders(label: label), create: false)
        if dir >= 0 { close(dir) }
    }

    /// The launch folder and the label's folder in it, when they are there, which a token save
    /// opens before it deletes the stored reading (`requireOpenable`).
    static func openTargets(context: ToolContext, label: String) -> [NoFollowWriter.Target] {
        guard ConfigValidator.isValidLabel(label) else { return [] }
        let writer = NoFollowWriter(root: context.dataRoot)
        guard (try? writer.folderEntry(parent: [], name: folder)) != .missing else { return [] }
        let labelFolder = try? writer.folderEntry(parent: [folder], name: label)
        return [.folder([folder], [.open])]
            + (labelFolder == .missing ? [] : [.folder(folders(label: label), [.open])])
    }

    /// What a token save does in the label's launch folder (`rewriteToken` and
    /// `deleteWriterLeftovers`): each launch file of the tool's there now is replaced, or deleted
    /// when it does not parse, and each of the writer's leftover temporary files is deleted. A
    /// name of a launch file's shape that `lstat` cannot check is a target too, since its file
    /// may hold the old token and the rewrite cannot reach it. A refusal names the folder, never
    /// a launch file.
    static func rewriteTargets(context: ToolContext, label: String) -> [NoFollowWriter.Target] {
        guard ConfigValidator.isValidLabel(label) else { return [] }
        let writer = NoFollowWriter(root: context.dataRoot)
        let dir = folders(label: label)
        let names = (try? writer.listNames(folders: dir)) ?? []
        let place = NoFollowWriter.place(dir)
        let shown = NoFollowWriter.Shown(
            subject: "a launch file in `\(place)`", path: place + "/l-*.json")
        var targets: [NoFollowWriter.Target] = []
        for name in names where isFileName(name) {
            let own: Bool
            do {
                let info = try writer.checkedInfo(folders: dir, name: name)
                own = info.map { $0.isRegularFile && $0.ownedByUser } ?? false
            } catch {
                own = true
            }
            guard own else { continue }
            var target = NoFollowWriter.Target.file(
                dir, name, [.read, .replace, .delete], readLimit: launchFileLimit)
            target.shown = shown
            targets.append(target)
        }
        let leftovers = (try? writer.leftoverTemporaries(folders: dir)) ?? []
        return targets + leftovers.map { .file(dir, $0, [.delete]) }
    }

    /// What `doctor` says about the launch folder and each label's folder in it when the folder
    /// checks refuse it for its mode or its access list or it cannot be opened, searched or
    /// checked, and about each label's folder that holds a launch file whose access list lets
    /// another user or group in, cannot be read, or keeps `lstat` out, each with the commands
    /// that clear it, and about each writer's temporary file there with such a list, by its
    /// path, as in the token folder. What is in a folder refused for its mode or its list is
    /// checked in the same run; what is in one that cannot be opened or checked, once it can. It
    /// never names a launch file, whose name is a lease id.
    public static func accessListProblems(context: ToolContext) -> [String] {
        let writer = NoFollowWriter.forDoctor(root: context.dataRoot)
        let place = NoFollowWriter.dataFolderPlace + "/" + folder
        let top = writer.doctorVerdict(parent: [], name: folder)
        var found = top.line.map { [$0] } ?? []
        guard top.readable else { return found }
        let names = (try? writer.listNames(folders: [folder])) ?? []
        for label in names where ConfigValidator.isValidLabel(label) {
            let verdict = writer.doctorVerdict(parent: [folder], name: label)
            if let line = verdict.line { found.append(line) }
            guard verdict.readable else { continue }
            let inside = folders(label: label)
            let files = (try? writer.listNames(folders: inside)) ?? []
            let shared = files.contains { name in
                isFileName(name) && writer.fileListProblem(folders: inside, name: name) != nil
            }
            if shared { found.append(Messages.doctorLaunchFilesShared(place + "/" + label)) }
            for name in files where NoFollowWriter.isTemporaryName(name) {
                guard let problem = writer.fileListProblem(folders: inside, name: name) else {
                    continue
                }
                found.append(Messages.doctorFileProblem(place + "/" + label + "/" + name, problem))
            }
        }
        return found
    }

    /// What `clearForUninstall` did, summed over every label.
    struct WipeCount: Equatable {
        var deleted = 0
        var tombstoned = 0
        /// Entries the tool did not make, left alone: a name in the launch folder that is not a
        /// label, and anything among a label's launch files.
        var skipped = 0
        /// Entries named like a label only in other letter case, never opened.
        var otherCase = 0
        /// Entries where a label's folder belongs that are not a real folder of the user's (a
        /// link, a file or another user's folder) or that `lstat` cannot check, never followed or
        /// opened.
        var notFollowed = 0
        /// How many of `notFollowed` `lstat` cannot check.
        var unchecked = 0
    }

    /// How many entries in the launch folder have a label's name but are not a real folder of the
    /// user's: a link, which may lead to the label's launch files, a file, another user's folder,
    /// or one `lstat` cannot check, which `unchecked` counts again. `lstat` only; nothing is
    /// followed or opened.
    static func notFollowedEntryCount(context: ToolContext) -> (all: Int, unchecked: Int) {
        let writer = NoFollowWriter(root: context.dataRoot)
        guard let names = try? writer.listNames(folders: [folder]),
            let real = try? writer.listFolders(folders: [folder])
        else { return (0, 0) }
        let folders = Set(real)
        let entries = names.filter { ConfigValidator.isValidLabel($0) && !folders.contains($0) }
        return (entries.count, entries.filter { isUnchecked(writer, $0) }.count)
    }

    /// Whether `lstat` cannot check `name` in the launch folder, such as a folder whose access
    /// list denies its owner. Such an entry may be anything.
    static func isUnchecked(_ writer: NoFollowWriter, _ name: String) -> Bool {
        do {
            _ = try writer.checkedInfo(folders: [folder], name: name)
            return false
        } catch {
            return true
        }
    }

    /// What `uninstall` says about entries where a label's folder belongs that it did not follow.
    public static func notFollowedEntriesText(_ count: Int) -> String {
        "\(count) entries in `~/.agent-balancer/launch/` where a label's folder belongs are a link, a file or another user's folder, so a launch file with a token may be behind them, and `uninstall` did not follow them. Move the folder each link points to back in place of the link, delete a link that points nowhere, and move any other entry out of `~/.agent-balancer`, then run `agent-balancer uninstall` again."
    }

    /// What `uninstall` says about entries where a label's folder belongs that `lstat` could not
    /// check, so it could not tell what they are. One may be a link with an access list of its
    /// own, so `-h` keeps `chmod` off the folder it points to; `chmod -h -N` opens the entry, so
    /// `chmod -N` clears one whose access list also denies its owner `read`.
    public static func uncheckedEntriesText(_ count: Int) -> String {
        "\(count) entries in `~/.agent-balancer/launch/` where a label's folder belongs could not be checked, so a launch file with a token may be in them, and `uninstall` did not open them. Run `chmod -h -N` on each entry there, or `chmod -N` where that says Permission denied, then run `agent-balancer uninstall` again."
    }

    /// What `uninstall` stops with when a launch file may still hold a token or could not be
    /// overwritten: a folder that is not writable, a lock, or an access list that denies the owner
    /// on a launch file or its folder, inherited or not, stops the step until the person clears
    /// it. It names only the label folders that are real folders, which passed the folder checks
    /// and so open for `chmod -h -N`; a link there is counted on its own.
    public static let notClearedText =
        "A launch file could not be cleared, so the token files were kept. On each label's folder in `~/.agent-balancer/launch/` that is not a link, run `chmod -h -N` and `chmod -h 700`, and run `chmod -h -N` on each file directly in it, or `chmod -N` where that says Permission denied. Run `chflags -h nouchg` first on any of them that is locked. Then run `agent-balancer uninstall` again."

    /// Whether `name` in the launch folder is a label only once its letter case is folded, such
    /// as `Pool-a`. On a volume that ignores case, a launch file for that label is written into
    /// such a folder, so it may hold a token.
    static func isOtherCaseLabel(_ name: String) -> Bool {
        !ConfigValidator.isValidLabel(name) && ConfigValidator.isValidLabel(Paths.caseFolded(name))
    }

    /// How many entries in the launch folder are named like a label only in other letter case.
    /// Names only; nothing is opened.
    static func otherCaseEntryCount(context: ToolContext) -> Int {
        let names = (try? NoFollowWriter(root: context.dataRoot).listNames(folders: [folder])) ?? []
        return names.filter(isOtherCaseLabel).count
    }

    /// `uninstall`'s pass over the launch files of every label, as `removeAll` does for one: a
    /// file a session record names, an open lease holds, that is modified after
    /// `keepModifiedAfter`, any file when the records cannot be read cleanly, and every file
    /// with `keepAll`, becomes a tombstone and stays; every other file goes. An entry where the
    /// launch folder belongs that is not a real folder of the user's is counted and never
    /// followed. An entry where a label's folder belongs that is not one, and one named like a
    /// label only in other letter case, may lead to launch files that hold a token: each is
    /// counted on its own and never followed or opened. A folder of the user's that is not
    /// private stops the pass, before any token file goes, and so does a label's launch file that
    /// cannot be cleared, with `notClearedText`. The writer's leftovers and the folders stay for
    /// a later step. Callers hold the pick lock.
    static func clearForUninstall(
        context: ToolContext, snapshot: SessionsSnapshot, leased: Set<String>,
        keepModifiedAfter: Date, keepAll: Bool
    ) throws -> WipeCount {
        let writer = NoFollowWriter(root: context.dataRoot)
        var total = WipeCount()
        switch try writer.folderEntry(parent: [], name: folder) {
        case .missing: return total
        case .other:
            total.skipped += 1
            return total
        case .folder: break
        }
        let real = Set(try writer.listFolders(folders: [folder]))
        for name in try writer.listNames(folders: [folder]) {
            if isOtherCaseLabel(name) {
                total.otherCase += 1
                continue
            }
            guard ConfigValidator.isValidLabel(name) else {
                total.skipped += 1
                continue
            }
            guard real.contains(name) else {
                total.notFollowed += 1
                if isUnchecked(writer, name) { total.unchecked += 1 }
                continue
            }
            let one: RemovalCount
            do {
                one = try clearFiles(
                    context: context, label: name, snapshot: snapshot, leased: leased,
                    keepModifiedAfter: keepModifiedAfter, keepAll: keepAll)
            } catch is ToolError {
                // The writer's text names no fix, and the file may still hold its token.
                throw ToolError(notClearedText)
            }
            total.deleted += one.deleted
            total.tombstoned += one.tombstoned
            total.skipped += try strayCount(context: context, label: name)
        }
        return total
    }

    /// `uninstall`'s writer leftovers step for the launch folders: the writer's leftover
    /// temporary files in each label's folder go, then each folder left empty, then the launch
    /// folder when it is empty. It never throws. Returns how many names of the temporary shape
    /// are still there.
    static func tidyForUninstall(context: ToolContext) -> Int {
        let writer = NoFollowWriter(root: context.dataRoot)
        var left = 0
        for label in labels(context: context) {
            left += (try? deleteWriterLeftovers(context: context, label: label)) ?? 0
            _ = try? writer.removeEmptyFolder(parent: [folder], name: label)
        }
        _ = try? writer.removeEmptyFolder(parent: [], name: folder)
        return left
    }

    /// How many launch files across every label may still carry a token, with each launch file's
    /// name that `lstat` cannot check, such as in a label's folder the user cannot search.
    static func tokenHolderCount(context: ToolContext) throws -> Int {
        try labels(context: context).reduce(uncheckedFileCount(context: context)) {
            $0 + (try filesHoldingAToken(context: context, label: $1))
        }
    }

    /// How many names of a launch file's shape in the labels' folders `lstat` cannot check. Each
    /// may hold a token. Nothing is opened.
    static func uncheckedFileCount(context: ToolContext) -> Int {
        labels(context: context).reduce(0) { $0 + uncheckedFileCount(context: context, label: $1) }
    }

    /// How many names of the writer's temporary shape in the labels' folders `lstat` cannot
    /// check. Each may hold a whole launch file, token included. Nothing is opened.
    static func uncheckedTemporaryCount(context: ToolContext) -> Int {
        let writer = NoFollowWriter(root: context.dataRoot)
        let shape = NoFollowWriter.isTemporaryName
        return labels(context: context).reduce(0) {
            $0 + writer.uncheckedCount(folders: folders(label: $1), of: shape)
        }
    }
}
