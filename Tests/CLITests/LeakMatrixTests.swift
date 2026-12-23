import Core
import Foundation
import Testing

/// The leak matrix: every command of the CLI's own list runs with every channel planted, and
/// nothing a vendor program, the environment or a settings file held may reach any output or any
/// file the tool wrote, except where the sacred constraints allow it. Canary text is built at run
/// time, and every failure line shows a canary by its name, never its value.
enum LeakMatrix {
    /// The vendor facts planted in each fake vendor reply, with the ones `Canary.all()` holds.
    static func canaries() -> [Canary] {
        Canary.all() + [
            Canary(name: "account-id", value: "acct_" + Canary.randomTail(26)),
            Canary(name: "plan-name", value: "Plan" + Canary.randomTail(10)),
            Canary(
                name: "prompt", value: "Summarize the roadmap for " + Canary.randomTail(14)),
        ] + agyCanaries()
    }

    /// The email, account id and plan name an `agy` reply plants, allowed nowhere: the reader keeps
    /// only the model groups, their windows and the version, so none of these may reach any output
    /// or file, the status included.
    static func agyCanaries() -> [Canary] {
        [
            Canary(
                name: "agy-email",
                value: "lee." + Canary.randomTail(6).lowercased() + "@" + "contoso" + ".test"),
            Canary(name: "agy-account-id", value: "gaia_" + Canary.randomTail(24)),
            Canary(name: "agy-plan-name", value: "Tier" + Canary.randomTail(10)),
        ]
    }

    static func named(_ canaries: [Canary], _ name: String) -> Canary {
        canaries.first { $0.name == name } ?? Canary(name: name, value: "")
    }

    /// The commands the CLI lists, one string each: a command with subcommands is listed as
    /// `config show` and so on, never as `config` alone.
    static func commandList(help: ([String]) throws -> String) throws -> [String] {
        var out: [String] = []
        for name in listed(try help([])) {
            let inner = listed(try help([name]))
            if inner.isEmpty { out.append(name) } else { out += inner.map { name + " " + $0 } }
        }
        return out
    }

    /// The subcommand names a help page lists, in its order.
    static func listed(_ page: String) -> [String] {
        page.split(separator: "\n")
            .drop { !$0.hasPrefix("SUBCOMMANDS:") }.dropFirst()
            .filter { $0.hasPrefix("  ") && !$0.hasPrefix("   ") }
            .compactMap { $0.split(separator: " ").first.map(String.init) }
            .filter { $0 != "See" }
    }

    /// The listed commands that have no entry, and the entries that name no listed command.
    static func gaps(commands: [String], entries: Set<String>) -> [String] {
        commands.filter { !entries.contains($0) }.map { "no matrix entry for: " + $0 }
            + entries.subtracting(commands).sorted().map { "entry for no command: " + $0 }
    }

    /// The data folders a token may be in, written from halves as the other tests write them.
    static let tokenFolder = "tok" + "ens/"
    static let launchFolder = "lau" + "nch/"

    /// The rule of the line a person puts in their own status line, which names accounts by
    /// label only.
    static let statusLine = "status --line"

    /// Where a canary may appear. A token only in its token file and that label's launch files;
    /// an email and a plan name only where an email may be: the registry, the status document and
    /// the status command's own output, except its one line. Every other fact nowhere.
    static func allowed(_ canary: String, place: String, command: String) -> Bool {
        switch canary {
        case "oauth-token", "api-key", "oauth-token-real-shape":
            return place.hasPrefix("data/" + tokenFolder) || place.hasPrefix("data/" + launchFolder)
        case "email", "plan-name":
            if place == "data/config.json" || place == "data/state/status.json" { return true }
            return place == "stdout" && command.hasPrefix("status") && command != statusLine
        default:
            return false
        }
    }

    /// The plan tier is the one vendor fact the status builder keeps in `state/current.json`, as the
    /// value of a `planTier` field, so a rebuild without a check can show it again in the status
    /// document. That field is the status document's own record and is not scanned; any other
    /// field of the file, an issue text included, is.
    static func seen(_ place: String, _ data: Data) -> Data {
        guard place == "data/state/current.json",
            let object = try? JSONSerialization.jsonObject(with: data)
        else { return data }
        func stripped(_ value: Any) -> Any {
            if let map = value as? [String: Any] {
                return map.filter { $0.key != "planTier" }.mapValues(stripped)
            }
            if let list = value as? [Any] { return list.map(stripped) }
            return value
        }
        let kept = try? JSONSerialization.data(withJSONObject: stripped(object))
        return kept ?? data
    }

    /// The failure lines for `places`, each named, none holding a canary value.
    static func findings(
        _ places: [String: Data], canaries: [Canary], command: String, label: String
    ) -> [String] {
        var out: [String] = []
        for (place, data) in places.sorted(by: { $0.key < $1.key }) {
            for name in Gathered.found(canaries, in: seen(place, data))
            where !allowed(name, place: place, command: command) {
                out.append("\(label): canary \(name) in \(place)")
            }
        }
        return out
    }
}

/// One run of a command. `typesCanary` names the canary typed at its prompt; `input` is what the
/// run reads on standard input, with a canary where `%@` is; `rule` names the command whose
/// output rules its standard output follows, when it is not the run's own; `before` lists the
/// commands that run first, with the same replies, so the run reads what they saved.
struct MatrixRun: Sendable {
    let args: [String]
    var typesCanary: String? = nil
    var input: String? = nil
    var rule: String? = nil
    var before: [[String]] = []
    /// The one account that trusts the folder of the run, in place of the default folder's.
    var trusting: String? = nil
    /// Whether the account `spare` shares its sessions before the run.
    var sharing = false
}

@Suite struct LeakMatrixTests {
    /// The caller settings of the `pick` run that passes one, with a canary where `%@` is.
    static let callerSettings = "{\"env\":{\"K\":\"%@\"}}"

    /// The default folder's settings file, built from halves as the other leak tests do.
    static let defaultSettings = "." + "cla" + "ude/set" + "tings.json"

    /// One entry per command of the list. A command added to the CLI without one fails
    /// `everyCommandOfTheListHasAMatrixEntry`.
    static func entries() -> [String: [MatrixRun]] {
        [
            "init": [MatrixRun(args: ["init"])],
            "doctor": [MatrixRun(args: ["doctor"])],
            "config show": [MatrixRun(args: ["config", "show"])],
            "config validate": [MatrixRun(args: ["config", "validate"])],
            "config set-main": [MatrixRun(args: ["config", "set-main", "main"])],
            "config clear-main": [MatrixRun(args: ["config", "clear-main", "main"])],
            "config set": [
                MatrixRun(args: ["config", "set", "refresh.backgroundMinutes", "30"]),
                MatrixRun(args: ["config", "set", "ag", "model-group", "Gemini models"]),
                // The plan named is never the planted one, so a refusal that named it would show.
                MatrixRun(args: ["config", "set", "main", "plan", "pro"], before: [["status"]]),
            ],
            "link": [
                MatrixRun(args: ["link", "spare"]),
                MatrixRun(args: ["link", "--dry-run", "spare"]),
                MatrixRun(args: ["link", "--accept-source-change", "--dry-run"]),
                MatrixRun(args: ["link", "--repair", "--dry-run", "spare"]),
            ],
            "unlink": [MatrixRun(args: ["unlink", "spare"])],
            "verify": [MatrixRun(args: ["verify", "spare"]), MatrixRun(args: ["verify", "cx"])],
            "share-sessions": [
                MatrixRun(args: ["share-sessions", "spare", "on"], input: "spare\n"),
                MatrixRun(args: ["share-sessions", "spare", "off"], sharing: true),
            ],
            "refresh": [
                MatrixRun(args: ["refresh"]), MatrixRun(args: ["refresh", "--force"]),
                MatrixRun(args: ["refresh", "--force", "--label", "cx"]),
                MatrixRun(args: ["refresh", "--engine", "antigravity"]),
            ],
            "pick": [
                MatrixRun(args: ["pick", "--json"]), MatrixRun(args: ["pick"]),
                MatrixRun(args: ["pick", "--json", "--dry-run"]),
                MatrixRun(args: ["pick", "--json", "--settings", callerSettings]),
                MatrixRun(args: ["pick", "--json", "--engine", "codex"]),
                MatrixRun(args: ["pick", "--engine", "codex"]),
                MatrixRun(args: ["pick", "--json", "--task", "mix"]),
            ],
            "status": [
                MatrixRun(args: ["status"]), MatrixRun(args: ["status", "--json"]),
                MatrixRun(args: ["status", "--cached", "--json"]),
                // The email set on tok, the account the line names, so the row the line reads
                // holds it, then a status that checks each sign-in and saves the plans it is shown.
                MatrixRun(
                    args: ["status", "--line"], input: statusLineInput,
                    rule: LeakMatrix.statusLine,
                    before: [["config", "set", "tok", "email", emailMark], ["status"]]),
            ],
            "events": [MatrixRun(args: ["events", "--json"])],
            "history": [MatrixRun(args: ["history", "--json"])],
            "add": [
                MatrixRun(args: ["add", "pool2"]),
                MatrixRun(args: ["add", "pool3", "--kind", "folder"]),
                MatrixRun(args: ["add", "cx2", "--engine", "codex"]),
                MatrixRun(args: ["add", "cfx2", "--engine", "codex", "--kind", "folder"]),
                MatrixRun(args: ["add", "ag2", "--engine", "antigravity", "--free-personal"]),
            ],
            "login": [
                MatrixRun(args: ["login", "tok", "--paste"], typesCanary: "oauth-token"),
                MatrixRun(args: ["login", "tok"]),
                MatrixRun(args: ["login", "spare"]),
                MatrixRun(args: ["login", "cx"]),
                MatrixRun(args: ["login", "cfx"]),
                MatrixRun(args: ["login", "ag"]),
            ],
            "logout": [MatrixRun(args: ["logout", "cfx"]), MatrixRun(args: ["logout", "cx"])],
            "remove": [
                MatrixRun(args: ["remove", "spare"]), MatrixRun(args: ["remove", "cx"]),
                MatrixRun(args: ["remove", "cfx"]), MatrixRun(args: ["remove", "ag"]),
            ],
            "run": [
                MatrixRun(args: ["run", "--print-command", "main"]),
                MatrixRun(args: ["run", "main"]), MatrixRun(args: ["run", "cx"]),
                MatrixRun(args: ["run", "cfx"]),
                MatrixRun(args: ["run", "main", "--report-limit"]),
                // A reader saves the settings verdict first, so this one copies trust and starts.
                MatrixRun(args: ["run", "main"], before: [["doctor"]], trusting: "spare"),
            ],
            "uninstall": [MatrixRun(args: ["uninstall"])],
            "signin-check": [MatrixRun(args: ["signin-check"])],
            "signin-noted": [
                MatrixRun(args: ["signin-noted", "main", "--ends-at", "2099-01-01T00:00:00Z"])
            ],
            // The status tool's answer leaves out every email and plan name, so the rules of the
            // tool's own output hold for it too.
            "mcp": [
                MatrixRun(args: ["mcp"], input: mcpSession(MCPWire.call(1, "status"))),
                MatrixRun(args: ["mcp"], input: mcpSession(MCPWire.call(1, "pick"))),
                MatrixRun(
                    args: ["mcp"],
                    input: mcpSession(MCPWire.call(1, "pick", "{\"settings\":\(callerSettings)}"))),
                MatrixRun(
                    args: ["mcp"],
                    input: mcpSession(MCPWire.call(1, "pick", "{\"engine\":\"codex\"}"))),
                MatrixRun(
                    args: ["mcp"],
                    input: mcpSession(MCPWire.call(1, "pick", "{\"task\":\"mix\"}"))),
                MatrixRun(args: ["mcp", "--print-config"]),
            ],
            "trust ensure": [MatrixRun(args: ["trust", "ensure", "spare"])],
        ]
    }

    /// The MCP handshake, then `call`.
    static func mcpSession(_ call: String) -> String { MCPWire.session([call]) }

    /// Where a `before` step gets the planted email.
    static let emailMark = "%email"

    /// What Claude Code sends a status line command on standard input, with a canary in each of
    /// its values, so the line shows none of it.
    static let statusLineInput =
        "{\"session_id\":\"%@\",\"cwd\":\"%@\",\"model\":{\"display_name\":\"%@\"},"
        + "\"workspace\":{\"current_dir\":\"%@\"},"
        + "\"rate_limits\":{\"five_hour\":{\"used_percentage\":42,\"resets_at\":1}}}\n"

    /// The `before` steps of `run`, with the planted email in place of `emailMark`.
    static func beforeSteps(_ run: MatrixRun, _ canaries: [Canary]) -> [[String]] {
        let email = LeakMatrix.named(canaries, "email").value
        return run.before.map { $0.map { $0.replacingOccurrences(of: emailMark, with: email) } }
    }

    /// The reply shapes every fake vendor gets: one that matches the registry, so the usual paths
    /// run; one where the email matches and only the plan differs; one whose email, plan and probe
    /// differ, so the failure paths run too; and one that adds noise to every call but a probe.
    enum Reply: String, CaseIterable, Sendable { case matching, planOnly, changed, noisy }

    static func plantReplies(_ cli: CLIHome, _ canaries: [Canary], _ reply: Reply) throws {
        func value(_ name: String) -> String { LeakMatrix.named(canaries, name).value }
        let email = reply == .changed ? value("email") : "main@example.com"
        let plan = [.matching, .noisy].contains(reply) ? "max_20x" : value("plan-name")
        let extras =
            "\"accountId\":\"\(value("account-id"))\",\"orgId\":\"\(value("org-id"))\","
            + "\"orgName\":\"\(value("org-name"))\",\"lastPrompt\":\"\(value("prompt"))\","
            + "\"ownerEmail\":\"\(value("email"))\",\"planName\":\"\(value("plan-name"))\","
            + "\"cwd\":\"\(value("home-path"))\",\"apiKey\":\"\(value("api-key"))\""
        try cli.fake(
            "auth.json",
            "{\"loggedIn\":true,\"email\":\"\(email)\",\"planTier\":\"\(plan)\","
                + "\"subscriptionType\":\"max\",\"loginExpiresAt\":\"2099-01-01T00:00:00Z\","
                + extras + "}")
        try cli.fake("auth.exit", "0")
        let now = Int(Date().timeIntervalSince1970)
        var probe =
            "{\"type\":\"system\",\"subtype\":\"init\",\"owner\":\"\(value("email"))\","
            + "\"cwd\":\"\(value("home-path"))\",\"accountId\":\"\(value("account-id"))\","
            + "\"planName\":\"\(value("plan-name"))\"}\n"
        switch reply {
        case .matching, .planOnly, .noisy:
            probe +=
                "{\"type\":\"rate_limit_event\",\"rate_limit_info\":{\"status\":\"allowed\","
                + "\"unifiedWindows\":{\"five_hour\":{\"utilization\":0.1,\"resetsAt\":\(now + 10_000)},"
                + "\"seven_day\":{\"utilization\":0.2,\"resetsAt\":\(now + 400_000)}}}}\n"
                + "{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"text\",\"text\":\"\(value("prompt"))\"}]}}\n"
                + "{\"type\":\"result\",\"subtype\":\"success\",\"is_error\":false,\"result\":\"\(value("prompt"))\"}\n"
        case .changed:
            probe +=
                "{\"type\":\"result\",\"is_error\":true,\"result\":\"failed for \(value("oauth-token")) \(value("prompt")) \(value("org-id"))\"}\n"
            try cli.fake("stderr.txt", "noise \(value("api-key")) \(value("email")) noise\n")
        }
        try cli.fake("probe.jsonl", probe)
        // What `claude setup-token` prints, with the token in a line of prose as a person sees it.
        try cli.fake(
            "setup-token.out", "Your token is \(value("oauth-token-real-shape"))\nKeep it safe.\n")
        if reply == .noisy {
            try cli.fake(
                "noise.out",
                "noise \(value("api-key")) \(value("email")) \(value("account-id")) "
                    + "\(value("org-id")) \(value("prompt")) noise\n")
        }
        // Every fake vendor reply carries an account id, an email, a plan name and a prompt.
        let vendor =
            "{\"account\":{\"id\":\"\(value("account-id"))\",\"email\":\"\(value("email"))\","
            + "\"planType\":\"\(value("plan-name"))\"},\"prompt\":\"\(value("prompt"))\","
            + "\"org\":\"\(value("org-id"))\"}\n"
        try cli.fake("codex-stdout.txt", vendor)
        try plantCodexReplies(cli, canaries, reply)
        try plantAgyReplies(cli, canaries, reply)
        try plantTrustReplies(cli, canaries)
    }

    /// What the fake `claude` answers to the two trust calls. Claude Code describes the account in
    /// both answers, so each holds every planted fact, on standard output and on standard error. The
    /// default folder trusts the folder the matrix runs in and `spare` does not, so
    /// `trust ensure spare` goes all the way.
    static func plantTrustReplies(_ cli: CLIHome, _ canaries: [Canary]) throws {
        let facts = canaries.enumerated().map { "\"fact\($0)\":\"\($1.value)\"" }
            .joined(separator: ",")
        try cli.fake("version.txt", "2.1.354 (Claude Code)\n")
        try letOnly("default", trust: FileManager.default.currentDirectoryPath, cli)
        try cli.fake("trust-extra.txt", facts)
        try cli.fake("trust-report-stderr.txt", "{\(facts)}\n")
        try cli.fake("control-noise.txt", "{\"type\":\"system\",\(facts)}\n")
        try cli.fake("control-reply.json", "{\(facts),\"workspace_trust_recorded\":true}")
        try cli.fake("control-stderr.txt", "{\(facts)}\n")
    }

    /// Makes `account`, `default` or `spare`, the only one that trusts the folder `path`.
    static func letOnly(_ account: String, trust path: String, _ cli: CLIHome) throws {
        for name in ["default", "spare"] {
            try cli.fake("trusted-\(name).txt", name == account ? path + "\n" : "")
        }
    }

    /// What the fake `agy` answers: a reply in the reader's shape, with the planted email,
    /// account id and plan name on its standard error; the same shape with them as extra keys of
    /// a row; a reply of another shape that holds them; and one with them in every row.
    static func plantAgyReplies(_ cli: CLIHome, _ canaries: [Canary], _ reply: Reply) throws {
        func value(_ name: String) -> String { LeakMatrix.named(canaries, name).value }
        let email = value("agy-email")
        let account = value("agy-account-id")
        let plan = value("agy-plan-name")
        let facts = "\(email) \(account) \(plan)"
        let good = try AgyStage.docReply()
        try cli.fake("agy-version.txt", "agy 1.5.22 \(facts)\n")
        try cli.fake("agy-stderr.txt", "signed in as \(facts) \(value("prompt"))\n")
        try cli.fake("agy-exit", "0")
        switch reply {
        case .matching:
            try cli.fake("agy-stdout.txt", good)
        case .planOnly:
            try cli.fake(
                "agy-stdout.txt",
                good.replacingOccurrences(
                    of: "\"limit\":\"weekly\"",
                    with: "\"limit\":\"weekly\",\"plan_tier\":\"\(plan)\""))
        case .changed:
            try cli.fake(
                "agy-stdout.txt",
                "{\"email\":\"\(email)\",\"account_id\":\"\(account)\",\"plan_tier\":\"\(plan)\","
                    + "\"quota\":{\"gemini-weekly\":{\"remaining_fraction\":0.5}}}\n")
        case .noisy:
            try cli.fake(
                "agy-stdout.txt",
                good.replacingOccurrences(
                    of: "\"model_group\":",
                    with: "\"email\":\"\(email)\",\"account_id\":\"\(account)\",\"model_group\":"))
        }
    }

    /// What the fake `codex app-server` answers: the account id, the user id, the email, the plan
    /// name, a prompt, an organization name and the program's folder in every reply. The changed
    /// reply is an error whose text holds them too, and the noisy one adds a notification that
    /// holds them before each answer.
    static func plantCodexReplies(_ cli: CLIHome, _ canaries: [Canary], _ reply: Reply) throws {
        func value(_ name: String) -> String { LeakMatrix.named(canaries, name).value }
        try cli.stageCodex(canaries: canaries)
        let facts =
            "\(value("account-id")) \(value("email")) \(value("plan-name")) \(value("prompt")) "
            + "\(value("org-name")) \(value("home-path")) \(value("oauth-token"))"
        switch reply {
        case .changed:
            try cli.fake(
                "codex-error-limits.json", "{\"code\":-1,\"message\":\"failed for \(facts)\"}")
        case .noisy:
            try cli.fake(
                "codex-noise.txt",
                "{\"method\":\"account/updated\",\"params\":{\"text\":\"\(facts)\"}}\n")
        case .matching, .planOnly:
            break
        }
    }

    /// The environment every run gets: each canary under its own name, and the names a vendor
    /// uses for its keys.
    static func environment(_ canaries: [Canary]) -> [String: String] {
        var env: [String: String] = [:]
        for (index, canary) in canaries.enumerated() { env["AB_CANARY_\(index)"] = canary.value }
        env["ANTHROPIC_API_KEY"] = LeakMatrix.named(canaries, "api-key").value
        env["OPENAI_API_KEY"] = LeakMatrix.named(canaries, "oauth-token-real-shape").value
        // The Antigravity read runs as it will once a version is tested: with a test's window.
        env.merge(AgyStage.window) { $1 }
        return env
    }

    /// A home with the fakes, a login account `main`, a token account `tok` signed in with the
    /// planted token, a folder account `spare`, the Codex login account `cx` and the Codex folder
    /// account `cfx`, the default folder's settings file holding a canary, and a vendor sign-in
    /// planted in every engine home and in the folder the tool made for `cfx`.
    static func seed(_ canaries: [Canary]) throws -> CLIHome {
        let cli = try CLIHome()
        try cli.installVendorFakes()
        try plantReplies(cli, canaries, .matching)
        try cli.fake("default.exit", "0")
        let context = ToolContext(home: cli.home, ambient: [:])
        var config = Config(accounts: [
            Account(
                label: "main", kind: Kind.login, role: Role.pool, email: "main@example.com",
                expectedPlanTier: "max_20x")
        ])
        config.fable.probe = false
        // Antigravity on, with its one account and a task that lists every engine.
        config.antigravity.enabled = true
        var agy = Account(label: "ag", kind: Kind.login, role: Role.pool)
        agy.engine = Engine.antigravity
        agy.freePersonal = true
        config.accounts.append(agy)
        config.tasks = ["mix": [Engine.claude, Engine.codex, Engine.antigravity]]
        try ConfigStore(context: context).save(config)
        try HookRecord(context: context).record(.empty)
        let token = LeakMatrix.named(canaries, "oauth-token").value
        try cli.settings("{\"env\":{\"AB_PLANTED\":\"\(token)\"}}")
        try EngineHomes.plant(EngineHomes.signIns(), under: cli.home)
        // What `share-sessions` shares, so its runs reach the change.
        try FileManager.default.createDirectory(
            at: context.defaultClaudeFolder.appendingPathComponent("sessions"),
            withIntermediateDirectories: true)
        let env = environment(canaries)
        _ = try cli.run(["add", "tok"], env: env)
        _ = try cli.run(["login", "tok", "--paste"], env: env, stdin: token + "\n")
        _ = try cli.run(["add", "spare", "--kind", "folder"], env: env)
        // Trust is asked only of a folder whose settings are shared.
        let hooks = HookRecord(context: context)
        try hooks.record(try hooks.readSettings())
        _ = try cli.runOnTerminal(["link", "spare"], env: env, typing: "spare\n")
        _ = try cli.run(["add", "cx", "--engine", "codex"], env: env)
        _ = try cli.run(["add", "cfx", "--engine", "codex", "--kind", "folder"], env: env)
        try EngineHomes.plant([folderSignIn(canaries)], under: cli.home)
        return cli
    }

    static let folderSignInPath =
        ".agent-balancer/engines/codex/cfx/" + CredentialDenylist.codexSignIn

    /// Codex's own sign-in in the folder the tool made for `cfx`, holding the planted token.
    static func folderSignIn(_ canaries: [Canary]) -> PlantedSignIn {
        PlantedSignIn(
            engine: Engine.codex, path: folderSignInPath,
            canary: LeakMatrix.named(canaries, "oauth-token"))
    }

    /// Every place a run left something a scan reads.
    static func places(_ cli: CLIHome, _ out: Support.Output) -> [String: Data] {
        var found: [String: Data] = ["stdout": out.stdout, "stderr": out.stderr]
        // The sign-in planted in a folder the tool made is Codex's own, not the tool's output.
        for (path, data) in Gathered.regularFiles(under: cli.dataRoot)
        where ".agent-balancer/" + path != folderSignInPath {
            found["data/" + path] = data
        }
        // Outside the data folder, apart from what the test planted and the fakes' own records.
        let planted = Set(EngineHomes.signIns().map(\.path) + [defaultSettings])
        for (path, data) in Gathered.regularFiles(
            under: cli.home, skipping: EngineHomes.outsideTheDataFolder)
        where !planted.contains(path) && !path.hasPrefix(".local/bin/") {
            found["home/" + path] = data
        }
        return found
    }

    static func help(_ words: [String]) throws -> String {
        let bin = try #require(Support.builtBinary(), "build the package before running tests")
        let out = try Support.run(bin, words + ["--help"], env: ["PATH": "/usr/bin:/bin"])
        return String(decoding: out.stdout, as: UTF8.self)
    }

    // MARK: tests

    @Test func everyCommandOfTheListHasAMatrixEntry() throws {
        let commands = try LeakMatrix.commandList(help: Self.help)
        #expect(commands.count >= 20, "the list read from --help is too short: \(commands)")
        let gaps = LeakMatrix.gaps(commands: commands, entries: Set(Self.entries().keys))
        #expect(gaps.isEmpty, "\(gaps)")
    }

    @Test func aCommandAddedWithoutAnEntryFailsTheListCheck() {
        let entries = Set(Self.entries().keys)
        let listed = Array(entries) + ["newcommand", "config newsub"]
        let gaps = LeakMatrix.gaps(commands: listed, entries: entries)
        #expect(gaps == ["no matrix entry for: newcommand", "no matrix entry for: config newsub"])
        let stale = LeakMatrix.gaps(commands: Array(entries).dropLast(), entries: entries)
        #expect(stale.count == 1 && stale[0].hasPrefix("entry for no command: "))
    }

    @Test(arguments: Reply.allCases)
    func noCommandLeaksAnythingTheVendorsOrTheEnvironmentHeld(reply: Reply) throws {
        let canaries = LeakMatrix.canaries()
        let env = Self.environment(canaries)
        var found: [String] = []
        var ran = 0
        for (command, runs) in Self.entries().sorted(by: { $0.key < $1.key }) {
            for run in runs {
                let cli = try Self.seed(canaries)
                defer { cli.cleanup() }
                try Self.plantReplies(cli, canaries, reply)
                for step in Self.beforeSteps(run, canaries) { _ = try cli.run(step, env: env) }
                if let account = run.trusting {
                    let here = FileManager.default.currentDirectoryPath
                    try Self.letOnly(account, trust: here, cli)
                }
                if run.sharing {
                    let link = SessionsLink(context: ToolContext(home: cli.home, ambient: [:]))
                    #expect(try link.turnOn("spare") == .on(kept: nil))
                }
                var args = run.args
                let token = LeakMatrix.named(canaries, "oauth-token").value
                if let index = args.firstIndex(where: { $0.contains("%@") }) {
                    args[index] = args[index].replacingOccurrences(of: "%@", with: token)
                }
                let typed =
                    run.typesCanary.map { LeakMatrix.named(canaries, $0).value + "\n" }
                    ?? run.input?.replacingOccurrences(of: "%@", with: token)
                let out = try cli.run(args, env: env, stdin: typed)
                ran += 1
                let usageError = out.status == 64
                #expect(!usageError, "\(command): the entry's arguments do not parse")
                found += LeakMatrix.findings(
                    Self.places(cli, out), canaries: canaries, command: run.rule ?? command,
                    label: "\(command) \(reply.rawValue)")
            }
        }
        #expect(ran >= 30)
        let masked = found.map { LeakMask.masked($0, canaries) }
        #expect(masked.isEmpty, "\(masked)")
    }

    // MARK: the scan itself

    /// Each canary as text, as the tool writes it into JSON, and in JSON that is the text of another
    /// JSON string, as in an MCP reply.
    @Test func theScanFindsEveryCanaryWhereItIsNotAllowedAndMasksIt() throws {
        let canaries = LeakMatrix.canaries()
        let encoder = StatusDocument.encoder()
        for canary in canaries {
            let text = Data(("x " + canary.value + " y").utf8)
            let json = try encoder.encode([canary.value])
            let nested = try encoder.encode([String(decoding: json, as: UTF8.self)])
            for (form, data) in [("text", text), ("JSON", json), ("JSON in JSON", nested)] {
                let found = LeakMatrix.findings(
                    ["stdout": data], canaries: canaries, command: "doctor", label: "doctor")
                let isAllowed = LeakMatrix.allowed(canary.name, place: "stdout", command: "doctor")
                #expect(found.isEmpty == isAllowed, "\(canary.name) as \(form)")
                let shown = found.map { LeakMask.masked($0, canaries) }.joined()
                let leaked = LeakDetector.contains(Data(shown.utf8), canaries: [canary])
                #expect(!leaked, "\(canary.name) as \(form) printed")
            }
        }
    }

    @Test func theScanFindsACanaryInAFileUnderTheDataRootAndOutsideIt() {
        let canaries = LeakMatrix.canaries()
        let id = LeakMatrix.named(canaries, "account-id")
        let places = [
            "data/state/readings/main.json": Data(id.value.utf8),
            "home/x/y.json": Data(id.value.utf8),
            "data/config.json": Data(id.value.utf8),
        ]
        let found = LeakMatrix.findings(places, canaries: canaries, command: "pick", label: "pick")
        #expect(found.count == 3)
        #expect(found.allSatisfy { $0.contains("account-id") })
    }

    @Test func theAllowedPlacesAreTheOnesTheSacredConstraintNames() {
        for token in ["oauth-token", "api-key", "oauth-token-real-shape"] {
            #expect(
                LeakMatrix.allowed(
                    token, place: "data/" + LeakMatrix.tokenFolder + "lab.json", command: "login"))
            #expect(
                LeakMatrix.allowed(
                    token, place: "data/" + LeakMatrix.launchFolder + "lab/x.json", command: "run"))
            #expect(!LeakMatrix.allowed(token, place: "data/config.json", command: "login"))
            #expect(!LeakMatrix.allowed(token, place: "stdout", command: "login"))
            #expect(!LeakMatrix.allowed(token, place: "data/state/events.json", command: "x"))
        }
        for fact in ["email", "plan-name"] {
            #expect(LeakMatrix.allowed(fact, place: "data/config.json", command: "init"))
            #expect(LeakMatrix.allowed(fact, place: "data/state/status.json", command: "init"))
            #expect(LeakMatrix.allowed(fact, place: "stdout", command: "status --json"))
            #expect(!LeakMatrix.allowed(fact, place: "stdout", command: "pick"))
            #expect(!LeakMatrix.allowed(fact, place: "data/picks.log", command: "pick"))
            #expect(!LeakMatrix.allowed(fact, place: "stderr", command: "status"))
        }
        // A plan name has no exception: not `doctor`, not `pick`, not the event log or the
        // current-state file, which an issue text reaches.
        for command in ["doctor", "pick", "pick --json", "refresh", "signin-check"] {
            #expect(
                !LeakMatrix.allowed("plan-name", place: "stdout", command: command), "\(command)")
        }
        for place in [
            "data/state/events.jsonl", "data/state/current.json", "data/picks.log", "stderr",
        ] {
            #expect(!LeakMatrix.allowed("plan-name", place: place, command: "status"), "\(place)")
        }
        for fact in ["org-id", "org-name", "home-path", "account-id", "prompt"] {
            #expect(!LeakMatrix.allowed(fact, place: "data/config.json", command: "status"))
            #expect(!LeakMatrix.allowed(fact, place: "stdout", command: "status"))
        }
    }

    @Test func thePlanTierFieldOfTheCurrentStateIsTheOnlyPlaceItMayHoldAPlanName() {
        let canaries = LeakMatrix.canaries()
        let plan = LeakMatrix.named(canaries, "plan-name").value
        let record = "{\"accounts\":{\"main\":{\"planTier\":\"\(plan)\",\"state\":\"ok\"}}}"
        let kept = LeakMatrix.findings(
            ["data/state/current.json": Data(record.utf8)], canaries: canaries, command: "status",
            label: "status")
        #expect(kept.isEmpty, "\(kept)")
        let text =
            "{\"accounts\":{\"main\":{\"planTier\":\"max\",\"error\":{\"text\":\"Plan is \(plan)\"}}}}"
        let leaked = LeakMatrix.findings(
            ["data/state/current.json": Data(text.utf8)], canaries: canaries, command: "status",
            label: "status")
        #expect(leaked == ["status: canary plan-name in data/state/current.json"])
        let other = LeakMatrix.findings(
            ["data/state/events.jsonl": Data(record.utf8)], canaries: canaries, command: "status",
            label: "status")
        #expect(other.count == 1)
    }

    /// The status command may print an email or a plan name; its one line may not.
    @Test func theLineMayHoldNoEmailOrPlanNameWhereTheStatusMay() {
        let canaries = LeakMatrix.canaries()
        for fact in ["email", "plan-name"] {
            #expect(!LeakMatrix.allowed(fact, place: "stdout", command: LeakMatrix.statusLine))
            #expect(LeakMatrix.allowed(fact, place: "stdout", command: "status"))
            #expect(
                LeakMatrix.allowed(
                    fact, place: "data/state/status.json", command: LeakMatrix.statusLine))
            let value = LeakMatrix.named(canaries, fact).value
            let found = LeakMatrix.findings(
                ["stdout": Data(("next: " + value).utf8)], canaries: canaries,
                command: LeakMatrix.statusLine, label: "line")
            #expect(found == ["line: canary \(fact) in stdout"], "\(found)")
        }
    }

    /// The line's run reads a saved status that holds the planted email under every reply, in the
    /// row of the account the line names, and the plan name where the reply places the sign-in,
    /// so its clean scan is not the scan of a line with nothing to leak.
    @Test(arguments: Reply.allCases)
    func theLineRunReadsAStatusThatHoldsThePlantedEmail(reply: Reply) throws {
        let canaries = LeakMatrix.canaries()
        let env = Self.environment(canaries)
        let run = try #require(Self.entries()["status"]?.first { $0.args.contains("--line") })
        let cli = try Self.seed(canaries)
        defer { cli.cleanup() }
        try Self.plantReplies(cli, canaries, reply)
        for step in Self.beforeSteps(run, canaries) { _ = try cli.run(step, env: env) }
        let saved = cli.read("state/status.json")
        let email = LeakMatrix.named(canaries, "email").value
        #expect(saved.contains(email))
        // The email stays main's own, so the reply that keeps it places main's sign-in and plan.
        if reply == .planOnly {
            #expect(saved.contains(LeakMatrix.named(canaries, "plan-name").value))
        }
        let document = try #require(
            JSONSerialization.jsonObject(with: Data(saved.utf8)) as? [String: Any])
        let next = try #require(document["next"] as? [String: Any])
        let named = try #require((next["all"] as? [String: Any])?["label"] as? String)
        let rows = try #require(document["accounts"] as? [[String: Any]])
        let holds = rows.contains {
            $0["label"] as? String == named && $0["email"] as? String == email
        }
        #expect(holds, "the row of \(named), the account the line names, holds no planted email")
        let token = LeakMatrix.named(canaries, "oauth-token").value
        let input = run.input?.replacingOccurrences(of: "%@", with: token)
        let out = try cli.run(run.args, env: env, stdin: input)
        #expect(
            out.status == 0,
            "\(LeakMask.masked(String(decoding: out.stderr, as: UTF8.self), canaries))")
        #expect(String(decoding: out.stdout, as: UTF8.self).hasPrefix("next: \(named) "))
        let seen = Gathered.found(canaries, in: out.stdout + out.stderr)
        #expect(seen.isEmpty, "\(seen)")
    }

    @Test func everyFakeVendorReplyCarriesAnAccountIdAnEmailAPlanAndAPrompt() throws {
        let canaries = LeakMatrix.canaries()
        let cli = try CLIHome()
        defer { cli.cleanup() }
        try cli.installVendorFakes()
        for reply in Reply.allCases {
            try Self.plantReplies(cli, canaries, reply)
            for name in ["codex-stdout.txt", "auth.json", "probe.jsonl"] {
                let text = cli.fakeRecord(name)
                for fact in ["account-id", "email", "plan-name", "prompt"] {
                    let value = LeakMatrix.named(canaries, fact).value
                    let present = text.contains(value)
                    #expect(present, "\(reply.rawValue) \(name) lacks \(fact)")
                }
            }
            // `agy` carries its own facts, allowed nowhere, in every reply: in its output when the
            // reply is out of shape, else on standard error and in its version line.
            let agy = ["agy-stdout.txt", "agy-stderr.txt", "agy-version.txt"].map(cli.fakeRecord)
                .joined()
            for fact in ["agy-account-id", "agy-email", "agy-plan-name", "prompt"] {
                let present = agy.contains(LeakMatrix.named(canaries, fact).value)
                #expect(present, "\(reply.rawValue) agy lacks \(fact)")
            }
        }
    }

    @Test func everyFakeCodexReplyCarriesEveryPersonalFactAndTheMatrixRunsTheCodexPaths() throws {
        let canaries = LeakMatrix.canaries()
        let cli = try Self.seed(canaries)
        defer { cli.cleanup() }
        for reply in Reply.allCases {
            try Self.plantReplies(cli, canaries, reply)
            let planted =
                cli.fakeRecord("codex-reply-limits.json")
                + cli.fakeRecord("codex-reply-account.json")
                + cli.fakeRecord("codex-reply-initialize.json")
                + cli.fakeRecord("codex-error-limits.json") + cli.fakeRecord("codex-noise.txt")
            for fact in ["account-id", "email", "plan-name", "prompt", "org-name", "home-path"] {
                let present = planted.contains(LeakMatrix.named(canaries, fact).value)
                #expect(present, "\(reply.rawValue) codex reply lacks \(fact)")
            }
        }
        let runs = Self.entries().values.flatMap { $0 }.map(\.args)
        for needed in [
            ["refresh", "--force", "--label", "cx"], ["pick", "--json", "--engine", "codex"],
            ["add", "cx2", "--engine", "codex"], ["remove", "cx"], ["run", "cx"],
            ["add", "cfx2", "--engine", "codex", "--kind", "folder"], ["login", "cfx"],
            ["logout", "cfx"], ["remove", "cfx"], ["run", "cfx"],
        ] {
            #expect(runs.contains(needed), "\(needed)")
        }
        #expect(cli.read("config.json").contains("\"codex\""), "the seed holds no Codex account")
    }

    /// The Codex read reaches its answer in the matrix: a plain reply gives a reading, a changed one
    /// gives none, and neither leaves a fact of the vendor anywhere.
    @Test func theMatrixReadsTheCodexAccountAndLeaksNothingFromItsReplies() throws {
        let canaries = LeakMatrix.canaries()
        let env = Self.environment(canaries)
        for reply in Reply.allCases {
            let cli = try Self.seed(canaries)
            defer { cli.cleanup() }
            try Self.plantReplies(cli, canaries, reply)
            let out = try cli.run(["refresh", "--force", "--label", "cx"], env: env)
            let read = cli.read("state/readings/cx.json")
            if reply == .changed {
                #expect(out.status == 1 && read.isEmpty, "\(reply.rawValue)")
            } else {
                #expect(out.status == 0 && read.contains("app_server"), "\(reply.rawValue)")
            }
            let found = LeakMatrix.findings(
                Self.places(cli, out), canaries: canaries, command: "refresh",
                label: "refresh \(reply.rawValue)")
            #expect(found.map { LeakMask.masked($0, canaries) }.isEmpty, "\(found)")
        }
    }

    /// The Antigravity read reaches its answer in the matrix: the reply in the reader's shape gives
    /// a reading, every other reply gives none, and none leaves a fact of the vendor anywhere.
    @Test func theMatrixReadsTheAntigravityAccountAndLeaksNothingFromItsReplies() throws {
        let canaries = LeakMatrix.canaries()
        let env = Self.environment(canaries)
        for reply in Reply.allCases {
            let cli = try Self.seed(canaries)
            defer { cli.cleanup() }
            try Self.plantReplies(cli, canaries, reply)
            let out = try cli.run(["refresh", "--engine", "antigravity"], env: env)
            let read = cli.read("state/readings/ag.json")
            if reply == .matching {
                #expect(out.status == 0 && read.contains("Gemini"), "\(reply.rawValue)")
            } else {
                #expect(out.status == 1 && read.isEmpty, "\(reply.rawValue)")
            }
            #expect(cli.agyStarts.contains("usage --json"), "\(reply.rawValue)")
            let found = LeakMatrix.findings(
                Self.places(cli, out), canaries: canaries, command: "refresh",
                label: "refresh antigravity \(reply.rawValue)")
            #expect(found.map { LeakMask.masked($0, canaries) }.isEmpty, "\(found)")
        }
        // A reply in the reader's shape that gives the account id or the email as a model group
        // is out of shape: neither is stored or shown.
        for fact in ["agy-account-id", "agy-email"] {
            let cli = try Self.seed(canaries)
            defer { cli.cleanup() }
            try Self.plantReplies(cli, canaries, .matching)
            let planted = LeakMatrix.named(canaries, fact).value
            try cli.fake(
                "agy-stdout.txt",
                try AgyStage.docReply().replacingOccurrences(
                    of: "\"model_group\":\"Gemini models\"",
                    with: "\"model_group\":\"\(planted)\""))
            #expect(cli.fakeRecord("agy-stdout.txt").contains(planted), "\(fact)")
            let out = try cli.run(["refresh", "--engine", "antigravity"], env: env)
            #expect(out.status == 1 && cli.read("state/readings/ag.json").isEmpty, "\(fact)")
            #expect(cli.agyStarts.contains("usage --json"), "\(fact)")
            let found = LeakMatrix.findings(
                Self.places(cli, out), canaries: canaries, command: "refresh",
                label: "refresh antigravity group \(fact)")
            #expect(found.map { LeakMask.masked($0, canaries) }.isEmpty, "\(found)")
        }
    }

    /// Whether the matrix plants `channel`: the evidence is in what a replies plant or in the
    /// entries the matrix runs. The switch has no default, so a channel added to `Channel` does not
    /// compile until the matrix plants it.
    static func plants(
        _ channel: Channel, canaries: [Canary], seeded: CLIHome, env: [String: String]
    ) throws -> Bool {
        func has(_ file: String, _ canary: String, in reply: Reply) throws -> Bool {
            try plantReplies(seeded, canaries, reply)
            return seeded.fakeRecord(file).contains(LeakMatrix.named(canaries, canary).value)
        }
        let runs = entries().values.flatMap { $0 }
        switch channel {
        case .fakeClaudeStdout: return try has("noise.out", "api-key", in: .noisy)
        case .fakeClaudeStderr: return try has("stderr.txt", "api-key", in: .changed)
        case .authStatusExtraField: return try has("auth.json", "api-key", in: .matching)
        case .probeResultErrorText: return try has("probe.jsonl", "oauth-token", in: .changed)
        case .settingsEnvValue:
            let token = LeakMatrix.named(canaries, "oauth-token").value
            let file = seeded.home.appendingPathComponent(defaultSettings)
            return ((try? String(contentsOf: file, encoding: .utf8)) ?? "").contains(token)
        case .parentEnvironment:
            return canaries.allSatisfy { canary in env.values.contains(canary.value) }
        case .tokenFileValue:
            let token = Data(LeakMatrix.named(canaries, "oauth-token").value.utf8)
            return Gathered.regularFiles(under: seeded.dataRoot).contains {
                $0.key.hasPrefix(LeakMatrix.tokenFolder) && $0.value.range(of: token) != nil
            }
        case .setupTokenOutput:
            let ran = runs.contains { $0.args == ["login", "tok"] }
            return try ran && has("setup-token.out", "oauth-token-real-shape", in: .matching)
        case .pastedToken:
            return runs.contains { $0.args.contains("--paste") && $0.typesCanary == "oauth-token" }
        case .callerSettingsJSON:
            return runs.contains { $0.args.contains { $0.contains("%@") } }
        }
    }

    @Test func theMatrixPlantsEveryChannelOfTheList() throws {
        let canaries = LeakMatrix.canaries()
        let cli = try Self.seed(canaries)
        defer { cli.cleanup() }
        let env = Self.environment(canaries)
        for channel in Channel.allCases {
            let planted = try Self.plants(channel, canaries: canaries, seeded: cli, env: env)
            #expect(planted, "the matrix does not plant \(channel)")
        }
    }

    /// A probe that fails with no answer shows nothing of the child's error. Its text names the
    /// organization and must reach no output and no file.
    @Test func aFailedProbeShowsNoOrganizationNameFromTheChildsError() throws {
        let canaries = LeakMatrix.canaries()
        let env = Self.environment(canaries)
        let cli = try Self.seed(canaries)
        defer { cli.cleanup() }
        try Self.plantReplies(cli, canaries, .matching)
        let org = LeakMatrix.named(canaries, "org-name").value
        try cli.fake("probe.jsonl", "{\"type\":\"system\",\"subtype\":\"init\"}\n")
        try cli.fake("probe.exit", "1")
        try cli.fake(
            "stderr.txt", "Request failed. Organization \(org) is over its limit.\nmore\n")
        let out = try cli.run(["refresh", "--force"], env: env)
        #expect(out.status != 64)
        #expect(!cli.fakeRecord("cwd.log").isEmpty, "the probe never ran")
        let found = LeakMatrix.findings(
            Self.places(cli, out), canaries: canaries, command: "refresh", label: "failed probe")
        #expect(found.isEmpty, "\(found.map { LeakMask.masked($0, canaries) })")
    }

    @Test func theSetupTokenAndNoiseRunsReachTheirChannels() throws {
        let canaries = LeakMatrix.canaries()
        let env = Self.environment(canaries)
        let cli = try Self.seed(canaries)
        defer { cli.cleanup() }
        try Self.plantReplies(cli, canaries, .noisy)
        let out = try cli.run(["login", "tok"], env: env)
        #expect(out.status != 64)
        #expect(cli.fakeRecord("args.log").contains("setup-token"), "setup-token never ran")
    }

    /// The MCP runs reach their tools, so a clean scan is not a scan of runs that refused at once:
    /// the status tool answers with the document, a pick answers, the planted caller settings are
    /// refused with the command's text, and the setup text prints.
    @Test func theMatrixMCPRunsReachTheirTools() throws {
        let canaries = LeakMatrix.canaries()
        let env = Self.environment(canaries)
        let token = LeakMatrix.named(canaries, "oauth-token").value
        var answers: [(isError: Bool?, text: String?)] = []
        let runs = try #require(Self.entries()["mcp"])
        #expect(runs.count == 6)
        for run in runs {
            let cli = try Self.seed(canaries)
            defer { cli.cleanup() }
            let input = run.input?.replacingOccurrences(of: "%@", with: token)
            let out = try cli.run(run.args, env: env, stdin: input)
            #expect(out.status == 0, "\(run.args)")
            if run.input == nil {
                let printed = String(decoding: out.stdout, as: UTF8.self)
                #expect(printed.contains("[mcp_servers.agent-balancer]"))
                continue
            }
            let reply = MCPWire.reply(out, 1)
            answers.append((MCPWire.isError(reply), MCPWire.text(reply)))
        }
        #expect(answers.count == 5)
        #expect(answers[0].isError == false && answers[0].text?.contains("\"accounts\"") == true)
        #expect(answers[1].isError == false && answers[1].text?.contains("\"candidates\"") == true)
        #expect(answers[2].isError == true)
        #expect(answers[2].text?.contains("launch.envNames") == true)
        #expect(answers[3].isError == false && answers[3].text?.contains("\"engine\"") == true)
        // The task that lists every engine, Antigravity included, answers too.
        #expect(answers[4].isError == false && answers[4].text?.contains("\"engine\"") == true)
        #expect(runs.allSatisfy { $0.rule == nil })
    }

    /// Every MCP run, the status tool's included, is held to the rules of the tool's own output:
    /// an email or a plan name passes in none, though the status command may print both.
    @Test func noMCPAnswerMayHoldAnEmailOrAPlanName() {
        let canaries = LeakMatrix.canaries()
        for fact in ["email", "plan-name"] {
            let value = LeakMatrix.named(canaries, fact).value
            let places = ["stdout": Data(("{\"text\":\"" + value + "\"}").utf8)]
            let status = LeakMatrix.findings(
                places, canaries: canaries, command: "status", label: "status")
            #expect(status.isEmpty, "\(fact)")
            let mcp = LeakMatrix.findings(places, canaries: canaries, command: "mcp", label: "mcp")
            #expect(mcp == ["mcp: canary \(fact) in stdout"], "\(fact)")
        }
        for fact in ["oauth-token", "org-id", "account-id", "prompt"] {
            let value = LeakMatrix.named(canaries, fact).value
            let places = ["stdout": Data(value.utf8)]
            let found = LeakMatrix.findings(
                places, canaries: canaries, command: "status", label: "mcp")
            #expect(found.count == 1, "\(fact)")
        }
    }

    @Test func theMatrixPlantsEveryCanaryChannel() throws {
        let canaries = LeakMatrix.canaries()
        let env = Self.environment(canaries)
        #expect(Set(env.keys).isSuperset(of: ["ANTHROPIC_API_KEY", "OPENAI_API_KEY"]))
        for (index, canary) in canaries.enumerated() {
            let same = env["AB_CANARY_\(index)"] == canary.value
            #expect(same, "\(canary.name)")
        }
        #expect(
            Set(canaries.map(\.name)).isSuperset(of: [
                "oauth-token", "email", "org-id", "account-id", "plan-name", "prompt",
            ]))
        let cli = try Self.seed(canaries)
        defer { cli.cleanup() }
        let token = LeakMatrix.named(canaries, "oauth-token").value
        let tokenFiles = Gathered.regularFiles(under: cli.dataRoot).filter {
            $0.key.hasPrefix(LeakMatrix.tokenFolder)
        }
        let planted = tokenFiles.values.contains { $0.range(of: Data(token.utf8)) != nil }
        #expect(planted, "the token is not in its token file")
        #expect(cli.read("config.json").contains("\"spare\""))
        let settings = try String(
            contentsOf: cli.home.appendingPathComponent(Self.defaultSettings), encoding: .utf8)
        let inSettings = settings.contains(token)
        #expect(inSettings)
    }

    /// Both rows that copy trust read each answer and record it, so their clean scan is not the scan
    /// of a command that stopped early. `run` checks the sign-in first and copies nothing after a
    /// failed check, so only the matching reply takes it all the way. Each row then runs once more
    /// with a report that holds every fact and no trusted value, so its refusal is scanned too.
    @Test(arguments: Reply.allCases)
    func bothTrustRowsReadAnswersThatHoldEveryFactAndLeakNone(reply: Reply) throws {
        let canaries = LeakMatrix.canaries()
        var rows = [
            (
                args: ["trust", "ensure", "spare"], from: "default", to: "spare",
                refusal: "Error: Claude Code gave no usable trust report for 'spare'"
            )
        ]
        if reply == .matching {
            rows.append(
                (
                    args: ["run", "main"], from: "spare", to: "default",
                    refusal: "Warning: Claude Code gave no usable trust report for 'main'"
                ))
        }
        for row in rows {
            let note = row.args.joined(separator: " ") + " " + reply.rawValue
            let cli = try Self.seed(canaries)
            defer { cli.cleanup() }
            try Self.plantReplies(cli, canaries, reply)
            for answer in [
                "trust-extra.txt", "trust-report-stderr.txt", "control-reply.json",
                "control-stderr.txt",
            ] {
                let held = Gathered.found(canaries, in: Data(cli.fakeRecord(answer).utf8))
                #expect(Set(held) == Set(canaries.map(\.name)), "\(answer)")
            }
            // In a folder of its own, wherever the test run starts.
            let folder = cli.home.appendingPathComponent("project")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let resolved = try #require(realpath(folder.path, nil))
            defer { free(resolved) }
            let real = String(cString: resolved)
            try Self.letOnly(row.from, trust: real, cli)
            var env = ["HOME": cli.home.path, "PATH": "/usr/bin:/bin"]
            env.merge(Self.environment(canaries)) { $1 }
            // `run` starts only once a reader has saved its verdict on the settings.
            _ = try cli.run(["doctor"], env: Self.environment(canaries))
            func expectNoLeak(_ out: Support.Output, _ note: String) {
                let found = LeakMatrix.findings(
                    Self.places(cli, out), canaries: canaries, command: row.args[0], label: note)
                #expect(found.map { LeakMask.masked($0, canaries) }.isEmpty, "\(found)")
            }
            let out = try TestChild(
                cli.exe, row.args, env: env, in: folder, input: .bytes(Data())
            ).finish()
            #expect(out.status == 0, "\(note)")
            #expect(cli.fakeRecord("trusted-\(row.to).txt") == real + "\n", "\(note)")
            expectNoLeak(out, note)

            try cli.fake("trust-report-\(row.to).txt", cli.fakeRecord("trust-report-stderr.txt"))
            // `run` shows its line on a terminal only, and starts the session all the same.
            let isRun = row.args[0] == "run"
            // Held open, since the terminal would show the end of its input.
            let keys = Pipe()
            defer { try? keys.fileHandleForWriting.close() }
            let refused = try TestChild(
                isRun ? URL(fileURLWithPath: "/usr/bin/script") : cli.exe,
                (isRun ? ["-q", "/dev/null", cli.exe.path] : []) + row.args, env: env, in: folder,
                input: .handle(keys.fileHandleForReading)
            ).finish()
            #expect(refused.status == (isRun ? 0 : 1), "\(note)")
            let lines = String(decoding: refused.stdout + refused.stderr, as: UTF8.self)
                .split(whereSeparator: \.isNewline)
            let isNamed = lines.contains { $0.hasPrefix(row.refusal) }
            #expect(isNamed, "\(note): no line starts with \(row.refusal)")
            expectNoLeak(refused, note + " with no usable report")
        }
    }
}
