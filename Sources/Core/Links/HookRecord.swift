import CryptoKit
import Foundation

/// One hook entry of a settings file: the event, the matcher and the SHA-256 of the command
/// string. The command text itself is never kept.
public struct HookEntry: Codable, Hashable, Comparable, Sendable {
    public var event: String
    public var matcher: String
    /// SHA-256 of the command string, or of the empty string for a hook without one. Printing only.
    public var commandHash: String
    /// SHA-256 of the canonical JSON of the whole hook object. This is what the comparison uses.
    public var fingerprint: String

    public static func < (a: HookEntry, b: HookEntry) -> Bool {
        (a.event, a.matcher, a.fingerprint) < (b.event, b.matcher, b.fingerprint)
    }

    /// Event, matcher and 12 characters of a hash over the event, the matcher and the fingerprint:
    /// safe to print. Neither the event nor the matcher is cut, and the matcher keeps its long
    /// tool names, so two different entries never read the same.
    public var summary: String {
        let shown = matcher.isEmpty ? "*" : Self.printable(matcher)
        let digest = HookRecord.sha256(
            (try? JSONEncoder().encode([event, matcher, fingerprint])) ?? Data())
        return "\(Self.printable(event)) [\(shown)] \(digest.prefix(12))"
    }

    private static func printable(_ text: String) -> String {
        Display.safe(Scrubber.personalPass(hidePrefixes(text)), limit: Int.max)
    }

    /// A tool name is no secret however long it is, so only the known token prefixes go.
    private static func hidePrefixes(_ text: String) -> String {
        let pattern =
            "(?:"
            + Scrubber.secretPrefixes.map(NSRegularExpression.escapedPattern(for:))
            .joined(separator: "|") + ")[A-Za-z0-9_-]*"
        return text.replacingOccurrences(
            of: pattern, with: Scrubber.redacted, options: .regularExpression)
    }

    /// The shape of both hashes as `HookRecord` writes them: 64 lowercase hex digits.
    static func isHash(_ text: String) -> Bool {
        text.range(of: #"\A[0-9a-f]{64}\z"#, options: .regularExpression) != nil
    }
}

/// The only things taken from a settings file. No other value is kept.
public struct SettingsFacts: Equatable, Sendable {
    public var hooks: [HookEntry]
    public var disableAllHooks: Bool
    public var apiKeyHelperPresent: Bool
    /// `env` names that carry a credential or choose the account (`ProtectedEnv.isKeyInSettings`).
    public var keyEnvNames: [String]
    /// `env` names that may switch hooks off or bring in a settings source, by the rule a
    /// typed line follows.
    public var hooksOffEnvNames: [String] = []

    public static let empty = SettingsFacts(
        hooks: [], disableAllHooks: false, apiKeyHelperPresent: false, keyEnvNames: [])

    public var carriesKey: Bool { apiKeyHelperPresent || !keyEnvNames.isEmpty }

    /// Such an `env` name may switch hooks off, so it counts as the flag does.
    public var hooksOff: Bool { disableAllHooks || !hooksOffEnvNames.isEmpty }

    /// What switches hooks off, or nil when hooks are on.
    public var hooksOffCause: HooksOff? {
        hooksOff ? HooksOff(flag: disableAllHooks, envNames: hooksOffEnvNames) : nil
    }
}

/// What switches hooks off in the default folder's settings: the `disableAllHooks` flag and the
/// `env` names that count as hooks off. Names only, never a value.
public struct HooksOff: Codable, Equatable, Sendable {
    public var flag: Bool
    public var envNames: [String]

    public init(flag: Bool, envNames: [String]) {
        self.flag = flag
        self.envNames = envNames
    }

    /// False unless something is named and each name is one the settings read takes as hooks
    /// off, since a stored copy reaches a terminal.
    public var isSound: Bool {
        (flag || !envNames.isEmpty)
            && envNames.allSatisfy {
                $0.range(of: #"\A[A-Z][A-Z0-9_]*\z"#, options: .regularExpression) != nil
                    && ProtectedEnv.mayDisableHooks($0)
            }
    }
}

public struct HookDiff: Equatable, Sendable {
    public var added: [HookEntry]
    public var removed: [HookEntry]
    public var disableAllHooks: Bool
    public var recordedDisableAllHooks: Bool

    /// True when nothing differs from the record, the hook-off flag included.
    public var isEmpty: Bool {
        added.isEmpty && removed.isEmpty && disableAllHooks == recordedDisableAllHooks
    }
}

public enum HookRecordStatus: Equatable, Sendable {
    /// No record, or one that does not parse.
    case missing
    /// Every recorded hook is still there and hooks are on. Added hooks pass.
    case matches(added: Int)
    /// A recorded hook is gone, or `disableAllHooks` is set.
    case changed(HookDiff)
}

/// One link the tool made for a folder account: where it sits and what it points to.
public struct LinkEntry: Codable, Equatable, Sendable {
    public var path: String
    public var target: String

    public init(path: String, target: String) {
        self.path = path
        self.target = target
    }
}

struct HookRecordFile: Codable, Equatable {
    var schemaVersion: Int
    var defaultFolder: DefaultFolderRecord?
    var links: [LinkEntry]?
    /// The folder accounts a `link` run completed for. An empty manifest still counts as linked.
    var linkedLabels: [String]?
    /// The sessions link of each folder account that shares its sessions (`SessionsLink`). Apart
    /// from `links`, so an account without one is still fully linked.
    var sessionsLinks: [LinkEntry]?
    /// The rules link of each folder account that has one. Apart from `links`, so an account
    /// without it is still fully linked, and a version that does not know it ignores it.
    var rulesLinks: [LinkEntry]?
}

extension HookRecordFile {
    /// A sessions link list that does not decode reads as none: it never hides the hook record or
    /// the links, which would keep every account out of a pick.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decode(Int.self, forKey: .schemaVersion)
        defaultFolder = try c.decodeIfPresent(DefaultFolderRecord.self, forKey: .defaultFolder)
        links = try c.decodeIfPresent([LinkEntry].self, forKey: .links)
        linkedLabels = try c.decodeIfPresent([String].self, forKey: .linkedLabels)
        sessionsLinks = (try? c.decodeIfPresent([LinkEntry].self, forKey: .sessionsLinks)) ?? nil
        rulesLinks = (try? c.decodeIfPresent([LinkEntry].self, forKey: .rulesLinks)) ?? nil
    }
}

/// The five things a folder account may share with the shared source, in the order they are
/// linked. `link` links nothing else; the sessions link is apart (`SessionsLink`).
public enum SharedItems {
    public struct Item: Equatable, Sendable {
        public let name: String
        public let isFolder: Bool
    }

    public static let settingsName = "settings.json"
    /// The personal rules folder. It is no item of `all`: an account without its link is still
    /// fully linked, since every account that was linked before it counted would read as broken.
    public static let rulesName = "rules"
    public static let all: [Item] = [
        Item(name: settingsName, isFolder: false), Item(name: "CLAUDE.md", isFolder: false),
        Item(name: "skills", isFolder: true), Item(name: "agents", isFolder: true),
        Item(name: "commands", isFolder: true),
    ]
}

/// The default folder's record as it was when a person reviewed it.
public struct HookRecordSnapshot: Sendable {
    let value: DefaultFolderRecord?
}

struct DefaultFolderRecord: Codable, Equatable, Sendable {
    var disableAllHooks: Bool
    var hooks: [HookEntry]
}

/// The hook fingerprint of the default folder's `settings.json`, kept in `links.json`. This is the
/// only reader of that settings file.
public struct HookRecord: Sendable {
    public let context: ToolContext
    private let reader: NoFollowReader
    private let writer: NoFollowWriter
    static let fileName = "links.json"

    public init(context: ToolContext) {
        self.context = context
        self.reader = NoFollowReader(root: context.dataRoot)
        self.writer = NoFollowWriter(root: context.dataRoot)
    }

    // MARK: Parsing

    static let hooksNotObject = "settings.json hooks is not an object."

    /// The read rule allows hook entries, the flag, `apiKeyHelper`'s presence and `env` names only.
    public static func parse(_ data: Data) throws -> SettingsFacts {
        guard let object = try BoundedJSON.object(data) as? [String: Any] else {
            throw ToolError("settings.json is not a JSON object.")
        }
        try SettingsShape.check(data)
        var entries = Set<HookEntry>()
        if let raw = object["hooks"] {
            guard let events = raw as? [String: Any] else {
                throw ToolError(Self.hooksNotObject)
            }
            for (event, groups) in events {
                guard let list = groups as? [Any] else {
                    throw ToolError("settings.json hooks entry has an unexpected shape.")
                }
                for item in list {
                    guard let group = item as? [String: Any] else {
                        throw ToolError("settings.json hooks entry has an unexpected shape.")
                    }
                    var matcher = ""
                    if let raw = group["matcher"] {
                        guard let text = raw as? String else {
                            throw ToolError("settings.json hooks entry has an unexpected shape.")
                        }
                        matcher = text
                    }
                    guard let hooks = group["hooks"] as? [Any] else {
                        throw ToolError("settings.json hooks entry has an unexpected shape.")
                    }
                    for entry in hooks {
                        guard let hook = entry as? [String: Any],
                            JSONSerialization.isValidJSONObject(hook)
                        else {
                            throw ToolError("settings.json hooks entry has an unexpected shape.")
                        }
                        var command = ""
                        if let raw = hook["command"] {
                            guard let text = raw as? String else {
                                throw ToolError(
                                    "settings.json hooks entry has an unexpected shape.")
                            }
                            command = text
                        }
                        let canonical = try JSONSerialization.data(
                            withJSONObject: hook, options: [.sortedKeys])
                        entries.insert(
                            HookEntry(
                                event: event, matcher: matcher, commandHash: sha256(command),
                                fingerprint: sha256(Data(canonical))))
                    }
                }
            }
        }
        var keyNames: [String] = []
        var hooksOffNames: [String] = []
        if let env = object["env"] as? [String: Any] {
            // No length cap, since a typed line judges a name of any length.
            let names = env.keys.filter {
                $0.range(of: #"\A[A-Z][A-Z0-9_]*\z"#, options: .regularExpression) != nil
            }
            keyNames = names.filter(ProtectedEnv.isKeyInSettings).sorted()
            hooksOffNames = names.filter(ProtectedEnv.mayDisableHooks).sorted()
        }
        return SettingsFacts(
            hooks: entries.sorted(), disableAllHooks: (object["disableAllHooks"] as? Bool) == true,
            apiKeyHelperPresent: object["apiKeyHelper"] != nil, keyEnvNames: keyNames,
            hooksOffEnvNames: hooksOffNames)
    }

    static func sha256(_ text: String) -> String { sha256(Data(text.utf8)) }

    static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// The default folder's settings. A missing file is an empty set; one that does not parse
    /// throws. When the file's stamp is the same before and after the read, the outcome is saved
    /// as the verdict that `run` uses in place of reading the file (`seenVerdict`). No other code
    /// opens the file.
    public func readSettings() throws -> SettingsFacts { try readAndSave().facts }

    /// `readSettings`, with why the verdict could not be saved, or nil. Only `run` and `link` feel
    /// that, so the commands that read the file for their own sake ignore it, and `doctor` says it.
    public func readAndSave() throws -> (facts: SettingsFacts, saveFailure: String?) {
        let url = context.defaultClaudeFolder.appendingPathComponent("settings.json")
        let before = try? SettingsStamp.take(url)
        let outcome: Result<SettingsFacts, Error>
        var cause: SettingsProblem?
        do {
            if let problem = Self.problem(of: url) {
                throw ToolError(problem.text(file: Self.settingsShown(context)))
            }
            if let data = try NoFollowReader.readOutside(url) {
                outcome = .success(try Self.parse(data))
            } else {
                outcome = .success(.empty)
            }
        } catch {
            cause = Self.kind(of: url, error: error)
            outcome = .failure(ToolError(Self.unreadableText(error, context: context)))
        }
        var saveFailure: String?
        if let before, before == (try? SettingsStamp.take(url)) {
            saveFailure = saveVerdict(stamp: before, facts: try? outcome.get(), cause: cause)
        }
        return (try outcome.get(), saveFailure)
    }

    /// Why the default folder's settings file cannot be read. Each kind has one text, which every
    /// command that names the state of the file gives.
    enum SettingsProblem: String {
        case goesNowhere, notAFile, notOpened, folderNotSearched, tooLarge, hooksShape, unreadable

        func text(file: String) -> String {
            switch self {
            case .goesNowhere: return Messages.settingsLinkGoesNowhere
            case .notAFile: return Messages.settingsNotAFile
            case .notOpened: return Messages.settingsNotOpened(file: file)
            case .folderNotSearched:
                return Messages.settingsFolderNotSearched(
                    file: file,
                    folder: Display.safe((file as NSString).deletingLastPathComponent, limit: 200))
            case .tooLarge: return Messages.settingsTooLarge(file: file)
            case .hooksShape: return Messages.settingsHooksShape(file: file)
            case .unreadable: return Messages.settingsUnreadable(file: file)
            }
        }

        /// A settings file that goes nowhere or is not a file, which no repair can fix.
        var isPathProblem: Bool { self == .goesNowhere || self == .notAFile }
    }

    /// `isPathProblem` for a kind as `currentState` gives it.
    public static func isPathProblem(kind: String?) -> Bool {
        kind.flatMap(SettingsProblem.init(rawValue:))?.isPathProblem ?? false
    }

    /// `isPathProblem` for a refusal text as `currentState` gives it.
    static func isPathProblem(text: String?) -> Bool {
        text == Messages.settingsLinkGoesNowhere || text == Messages.settingsNotAFile
    }

    /// The path-level problem with the settings file, or nil when it is a file that can be opened
    /// or plainly missing, as a fresh Claude Code home has none. A file that does not parse is
    /// no path problem.
    static func problem(of url: URL) -> SettingsProblem? {
        var entry = stat()
        guard lstat(url.path, &entry) == 0 else {
            guard errno == EACCES else { return nil }
            // A folder without search rights hides the file, which no chmod of the file clears.
            return access(url.deletingLastPathComponent().path, X_OK) != 0
                ? .folderNotSearched : .notOpened
        }
        var target = stat()
        guard stat(url.path, &target) == 0 else {
            let isLink = (entry.st_mode & S_IFMT) == S_IFLNK
            return isLink && [ENOENT, ELOOP, ENOTDIR].contains(errno) ? .goesNowhere : .notOpened
        }
        guard (target.st_mode & S_IFMT) == S_IFREG else { return .notAFile }
        return access(url.path, R_OK) == 0 ? nil : .notOpened
    }

    /// The cause of a settings file that cannot be read: a path problem first, then a file over the
    /// size limit, a `hooks` key of the wrong shape, and otherwise one that does not parse.
    static func kind(
        of url: URL, error: Error? = nil, storedProblem: String? = nil
    ) -> SettingsProblem {
        if let problem = problem(of: url) { return problem }
        var st = stat()
        if stat(url.path, &st) == 0, st.st_size > NoFollowReader.defaultLimit { return .tooLarge }
        if (error as? ToolError)?.message == hooksNotObject { return .hooksShape }
        return storedProblem == SettingsProblem.hooksShape.rawValue ? .hooksShape : .unreadable
    }

    /// The text for the default folder's settings file when it cannot be read, by its cause.
    public static func unreadableText(_ error: Error, context: ToolContext) -> String {
        let url = context.defaultClaudeFolder.appendingPathComponent("settings.json")
        return kind(of: url, error: error).text(file: settingsShown(context))
    }

    /// The refusal for a link whose target lies in the default folder when that folder cannot be
    /// searched.
    func defaultFolderNotSearchedText() -> String {
        Messages.defaultFolderNotSearched(context.display(context.defaultClaudeFolder))
    }

    /// Reads the settings again for the hook record, which `link --accept-source-change` checks
    /// under the links lock. No other caller uses it, and the safety scan names the files that may.
    public func readAgain() throws -> SettingsFacts { try readSettings() }

    // MARK: The settings verdict

    /// What a reader saw: the stamp of the file, then the hooks and the key flag, or `readable`
    /// false when the file could not be read or parsed. No value is kept, and an env name only
    /// when it switches hooks off, so a refusal can name it.
    struct VerdictFile: Codable, Equatable {
        /// Schema 1 judged env names by exact name, so such a verdict counts as stale.
        static let verdictSchema = 2

        var schemaVersion: Int
        var stamp: SettingsStamp
        var readable: Bool
        var hooks: [HookEntry]
        var disableAllHooks: Bool
        var carriesKey: Bool
        /// What switches hooks off. A verdict saved before this was kept has none.
        var hooksOff: HooksOff? = nil
        /// The cause of an unreadable file, when the file's path gives none, such as a `hooks` key
        /// of the wrong shape. An older reader ignores it.
        var problem: String? = nil
    }

    /// Saves the verdict. A failure leaves the older one, which no longer matches the file, so
    /// `run` refuses; the text of the failure is returned.
    @discardableResult
    func saveVerdict(stamp: SettingsStamp, facts: SettingsFacts?, cause: SettingsProblem? = nil)
        -> String?
    {
        let file = VerdictFile(
            schemaVersion: VerdictFile.verdictSchema, stamp: stamp, readable: facts != nil,
            hooks: facts?.hooks ?? [],
            disableAllHooks: facts?.hooksOff ?? false, carriesKey: facts?.carriesKey ?? false,
            hooksOff: facts?.hooksOffCause,
            problem: facts == nil && cause == .hooksShape ? cause?.rawValue : nil
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard var data = try? encoder.encode(file) else { return nil }
        data.append(0x0A)
        do {
            try writer.put(data, folders: Layout.stateFolders, name: Layout.settingsSeenName)
            return nil
        } catch {
            return ToolError.text(of: error)
        }
    }

    /// What `run` may take from the settings of the default folder: a reason to refuse, or the key
    /// flag. It stats the file and never opens it.
    public struct SeenSettings: Equatable, Sendable {
        public var issue: String?
        public var carriesKey: Bool
        /// The stamp the verdict holds, set only when the verdict passes.
        public var stamp: SettingsStamp? = nil
        /// What switches hooks off, set when that is why the verdict refuses.
        public var hooksOff: HooksOff? = nil
        /// The hooks the verdict holds, set only when the verdict passes. A plan digest covers them.
        public var hooks: [HookEntry] = []
    }

    /// The verdict a reader saved, valid only while the file's stamp is unchanged. A missing,
    /// unreadable, malformed or older verdict, a stamp that cannot be taken, and a settings path
    /// that is not a regular file all refuse. The hook record is compared live, so a record that
    /// changed after the verdict is caught too. A settings path that is a link that goes nowhere,
    /// or is not a file, refuses with a text that names that fix, since running `doctor` alone
    /// cannot clear it.
    public func seenVerdict() -> SeenSettings {
        let url = context.defaultClaudeFolder.appendingPathComponent("settings.json")
        // A file that cannot be opened has one cause, which every command names the same way.
        let stale =
            Self.problem(of: url) == .notOpened
            ? SeenSettings(
                issue: SettingsProblem.notOpened.text(file: Self.settingsShown(context)),
                carriesKey: false)
            : SeenSettings(issue: Messages.settingsNotChecked, carriesKey: false)
        guard let stamp = try? SettingsStamp.take(url) else {
            // Only a link makes the path present while what it names cannot be checked.
            if let path = try? FileStamp.take(url.path, followLinks: false), path.present,
                !path.isRegular
            {
                return SeenSettings(issue: Messages.settingsLinkGoesNowhere, carriesKey: false)
            }
            return stale
        }
        guard stamp.isRegularOrAbsent else {
            let dangling = stamp.link.present && !stamp.link.isRegular && !stamp.target.present
            return SeenSettings(
                issue: dangling ? Messages.settingsLinkGoesNowhere : Messages.settingsNotAFile,
                carriesKey: false)
        }
        guard
            let data = try? reader.read(
                folders: Layout.stateFolders, name: Layout.settingsSeenName),
            let file = try? BoundedJSON.decode(VerdictFile.self, from: data, using: JSONDecoder()),
            file.schemaVersion == VerdictFile.verdictSchema, file.stamp.isSameFile(as: stamp),
            file.hooks.allSatisfy({
                HookEntry.isHash($0.fingerprint) && HookEntry.isHash($0.commandHash)
            }),
            // Hooks that are off must come with what switches them off, so the text can name it.
            file.disableAllHooks == (file.hooksOff != nil), file.hooksOff?.isSound ?? true
        else { return stale }
        guard file.readable else {
            return SeenSettings(
                issue: Self.kind(of: url, storedProblem: file.problem).text(
                    file: Self.settingsShown(context)),
                carriesKey: false)
        }
        // Hooks that are off never match the record, and recording them again cannot clear it.
        if let cause = file.hooksOff {
            return SeenSettings(
                issue: hooksOffText(cause), carriesKey: file.carriesKey, hooksOff: cause)
        }
        let facts = SettingsFacts(
            hooks: file.hooks, disableAllHooks: file.disableAllHooks,
            apiKeyHelperPresent: file.carriesKey, keyEnvNames: [])
        switch status(current: facts) {
        case .missing:
            return SeenSettings(issue: Messages.hookRecordMissing, carriesKey: file.carriesKey)
        case .changed:
            return SeenSettings(issue: Messages.settingsChanged, carriesKey: file.carriesKey)
        case .matches:
            return SeenSettings(
                issue: nil, carriesKey: file.carriesKey, stamp: stamp, hooks: file.hooks)
        }
    }

    // MARK: The record

    /// A record holding a hash of another shape reads as unreadable, like one that does not parse.
    private func loadFile() -> HookRecordFile? {
        guard let data = try? reader.read(folders: [], name: Self.fileName),
            let file = try? BoundedJSON.decode(
                HookRecordFile.self, from: data, using: JSONDecoder()),
            file.schemaVersion == 1,
            (file.defaultFolder?.hooks ?? []).allSatisfy({
                HookEntry.isHash($0.fingerprint) && HookEntry.isHash($0.commandHash)
            })
        else { return nil }
        return file
    }

    /// What a save keeps of the file as it stands: the link lists, the linked labels and the
    /// default folder's record. A file whose link lists or linked labels cannot be decoded stops
    /// every save. One whose default folder record cannot be decoded stops a links save, and only
    /// the save of a new default folder record, which replaces it, goes ahead.
    private struct Kept: Decodable {
        var schemaVersion: Int?
        var links: [LinkEntry]?
        var linkedLabels: [String]?
        var sessionsLinks: [LinkEntry]?
        var rulesLinks: [LinkEntry]?
        var defaultFolder: DefaultFolderRecord?
        /// True when a `defaultFolder` value is present and does not decode.
        var defaultFolderUnreadable = false

        enum CodingKeys: String, CodingKey {
            case schemaVersion, links, linkedLabels, sessionsLinks, rulesLinks, defaultFolder
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion)
            links = try c.decodeIfPresent([LinkEntry].self, forKey: .links)
            linkedLabels = try c.decodeIfPresent([String].self, forKey: .linkedLabels)
            sessionsLinks = try c.decodeIfPresent([LinkEntry].self, forKey: .sessionsLinks)
            rulesLinks = (try? c.decodeIfPresent([LinkEntry].self, forKey: .rulesLinks)) ?? nil
            if c.contains(.defaultFolder), !(try c.decodeNil(forKey: .defaultFolder)) {
                do {
                    let record = try c.decode(DefaultFolderRecord.self, forKey: .defaultFolder)
                    // The same rule `loadFile` applies, so a save never works from a view that
                    // dropped a record the readers cannot read.
                    if record.hooks.allSatisfy({
                        HookEntry.isHash($0.fingerprint) && HookEntry.isHash($0.commandHash)
                    }) {
                        defaultFolder = record
                    } else {
                        defaultFolderUnreadable = true
                    }
                } catch {
                    defaultFolderUnreadable = true
                }
            }
        }

        init() {}
    }

    private static let unreadableText =
        "links.json cannot be read, so nothing was saved and the file is unchanged. Move links.json aside, run `agent-balancer link --accept-source-change` to record the hooks again, then run `agent-balancer link <label>` again for each folder account. Also end the chats of each account that shares its sessions, then delete the `sessions` link in its folder, because the tool no longer knows that link. If earlier folders are kept beside it as `\(SessionsLink.asideName)`, `\(SessionsLink.asideName)-2` and so on, rename the one with the highest number, which is the newest, to `sessions`."

    private static let unreadableDefaultText =
        "The hook record in links.json cannot be read, so nothing was saved and the file is unchanged. Run `agent-balancer link --accept-source-change` to record the hooks again. The links stay listed."

    private func kept(replacingDefault: Bool = false) throws -> Kept {
        guard let data = try reader.read(folders: [], name: Self.fileName) else { return Kept() }
        guard let parsed = try? BoundedJSON.decode(Kept.self, from: data, using: JSONDecoder()),
            parsed.schemaVersion == 1
        else { throw ToolError(Self.unreadableText) }
        if parsed.defaultFolderUnreadable && !replacingDefault {
            throw ToolError(Self.unreadableDefaultText)
        }
        return parsed
    }

    /// Refuses, with the fix, when part of `links.json` cannot be read. The readers show such a
    /// file as one that lists nothing. A file that is not there passes.
    func requireReadable() throws { _ = try kept() }

    /// Holds one lock for a whole read-modify-write of `links.json`, so two writers never lose
    /// each other's change.
    func locked<T>(_ body: () throws -> T) throws -> T {
        guard
            let lock = try writer.acquireLock(
                folders: Layout.locksFolders, name: Layout.linksLockName, wait: 30)
        else { throw ToolError("Another change to links.json is running. Try again in a moment.") }
        defer { lock.release() }
        return try body()
    }

    private func saveFile(_ file: HookRecordFile) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        var data = try encoder.encode(file)
        data.append(0x0A)
        try writer.put(data, folders: [], name: Self.fileName)
    }

    /// Writes the fingerprint of `facts` as the default folder's record.
    public func record(_ facts: SettingsFacts) throws {
        try record(facts, ifRecordIs: nil)
    }

    /// With `ifRecordIs`, writes only while the default folder's record is still the one the
    /// person was shown the difference against (nil inside the value means no record).
    /// `confirming` runs under the same lock, after that check and before anything is written.
    public func record(
        _ facts: SettingsFacts, ifRecordIs expected: HookRecordSnapshot?,
        confirming: (() throws -> Void)? = nil
    ) throws {
        try locked {
            if let expected, loadFile()?.defaultFolder != expected.value {
                throw ToolError(
                    "The hook record changed after you were shown the difference, so nothing was recorded. Run `agent-balancer link --accept-source-change` again."
                )
            }
            try confirming?()
            let old = try kept(replacingDefault: true)
            try saveFile(
                HookRecordFile(
                    schemaVersion: 1,
                    defaultFolder: DefaultFolderRecord(
                        disableAllHooks: facts.hooksOff, hooks: facts.hooks),
                    links: old.links, linkedLabels: old.linkedLabels,
                    sessionsLinks: old.sessionsLinks, rulesLinks: old.rulesLinks))
        }
    }

    /// Replaces the links listed for one folder account and marks it linked or not. Every other
    /// account's entries and the default folder's record stay as they are. Returns the account's
    /// state it replaced, read under the same lock.
    @discardableResult
    public func saveLinks(label: String, entries: [LinkEntry], linked: Bool) throws -> LinkState {
        try locked {
            let replaced = linkState(for: label)
            try saveLinksHeld(label: label, entries: entries, linked: linked)
            return replaced
        }
    }

    /// The caller holds the links lock.
    private func saveLinksHeld(label: String, entries: [LinkEntry], linked: Bool) throws {
        let old = try kept()
        let others = (old.links ?? []).filter { location(of: $0)?.folders[1] != label }
        var labels = (old.linkedLabels ?? []).filter { $0 != label }
        if linked { labels.append(label) }
        // An account that is forgotten takes its rules link out of the list with the rest.
        let rules =
            linked || !entries.isEmpty
            ? old.rulesLinks
            : (old.rulesLinks ?? []).filter { location(of: $0)?.folders[1] != label }
        try saveFile(
            HookRecordFile(
                schemaVersion: 1, defaultFolder: old.defaultFolder, links: others + entries,
                linkedLabels: labels.sorted(), sessionsLinks: old.sessionsLinks,
                rulesLinks: rules?.isEmpty == true ? nil : rules))
    }

    /// Lists `entry` as the account's rules link, or none with nil, and keeps the rest of the
    /// file. The caller holds the links lock.
    func saveRulesLinkHeld(label: String, entry: LinkEntry?) throws {
        let old = try kept()
        let all =
            (old.rulesLinks ?? []).filter { location(of: $0)?.folders[1] != label }
            + (entry.map { [$0] } ?? [])
        try saveFile(
            HookRecordFile(
                schemaVersion: 1, defaultFolder: old.defaultFolder, links: old.links,
                linkedLabels: old.linkedLabels, sessionsLinks: old.sessionsLinks,
                rulesLinks: all.isEmpty ? nil : all))
    }

    /// Lists `entry` as the account's sessions link, or none with nil, and keeps the rest of the
    /// file. The caller holds the links lock.
    func saveSessionsLinkHeld(label: String, entry: LinkEntry?) throws {
        let old = try kept()
        let all =
            (old.sessionsLinks ?? []).filter { location(of: $0)?.folders[1] != label }
            + (entry.map { [$0] } ?? [])
        try saveFile(
            HookRecordFile(
                schemaVersion: 1, defaultFolder: old.defaultFolder, links: old.links,
                linkedLabels: old.linkedLabels, sessionsLinks: all.isEmpty ? nil : all,
                rulesLinks: old.rulesLinks))
    }

    /// What `links.json` holds for one folder account: its listed links and whether it is marked
    /// linked.
    public struct LinkState: Equatable, Sendable {
        public var entries: [LinkEntry]
        public var linked: Bool
        /// The account's rules link, which no failure ever rests on.
        public var rules: LinkEntry?
    }

    public func linkState(for label: String) -> LinkState {
        LinkState(
            entries: entries(for: label), linked: isLinked(label), rules: rulesEntry(for: label))
    }

    static func changedMeanwhileText(_ label: String) -> String {
        "The links of '\(Display.safe(label, limit: 32))' changed after you were shown them, so nothing was changed. Run the command again."
    }

    /// Runs `body` under the links lock when the account's record is still `expected`, the state a
    /// person approved a change against. Otherwise nothing runs and nothing is written. The lock
    /// is not held while a person is asked, only from this check to the final save.
    public func changeLinks<T>(
        label: String, expecting expected: LinkState?,
        _ body: (_ save: (_ entries: [LinkEntry], _ linked: Bool) throws -> Void) throws -> T
    ) throws -> T {
        try locked {
            // Before anything else runs.
            try requireReadable()
            // Without a state, the body works the plan out again under this lock.
            if let expected, linkState(for: label) != expected {
                throw ToolError(Self.changedMeanwhileText(label))
            }
            return try body { entries, linked in
                try saveLinksHeld(label: label, entries: entries, linked: linked)
            }
        }
    }

    /// Forgets every folder account's links and linked mark, keeping the default folder's record.
    /// `uninstall` calls it after the links are removed, so a file that stays says nothing is linked.
    /// Each sessions link is forgotten as it is taken out (`SessionsLink.turnAllOff`).
    public func forgetAllLinks() throws {
        try locked {
            let old = try kept()
            try saveFile(
                HookRecordFile(
                    schemaVersion: 1, defaultFolder: old.defaultFolder, links: [], linkedLabels: [],
                    sessionsLinks: old.sessionsLinks))
        }
    }

    /// True once a `link` run finished for this folder account.
    public func isLinked(_ label: String) -> Bool {
        loadFile()?.linkedLabels?.contains(label) ?? false
    }

    /// The links listed for one folder account.
    public func entries(for label: String) -> [LinkEntry] {
        listedLinks().filter { location(of: $0)?.folders[1] == label }
    }

    /// The rules link listed for one folder account, or nil.
    public func rulesEntry(for label: String) -> LinkEntry? {
        listedRulesLinks().first { location(of: $0)?.folders[1] == label }
    }

    /// The first shared source that exists in the default folder (by `lstat`, nothing opened) while
    /// the folder account's list has no link for it, or nil. A source that `lstat` cannot check
    /// counts as there: only a missing one is gone.
    public func firstUnlinkedSource(for label: String) -> String? {
        let listed = Set(
            entries(for: label).map { URL(fileURLWithPath: $0.path).lastPathComponent })
        return SharedItems.all.first { item in
            var st = stat()
            let path = context.defaultClaudeFolder.appendingPathComponent(item.name).path
            guard !listed.contains(item.name) else { return false }
            if lstat(path, &st) == 0 { return true }
            return errno != ENOENT && errno != ENOTDIR
        }?.name
    }

    /// Whether the default folder has a `rules` folder that `link` could link, by `lstat` and the
    /// resolver `link` uses, nothing opened.
    var defaultHasRules: Bool { defaultRulesTarget != nil }

    /// Where the default folder's `rules` resolves, or nil when it has none to link.
    var defaultRulesTarget: String? {
        Linker.resolve(
            context.defaultClaudeFolder.appendingPathComponent(SharedItems.rulesName),
            isFolder: true
        ).target
    }

    /// What the default folder's item of a listed link says against the link's recorded target,
    /// by `lstat` and the resolver `link` uses, nothing opened: nil when the item is gone or
    /// resolves to that target, or to the same file as the account's link leads to.
    public func defaultItemVerdict(_ entry: LinkEntry, isFolder: Bool) -> FolderVerdict? {
        let name = URL(fileURLWithPath: entry.path).lastPathComponent
        let source = context.defaultClaudeFolder.appendingPathComponent(name)
        var st = stat()
        guard lstat(source.path, &st) == 0 else {
            let code = errno
            // Only a missing item is gone; an access list that denies `readattr` hides one.
            if code == ENOENT || code == ENOTDIR { return nil }
            return .unchecked(Messages.uncheckedItem(name, context.display(source)))
        }
        guard let target = Linker.resolve(source, isFolder: isFolder).target else {
            return .unresolved(name)
        }
        if target == entry.target { return nil }
        // A default item moved and linked back leads, through the account's link, to the same file.
        if let real = realpath(entry.path, nil) {
            defer { free(real) }
            if String(cString: real) == target { return nil }
        }
        return .olderTarget(name)
    }

    /// True when the folder account's list holds the shared settings link.
    public func sharesSettings(_ label: String) -> Bool {
        entries(for: label).contains {
            URL(fileURLWithPath: $0.path).lastPathComponent == SharedItems.settingsName
        }
    }

    /// Removes one listed link when it is still a symlink with the recorded target.
    @discardableResult
    public func removeLink(_ entry: LinkEntry) -> Bool {
        guard let spot = location(of: entry) else { return false }
        return
            (try? writer.removeLink(folders: spot.folders, name: spot.name, target: entry.target))
            ?? false
    }

    /// The shared source folder. Only the default folder is supported in this version, because the
    /// hook record covers that folder's settings.
    public static func sharedSource(config: Config, context: ToolContext) throws -> URL {
        let text = config.sharedSource
        let expanded =
            text == "~"
            ? context.home.path
            : text.hasPrefix("~/") ? context.home.path + String(text.dropFirst(1)) : text
        let given = URL(fileURLWithPath: expanded).standardizedFileURL
        guard given.path == context.defaultClaudeFolder.standardizedFileURL.path else {
            throw ToolError(
                "sharedSource must be the default folder in this version, because the hook record covers that folder's settings."
            )
        }
        return context.defaultClaudeFolder
    }

    /// What the default folder's settings show now against the record: the refusal text, its kind
    /// (`missing`, `changed` or `unreadable`), whether the settings carry a key and what switches hooks off.
    /// Names only.
    public func currentState() -> (
        issue: String?, kind: String?, carriesKey: Bool, hooksOff: HooksOff?
    ) {
        do {
            let facts = try readSettings()
            let seen = observation(facts)
            return (issue(for: facts), seen.issue, seen.carriesKey, seen.hooksOff)
        } catch {
            return (
                (error as? ToolError)?.message
                    ?? Messages.settingsUnreadable(file: Self.settingsShown(context)),
                observation(nil).issue, false, nil
            )
        }
    }

    /// What a reader passes to the status rebuild for the settings it read: the record status
    /// (`missing`, `changed` or nil), the key flag and what switches hooks off. Settings that
    /// could not be read, `nil`, pass as unreadable.
    public func observation(_ facts: SettingsFacts?) -> SettingsObservation {
        guard let facts else {
            let url = context.defaultClaudeFolder.appendingPathComponent("settings.json")
            let kind = Self.kind(of: url, storedProblem: storedVerdictProblem(of: url))
            return SettingsObservation(issue: kind.rawValue, carriesKey: false)
        }
        let kind: String?
        switch status(current: facts) {
        case .missing: kind = "missing"
        case .changed: kind = "changed"
        case .matches: kind = nil
        }
        return SettingsObservation(
            issue: kind, carriesKey: facts.carriesKey, hooksOff: facts.hooksOffCause)
    }

    /// The cause that the saved verdict holds for the file as it stands now, or nil when the
    /// verdict is missing, is for another stamp or holds no cause.
    private func storedVerdictProblem(of url: URL) -> String? {
        guard let stamp = try? SettingsStamp.take(url),
            let data = try? reader.read(
                folders: Layout.stateFolders, name: Layout.settingsSeenName),
            let file = try? BoundedJSON.decode(VerdictFile.self, from: data, using: JSONDecoder()),
            !file.readable, file.stamp.isSameFile(as: stamp)
        else { return nil }
        return file.problem
    }

    /// The refusal text for `facts` against the record, or nil when they match. Hooks that are
    /// off come first, since recording the hooks again cannot clear them.
    public func issue(for facts: SettingsFacts) -> String? {
        if let cause = facts.hooksOffCause { return hooksOffText(cause) }
        switch status(current: facts) {
        case .missing: return Messages.hookRecordMissing
        case .changed: return Messages.settingsChanged
        case .matches: return nil
        }
    }

    /// The `settings_changed` text when hooks are off: the setting to remove, where it is set.
    public func hooksOffText(_ cause: HooksOff) -> String {
        Messages.hooksOff(cause, file: Self.settingsShown(context))
    }

    /// The default folder's settings file as a text names it, with the home folder as `~`.
    public static func settingsShown(_ context: ToolContext) -> String {
        context.display(
            context.defaultClaudeFolder.appendingPathComponent(SharedItems.settingsName))
    }

    /// The record as it stands now, to pass back to `record(_:ifRecordIs:)`.
    public func snapshot() -> HookRecordSnapshot { HookRecordSnapshot(value: recorded()) }

    /// The recorded hooks, or nil when the record is missing or unreadable.
    func recorded() -> DefaultFolderRecord? { loadFile()?.defaultFolder }

    public func diff(current facts: SettingsFacts) -> HookDiff? {
        guard let rec = recorded() else { return nil }
        let before = Set(rec.hooks)
        let now = Set(facts.hooks)
        return HookDiff(
            added: now.subtracting(before).sorted(), removed: before.subtracting(now).sorted(),
            disableAllHooks: facts.hooksOff, recordedDisableAllHooks: rec.disableAllHooks)
    }

    public func status(current facts: SettingsFacts) -> HookRecordStatus {
        guard let d = diff(current: facts) else { return .missing }
        if !d.removed.isEmpty || d.disableAllHooks { return .changed(d) }
        return .matches(added: d.added.count)
    }

    // MARK: Links

    /// The links `links.json` lists, or none when the record is missing or unreadable.
    public func listedLinks() -> [LinkEntry] { loadFile()?.links ?? [] }

    /// The sessions links `links.json` lists, or none when that list is missing or unreadable.
    func listedSessionsLinks() -> [LinkEntry] { loadFile()?.sessionsLinks ?? [] }

    /// The rules links `links.json` lists, or none when that list is missing or unreadable.
    func listedRulesLinks() -> [LinkEntry] { loadFile()?.rulesLinks ?? [] }

    /// Where a listed link sits as folders under the data folder, or nil when its last five parts
    /// are not `<data folder name>/accounts/<label>/.claude/<name>`. What stands above them does
    /// not count, so a home folder that has another name after a move still owns its links. The
    /// place named is always under today's data folder. A path with an empty, `.` or `..` segment
    /// is not resolved: it names no location.
    func location(of entry: LinkEntry) -> (folders: [String], name: String)? {
        let written = entry.path.split(separator: "/", omittingEmptySubsequences: false)
        guard entry.path.hasPrefix("/"),
            !written.dropFirst().contains(where: { $0.isEmpty || $0 == "." || $0 == ".." })
        else { return nil }
        let parts = URL(fileURLWithPath: entry.path).standardizedFileURL.pathComponents
        guard parts.count >= 5 else { return nil }
        let rest = Array(parts.suffix(5))
        guard rest[0] == context.dataRoot.lastPathComponent,
            rest[1] == FolderPaths.accountsFolderName, ConfigValidator.isValidLabel(rest[2]),
            rest[3] == FolderPaths.innerFolderName
        else { return nil }
        return (Array(rest[1...3]), rest[4])
    }

    /// Whether a listed link is still a symlink with the recorded target.
    public func isIntact(_ entry: LinkEntry) -> Bool {
        guard let spot = location(of: entry) else { return false }
        return (try? writer.hasLink(folders: spot.folders, name: spot.name, target: entry.target))
            ?? false
    }

    /// Removes each listed link that is still a symlink with the recorded target. A path that is
    /// a regular file, a folder or a link to somewhere else stays. Returns the counts.
    public func removeListedLinks() -> (removed: Int, kept: Int) {
        var removed = 0
        var kept = 0
        for entry in listedLinks() + listedRulesLinks() {
            guard let spot = location(of: entry),
                (try? writer.removeLink(
                    folders: spot.folders, name: spot.name, target: entry.target)) == true
            else {
                kept += 1
                continue
            }
            removed += 1
        }
        return (removed, kept)
    }
}
