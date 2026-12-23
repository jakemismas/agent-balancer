import Foundation
import Testing

@testable import Core

private func text(_ data: Data) -> String { String(decoding: data, as: UTF8.self) }

/// `trust ensure`, and the copy `run` makes before a session, end to end against the fake `claude`
/// in a temporary home. The fake keeps one list of trusted folders per account, so a second report
/// changes only when an exchange saved something.
@Suite struct TrustCLITests {
    /// A home with the login account `main`, the token account `pool`, the folder accounts `work`
    /// and `play`, the Codex account `cx`, and a project folder.
    struct World {
        let cli: CLIHome
        /// The project folder by its real path, as Claude Code keeps trust.
        let project: URL

        init(
            without left: Set<String> = [], unlinked: Set<String> = [], version: String = "2.1.354"
        ) throws {
            cli = try CLIHome()
            project = try Self.folder("code/app", in: cli)
            try cli.fakeFixture("logged_in")
            try cli.fake("default.exit", "0")
            try cli.fake("version.txt", "\(version) (Claude Code)\n")
            var codex = Account(label: "cx", kind: Kind.login, role: Role.pool)
            codex.engine = Engine.codex
            let all = [
                Account(
                    label: "main", kind: Kind.login, role: Role.pool, email: "main@example.com",
                    expectedPlanTier: "max_20x"),
                Account(label: "pool", kind: Kind.token, role: Role.pool),
                Account(
                    label: "work", kind: Kind.folder, role: Role.pool, email: "work@example.com",
                    expectedPlanTier: "max_20x"),
                Account(label: "play", kind: Kind.folder, role: Role.pool), codex,
            ]
            var config = Config(accounts: all.filter { !left.contains($0.label) })
            config.fable.probe = false
            let context = ToolContext(home: cli.home, ambient: [:])
            try ConfigStore(context: context).save(config)
            for account in config.accounts where account.kind == Kind.folder {
                try NoFollowWriter(root: context.dataRoot).prepare(
                    folders: FolderPaths.folders(label: account.label))
            }
            let hooks = HookRecord(context: context)
            try hooks.record(.empty)
            // A reader saves the verdict that `run` relies on.
            _ = try hooks.readSettings()
            // Claude Code starts only in a folder whose settings are shared.
            for account in config.accounts
            where account.kind == Kind.folder && !unlinked.contains(account.label) {
                _ = try hooks.saveLinks(label: account.label, entries: [], linked: true)
            }
        }

        /// Makes the folder `path` in the home and gives its real path.
        static func folder(_ path: String, in cli: CLIHome) throws -> URL {
            let url = cli.home.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            return real(url)
        }

        func folder(_ path: String) throws -> URL { try Self.folder(path, in: cli) }

        static func real(_ url: URL) -> URL {
            URL(fileURLWithPath: FileFacts.resolve(url.path) ?? url.path)
        }

        /// Makes `folders` all that `account` trusts: `default`, or the label of a folder account.
        func trusts(_ account: String, _ folders: URL...) throws {
            try cli.fake(
                "trusted-\(account).txt", folders.map { $0.path + "\n" }.joined())
        }

        func trusted(_ account: String) -> [String] {
            cli.fakeRecord("trusted-\(account).txt").split(separator: "\n").map(String.init)
        }

        /// Starts the tool in `folder`, the project unless a test names another.
        func start(_ args: [String], in folder: URL? = nil, env extra: [String: String] = [:])
            throws -> TestChild
        {
            var env = ["HOME": cli.home.path, "PATH": "/usr/bin:/bin"]
            env.merge(extra) { $1 }
            return try TestChild(
                cli.exe, args, env: env, in: folder ?? project, input: .bytes(Data()))
        }

        func run(_ args: [String], in folder: URL? = nil, env: [String: String] = [:]) throws
            -> Support.Output
        {
            try start(args, in: folder, env: env).finish()
        }

        func ensure(_ label: String, in folder: URL? = nil, env: [String: String] = [:]) throws
            -> Support.Output
        {
            try run(["trust", "ensure", label], in: folder, env: env)
        }

        /// What the fake `claude` was started for, in order. A trust call counts only with the
        /// exact arguments of the engine table.
        var calls: [String] {
            let report = EngineTable.ClaudeCommands.trustReport.joined(separator: " ")
            let exchange = EngineTable.ClaudeCommands.trustExchange.joined(separator: " ")
            let homes = cli.fakeRecord("config-dirs.log").split(separator: "\n")
            return zip(cli.fakeRecord("args.log").split(separator: "\n"), homes).map {
                args, home in
                let account =
                    home == "unset"
                    ? "default" : String(home.split(separator: "/").dropLast().last ?? "")
                switch args {
                case "--version": return "version"
                case Substring(report): return "report \(account)"
                case Substring(exchange): return "exchange \(account)"
                default: return args.hasPrefix("--settings ") ? "session \(account)" : String(args)
                }
            }
        }
    }

    /// Claude Code asks nothing in a plain folder below a trusted one, so the step says what to do
    /// when no question comes.
    static let noQuestion =
        " If it asks nothing there, this folder or one above it is already trusted; then start an interactive or `claude --bg` session, and Claude Code decides."

    static func accept(_ label: String) -> String {
        "Run `agent-balancer run \(label)` in this folder once and accept Claude Code's question."
            + noQuestion
    }

    static func nobody(_ label: String) -> String {
        "No other account of yours trusts this folder, so '\(label)' got no trust. Run `agent-balancer run <label>` in this folder once, for any of your accounts, and accept Claude Code's question."
            + noQuestion
    }

    static func noReport(_ asked: String) -> String {
        "Claude Code gave no usable trust report for '\(asked)', so its trust could not be checked and none was copied. "
    }

    static func unanswered(_ asked: String, for label: String = "work") -> String {
        noReport(asked) + accept(label)
    }

    /// What `run` says in place of a step, whatever kept the trust from being copied.
    static let asks = "Claude Code asks you if it needs to."

    static let refused =
        "'play' was not asked whether it trusts this folder, so no trust was copied. Account 'play': its folder `~/.agent-balancer/accounts/play` is wider than 0700. Run `chmod 700 ~/.agent-balancer/accounts/play`, or run `agent-balancer remove play`."

    /// It begins with a stop, because the next copy takes that trust for the person's own answer. The
    /// line before a session cannot, so it asks to end that session. Both name the guide and no file,
    /// since an installed tool comes with none.
    static func moved(_ label: String, session: Bool = false) -> String {
        let fact =
            "This folder belongs to another repository now, and '\(label)' may trust that whole repository. "
        let guide =
            "take the trust back on every account. The guide of agent-balancer says how, under \"Trust a folder once\"."
        return session
            ? fact + "End this session if you did not mean that, and " + guide
            : "Start nothing in this folder yet. " + fact
                + "If you did not mean that, end any session here and " + guide
    }

    static func untested(_ version: String) -> String {
        "Trust is copied only with Claude Code 2.1.353 and later 2.1 versions, and this is \(version)."
    }

    static func unconfirmed(_ label: String) -> String {
        "Claude Code did not confirm that '\(label)' trusts this folder now. " + accept(label)
    }

    static let home =
        "This is your home folder or a folder above it, so trust here would cover all your files and is never copied. Run this in a project folder."
    static let homeRepository =
        "This folder belongs to a repository that holds your home folder, so its trust would cover all your files and is never copied. Run `agent-balancer run <label>` in this folder and answer Claude Code's question yourself."
    static let own =
        "This folder belongs to agent-balancer, so its trust is never copied. Run this in a project folder."
    static let gone = "This folder no longer exists. Run this in a project folder."

    /// Where macOS mounts the volume of the home folders. `/Users` is another name for a folder in it.
    static let volume = "/System/Volumes/Data"

    /// Exit 1 with `line` alone on standard error, and nothing was recorded.
    func expectRefusal(_ w: World, _ out: Support.Output, _ line: String, _ note: String = "") {
        #expect(out.status == 1 && out.stdout.isEmpty, "\(note): \(text(out.stdout))")
        #expect(text(out.stderr) == "Error: \(line)\n", "\(note)")
        #expect(!w.calls.contains { $0.hasPrefix("exchange") }, "\(note): \(w.calls)")
    }

    // MARK: Copying

    @Test(arguments: [
        ("work", "default", "main"), ("main", "work", "work"), ("pool", "work", "work"),
        ("play", "work", "work"),
    ])
    func anyAccountGetsTheTrustAnotherOneHas(target: String, source: String, named: String) throws {
        let w = try World()
        defer { w.cli.cleanup() }
        try w.trusts(source, w.project)
        let account = ["main", "pool"].contains(target) ? "default" : target
        let out = try w.ensure(target)
        #expect(out.status == 0 && out.stderr.isEmpty, "\(text(out.stderr))")
        #expect(text(out.stdout) == "'\(target)' now trusts this folder, as '\(named)' does.\n")
        #expect(w.trusted(account) == [w.project.path])
        // Asked, asked again under the lock, then the others in order until one says yes. The two
        // accounts of the default folder share one list, so neither is asked for the other.
        var calls = ["version", "report \(account)", "report \(account)"]
        if target == "play" { calls.append("report default") }
        calls += ["report \(source)", "exchange \(account)", "report \(account)"]
        #expect(w.calls == calls)
        #expect(
            Set(w.cli.fakeRecord("trust-cwd.log").split(separator: "\n").map(String.init))
                == [w.project.path])
        let again = try w.ensure(target)
        #expect(again.status == 0 && again.stderr.isEmpty)
        #expect(text(again.stdout) == "'\(target)' already trusts this folder.\n")
        #expect(w.calls == calls + ["version", "report \(account)"])
    }

    @Test func anAccountWhoseSettingsAreNotSharedIsNotAsked() throws {
        let w = try World(unlinked: ["work"])
        defer { w.cli.cleanup() }
        try w.trusts("work", w.project)
        let out = try w.ensure("play")
        #expect(out.status == 1, "\(text(out.stdout)) \(text(out.stderr))")
        #expect(!w.calls.contains("report work"), "\(w.calls)")
        #expect(!w.calls.contains { $0.hasPrefix("exchange") }, "\(w.calls)")
        #expect(w.trusted("play").isEmpty)
        // Linked again, the same account is asked and gives its trust.
        let linked = try World()
        defer { linked.cli.cleanup() }
        try linked.trusts("work", linked.project)
        #expect(try linked.ensure("play").status == 0)
        #expect(linked.calls.contains("report work"))
    }

    /// Nothing starts an exchange unless another account of the registry reports, in the same run,
    /// that it trusts this very folder. The text says that none does only when each has answered.
    @Test func withoutAPositiveReportOfAnotherAccountNothingIsRecorded() throws {
        let nobody = Self.nobody("work")
        let stages: [(String, String, (World) throws -> Void)] = [
            ("no account trusts it", nobody, { _ in }),
            ("a folder above it", nobody, { try $0.trusts("default", $0.folder("code")) }),
            ("a folder in it", nobody, { try $0.trusts("default", $0.folder("code/app/sub")) }),
            (
                "only Claude Code's configuration file says so", nobody,
                {
                    let entry =
                        "{\"projects\":{\"\($0.project.path)\":{\"hasTrustDialogAccepted\":true}}}"
                    for home in ["", ".agent-balancer/accounts/play/.claude/"] {
                        try entry.write(
                            to: $0.cli.home.appendingPathComponent(home + ".claude.json"),
                            atomically: true, encoding: .utf8)
                    }
                }
            ),
            (
                "no report", Self.unanswered("main"),
                { try $0.cli.fake("trust-report-default.txt", "trusted\n") }
            ),
            (
                "another shape", Self.unanswered("main"),
                { try $0.cli.fake("trust-report-default.txt", "{\"trusted\":\"true\"}\n") }
            ),
            (
                "a report that says yes and failed", Self.unanswered("main"),
                {
                    try $0.trusts("default", $0.project)
                    try $0.cli.fake("trust-report.exit", "1")
                }
            ),
            (
                "another main checkout", nobody,
                {
                    try $0.cli.fake(
                        "trust-report-default.txt", "{\"trusted\":true,\"root\":\"/elsewhere\"}\n")
                }
            ),
        ]
        for (note, line, stage) in stages {
            let w = try World()
            defer { w.cli.cleanup() }
            try stage(w)
            expectRefusal(w, try w.ensure("work"), line, note)
            #expect(
                w.calls == [
                    "version", "report work", "report work", "report default", "report play",
                ], "\(note)")
            #expect(w.trusted("work").isEmpty, "\(note)")
        }
        // An account without an answer does not keep the next one from being asked.
        let next = try World()
        defer { next.cli.cleanup() }
        try next.cli.fake("trust-report-default.txt", "trusted\n")
        try next.trusts("play", next.project)
        let copied = try next.ensure("work")
        #expect(text(copied.stdout) == "'work' now trusts this folder, as 'play' does.\n")
        // A default folder that no account uses is nobody's word.
        let w = try World(without: ["main", "pool"])
        defer { w.cli.cleanup() }
        try w.trusts("default", w.project)
        expectRefusal(w, try w.ensure("work"), Self.nobody("work"), "no account of that folder")
        #expect(!w.calls.contains("report default"))
    }

    /// An account whose folder is there but refused could not be asked. The text names it and the
    /// fix, and does not say that no other account trusts the folder. The others are asked all the
    /// same.
    @Test func anAccountThatCannotBeAskedIsNamedWithItsFix() throws {
        let w = try World()
        defer { w.cli.cleanup() }
        try w.trusts("play", w.project)
        let folder = w.cli.dataRoot.appendingPathComponent("accounts/play").path
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder)
        expectRefusal(w, try w.ensure("work"), Self.refused)
        #expect(w.calls == ["version", "report work", "report work", "report default"])
        // The fix it names is the one that helps.
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder)
        let copied = try w.ensure("work")
        #expect(text(copied.stdout) == "'work' now trusts this folder, as 'play' does.\n")
        // One that another account's trust makes needless is not named.
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder)
        try w.trusts("work")
        try w.trusts("default", w.project)
        let other = try w.ensure("work")
        #expect(text(other.stdout) == "'work' now trusts this folder, as 'main' does.\n")
        #expect(other.status == 0 && other.stderr.isEmpty)
    }

    /// A Claude Code that changed or dropped its report stops no launch: the command says that it
    /// could not check, exits 1 and records nothing, whatever the accounts trust.
    @Test func aClaudeCodeWithNoReportIsNamed() throws {
        let w = try World()
        defer { w.cli.cleanup() }
        try w.trusts("default", w.project)
        try w.trusts("work", w.project)
        for (answer, status) in [("", "0"), ("error: unknown command 'workspace-trust'\n", "1")] {
            try w.cli.fake("trust-report.txt", answer)
            try w.cli.fake("trust-report.exit", status)
            let before = w.calls.count
            expectRefusal(w, try w.ensure("work"), Self.unanswered("work"), answer)
            #expect(w.calls.dropFirst(before) == ["version", "report work"], "\(answer)")
        }
    }

    @Test func onlyTheSecondReportDecides() throws {
        // The answer says recorded, and the report after it says no.
        let unsaved = try World()
        defer { unsaved.cli.cleanup() }
        try unsaved.trusts("default", unsaved.project)
        try unsaved.cli.fake("trust-not-saved", "")
        let no = try unsaved.ensure("work")
        #expect(no.status == 1 && no.stdout.isEmpty)
        #expect(text(no.stderr) == "Error: \(Self.unconfirmed("work"))\n")
        #expect(unsaved.calls.suffix(2) == ["exchange work", "report work"])
        // An error answer, with nothing saved.
        try unsaved.cli.fake(
            "control-raw.txt",
            "{\"type\":\"control_response\",\"response\":{\"subtype\":\"error\",\"request_id\":\"trust\"}}\n"
        )
        #expect(text(try unsaved.ensure("work").stderr) == "Error: \(Self.unconfirmed("work"))\n")
        // The last report says yes, but about another main checkout than the one that was trusted.
        let moved = try World()
        defer { moved.cli.cleanup() }
        try moved.trusts("default", moved.project)
        try moved.cli.fake(
            "during-exchange.sh",
            "echo /elsewhere >> \"$HOME/.ab-fake/trusted-work.txt\"\necho /elsewhere > \"$HOME/.ab-fake/trust-root.txt\"\n"
        )
        let other = try moved.ensure("work")
        #expect(other.status == 1 && other.stdout.isEmpty)
        #expect(text(other.stderr) == "Error: \(Self.moved("work"))\n")
        // The answer says not recorded, and the report after it says yes.
        let saved = try World()
        defer { saved.cli.cleanup() }
        try saved.trusts("default", saved.project)
        try saved.cli.fake("control-reply.json", "{\"workspace_trust_recorded\":false}")
        let yes = try saved.ensure("work")
        #expect(yes.status == 0, "\(text(yes.stderr))")
    }

    /// A typed `claude` starts on the default folder, so the step names the command that starts the
    /// account itself. Followed to the letter, it starts Claude Code on that account and in the folder.
    @Test func theStepOfTheLineStartsTheFolderAccountInTheFolder() throws {
        let w = try World()
        defer { w.cli.cleanup() }
        let context = ToolContext(home: w.cli.home, ambient: [:])
        let home = try FolderPaths.configDir(context: context, label: "work").path
        try w.cli.fake(
            "auth-folder-work.json",
            #"{"loggedIn":true,"email":"work@example.com","planTier":"max_20x","configDirectory":"\#(home)"}"#
        )
        let linked = try w.cli.runOnTerminal(["link", "work"], typing: "work\n")
        try #require(linked.status == 0, "\(text(linked.stdout))")
        try w.trusts("default", w.project)
        try w.cli.fake("trust-not-saved", "")
        let line = text(try w.ensure("work").stderr)
        let step = try #require(line.firstMatch(of: /Run `agent-balancer ([^`]+)` in this folder/))
        try w.cli.fake("during-sign-in.sh", "pwd -P > \"$HOME/.ab-fake/session-cwd.txt\"\n")
        let out = try w.run(step.output.1.split(separator: " ").map(String.init))
        #expect(out.status == 0, "\(text(out.stderr))")
        #expect(w.calls.last == "session work", "\(w.calls)")
        #expect(w.cli.fakeRecord("session-cwd.txt") == w.project.path + "\n")
    }

    /// Claude Code keeps a worktree's trust under its main checkout. The request names the folder
    /// and leaves finding the checkout to Claude Code.
    @Test func aWorktreeIsTrustedThroughItsMainCheckout() throws {
        let w = try World()
        defer { w.cli.cleanup() }
        let checkout = try w.folder("code/main")
        let worktree = try w.folder("code/side")
        try w.cli.fake("trust-root.txt", checkout.path)
        try w.trusts("default", worktree)
        expectRefusal(w, try w.ensure("work", in: worktree), Self.nobody("work"))
        try w.trusts("default", checkout)
        let out = try w.ensure("work", in: worktree)
        #expect(out.status == 0, "\(text(out.stderr))")
        #expect(w.trusted("work") == [checkout.path])
        let sent = w.cli.fakeRecord("control-requests.log")
        #expect(sent.contains("\"directory\":\"\(worktree.path)\""))
        #expect(!sent.contains(checkout.path))
    }

    // MARK: Folders that are refused

    @Test func theHomeFolderAndTheToolsOwnFoldersAreRefusedBeforeAnythingStarts() throws {
        let w = try World()
        defer { w.cli.cleanup() }
        let link = w.cli.home.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: w.cli.home)
        var refused = [
            (w.cli.home, Self.home), (link, Self.home),
            (w.cli.home.deletingLastPathComponent(), Self.home),
            (URL(fileURLWithPath: "/"), Self.home), (w.cli.dataRoot, Self.own),
            (w.cli.dataRoot.appendingPathComponent("accounts"), Self.own),
            (w.cli.dataRoot.appendingPathComponent("accounts/play/.claude"), Self.own),
        ]
        // No walk up from the home folder meets the mount point of its volume.
        if FileManager.default.fileExists(atPath: Self.volume + World.real(w.cli.home).path) {
            let volume = URL(fileURLWithPath: Self.volume)
            refused += [(volume, Self.home), (volume.deletingLastPathComponent(), Self.home)]
        }
        for (folder, line) in refused {
            // Whatever another account trusts.
            try w.trusts("default", World.real(folder))
            for label in ["work", "main"] {
                expectRefusal(w, try w.ensure(label, in: folder), line, folder.path)
            }
        }
        #expect(w.calls.isEmpty)
    }

    /// The folder is replaced by a link after another account was asked about it, so nothing is
    /// recorded for whatever the link leads to.
    @Test func aFolderReplacedDuringTheCommandGetsNoTrust() throws {
        let w = try World()
        defer { w.cli.cleanup() }
        let aside = try w.folder("aside")
        try w.trusts("default", w.project, aside)
        // The third report is the one of `main`, which says yes.
        try w.cli.fake(
            "during-trust-report.sh",
            """
            [ "$(wc -l < "$HOME/.ab-fake/trust-cwd.log")" -eq 3 ] || exit 0
            mv "$HOME/code/app" "$HOME/code/was" && ln -s "$HOME/aside" "$HOME/code/app"

            """)
        let out = try w.ensure("work")
        expectRefusal(w, out, Self.unanswered("main"))
        #expect(w.trusted("work").isEmpty)
    }

    @Test func aFolderThatIsGoneIsRefused() throws {
        let w = try World()
        defer { w.cli.cleanup() }
        let out = try TestChild(
            URL(fileURLWithPath: "/bin/sh"),
            ["-c", "rmdir \"$PWD\" && exec \"$0\" trust ensure work", w.cli.exe.path],
            env: ["HOME": w.cli.home.path, "PATH": "/usr/bin:/bin"], in: try w.folder("gone"),
            input: .bytes(Data())
        ).finish()
        expectRefusal(w, out, Self.gone)
        #expect(w.calls.isEmpty)
    }

    /// Trust is kept for the whole repository, so a home folder kept in one would be covered from
    /// any folder of it. Only the first report runs, which names the repository.
    @Test func aRepositoryThatHoldsTheHomeFolderOrSitsInTheToolsFolderIsRefused() throws {
        let w = try World()
        defer { w.cli.cleanup() }
        let home = World.real(w.cli.home)
        var roots = [
            (home.path, Self.homeRepository),
            (home.deletingLastPathComponent().path, Self.homeRepository),
            (World.real(w.cli.dataRoot).path + "/accounts", Self.own),
            (home.path + "/gone/away", Self.unanswered("work")),
        ]
        // The same folder by the other path macOS gives it, and the start of that path.
        let twin = Self.volume + home.path
        if FileManager.default.fileExists(atPath: twin) {
            roots += [(twin, Self.homeRepository), (Self.volume, Self.homeRepository)]
        }
        for (root, line) in roots {
            try w.cli.fake("trust-root.txt", root)
            try w.trusts("default", URL(fileURLWithPath: root))
            let before = w.calls.count
            expectRefusal(w, try w.ensure("work"), line, root)
            #expect(w.calls.dropFirst(before) == ["version", "report work"], "\(root)")
        }
    }

    // MARK: Who may ask, and with what

    /// Claude Code documents neither trust call, so a version older than the tested ones, or one
    /// that does not say which it is, is asked nothing, also when the account trusts the folder. An
    /// answer in the folder would change nothing then, so the step is about the version.
    @Test func anOlderVersionIsAskedNothing() throws {
        let w = try World()
        defer { w.cli.cleanup() }
        try w.trusts("default", w.project)
        try w.trusts("work", w.project)
        for version in ["2.1.352", "2.0.999"] {
            try w.cli.fake("version.txt", "\(version) (Claude Code)\n")
            expectRefusal(
                w, try w.ensure("work"),
                Self.untested(version)
                    + " Update Claude Code with `claude update`, then run this again.", version)
        }
        try w.cli.fake("version.txt", "unknown\n")
        expectRefusal(
            w, try w.ensure("work"),
            "Claude Code did not say its version, so no trust was copied. Check that `claude --version` shows one, then run this again."
        )
        #expect(Set(w.calls) == ["version"])
        for version in ["2.1.353", "2.1.999"] {
            try w.cli.fake("version.txt", "\(version) (Claude Code)\n")
            try w.trusts("work")
            #expect(try w.ensure("work").status == 0, "\(version)")
        }
    }

    /// Claude Code updates itself. A version newer than the tested ones still says whether the
    /// account trusts the folder, so no launch stops in a folder that it trusts. It is asked that
    /// alone: no other account is asked, and nothing is recorded.
    @Test func aNewerVersionOnlySaysWhetherTheAccountTrustsTheFolder() throws {
        for version in ["2.2.0", "3.0.0"] {
            let w = try World(version: version)
            defer { w.cli.cleanup() }
            try w.trusts("work", w.project)
            let out = try w.ensure("work")
            #expect(out.status == 0 && out.stderr.isEmpty, "\(version): \(text(out.stderr))")
            #expect(text(out.stdout) == "'work' already trusts this folder.\n", "\(version)")
            #expect(w.calls == ["version", "report work"], "\(version)")
            try w.trusts("work")
            try w.trusts("default", w.project)
            expectRefusal(
                w, try w.ensure("work"), Self.untested(version) + " " + Self.accept("work"),
                version)
            #expect(w.calls.dropFirst(2) == ["version", "report work"], "\(version)")
            // One that dropped the report is named too, so the person sees why there is no answer.
            try w.cli.fake("trust-report-work.txt", "trusted\n")
            expectRefusal(
                w, try w.ensure("work"),
                Self.noReport("work") + Self.untested(version) + " " + Self.accept("work"), version)
            #expect(w.calls.dropFirst(4) == ["version", "report work"], "\(version)")
        }
    }

    @Test func theRuleIsTheSameInAChatAndNoFolderCanBeNamed() throws {
        let w = try World()
        defer { w.cli.cleanup() }
        let chat = [
            "CLAUDE_CODE_CHILD_SESSION": "1", "CLAUDECODE": "1", "CLAUDE_CONFIG_DIR": "/planted",
            "ANTHROPIC_API_KEY": "planted",
        ]
        expectRefusal(w, try w.ensure("work", env: chat), Self.nobody("work"))
        try w.trusts("default", w.project)
        let out = try w.ensure("work", env: chat)
        #expect(out.status == 0, "\(text(out.stderr))")
        #expect(!w.cli.fakeRecord("env-full.txt").contains("planted"))
        for args in [
            ["trust", "ensure"], ["trust", "ensure", "work", w.project.path],
            ["trust", "ensure", "work", "--folder", w.project.path], ["trust", "work"],
        ] {
            #expect(try w.run(args).status == 64, "\(args)")
        }
        // A launcher looks for this line to see whether the tool has the command.
        let help = text(try w.run(["help", "trust"]).stdout).split(separator: "\n")
        #expect(help.contains { $0.hasPrefix("USAGE: agent-balancer trust") }, "\(help)")
    }

    /// Behind a proxy, a sign-in that is due can be renewed only with the proxy names. Both calls get
    /// them where the usage probe does, and nowhere else. The version check needs no network.
    @Test func theProxyNamesReachTheTrustCallsWhenTheConfigLetsThem() throws {
        let proxy = "HTTPS_PROXY=http://proxy.example.com"
        for passes in [true, false] {
            let w = try World()
            defer { w.cli.cleanup() }
            let store = ConfigStore(context: ToolContext(home: w.cli.home, ambient: [:]))
            var config = try store.loadRequired()
            config.probe.passProxyEnv = passes
            try store.save(config)
            try w.trusts("default", w.project)
            let out = try w.ensure("work", env: ["HTTPS_PROXY": "http://proxy.example.com"])
            #expect(out.status == 0, "\(text(out.stderr))")
            let got = w.cli.fakeRecord("env-full.txt").split(separator: "\n").filter { $0 == proxy }
            #expect(w.calls.filter { $0 != "version" }.count == 5)
            #expect(got.count == (passes ? 5 : 0), "\(passes)")
        }
    }

    @Test func onlyAClaudeCodeAccountWithItsFolderIsAsked() throws {
        let w = try World()
        defer { w.cli.cleanup() }
        for label in ["work", "play"] {
            try FileManager.default.removeItem(
                at: w.cli.dataRoot.appendingPathComponent("accounts/\(label)"))
        }
        try w.trusts("default", w.project)
        for (label, line) in [
            ("nobody", Messages.noAccountLabelled("nobody")),
            ("Bad", Messages.noAccountLabelled("Bad")),
            (
                "cx",
                "'cx' is a codex account. Trust is copied only between Claude Code accounts."
            ), ("work", FolderPaths.missingText("work")),
        ] {
            expectRefusal(w, try w.ensure(label), line, label)
        }
        #expect(w.calls.isEmpty)
        // An account whose folder is gone is passed over, and nothing makes the folder again.
        try w.trusts("default")
        expectRefusal(w, try w.ensure("main"), Self.nobody("main"))
        #expect(w.calls == ["version", "report default", "report default"])
        #expect(
            !FileManager.default.fileExists(
                atPath: w.cli.dataRoot.appendingPathComponent("accounts/work").path))
    }

    // MARK: One at a time

    /// The name of the lock a call for `label` in the folder or repository `root` takes.
    func lockName(_ w: World, _ label: String, _ root: URL) throws -> String {
        let context = ToolContext(home: w.cli.home, ambient: [:])
        let account = try #require(try ConfigStore(context: context).loadRequired().account(label))
        return TrustCarry.lockName(account, root: root.path)
    }

    /// That lock, or nil while a call holds it.
    func lock(_ w: World, _ label: String, _ root: URL) throws -> FileLock? {
        try NoFollowWriter(root: w.cli.dataRoot).acquireLock(
            folders: Layout.locksFolders, name: lockName(w, label, root), wait: 0)
    }

    /// When the file of that lock last changed, in nanoseconds.
    func lockChange(_ w: World, _ label: String, _ root: URL) throws -> Int {
        let path = try (Layout.locksFolders + [lockName(w, label, root)]).reduce(w.cli.dataRoot) {
            $0.appendingPathComponent($1)
        }.path
        var info = stat()
        let found = stat(path, &info)
        try #require(found == 0)
        return info.st_ctimespec.tv_sec * 1_000_000_000 + info.st_ctimespec.tv_nsec
    }

    /// Two calls at once, from two folders of one repository. The fake keeps the one that records the
    /// trust in its exchange, with the lock held, until the other has heard "not trusted" too. That
    /// one finds the folder trusted afterwards, so the trust is recorded once.
    @Test func twoCallsAtOnceRecordTheTrustOnce() throws {
        let w = try World()
        defer { w.cli.cleanup() }
        let repository = try w.folder("code")
        try w.cli.fake("trust-root.txt", repository.path)
        try w.trusts("default", repository)
        try w.cli.fake("hold-exchange", "")
        defer { try? w.cli.fake("go-exchange", "") }
        let calls = try [w.project, w.folder("code/other")].map {
            try w.start(["trust", "ensure", "work"], in: $0)
        }
        // The one with the lock asks twice before it records, and the other has asked once.
        try #require(
            SignInRace.waitUntil {
                let answers = w.cli.fakeRecord("trust-answers.log").split(separator: "\n")
                return SignInRace.faked(w.cli, "held-exchange")
                    && answers.filter { $0 == "work false" }.count >= 3
            })
        let free = try lock(w, "work", repository)
        try w.cli.fake("go-exchange", "")
        #expect(free == nil)
        let ended = try calls.map { try $0.finish() }
        #expect(ended.map(\.status) == [0, 0], "\(ended.map { text($0.stderr) })")
        #expect(
            Set(ended.map { text($0.stdout) }) == [
                "'work' now trusts this folder, as 'main' does.\n",
                "'work' already trusts this folder.\n",
            ])
        #expect(w.calls.filter { $0.hasPrefix("exchange") } == ["exchange work"])
    }

    /// How far the later call gets, with no program to race against: the test holds the lock in place
    /// of the first call and records the trust before it lets go. The later call hears "not trusted"
    /// and stops there. Then it asks again and finds the folder trusted, so it records nothing itself.
    @Test func aSecondCallForTheSameTrustWaitsForTheFirst() throws {
        let w = try World()
        defer { w.cli.cleanup() }
        let repository = try w.folder("code")
        try w.cli.fake("trust-root.txt", repository.path)
        try w.trusts("default", repository)
        let first = try #require(try lock(w, "work", repository))
        defer { first.release() }
        let taken = try lockChange(w, "work", repository)
        let second = try w.start(["trust", "ensure", "work"], in: try w.folder("code/other"))
        // A call that opens the lock sets its mode again. One with a lock of its own goes on asking.
        try #require(
            SignInRace.waitUntil {
                (try? lockChange(w, "work", repository)) != taken || w.calls.count > 2
            })
        #expect(w.calls == ["version", "report work"], "the second call did not wait")
        try w.trusts("work", repository)
        first.release()
        let out = try second.finish()
        #expect(out.status == 0, "\(text(out.stderr))")
        #expect(text(out.stdout) == "'work' already trusts this folder.\n")
        #expect(w.calls == ["version", "report work", "report work"])
    }

    /// A call that cannot have the lock gives up at its own end and records nothing. Calls for
    /// another folder or another account go through while the lock is held.
    @Test func onlyCallsForTheSameAccountAndFolderWaitForEachOther() throws {
        let w = try World()
        defer { w.cli.cleanup() }
        let other = try w.folder("code/other")
        try w.trusts("default", w.project, other)
        let work = try #require(try lock(w, "work", w.project))
        defer { work.release() }
        #expect(try w.ensure("work", in: other).status == 0)
        #expect(try w.ensure("play").status == 0)
        // The accounts of the default folder share one trust list, so they share its lock.
        try w.trusts("default")
        let main = try #require(try lock(w, "main", w.project))
        defer { main.release() }
        let began = Date()
        // Long enough for a busy Mac to bring each call to its lock.
        let waiting = try ["work", "pool"].map {
            try w.start(["trust", "ensure", $0], env: Self.seconds(12))
        }
        for (label, call) in zip(["work", "pool"], waiting) {
            let out = try call.finish()
            #expect(out.status == 1 && out.stdout.isEmpty, "\(label)")
            #expect(
                text(out.stderr)
                    == "Error: Another command is still copying this folder's trust to '\(label)'. Try again in a moment.\n"
            )
        }
        // The wait is part of the one limit, which the environment shortened from 20 seconds.
        let took = Date().timeIntervalSince(began)
        #expect(took < 20, "took \(took)")
        #expect(w.trusted("work") == [other.path] && w.trusted("default").isEmpty)
    }

    /// The lock file is all the tool writes. Neither its name nor any file of the tool's holds the
    /// folder or a word of Claude Code's answer.
    @Test func nothingTheToolWritesNamesTheFolderOrHoldsTheAnswer() throws {
        let w = try World()
        defer { w.cli.cleanup() }
        try w.trusts("default", w.project)
        let before = Set(w.cli.dataEntries().map(\.lastPathComponent))
        let out = try w.ensure("work")
        #expect(out.status == 0, "\(text(out.stderr))")
        let written = Set(w.cli.dataEntries().map(\.lastPathComponent)).subtracting(before)
        let name = try #require(written.first { $0 != "locks" })
        #expect(written.subtracting(["locks"]) == [name])
        #expect(name.wholeMatch(of: /trust-[0-9a-f]{64}\.lock/) != nil, "\(name)")
        let all = w.cli.everything(out)
        for word in ["code/app", "someone@example.com", "workspace_trust_recorded"] {
            #expect(!all.contains(word), "\(word)")
        }
        #expect(w.cli.expectPrivateModes().isEmpty)
    }

    // MARK: Limits

    static func seconds(_ count: Double) -> [String: String] {
        ["AGENT_BALANCER_TEST_DEADLINE_SECONDS": "\(count)"]
    }

    /// A report that never comes ends at its own limit. An exchange that never answers and never ends
    /// gets the whole time of the copy, so it has a shorter one here, long enough for a busy Mac to
    /// come to it.
    @Test func aProgramThatHangsIsEndedAtTheLimit() throws {
        let gone = RefreshDeadlineCLITests().gone
        for (hang, pids, line, env) in [
            ("hang-trust", "hang-trust.pids", Self.unanswered("work"), [:]),
            ("control-hang", "control-pids.log", Self.unconfirmed("work"), Self.seconds(12)),
        ] {
            let w = try World()
            defer { w.cli.cleanup() }
            try w.trusts("default", w.project)
            try w.cli.fake(hang, "60")
            let began = Date()
            let out = try w.ensure("work", env: env)
            let took = Date().timeIntervalSince(began)
            #expect(took < 20, "\(hang) took \(took)")
            #expect(out.status == 1 && out.stdout.isEmpty)
            #expect(text(out.stderr) == "Error: \(line)\n", "\(hang)")
            let started = w.cli.fakeRecord(pids).split(separator: "\n").compactMap { Int32($0) }
            #expect(started.count == 1, "\(hang)")
            for pid in started { #expect(gone(pid), "\(hang): \(pid) outlived the command") }
        }
    }

    /// Once it has answered, Claude Code can still be renewing the account's sign-in, and one that is
    /// stopped before it saved the new one leaves the account signed out. This one ends 6 seconds
    /// after its answer, and nothing stops it.
    @Test func aProgramThatEndsLateAfterItsAnswerGetsNoSignal() throws {
        let w = try World()
        defer { w.cli.cleanup() }
        try w.trusts("default", w.project)
        try w.cli.fake("control-linger", "6")
        let out = try w.ensure("work")
        #expect(w.cli.fakeRecord("control-life.log") == "eof\nsaved\n")
        #expect(text(out.stdout) == "'work' now trusts this folder, as 'main' does.\n")
        #expect(out.status == 0, "\(text(out.stderr))")
    }

    /// The same for one that gives no answer in its 10 seconds: a slow renewal can be what keeps it.
    /// It ends 3 seconds after its input closed, which leaves a busy Mac time for the steps before.
    @Test func aProgramThatNeverAnswersGetsNoSignalWhileItEnds() throws {
        let w = try World()
        defer { w.cli.cleanup() }
        try w.trusts("default", w.project)
        try w.cli.fake("control-raw.txt", "")
        try w.cli.fake("control-linger", "3")
        let out = try w.ensure("work")
        #expect(w.cli.fakeRecord("control-life.log") == "eof\nsaved\n")
        #expect(out.status == 1 && out.stdout.isEmpty)
        #expect(text(out.stderr) == "Error: \(Self.unconfirmed("work"))\n")
    }

    /// An exchange that starts late could be stopped in the middle of such a renewal, so none starts
    /// with less than 5 seconds left. A busy Mac can use up the time before that step already, which
    /// has its own text, so one of three tries has to come to it.
    @Test func noExchangeStartsWithTooLittleTimeLeft() throws {
        let line =
            "Error: The time to copy this folder's trust to 'work' ran out, so nothing was recorded. Try again in a moment.\n"
        var last = ""
        for _ in 0..<3 where last != line {
            let w = try World()
            defer { w.cli.cleanup() }
            try w.trusts("default", w.project)
            let out = try w.ensure("work", env: Self.seconds(4.9))
            #expect(out.status == 1 && out.stdout.isEmpty)
            #expect(!w.calls.contains { $0.hasPrefix("exchange") }, "\(w.calls)")
            #expect(w.trusted("work").isEmpty)
            last = text(out.stderr)
        }
        #expect(last == line)
    }

    /// A launcher that waited long enough ends the command, and the `claude` it started goes too.
    @Test func theTerminateSignalEndsTheProgramTheCommandStarted() throws {
        let w = try World()
        defer { w.cli.cleanup() }
        try w.trusts("default", w.project)
        try w.cli.fake("control-hang", "60")
        let call = try w.start(["trust", "ensure", "work"])
        try #require(SignInRace.waitUntil { !w.cli.fakeRecord("control-pids.log").isEmpty })
        let began = Date()
        // The terminate signal, and the kill signal only 5 seconds later.
        call.stop()
        #expect(Date().timeIntervalSince(began) < 5)
        let started = w.cli.fakeRecord("control-pids.log").split(separator: "\n")
            .compactMap { Int32($0) }
        #expect(started.count == 1)
        for pid in started { #expect(RefreshDeadlineCLITests().gone(pid)) }
    }

    // MARK: run and pick

    @Test func runCopiesTrustBeforeTheSessionStarts() throws {
        let w = try World()
        defer { w.cli.cleanup() }
        try w.trusts("work", w.project)
        try w.cli.fake("default.exit", "7")
        let out = try w.run(["run", "main", "--", "--model", "opus"])
        #expect(out.status == 7, "\(text(out.stderr))")
        // The session shares this output, which a program may read, so nothing is added to it.
        #expect(out.stdout.isEmpty)
        // The copy can take a while, so the sign-in is checked again between it and the session.
        let check = ["auth status --json", "auth status --text"]
        let copy = [
            "version", "report default", "report default", "report work", "exchange default",
            "report default",
        ]
        let first: [String] = [check, copy, check, ["session default"]].flatMap { $0 }
        #expect(w.calls == first, "\(w.calls)")
        #expect(w.trusted("default") == [w.project.path])
        #expect(try w.run(["run", "main"]).status == 7)
        let second: [String] = [
            check, ["version", "report default"], check, ["session default"],
        ].flatMap { $0 }
        #expect(Array(w.calls.dropFirst(first.count)) == second)
    }

    /// A person who stops `run` while it copies trust leaves no launch file and no lease, because
    /// it makes both only after the copy. The program it had started ends once its input closes.
    @Test func aRunStoppedDuringTheCopyLeavesNothingBehind() throws {
        let w = try World()
        defer { w.cli.cleanup() }
        try w.trusts("work", w.project)
        try w.cli.fake("hold-exchange", "")
        let call = try w.start(["run", "main"])
        try #require(SignInRace.waitUntil { SignInRace.faked(w.cli, "held-exchange") })
        call.stop()
        try w.cli.fake("go-exchange", "")
        let context = ToolContext(home: w.cli.home, ambient: [:])
        let launches = LaunchFiles.rootURL(context: context).path
        let files = try? FileManager.default.subpathsOfDirectory(atPath: launches)
        #expect(files == nil || files == [], "\(files ?? [])")
        let leases = try LeaseStore(context: context).current(now: Date(), leaseMinutes: 60)
        #expect(leases.isEmpty)
        #expect(w.calls.last == "exchange default")
        let started = w.cli.fakeRecord("control-pids.log").split(separator: "\n")
            .compactMap { Int32($0) }
        #expect(started.count == 1)
        for pid in started { #expect(RefreshDeadlineCLITests().gone(pid)) }
    }

    /// A check after the copy can still refuse the run. No session shows then what the copy did to the
    /// account's trust, so the refusal ends with it, on a terminal or not. It leaves out what Claude
    /// Code would ask, since it does not start.
    @Test func aRefusalAfterTheCopySaysWhatTheCopyDid() throws {
        let edit = """
            mkdir -p "$HOME/.claude"
            echo '{"hooks":{}}' > "$HOME/.claude/settings.json"

            """
        let elsewhere = """
            echo /elsewhere > "$HOME/.ab-fake/trusted-default.txt"
            echo /elsewhere > "$HOME/.ab-fake/trust-root.txt"

            """
        for (note, during, saved, line) in [
            ("copied", edit, true, " 'main' now trusts this folder, as 'work' does."),
            ("wider", edit + elsewhere, true, " Warning: " + Self.moved("main")),
            ("nothing saved", edit, false, ""),
        ] {
            let w = try World()
            defer { w.cli.cleanup() }
            try w.trusts("work", w.project)
            try w.cli.fake("during-exchange.sh", during)
            if !saved { try w.cli.fake("trust-not-saved", "") }
            let out = try w.run(["run", "main"])
            #expect(out.status == 1 && out.stdout.isEmpty, "\(note)")
            #expect(text(out.stderr) == "Error: \(Messages.settingsNotChecked)\(line)\n", "\(note)")
            #expect(!w.calls.contains { $0.hasPrefix("session") }, "\(note)")
        }
    }

    @Test func noFailureOfTheCopyStopsTheSession() throws {
        let stages: [(String, [String: String], (World) throws -> Void)] = [
            ("nobody trusts it", [:], { _ in }),
            ("a hang", Self.seconds(2), { try $0.cli.fake("hang-trust", "60") }),
            ("no report", [:], { try $0.cli.fake("trust-report.txt", "unknown command\n") }),
            ("another version", [:], { try $0.cli.fake("version.txt", "2.2.0 (Claude Code)\n") }),
            (
                "nothing saved", [:],
                {
                    try $0.trusts("work", $0.project)
                    try $0.cli.fake("trust-not-saved", "")
                }
            ),
        ]
        for (note, env, stage) in stages {
            let w = try World()
            defer { w.cli.cleanup() }
            try stage(w)
            try w.cli.fake("default.exit", "7")
            let out = try w.run(["run", "main"], env: env)
            #expect(out.status == 7 && out.stdout.isEmpty, "\(note): \(text(out.stderr))")
            #expect(w.calls.last == "session default", "\(note): \(w.calls)")
        }
    }

    /// Where there is nothing to copy, `run` starts as fast as before: no trust program runs.
    @Test func runAsksNothingWhereNothingCanBeCopied() throws {
        let w = try World()
        defer { w.cli.cleanup() }
        #expect(try w.run(["run", "main"], in: w.cli.home).status == 0)
        // The accounts of the default folder share one list.
        let alone = try World(without: ["work", "play"])
        defer { alone.cli.cleanup() }
        #expect(try alone.run(["run", "main"]).status == 0)
        for calls in [w.calls, alone.calls] {
            #expect(calls.last == "session default")
            #expect(!calls.contains { $0 == "version" || $0.hasPrefix("report") }, "\(calls)")
        }
    }

    /// On a terminal `run` says in one line what it copied, or why it could not. That line does not
    /// ask the person to start Claude Code, which starts in the folder next. `run` says nothing about
    /// a folder that is trusted already or never copied.
    @Test func runShowsAtMostOneLineOnATerminal() throws {
        let w = try World()
        defer { w.cli.cleanup() }
        try w.cli.fake("during-sign-in.sh", "echo SESSION\n")
        // Held open, since the terminal would show the end of its input.
        let keys = Pipe()
        defer { try? keys.fileHandleForWriting.close() }
        func shown(in folder: URL? = nil) throws -> [String] {
            let out = try TestChild(
                URL(fileURLWithPath: "/usr/bin/script"),
                ["-q", "/dev/null", w.cli.exe.path, "run", "main"],
                env: ["HOME": w.cli.home.path, "PATH": "/usr/bin:/bin"], in: folder ?? w.project,
                input: .handle(keys.fileHandleForReading)
            ).finish()
            #expect(out.status == 0)
            return text(out.stdout).split(whereSeparator: \.isNewline).map(String.init)
        }
        // Claude Code asks nothing with `-p` or below a trusted plain folder, so no line says that it
        // asks now.
        #expect(
            try shown() == [
                "Warning: No other account of yours trusts this folder, so 'main' got no trust. \(Self.asks)",
                "SESSION",
            ])
        try w.cli.fake("version.txt", "2.2.0 (Claude Code)\n")
        #expect(try shown() == ["Warning: \(Self.untested("2.2.0")) \(Self.asks)", "SESSION"])
        try w.cli.fake("version.txt", "2.1.354 (Claude Code)\n")
        // What another account needs, and what to do about a wider trust, stand in the line too:
        // no session settles either.
        let play = w.cli.dataRoot.appendingPathComponent("accounts/play").path
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: play)
        #expect(try shown() == ["Warning: \(Self.refused) \(Self.asks)", "SESSION"])
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: play)
        try w.trusts("work", w.project)
        try w.cli.fake("trust-not-saved", "")
        #expect(
            try shown() == [
                "Warning: Claude Code did not confirm that 'main' trusts this folder now. \(Self.asks)",
                "SESSION",
            ])
        let fake = w.cli.home.appendingPathComponent(".ab-fake")
        try w.cli.fake(
            "during-exchange.sh",
            "echo /elsewhere > \"$HOME/.ab-fake/trusted-default.txt\"\necho /elsewhere > \"$HOME/.ab-fake/trust-root.txt\"\n"
        )
        #expect(try shown() == ["Warning: \(Self.moved("main", session: true))", "SESSION"])
        for name in ["trust-not-saved", "during-exchange.sh", "trust-root.txt"] {
            try FileManager.default.removeItem(at: fake.appendingPathComponent(name))
        }
        #expect(try shown() == ["'main' now trusts this folder, as 'work' does.", "SESSION"])
        #expect(try shown() == ["SESSION"])
        // A newer version has nothing to say either where the account trusts the folder.
        try w.cli.fake("version.txt", "2.2.0 (Claude Code)\n")
        #expect(try shown() == ["SESSION"])
        try w.cli.fake("version.txt", "2.1.354 (Claude Code)\n")
        #expect(try shown(in: w.cli.home) == ["SESSION"])
        try w.cli.fake("trust-root.txt", World.real(w.cli.home).path)
        #expect(try shown() == ["SESSION"])
    }

    @Test func pickAndAPrintedLineStartNoTrustProgram() throws {
        let w = try World()
        defer { w.cli.cleanup() }
        try w.trusts("work", w.project)
        try w.cli.fakeProbe("ok.jsonl")
        let store = ConfigStore(context: ToolContext(home: w.cli.home, ambient: [:]))
        var config = try store.loadRequired()
        config.tasks = ["mix": [Engine.claude, Engine.codex]]
        try store.save(config)
        for args in [
            ["pick", "--json"], ["pick"], ["pick", "--json", "--caller", "launcher"],
            ["pick", "--json", "--dry-run"], ["pick", "--json", "--engine", "claude"],
            ["pick", "--json", "--task", "mix"], ["run", "--print-command", "main"],
        ] {
            let out = try w.run(args)
            #expect(out.status == 0, "\(args): \(text(out.stderr))")
        }
        let calls = w.calls
        #expect(!calls.isEmpty)
        #expect(
            !calls.contains {
                $0 == "version" || $0.hasPrefix("report") || $0.hasPrefix("exchange")
            }, "\(calls)")
        #expect(w.trusted("default").isEmpty)
    }

    // MARK: What the documents promise

    @Test func theGuideSaysWhatIsCopiedAndHowToTakeTrustBack() throws {
        let guide = ReadmeTests.flat(
            try ReadmeTests.section("Trust a folder once", of: ReadmeTests.read("docs/GUIDE.md")))
        for phrase in [
            // `anyAccountGetsTheTrustAnotherOneHas` holds that these accounts share a list.
            "Your login account and your token accounts share one list of trusted folders, and each folder account has its own. Without help, every folder account you add asks again,",
            // A typed `claude` starts on the default folder, not on a folder account.
            "1. Run `agent-balancer run <label>` in this folder once, for any of your accounts, and accept Claude Code's question.",
            // What Claude Code's own rules make of one answer, as its page on permissions says.
            "In a repository, it covers the whole repository and all its worktrees, also when you start in a subfolder, but no other repository inside it. A worktree counts through its main checkout.",
            "Outside a repository, it covers every folder below the one you accepted, except a repository in it. The hooks of those folders then run without a question. So accept the project's own folder, not one that holds many projects.",
            // What the tool makes of it.
            "A trusted folder above it does not count for the tool, although Claude Code may ask nothing there.",
            "The tool tells it that you accepted its question for this folder, which you did on another account,",
            "It copies the trust alone. What you answered with \"don't ask again\" is kept in the project's own folder, in `.claude/settings.local.json`,",
            "So those answers count on every account that trusts the folder.",
            "When none of your accounts trusts the folder, it copies nothing, and Claude Code asks you if it needs to.",
            "It never copies trust for your home folder, a folder above it, a repository that holds your home folder or `~/.agent-balancer`, with one exception: it does not recognize a home folder that is a linked worktree of another repository.",
            "When it cannot copy your answer, `agent-balancer trust ensure` says why in one line. `agent-balancer run` does so on a terminal, except for a folder whose trust is never copied, or when no other account has a list that can be asked.",
            "You can start Claude Code there all the same, and it asks you if it needs to.",
            "From Claude Code 2.1.281 on, a background session asks for the trust first, or ends with \"Workspace not trusted\" where nobody can answer. An older version starts it and runs the project's hooks, so start none there.",
        ] {
            #expect(guide.contains(phrase), "\(phrase)")
        }
        // One start in between brings the trust back, so the steps begin and end with that.
        let steps = [
            "**Take trust back on every account.** Removing it on one account is not enough:",
            "1. Start nothing in the folder until you are done.",
            "2. Run `claude purge <folder> -i`. It covers your login account and every token account, which share one list.",
            "Answer yes to the item named config, which holds the trust, a history of the project and its MCP servers: all three go.",
            "3. Run the same command for each folder account, with the variable CLAUDE_CONFIG_DIR set to that account's folder,",
            "4. Check every account the same way with `claude purge <folder> --dry-run`, which deletes nothing. No account may list a config item.",
            "Outside a repository, a trusted folder above covers this one as well, so take that trust back the same way.",
        ]
        let missing = ReadmeTests.outOfOrder(steps, in: guide)
        #expect(missing == nil, "missing or out of order: \(missing ?? "")")
    }

    /// An installed tool comes without the documents, so no line it prints sends a person to a file.
    @Test func noPrintedTextNamesAFileOfTheDocuments() throws {
        for name in ["Core/Models/Errors.swift", "agent-balancer/Commands/Trust.swift"] {
            let code = try ReadmeTests.read("Sources/" + name).split(separator: "\n").filter {
                !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//")
            }
            #expect(!code.isEmpty && !code.contains { $0.contains("docs/") }, "\(name)")
        }
    }

    /// The four texts for callers give one rule for exit 1. It is no ban where Claude Code checks
    /// trust itself, which it does before a background session from 2.1.281 on. An older version and
    /// `claude -p` ask nobody, so they need an exit 0. Every pick of a search holds room on its
    /// account, so none comes before a launch that Claude Code judges itself.
    @Test func theTextsForCallersGiveOneRuleForExitOne() throws {
        for (name, page) in [
            ("contract", try Self.section("Copy a folder's trust", "CONTRACT")),
            (
                "orchestrators",
                try Self.section("A worker in a folder its account does not trust", "ORCHESTRATORS")
            ),
            (
                "architecture",
                try ContractAndArchitectureTextTests.section(
                    "### 5.2 The orchestrator launch line", level: "###")
            ),
            (
                "skill",
                try PickRulesDocTests.section(
                    "skill/agent-balancer/SKILL.md", "## Before every launch", level: "##")
            ),
        ] {
            let page = page.lowercased()
            for phrase in [
                "2.1.281 or later", "`workspace not trusted`",
                "try another account only when it ends", "`claude -p`", "try another account first",
                "only after an exit 0",
                "pick again with `--exclude <label>`, repeated for each refused label, and run the command for the new account too.",
                "start nothing more", "the last line of `trust ensure`",
                "older than 2.1.353, no account gets an exit 0, so try no",
                "keep the refused labels", "`claude --add-dir <folder>`",
            ] {
                #expect(page.contains(phrase), "\(name): \(phrase)")
            }
            // A pick that finds nothing ends the search and starts nothing.
            #expect(!page.contains("first answer") && !page.contains("one exception"), "\(name)")
        }
    }

    /// The section of the document `name` under `title`, on one line.
    static func section(_ title: String, _ name: String) throws -> String {
        ReadmeTests.flat(try ReadmeTests.section(title, of: ReadmeTests.read("docs/\(name).md")))
    }

    /// What each document for callers says beyond that rule. None promises that only a person can
    /// bring trust about.
    @Test func theDocumentsForCallersSayWhatExitOneMeans() throws {
        for (doc, phrases) in [
            (
                try Self.section("Copy a folder's trust", "CONTRACT"),
                [
                    "from 2.1.326 on, `claude --bg` refuses an added folder that the account does not trust.",
                    // Claude Code's own extension is no such program: it asks first.
                    "**Session that a program starts with `claude --input-format stream-json`:** it asks nothing.",
                    "the project's hooks, `env` values, key helper and MCP servers still run (seen with 2.1.354). Claude Code's own editor extension asks before it starts a chat.",
                    "**`claude --bg` with Claude Code 2.1.281 or later:** launch it anyway. Claude Code checks trust itself: it asks for it first, or ends with `Workspace not trusted` where nobody can answer. Try another account only when it ends that way or refuses an added folder.",
                    "**`claude --bg` with an older version:** launch only after an exit 0. That version starts in a folder that nobody trusted and runs the project's hooks.",
                    // Nobody has seen this for plain `-p`, so the text says who says it.
                    "**`claude -p`:** try another account first, and launch only after an exit 0. It never asks and never stops: Claude Code's page on permissions says that it ignores the project's `permissions.allow` rules there, but that the project's hooks, `env` values and MCP servers still run.",
                    "so try no other one for a launch that needs it: start nothing and show the line.",
                    "skip this command only when the answer's `engine` is present and is not `claude`",
                    "every pick reserves part of its account for `picker.leaseMinutes` (10 minutes by default), launched or not.",
                    "It copies only an answer that a person gave Claude Code",
                    "It cannot stop another program that runs as the person",
                    "Claude Code asks nothing in a plain folder below a trusted one, unless the project brings something that needs an answer for that very folder, such as allow rules.",
                    "The command refuses the home folder, a folder above it, a repository that holds the home folder,",
                    // An account that already trusts a repository around the home folder passes there.
                    "In the home folder, a folder above it and `~/.agent-balancer` it does so for every account, so try no other one there.",
                    "Read the exit code, not the text of the line, but show the person each line. One can ask them to take trust back, and no later call repeats it.",
                ]
            ),
            (
                try Self.section(
                    "A worker in a folder its account does not trust", "ORCHESTRATORS"),
                [
                    "| `claude --bg`, Claude Code 2.1.281 or later | Launch it anyway. Claude Code checks trust itself:",
                    "| `claude --bg`, an older version | Launch only after an exit 0. That version starts the worker in a folder that nobody trusted and runs the project's hooks |",
                    "| `claude -p` | Try another account first, and launch only after an exit 0. Claude Code's page on permissions says that the project's hooks, `env` values and MCP servers still run there, without its allow rules |",
                    "every pick reserves part of its account for `picker.leaseMinutes`, launched or not.",
                    "it exits 1 for every account, so try no other one there.",
                    "skip this command only when the answer's `engine` is present and is not `claude`",
                    "it copies only an answer that you gave Claude Code",
                    "The command cannot stop another program that runs as you",
                    "If Claude Code asks nothing there, a folder above it is already trusted; then start the worker with `claude --bg` when Claude Code is 2.1.281 or later: it checks trust itself.",
                ]
            ),
            (
                try ContractAndArchitectureTextTests.section(
                    "### 5.2 The orchestrator launch line", level: "###"),
                [
                    "`claude --bg` with Claude Code 2.1.281 or later: start it anyway. Claude Code checks trust itself:",
                    "`claude --bg` with an older version, or `claude -p`: start only after an exit 0,",
                    "skip this command only when the answer's `engine` is present and is not `claude`",
                ]
            ),
            // A pick with exit 2 starts nothing, also at the end of a search.
            (
                try Self.section("Pick before every launch", "CONTRACT"),
                [
                    "| 2 | Nothing fits | Do not launch. Leave the item waiting and show `reason` |"
                ]
            ),
            (
                try Self.section("When no account is free", "ORCHESTRATORS"),
                ["Do not launch, and do not choose a label yourself:"]
            ),
            // The refused launch leaves no session either, and its account is healthy.
            (
                try Self.section("Check the launch", "CONTRACT"),
                [
                    "A `claude --bg` launch that ended for lack of trust is no such case: [Copy a folder's trust](#copy-a-folders-trust) says what to do."
                ]
            ),
        ] {
            for phrase in phrases { #expect(doc.contains(phrase), "\(phrase)") }
        }
        // Nothing offers a launch where no question comes without the version it needs.
        for file in [
            "docs/CONTRACT.md", "docs/ORCHESTRATORS.md", "docs/ARCHITECTURE.md", "docs/GUIDE.md",
            "Sources/agent-balancer/Commands/Trust.swift",
        ] {
            let page = ReadmeTests.flat(try ReadmeTests.read(file))
            for sentence in page.components(separatedBy: ". ")
            where sentence.contains("already trusted; then start") {
                #expect(sentence.contains("2.1.281 or later"), "\(file): \(sentence)")
            }
        }
    }

    /// A typed `claude` starts on the default folder, so no text sends a person there for the answer
    /// of a folder account. They all name the command that starts the account itself.
    @Test func everyTextNamesTheCommandThatStartsTheAccount() throws {
        for file in [
            "docs/CONTRACT.md", "docs/ORCHESTRATORS.md", "skill/agent-balancer/SKILL.md",
            "Sources/agent-balancer/Commands/Trust.swift", "Sources/Core/Models/Errors.swift",
        ] {
            let page = ReadmeTests.flat(try ReadmeTests.read(file)).lowercased()
            #expect(
                page.contains(
                    /run `agent-balancer run <label>` in this folder once, for any of (your|their) accounts, and accept claude code's question/
                ), "\(file)")
            for old in ["in the folder", "in this folder", "there", "here"] {
                #expect(!page.contains("start `claude` \(old)"), "\(file): \(old)")
            }
        }
    }

    /// Section 5.8 and the threat model name the cases that the copy does not see, and which lines
    /// of `run` leave the question out.
    @Test func theArchitectureNamesWhatTheCopyDoesNotSee() throws {
        let own = try ContractAndArchitectureTextTests.section("### 5.8 Folder trust", level: "##")
        let threat = try #require(
            try ReadmeTests.read("docs/ARCHITECTURE.md").split(separator: "\n").first {
                $0.hasPrefix("| T28 |")
            })
        for phrase in [
            "A home folder that is a linked worktree of another repository is not recognized there:",
            "When such a change, or a swap of the folder, is undone before the last report, the command and `run` say only that Claude Code did not confirm the trust, although it was recorded for another folder.",
            "After most failures the line says that Claude Code asks if it needs to,",
            "The line leaves those words out for trust that landed on another repository, for a folder that is gone or was replaced right before the record,",
            "For a caller, exit 1 does not always end the launch:",
        ] {
            #expect(own.contains(phrase), "\(phrase)")
        }
        for phrase in [
            "while that `.git` is still there, says so and names the way to take the trust back",
            "but it does not recognize a home folder that is a linked worktree of another repository",
        ] {
            #expect(threat.contains(phrase), "\(phrase)")
        }
    }

    /// The numbers in the documents are the ones in the code.
    @Test func theDocumentsStateTheLimitsAndTheVersionsOfTheCode() throws {
        func seconds(_ value: TimeInterval) -> String { "\(Int(value))" }
        let calls = try ContractAndArchitectureTextTests.section("### 6.2 The probe", level: "###")
        let lines = [
            EngineTable.ClaudeCommands.trustReport, EngineTable.ClaudeCommands.trustExchange,
        ].map { "claude " + $0.joined(separator: " ") }.joined(separator: " ")
        for phrase in [
            // The block from fence to fence, so an option missing at the end of a line is seen too.
            "``` \(lines) ```",
            "waits at most \(seconds(TrustForm.reportSeconds)) seconds.",
            "\(TrustForm.outputCap >> 20) MiB for the line of the answer and for all output; \(seconds(TrustForm.exchangeSeconds)) seconds for the answer; and then, with or without one, what is left of the \(seconds(TrustForm.carrySeconds)) seconds of the whole copy, but at least \(seconds(TrustForm.closeGrace)), for Claude Code to end by itself.",
            "no exchange starts with less than \(seconds(TrustForm.leastExchangeSeconds)) seconds left.",
            "ends after \(seconds(TrustForm.carrySeconds)) seconds.",
        ] {
            #expect(calls.contains(phrase), "\(phrase)")
        }
        // What an exchange cut off at the end can still take: its graces, then its output.
        let tail =
            TrustForm.closeGrace + ChildExchange.killGrace + ChildProcess.killWait + 2
        let most = seconds(TrustForm.carrySeconds + tail)
        let window = try #require(EngineTable.claudeTrustTested).lowerBound.parts
        let versions = window.map(String.init).joined(separator: ".") + " and later 2.1 versions"
        let own = try ContractAndArchitectureTextTests.section("### 5.8 Folder trust", level: "##")
        #expect(own.contains(versions) && own.contains("at most \(seconds(tail)) more to end"))
        let contract = ReadmeTests.flat(
            try ReadmeTests.section(
                "Copy a folder's trust", of: ReadmeTests.read("docs/CONTRACT.md")))
        #expect(contract.contains(versions) && contract.contains("always within \(most)."))
        // A caller that waits has not kept a slow renewal from being cut off.
        #expect(
            contract.contains(
                "Waiting is not always enough: \(seconds(TrustForm.carrySeconds)) seconds after its start, the command itself ends a Claude Code that still runs, and a renewal on a slow connection can take longer."
            ))
        let guide = ReadmeTests.flat(try ReadmeTests.read("docs/GUIDE.md"))
        #expect(guide.contains(versions))
        // A caller that stops at exit 1 has to know that a newer version still gives exit 0.
        let workers = ReadmeTests.flat(try ReadmeTests.read("docs/ORCHESTRATORS.md"))
        let threat = try #require(
            try ReadmeTests.read("docs/ARCHITECTURE.md").split(separator: "\n").first {
                $0.hasPrefix("| T28 |")
            })
        for (doc, phrase) in [
            (own, "to end by itself, with or without an answer (6.2)"),
            // Trust that landed on a wider repository looks like the person's own to the next call.
            (own, "takes that trust for the person's answer"),
            (
                String(threat),
                "A later copy takes that trust for the person's answer, so it has to be taken back on every account."
            ),
            (own, "A newer version goes as far as step 3, whose report only reads"),
            (
                contract,
                "With a newer version it copies nothing and says so, but it still exits 0 when the account trusts the folder"
            ), (guide, "With a newer version it copies nothing and says so"),
            (
                workers,
                "the command copies nothing, but it still exits 0 when the account trusts the folder"
            ),
        ] {
            #expect(doc.contains(phrase), "\(phrase)")
        }
    }
}
