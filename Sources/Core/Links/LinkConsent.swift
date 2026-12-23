import Foundation

extension Messages {
    /// Every difference between the plan a person was shown and the plan now gives this one text,
    /// so a window can show it as it is. A reopened list says the rest.
    public static let listChanged =
        "The list changed after you saw it, so nothing was changed. Open it again."
    public static let digestShape =
        "--plan-digest takes the 64 characters a dry run prints after \"Plan digest:\". Nothing was changed."
    public static let digestWithDryRun =
        "Use --dry-run or --plan-digest, not both. Nothing was changed."
}

/// The digest of the plan a `link` dry run showed (docs/ARCHITECTURE.md section 5.1). `--dry-run`
/// prints it as the last line, and `--plan-digest` applies a change only while the plan, worked out
/// again under the links lock, still has it. A match shows that the plan did not change. It is no
/// proof that a person read it: only the menu app, after it showed the person the list, may apply
/// a plan with it without a terminal, and a terminal still asks for the typed answer.
public enum LinkConsent {
    /// The start of the last line of a dry run that has something to apply.
    public static let digestPrefix = "Plan digest: "

    /// Throws unless `digest` has the shape a dry run prints. The value is never repeated.
    public static func requireShape(_ digest: String) throws {
        guard HookEntry.isHash(digest) else { throw ToolError(Messages.digestShape) }
    }

    // MARK: Folder links

    /// What `Linker.apply` acts on: the account, every link and target, the record of the account
    /// and the hooks. The settings file's time stamp is no part of it, so a file written again
    /// with the same hooks gives the same digest.
    private struct LinkContent: Encodable {
        struct Item: Encodable {
            var name: String
            var isFolder: Bool
            var action: String
            var refusal: String?
            var target: String?
            var sourceIsLink: Bool
            var destination: String
        }

        var operation = "link"
        var label: String
        var accountKey: String
        var folder: String
        var items: [Item]
        var rules: Item?
        var recordedRules: LinkEntry?
        var recorded: [LinkEntry]
        var linked: Bool
        var hooks: [HookEntry]
        var record: DefaultFolderRecord?
    }

    public static func digest(of plan: LinkPlan, account: Account, context: ToolContext) throws
        -> String
    {
        try digest(
            LinkContent(
                label: plan.label, accountKey: account.accountKey, folder: plan.folder.path,
                items: plan.items.map(contentItem),
                rules: plan.rules.map(contentItem), recordedRules: plan.state.rules,
                recorded: plan.state.entries, linked: plan.state.linked, hooks: plan.verdict.hooks,
                record: HookRecord(context: context).recorded()))
    }

    private static func contentItem(_ item: LinkPlan.Item) -> LinkContent.Item {
        let action = words(item.action)
        return LinkContent.Item(
            name: item.name, isFolder: item.isFolder, action: action.name,
            refusal: action.refusal, target: item.target, sourceIsLink: item.sourceIsLink,
            destination: item.destination)
    }

    private static func words(_ action: LinkPlan.Action) -> (name: String, refusal: String?) {
        switch action {
        case .create: return ("create", nil)
        case .present: return ("present", nil)
        case .replace: return ("replace", nil)
        case .drop: return ("drop", nil)
        case .skipMissing: return ("skipMissing", nil)
        case .conflict(let text): return ("conflict", text)
        }
    }

    /// The plan, worked out again for `Linker.apply` to take under the links lock. It throws
    /// `Messages.listChanged` unless that plan has `digest`. It uses the saved settings verdict and
    /// never opens the file, so a verdict that is missing or older than the file stops it.
    public static func replanner(
        context: ToolContext, label: String, repair: Bool, digest: String
    ) -> () throws -> LinkPlan {
        {
            do {
                let config = try ConfigStore(context: context).loadRequired()
                let plan = try Linker.plan(
                    context: context, config: config, label: label, repair: repair)
                guard plan.verdict.issue == nil, plan.conflicts.isEmpty,
                    plan.changesAnything || !plan.state.linked, let account = config.account(label),
                    try Self.digest(of: plan, account: account, context: context) == digest
                else { throw ToolError(Messages.listChanged) }
                return plan
            } catch {
                throw ToolError(Messages.listChanged)
            }
        }
    }

    // MARK: Hook record

    /// What accepting the hooks writes and who it reaches: the record it replaces, the hooks it
    /// records and the linked folder accounts that share the record.
    private struct AcceptContent: Encodable {
        struct Who: Encodable {
            var label: String
            var accountKey: String
        }

        var operation = "accept-source-change"
        var label: String?
        var all: Bool
        var accounts: [Who]
        var hooks: [HookEntry]
        var disableAllHooks: Bool
        var hooksOff: HooksOff?
        var hooksOffEnvNames: [String]
        var replaces: DefaultFolderRecord?
    }

    /// The linked folder accounts whose runs use the default folder's record.
    public static func covered(context: ToolContext, config: Config) -> [Account] {
        let hooks = HookRecord(context: context)
        return config.accounts.filter {
            $0.kind == Kind.folder && hooks.isLinked($0.label) && hooks.sharesSettings($0.label)
        }
    }

    public static func digest(
        accepting facts: SettingsFacts, replacing seen: HookRecordSnapshot, label: String?,
        all: Bool, covering: [Account]
    ) throws -> String {
        try digest(
            AcceptContent(
                label: label, all: all,
                accounts: covering.map { .init(label: $0.label, accountKey: $0.accountKey) },
                hooks: facts.hooks, disableAllHooks: facts.disableAllHooks,
                hooksOff: facts.hooksOffCause, hooksOffEnvNames: facts.hooksOffEnvNames,
                replaces: seen.value))
    }

    /// For `HookRecord.record`, to run under the links lock: it reads the settings and the record
    /// again and throws `Messages.listChanged` unless they give `digest`.
    public static func acceptCheck(
        context: ToolContext, label: String?, all: Bool, digest: String
    ) -> () throws -> Void {
        {
            do {
                let hooks = HookRecord(context: context)
                let facts = try hooks.readAgain()
                let config = try ConfigStore(context: context).loadRequired()
                guard
                    try Self.digest(
                        accepting: facts, replacing: hooks.snapshot(), label: label, all: all,
                        covering: covered(context: context, config: config)) == digest
                else { throw ToolError(Messages.listChanged) }
            } catch {
                throw ToolError(Messages.listChanged)
            }
        }
    }

    // MARK: The digest

    /// The SHA-256 of the values as JSON with sorted keys. JSON names, quotes and nests each
    /// value, so no value can run into the next one.
    private static func digest(_ content: some Encodable) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return HookRecord.sha256(try encoder.encode(content))
    }
}
