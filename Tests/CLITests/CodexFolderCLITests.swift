import Foundation
import Testing

@testable import Core

/// Codex accounts in folders the tool makes: `add --engine codex --kind folder`, `login`, `logout`
/// and `remove`, and the reads, picks and runs of such an account, through the built tool and the
/// fake `codex` in the temporary home. No test starts a real `codex`: the lookup tries the home's
/// own `.local/bin` first, where the fake sits, and each test that starts one checks it was the fake.
@Suite struct CodexFolderCLITests {
    static let label = "cf"

    func setUp(claude: Bool = false, add: Bool = true, tasks: [String: [String]] = [:]) throws
        -> CLIHome
    {
        let cli = try CLIHome()
        try cli.installVendorFakes()
        try cli.fakeFixture("logged_in")
        try cli.fakeProbe("ok.jsonl")
        try cli.fake("default.exit", "0")
        let context = ToolContext(home: cli.home, ambient: [:])
        var config = Config(
            accounts: claude
                ? [
                    Account(
                        label: "main", kind: Kind.login, role: Role.pool,
                        email: "main@example.com", expectedPlanTier: "max_20x")
                ] : [], tasks: tasks)
        config.fable.probe = false
        try ConfigStore(context: context).save(config)
        try HookRecord(context: context).record(.empty)
        try cli.stageCodex()
        if add {
            let out = try cli.run(["add", Self.label, "--engine", "codex", "--kind", "folder"])
            #expect(out.status == 0, "\(text(out.stderr))")
        }
        return cli
    }

    func text(_ data: Data) -> String { String(decoding: data, as: UTF8.self) }

    func folder(_ cli: CLIHome, _ label: String = Self.label) -> URL {
        cli.dataRoot.appendingPathComponent("engines/codex/\(label)")
    }

    func lines(_ cli: CLIHome, _ name: String) -> [String] {
        cli.fakeRecord(name).split(separator: "\n").map(String.init)
    }

    func object(_ out: Support.Output) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: out.stdout) as? [String: Any])
    }

    /// A folder at 0700 with each missing folder above it, as the tool's own are.
    func makePrivateFolder(_ url: URL, under top: URL) throws {
        var at = top
        for part in url.path.dropFirst(top.path.count).split(separator: "/") {
            at.appendPathComponent(String(part))
            if !FileManager.default.fileExists(atPath: at.path) {
                try FileManager.default.createDirectory(at: at, withIntermediateDirectories: false)
            }
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: at.path)
        }
    }

    // MARK: add

    @Test func addMakesThePrivateFolderAndAConfigFileThatHoldsNoCredential() throws {
        let cli = try setUp(add: false)
        defer { cli.cleanup() }
        let out = try cli.run(["add", Self.label, "--engine", "codex", "--kind", "folder"])
        #expect(out.status == 0, "\(text(out.stderr))")
        let shown = text(out.stdout)
        #expect(shown.contains("as a Codex folder account in the pool"))
        #expect(shown.contains("~/.agent-balancer/engines/codex/cf"))
        #expect(shown.contains("agent-balancer login cf"))
        let config = try ConfigStore(context: ToolContext(home: cli.home, ambient: [:]))
            .loadRequired()
        let account = try #require(config.account(Self.label))
        #expect(account.engine == Engine.codex && account.kind == Kind.folder)
        #expect(account.role == Role.pool)
        // The folder and each folder above it are private, and the one file in it is the tool's.
        let dir = folder(cli)
        for url in [
            cli.dataRoot.appendingPathComponent("engines"),
            cli.dataRoot.appendingPathComponent("engines/codex"), dir,
        ] {
            #expect(cli.mode(url) == 0o700, "\(url.lastPathComponent)")
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path) == ["config.toml"])
        let file = dir.appendingPathComponent("config.toml")
        #expect(cli.mode(file) == 0o600)
        let body = try String(contentsOf: file, encoding: .utf8)
        #expect(body == "cli_auth_credentials_store = \"file\"\n")
        #expect(LeakMask.masked(body, []) == body)
        #expect(cli.expectPrivateModes().isEmpty, "\(cli.expectPrivateModes())")
        // An add starts no program.
        #expect(cli.fakeRecord("codex-args.log").isEmpty)
    }

    @Test func folderAccountsSitBesideTheLoginAccountAndASecondLoginAccountIsStillRefused() throws {
        let cli = try setUp(add: false)
        defer { cli.cleanup() }
        #expect(try cli.run(["add", "cx", "--engine", "codex"]).status == 0)
        for label in ["cf", "cg"] {
            let out = try cli.run(["add", label, "--engine", "codex", "--kind", "folder"])
            #expect(out.status == 0, "\(label): \(text(out.stderr))")
            let file = folder(cli, label).appendingPathComponent("config.toml")
            #expect(FileManager.default.fileExists(atPath: file.path), "\(label)")
        }
        let second = try cli.run(["add", "cy", "--engine", "codex"])
        #expect(second.status == 1)
        #expect(text(second.stderr).contains("A Codex account already exists"))
        #expect(!cli.read("config.json").contains("\"cy\""))
        // The login account's home is Codex's own, so no folder is made for it.
        #expect(!FileManager.default.fileExists(atPath: folder(cli, "cx").path))
    }

    @Test func addRefusesAFolderThatAlreadyHoldsAFileAndLeavesTheFileAlone() throws {
        let cli = try setUp(add: false)
        defer { cli.cleanup() }
        let dir = folder(cli)
        try makePrivateFolder(dir, under: cli.dataRoot)
        try Data("{\"text\":\"earlier\"}\n".utf8).write(
            to: dir.appendingPathComponent("history.jsonl"))
        let before = TreeSnapshot.take(dir)
        let out = try cli.run(["add", Self.label, "--engine", "codex", "--kind", "folder"])
        #expect(out.status == 1)
        #expect(text(out.stderr).contains("already holds files"), "\(text(out.stderr))")
        #expect(!cli.read("config.json").contains("\"cf\""))
        #expect(TreeSnapshot.take(dir) == before)
    }

    /// A registry save that another folder account's wide folder refuses takes back what `add`
    /// made and only that: an empty folder that was there before stays, with the folders above.
    @Test(arguments: [false, true])
    func addTakesBackOnlyWhatItMadeWhenTheRegistrySaveIsRefused(folderWasThere: Bool) throws {
        let cli = try setUp(add: false)
        defer { cli.cleanup() }
        let store = ConfigStore(context: ToolContext(home: cli.home, ambient: [:]))
        var config = try store.loadRequired()
        config.accounts.append(Account(label: "spare", kind: Kind.folder, role: Role.pool))
        try store.save(config)
        let spare = cli.dataRoot.appendingPathComponent("accounts/spare")
        try makePrivateFolder(spare, under: cli.dataRoot)
        #expect(chmod(spare.path, 0o755) == 0)
        if folderWasThere { try makePrivateFolder(folder(cli), under: cli.dataRoot) }
        let out = try cli.run(["add", Self.label, "--engine", "codex", "--kind", "folder"])
        #expect(out.status == 1, "\(text(out.stdout))")
        // The stop is the registry save, which comes after the folder and its file were made.
        #expect(text(out.stderr).contains("accounts/spare"), "\(text(out.stderr))")
        #expect(!cli.read("config.json").contains("\"cf\""))
        let engines = cli.dataRoot.appendingPathComponent("engines")
        if folderWasThere {
            #expect(try FileManager.default.contentsOfDirectory(atPath: folder(cli).path).isEmpty)
        } else {
            #expect(!FileManager.default.fileExists(atPath: engines.path))
        }
        #expect(chmod(spare.path, 0o700) == 0)
    }

    /// A link at `engines`, at `engines/codex` or where the account's folder belongs.
    @Test(arguments: [1, 2, 3])
    func addRefusesALinkWhereAFolderBelongsAndWritesNothingThroughIt(depth: Int) throws {
        let cli = try setUp(add: false)
        defer { cli.cleanup() }
        let decoy = cli.home.appendingPathComponent("decoy")
        try makePrivateFolder(decoy, under: cli.home)
        let parts = ["engines", "codex", Self.label]
        var parent = cli.dataRoot
        for part in parts.prefix(depth - 1) {
            parent.appendPathComponent(part)
            try makePrivateFolder(parent, under: cli.dataRoot)
        }
        try FileManager.default.createSymbolicLink(
            at: parent.appendingPathComponent(parts[depth - 1]), withDestinationURL: decoy)
        let before = TreeSnapshot.take(decoy)
        let out = try cli.run(["add", Self.label, "--engine", "codex", "--kind", "folder"])
        #expect(out.status == 1, "\(depth)")
        #expect(text(out.stderr).contains("is a link, which the tool never follows"), "\(depth)")
        #expect(TreeSnapshot.take(decoy) == before, "\(depth)")
        #expect(!cli.read("config.json").contains("\"cf\""))
        #expect(cli.fakeRecord("codex-args.log").isEmpty)
    }

    // MARK: login and logout

    @Test func loginStartsOnlyTheFakeCodexWithTheTableArgumentInTheAccountsFolder() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        var env = ["TERM": "xterm", "EDITOR": "vi", "ANTHROPIC_API_KEY": "planted"]
        for name in EnginePick.protectedNames { env[name] = "planted" }
        let out = try cli.run(["login", Self.label], env: env)
        #expect(out.status == 0, "\(text(out.stdout)) \(text(out.stderr))")
        #expect(lines(cli, "codex-args.log") == EngineTable.CodexCommands.login)
        let fake = cli.home.appendingPathComponent(".local/bin/codex").path
        #expect(lines(cli, "codex-identity.log") == [fake])
        #expect(cli.fakeRecord("codex-home.txt") == folder(cli).path + "\n")
        // The Codex row of the one table: its own keys and every ambient home go, the folder is
        // its only home, and other names pass.
        let names = Set(lines(cli, "codex-env-names.txt"))
        for gone in ["OPENAI_API_KEY", "CODEX_API_KEY", "CLAUDE_CONFIG_DIR", "ANTHROPIC_API_KEY"] {
            #expect(!names.contains(gone), "\(gone)")
        }
        for kept in ["CODEX_HOME", "GEMINI_API_KEY", "GOOGLE_API_KEY", "XAI_API_KEY", "TERM"] {
            #expect(names.contains(kept), "\(kept)")
        }
        #expect(text(out.stdout).contains("Next, run `agent-balancer refresh`"))
        #expect(cli.fakeRecord("args.log").isEmpty, "Claude Code was started")
    }

    @Test func logoutStartsOnlyTheFakeCodexShowsNothingOfItAndDropsTheReading() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        #expect(try cli.run(["refresh"]).status == 0)
        #expect(!cli.read("state/readings/cf.json").isEmpty)
        let started = lines(cli, "codex-args.log").count
        try cli.fake("codex-stdout.txt", "VENDOR-WORDS signed out\n")
        let env = ["OPENAI_API_KEY": "planted", "CODEX_HOME": "/elsewhere", "XAI_API_KEY": "kept"]
        let out = try cli.run(["logout", Self.label], env: env)
        #expect(out.status == 0, "\(text(out.stdout)) \(text(out.stderr))")
        #expect(
            Array(lines(cli, "codex-args.log").dropFirst(started))
                == EngineTable.CodexCommands.logout)
        #expect(cli.fakeRecord("codex-home.txt") == folder(cli).path + "\n")
        let names = Set(lines(cli, "codex-env-names.txt"))
        #expect(!names.contains("OPENAI_API_KEY") && names.contains("XAI_API_KEY"))
        #expect(!text(out.stdout + out.stderr).contains("VENDOR-WORDS"))
        #expect(text(out.stdout).contains("Codex signed 'cf' out"))
        // The account stays with no reading, so no pick offers it before a refresh.
        #expect(cli.read("state/readings/cf.json").isEmpty)
        #expect(cli.read("config.json").contains("\"cf\""))
        #expect(try cli.run(["pick", "--engine", "codex", "--json"]).status == 2)
    }

    @Test func aLoginLeavesNoReadingOfTheSignInBeforeIt() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        #expect(try cli.run(["refresh"]).status == 0)
        #expect(!cli.read("state/readings/cf.json").isEmpty)
        #expect(try cli.run(["login", Self.label]).status == 0)
        #expect(cli.read("state/readings/cf.json").isEmpty)
        #expect(try cli.run(["pick", "--engine", "codex", "--json"]).status == 2)
    }

    @Test func aLoginThatCodexFailsSaysSoAndExitsOne() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try cli.fake("codex-exit", "2")
        let out = try cli.run(["login", Self.label])
        #expect(out.status == 1)
        #expect(text(out.stdout).contains("Codex's login ended with status 2"))
        #expect(lines(cli, "codex-args.log") == ["login"])
    }

    @Test func aLogoutThatCodexFailsSaysSoAndExitsOne() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        #expect(try cli.run(["refresh"]).status == 0)
        let started = lines(cli, "codex-args.log").count
        try cli.fake("codex-exit", "3")
        let out = try cli.run(["logout", Self.label])
        #expect(out.status == 1)
        #expect(
            text(out.stdout).contains("Codex did not sign 'cf' out: codex exited with status 3"))
        // The text names the step and what pick does until then, and never the home path.
        let shown = text(out.stdout)
        #expect(shown.contains("Run `agent-balancer logout cf` again once Codex can sign it out"))
        #expect(shown.contains("`pick` skips it until `agent-balancer refresh` reads it again"))
        #expect(!shown.contains(cli.home.path))
        #expect(Array(lines(cli, "codex-args.log").dropFirst(started)) == ["logout"])
    }

    @Test func loginLogoutAndRemoveStartNoProgramInAChatShell() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        for verb in ["login", "logout", "remove"] {
            let out = try cli.run(
                [verb, Self.label], env: [ProtectedEnv.childSessionVariable: "1"])
            #expect(out.status == 1, "\(verb)")
            #expect(text(out.stderr).contains(Messages.chatShellRefusal), "\(verb)")
        }
        #expect(cli.fakeRecord("codex-args.log").isEmpty)
        #expect(cli.read("config.json").contains("\"cf\""))
    }

    @Test func loginAndLogoutRefuseEveryOtherAccountAndStartNothing() throws {
        let cli = try setUp(claude: true)
        defer { cli.cleanup() }
        #expect(try cli.run(["add", "cx", "--engine", "codex"]).status == 0)
        let own = try cli.run(["logout", "cx"])
        #expect(own.status == 1 && text(own.stderr).contains("uses Codex's own folder"))
        let claude = try cli.run(["logout", "main"])
        #expect(claude.status == 1 && text(claude.stderr).contains("Claude Code account"))
        #expect(try cli.run(["logout", "nobody"]).status == 1)
        for flag in ["--browser", "--paste"] {
            let out = try cli.run(["login", Self.label, flag])
            #expect(out.status == 1, "\(flag)")
        }
        #expect(cli.fakeRecord("codex-args.log").isEmpty)
        #expect(cli.fakeRecord("args.log").isEmpty)
    }

    // MARK: status, pick and run

    @Test func theFolderAccountFlowsThroughRefreshStatusPickAndRunInItsOwnFolder() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let path = folder(cli).path
        #expect(try cli.run(["login", Self.label]).status == 0)
        let refresh = try cli.run(["refresh"])
        #expect(refresh.status == 0, "\(text(refresh.stdout))")
        #expect(text(refresh.stdout).contains("cf: read (5 hour 12.0%, week 34.0%)"))
        // The read ran with the account's folder as its home.
        #expect(cli.fakeRecord("codex-home.txt") == path + "\n")
        let row = try #require(
            text(try cli.run(["status", "--cached"]).stdout).split(separator: "\n").first {
                $0.hasPrefix("cf [codex, folder]")
            })
        let shape = #"^cf \[codex, folder\] sign-in ok week 34\.0% 5h 12\.0% resets .+$"#
        #expect(row.range(of: shape, options: .regularExpression) != nil, "\(row)")
        let status = try object(try cli.run(["status", "--json", "--cached"]))
        let engines = try #require(status["engines"] as? [String: Any])
        let rows = try #require(
            (engines["codex"] as? [String: Any])?["accounts"] as? [[String: Any]])
        #expect(rows.first?["kind"] as? String == Kind.folder)
        // A launcher sets CODEX_HOME to the folder and is never told to remove it.
        let launcher = try object(
            try cli.run(["pick", "--engine", "codex", "--caller", "launcher", "--json"]))
        #expect(launcher["label"] as? String == Self.label)
        #expect(launcher["program"] as? String == "codex")
        #expect(launcher["env"] as? [String: String] == ["CODEX_HOME": path])
        #expect(launcher["args"] as? [String] == [])
        #expect(
            launcher["unsetEnv"] as? [String] == [
                "CLAUDE_CONFIG_DIR", "OPENAI_API_KEY", "CODEX_API_KEY",
            ])
        // A typed line sets it before the program.
        let typed = try object(try cli.run(["pick", "--engine", "codex", "--json"]))
        #expect(typed["launchPrefix"] as? String == "CODEX_HOME='\(path)' ")
        let line = try cli.run(["run", "--print-command", Self.label])
        #expect(line.status == 0, "\(text(line.stderr))")
        #expect(text(line.stdout) == "CODEX_HOME='\(path)' codex\n")
        let run = try cli.run(
            ["run", Self.label], env: ["CODEX_HOME": "/elsewhere", "OPENAI_API_KEY": "planted"])
        #expect(run.status == 0, "\(text(run.stderr))")
        #expect(cli.fakeRecord("codex-launch-home.txt") == path + "\n")
        #expect(!Set(lines(cli, "codex-launch-env-names.txt")).contains("OPENAI_API_KEY"))
        #expect(cli.fakeRecord("args.log").isEmpty, "Claude Code was started")
    }

    /// A signed-out folder account is told to sign in with this tool's `login`, which signs in
    /// its own folder; the login account keeps its text.
    @Test func aSignedOutFolderAccountIsToldToSignInWithItsOwnLogin() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        #expect(try cli.run(["add", "cx", "--engine", "codex"]).status == 0)
        try cli.stageCodex(signedIn: false)
        let shown = text(try cli.run(["refresh"]).stdout).split(separator: "\n").map(String.init)
        #expect(
            shown.contains("cf: unavailable (signed out: sign in with agent-balancer login cf)"),
            "\(shown)")
        #expect(
            shown.contains("cx: unavailable (signed out: sign in with codex in your own terminal)"),
            "\(shown)")
    }

    /// A Codex folder account that leads a `--task claude,codex` pick but whose folder lost the
    /// tool's config file is left out with why, and the pick answers with the Claude account.
    @Test func aTaskPickLeavesOutAFolderAccountWhoseFolderCannotBeUsed() throws {
        let cli = try setUp(claude: true, tasks: ["both": [Engine.claude, Engine.codex]])
        defer { cli.cleanup() }
        // Its week resets before the Claude account's, so it leads the pick.
        let now = Int(Date().timeIntervalSince1970)
        try cli.fake(
            "codex-reply-limits.json",
            CodexStage.limits([
                CodexStage.window(12, minutes: 300, reset: now + 10_000),
                CodexStage.window(34, minutes: 10080, reset: now + 100_000),
            ]))
        #expect(try cli.run(["refresh"]).status == 0)
        let leads = try object(try cli.run(["pick", "--json", "--task", "both", "--dry-run"]))
        #expect(leads["label"] as? String == Self.label, "\(leads)")
        try FileManager.default.removeItem(at: folder(cli).appendingPathComponent("config.toml"))
        let out = try cli.run(["pick", "--json", "--task", "both"])
        #expect(out.status == 0, "\(text(out.stdout)) \(text(out.stderr))")
        let answer = try object(out)
        #expect(answer["engine"] as? String == Engine.claude)
        #expect(answer["label"] as? String == "main")
        let candidates = try #require(answer["candidates"] as? [[String: Any]])
        let cf = try #require(candidates.first { $0["label"] as? String == Self.label })
        #expect(cf["eligible"] as? Bool == false)
        #expect(
            (cf["reason"] as? String)?.contains("lacks the config.toml this tool wrote") == true,
            "\(cf)")
    }

    // MARK: remove

    @Test func removeSignsOutThenDeletesItsOwnFileAndTheFoldersItMade() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let out = try cli.run(["remove", Self.label])
        #expect(out.status == 0, "\(text(out.stdout)) \(text(out.stderr))")
        #expect(lines(cli, "codex-args.log") == EngineTable.CodexCommands.logout)
        #expect(cli.fakeRecord("codex-home.txt") == folder(cli).path + "\n")
        #expect(text(out.stdout).contains("Codex signed it out, and its folder was deleted."))
        #expect(
            !FileManager.default.fileExists(
                atPath: cli.dataRoot.appendingPathComponent("engines").path))
        #expect(!cli.read("config.json").contains("\"cf\""))
    }

    @Test func removeLeavesEveryFileItDidNotMakeAndNamesTheFolderThatStays() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let dir = folder(cli)
        // What Codex keeps in the folder: its sign-in, which holds a canary, and its history.
        let canary = Canary(name: "codex-folder-signin", value: EngineHomes.token("eyJ"))
        let signIn = dir.appendingPathComponent(CredentialDenylist.codexSignIn)
        try "{\"access_token\":\"\(canary.value)\"}".write(
            to: signIn, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: signIn.path)
        try Data("{\"text\":\"earlier\"}\n".utf8).write(
            to: dir.appendingPathComponent("history.jsonl"))
        let foreign = TreeSnapshot.take(dir).filter { $0.key != "config.toml" }
        let out = try cli.run(["remove", Self.label])
        #expect(out.status == 0, "\(text(out.stderr))")
        let after = TreeSnapshot.take(dir)
        #expect(after["config.toml"] == nil, "the tool's own file stayed")
        #expect(after == foreign, "\(TreeSnapshot.differences(foreign, after))")
        #expect(
            text(out.stdout).contains(
                "Its folder `~/.agent-balancer/engines/codex/cf` stays with files Codex made in it")
        )
        #expect(Gathered.found([canary], in: out.stdout + out.stderr).isEmpty)
        #expect(!cli.read("config.json").contains("\"cf\""))
    }

    @Test func removeKeepsTheWholeFolderWhenCodexDoesNotSignItOut() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try cli.fake("codex-exit", "1")
        let before = TreeSnapshot.take(folder(cli))
        let out = try cli.run(["remove", Self.label])
        #expect(out.status == 1, "\(text(out.stdout))")
        #expect(lines(cli, "codex-args.log") == ["logout"])
        // The config file stays with any sign-in it points Codex at, and so does the account.
        #expect(TreeSnapshot.take(folder(cli)) == before)
        #expect(text(out.stderr).contains("Codex did not sign it out (codex exited with status 1)"))
        #expect(cli.read("config.json").contains("\"cf\""))
        #expect(
            text(out.stderr).contains(
                "Run `agent-balancer remove cf` again once Codex can sign it out."))
        // Once Codex signs it out, the same command finishes.
        try cli.fake("codex-exit", "0")
        let again = try cli.run(["remove", Self.label])
        #expect(again.status == 0, "\(text(again.stderr))")
        #expect(text(again.stdout).contains("Codex signed it out, and its folder was deleted."))
        #expect(!cli.read("config.json").contains("\"cf\""))
    }

    /// A sign-out that failed or timed out leaves the sign-in unknown, so its reading goes, as
    /// `logout` drops it, and no pick offers the account on it.
    @Test func aRemoveThatCodexDoesNotSignOutLeavesNoReadingThatPickOffers() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        #expect(try cli.run(["refresh"]).status == 0)
        #expect(!cli.read("state/readings/cf.json").isEmpty)
        try cli.fake("codex-exit", "1")
        let out = try cli.run(["remove", Self.label])
        #expect(out.status == 1)
        #expect(
            text(out.stderr).contains(
                "Its stored reading was deleted, so `pick` skips it until `agent-balancer refresh` reads it again."
            ), "\(text(out.stderr))")
        #expect(cli.read("state/readings/cf.json").isEmpty)
        #expect(try cli.run(["pick", "--engine", "codex", "--json"]).status == 2)
    }

    /// A config file the tool did not write, saved as a new file of the same length with other
    /// text, a byte shorter or a byte longer, stays byte for byte with its folder, and `remove`
    /// names it.
    @Test(arguments: ["same length", "one byte shorter", "one byte longer"])
    func removeKeepsAConfigFileThatIsNotTheToolsAndNamesIt(shape: String) throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let texts = [
            "same length": "cli_auth_credentials_store = \"auto\"\n",
            "one byte shorter": "cli_auth_credentials_store = \"file\"",
            "one byte longer": "cli_auth_credentials_store = \"file\"\n\n",
        ]
        let bytes = Data(try #require(texts[shape]).utf8)
        #expect(shape != "same length" || bytes.count == CodexFolder.configText.utf8.count)
        let file = folder(cli).appendingPathComponent("config.toml")
        try FileManager.default.removeItem(at: file)
        try bytes.write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        let out = try cli.run(["remove", Self.label])
        #expect(out.status == 0, "\(shape): \(text(out.stderr))")
        #expect(lines(cli, "codex-args.log") == ["logout"], "\(shape)")
        #expect(try Data(contentsOf: file) == bytes, "\(shape)")
        #expect(
            text(out.stdout).contains(
                "Codex signed it out. `~/.agent-balancer/engines/codex/cf/config.toml` is not the file this tool wrote, so it stays, with its folder `~/.agent-balancer/engines/codex/cf`."
            ), "\(shape): \(text(out.stdout))")
        #expect(!cli.read("config.json").contains("\"cf\""))
    }

    @Test func removeSaysSoWhenTheToolsConfigFileCannotBeDeleted() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let file = folder(cli).appendingPathComponent("config.toml")
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: file.path)
        defer {
            try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: file.path)
        }
        let out = try cli.run(["remove", Self.label])
        #expect(out.status == 0, "\(text(out.stderr))")
        #expect(
            text(out.stdout).contains(
                "Codex signed it out. `~/.agent-balancer/engines/codex/cf/config.toml` could not be deleted, so it stays, with its folder `~/.agent-balancer/engines/codex/cf`."
            ), "\(text(out.stdout))")
        #expect(FileManager.default.fileExists(atPath: file.path))
    }

    /// A launch link the remove refuses stops it before Codex starts, so the account is not
    /// signed out and stays, with its reading and its folder, as it was.
    @Test func aRemoveItsChecksRefuseStopsBeforeCodexSignsTheAccountOut() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        #expect(try cli.run(["refresh"]).status == 0)
        let reading = cli.read("state/readings/cf.json")
        #expect(!reading.isEmpty)
        let launch = cli.dataRoot.appendingPathComponent(LaunchFiles.folder)
        try makePrivateFolder(launch, under: cli.dataRoot)
        try FileManager.default.createSymbolicLink(
            at: launch.appendingPathComponent(Self.label), withDestinationURL: cli.home)
        let before = TreeSnapshot.take(folder(cli))
        let out = try cli.run(["remove", Self.label])
        #expect(out.status == 1)
        #expect(
            text(out.stderr).contains("~/.agent-balancer/" + LaunchFiles.folder + "/cf"),
            "\(text(out.stderr))")
        #expect(!text(out.stderr).contains("Codex signed it out"))
        #expect(!lines(cli, "codex-args.log").contains("logout"), "codex was started")
        #expect(cli.read("state/readings/cf.json") == reading)
        #expect(cli.read("config.json").contains("\"cf\""))
        #expect(TreeSnapshot.take(folder(cli)) == before)
        // Codex never started, so the account is still signed in and a pick may still offer it.
        #expect(try cli.run(["pick", "--engine", "codex", "--json", "--dry-run"]).status == 0)
    }

    /// A stop that comes after Codex signed the account out, here a registry save another folder
    /// account's wide folder refuses, keeps the account with no reading, so no pick offers it,
    /// and says Codex signed it out. The config file is not the tool's, so the folder stays usable
    /// and the pick is refused for the missing reading alone.
    @Test func aStopAfterCodexSignedTheAccountOutLeavesNoReadingThatPickOffers() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        #expect(try cli.run(["refresh"]).status == 0)
        #expect(try cli.run(["pick", "--engine", "codex", "--json", "--dry-run"]).status == 0)
        let file = folder(cli).appendingPathComponent("config.toml")
        try FileManager.default.removeItem(at: file)
        try Data("cli_auth_credentials_store = \"auto\"\n".utf8).write(to: file)
        let store = ConfigStore(context: ToolContext(home: cli.home, ambient: [:]))
        var config = try store.loadRequired()
        config.accounts.append(Account(label: "spare", kind: Kind.folder, role: Role.pool))
        try store.save(config)
        let spare = cli.dataRoot.appendingPathComponent("accounts/spare")
        try makePrivateFolder(spare, under: cli.dataRoot)
        #expect(chmod(spare.path, 0o755) == 0)
        let out = try cli.run(["remove", Self.label])
        #expect(out.status == 1)
        #expect(lines(cli, "codex-args.log").contains("logout"))
        let said = text(out.stderr)
        #expect(said.contains("Once the registry can be saved"), "\(said)")
        #expect(
            said.contains(
                "Codex signed it out, and its stored reading was deleted, so `pick` skips it."),
            "\(said)")
        #expect(cli.read("config.json").contains("\"cf\""))
        #expect(cli.read("state/readings/cf.json").isEmpty)
        let pick = try cli.run(["pick", "--engine", "codex", "--json"])
        #expect(pick.status == 2, "\(text(pick.stdout))")
        #expect(try object(pick)["label"] is NSNull)
        // Once the registry can be saved, the same command finishes; the foreign file stays.
        #expect(chmod(spare.path, 0o700) == 0)
        let again = try cli.run(["remove", Self.label])
        #expect(again.status == 0, "\(text(again.stderr))")
        #expect(!cli.read("config.json").contains("\"cf\""))
        #expect(FileManager.default.fileExists(atPath: file.path))
    }

    @Test func noProgramStartsInAFolderWhoseConfigFileIsGone() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try FileManager.default.removeItem(at: folder(cli).appendingPathComponent("config.toml"))
        let login = try cli.run(["login", Self.label])
        #expect(login.status == 1)
        #expect(text(login.stderr).contains("lacks the config.toml this tool wrote"))
        #expect(try cli.run(["logout", Self.label]).status == 1)
        let refresh = try cli.run(["refresh"])
        #expect(text(refresh.stdout).contains("cf: unavailable"), "\(text(refresh.stdout))")
        // The folder still holds the program's own files, which `add` refuses, so the text names
        // it between the two commands.
        let place = CodexFolder.place(label: Self.label)
        #expect(
            text(refresh.stdout).contains(
                "Run `agent-balancer remove cf`, delete the folder `\(place)`, then add it again and sign it in."
            ), "\(text(refresh.stdout))")
        let out = try cli.run(["remove", Self.label])
        #expect(out.status == 0, "\(text(out.stderr))")
        #expect(text(out.stdout).contains("was left as it is"))
        #expect(FileManager.default.fileExists(atPath: folder(cli).path))
        #expect(cli.fakeRecord("codex-args.log").isEmpty, "codex was started")
    }

    // MARK: links

    @Test func linksPlantedInTheFolderAreNeverFollowed() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let decoys = cli.home.appendingPathComponent("decoys")
        try makePrivateFolder(decoys.appendingPathComponent("sessions"), under: cli.home)
        let canary = Canary(name: "decoy", value: EngineHomes.token("eyJ"))
        try canary.value.write(
            to: decoys.appendingPathComponent("signin"), atomically: true, encoding: .utf8)
        let dir = folder(cli)
        try FileManager.default.createSymbolicLink(
            at: dir.appendingPathComponent(CredentialDenylist.codexSignIn),
            withDestinationURL: decoys.appendingPathComponent("signin"))
        try FileManager.default.createSymbolicLink(
            at: dir.appendingPathComponent("sessions"),
            withDestinationURL: decoys.appendingPathComponent("sessions"))
        let before = TreeSnapshot.take(decoys)
        let links = TreeSnapshot.take(dir).filter { $0.value.kind == .link }
        var found: [String] = []
        for args in [
            ["login", "cf"], ["refresh"], ["pick", "--engine", "codex", "--json"], ["run", "cf"],
            ["status", "--json"], ["logout", "cf"], ["remove", "cf"],
        ] {
            let out = try cli.run(args)
            for name in Gathered.found([canary], in: out.stdout + out.stderr) {
                found.append("\(args[0]): \(name)")
            }
        }
        #expect(found.isEmpty, "\(found)")
        #expect(TreeSnapshot.take(decoys) == before)
        // The links stay as they were, so the folder stays too, without the tool's own file.
        let after = TreeSnapshot.take(dir)
        #expect(after.filter { $0.value.kind == .link } == links)
        #expect(after["config.toml"] == nil)
    }

    @Test func aConfigFileSwappedForALinkStopsEveryStartAndIsNeverFollowed() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let decoy = cli.home.appendingPathComponent("decoy.toml")
        try Data(CodexFolder.configText.utf8).write(to: decoy)
        let file = folder(cli).appendingPathComponent("config.toml")
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: decoy)
        let before = TreeSnapshot.take(cli.home, skipping: EngineHomes.outsideTheDataFolder)
        for args in [["login", "cf"], ["logout", "cf"], ["run", "cf"]] {
            #expect(try cli.run(args).status == 1, "\(args)")
        }
        let out = try cli.run(["remove", "cf"])
        #expect(out.status == 0)
        #expect(text(out.stdout).contains("was left as it is"))
        #expect(cli.fakeRecord("codex-args.log").isEmpty, "codex was started")
        let after = TreeSnapshot.take(cli.home, skipping: EngineHomes.outsideTheDataFolder)
        #expect(TreeSnapshot.differences(before, after).isEmpty)
        #expect(
            (try? FileManager.default.destinationOfSymbolicLink(atPath: file.path)) == decoy.path)
    }

    @Test func aMovedFolderShowsInStatusAndMakesDoctorExitOne() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try EngineHomes.plant(EngineHomes.signIns(), under: cli.home)
        #expect(try cli.run(["refresh"]).status == 0)
        #expect(try cli.run(["doctor"]).status == 0)
        try FileManager.default.moveItem(
            at: folder(cli), to: cli.home.appendingPathComponent("moved"))
        let status = try object(try cli.run(["status", "--cached", "--json"]))
        let engines = try #require(status["engines"] as? [String: Any])
        let row = try #require(
            ((engines["codex"] as? [String: Any])?["accounts"] as? [[String: Any]])?.first)
        let unavailable = try #require(row["unavailable"] as? [String: Any])
        #expect(unavailable["code"] as? String == "folder_unusable")
        let pick = try cli.run(["pick", "--engine", "codex", "--dry-run"])
        let reason = text(pick.stdout) + text(pick.stderr)
        let doctor = try cli.run(["doctor"])
        #expect(doctor.status == 1, "\(text(doctor.stdout))")
        let reasonText = try #require(
            CodexFolder.unusableReason(
                context: ToolContext(home: cli.home, ambient: [:]), label: Self.label))
        #expect(text(doctor.stdout).contains(reasonText), "\(text(doctor.stdout))")
        #expect(reason.contains(reasonText), "\(reason)")
    }

    @Test func aMissingFolderIsNamedByRefreshWithNoWordOfAReplyThatDidNotMatch() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        #expect(try cli.run(["refresh"]).status == 0)
        try FileManager.default.moveItem(
            at: folder(cli), to: cli.home.appendingPathComponent("moved"))
        let out = text(try cli.run(["refresh", "--force", "--label", Self.label]).stdout)
        #expect(out.contains("unavailable"), "\(out)")
        #expect(!out.contains("reply did not match"), "\(out)")
        #expect(out.contains("The folder of 'cf' is missing"), "\(out)")
    }

    @Test func aFolderSwappedForALinkToCodexsOwnFolderIsNeverUsed() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try EngineHomes.plant(EngineHomes.signIns(), under: cli.home)
        #expect(try cli.run(["refresh"]).status == 0)
        let starts = lines(cli, "codex-args.log").count
        let dir = folder(cli)
        let codexHome = cli.home.appendingPathComponent(".codex")
        try FileManager.default.moveItem(at: dir, to: cli.home.appendingPathComponent("moved"))
        try FileManager.default.createSymbolicLink(at: dir, withDestinationURL: codexHome)
        let before = TreeSnapshot.take(codexHome)
        let launcher = try cli.run(["pick", "--engine", "codex", "--caller", "launcher", "--json"])
        // The account is left out before any recipe, so the pick offers none.
        #expect(launcher.status == 2, "\(text(launcher.stdout))")
        #expect(!text(launcher.stdout).contains("CODEX_HOME"))
        for args in [
            ["run", "cf"], ["run", "--print-command", "cf"], ["login", "cf"], ["logout", "cf"],
        ] {
            #expect(try cli.run(args).status == 1, "\(args)")
        }
        _ = try cli.run(["refresh"])
        let out = try cli.run(["remove", "cf"])
        #expect(out.status == 0)
        #expect(text(out.stdout).contains("was left as it is"))
        #expect(lines(cli, "codex-args.log").count == starts, "codex was started")
        #expect(TreeSnapshot.take(codexHome) == before)
        #expect(
            (try? FileManager.default.destinationOfSymbolicLink(atPath: dir.path)) == codexHome.path
        )
    }

    // MARK: canaries and the writer's reach

    @Test func noCanaryByteLeaksAndNoPlantedFileChangesInTheFolderScenario() throws {
        let cli = try setUp(claude: true)
        defer { cli.cleanup() }
        let planted = EngineHomes.signIns()
        try EngineHomes.plant(planted, under: cli.home)
        // Every personal fact a vendor reply can hold is planted as a canary too.
        let replies = ["account-id", "email", "plan-name", "prompt", "org-name", "home-path"].map {
            Canary(name: $0, value: "\($0)-" + Canary.randomTail(30))
        }
        try cli.stageCodex(canaries: replies)
        // Codex's own sign-in in the folder the tool made, written as Codex writes it.
        let inFolder = PlantedSignIn(
            engine: Engine.codex,
            path: ".agent-balancer/engines/codex/cf/" + CredentialDenylist.codexSignIn,
            canary: Canary(name: "codex-folder-signin", value: EngineHomes.token("eyJ")))
        try EngineHomes.plant([inFolder], under: cli.home)
        let all = planted + [inFolder]
        let canaries = all.map(\.canary) + replies
        let plantedPaths = Set(all.map(\.path))
        func entry(_ path: String) -> TreeEntry? {
            TreeSnapshot.take(cli.home.appendingPathComponent(path).deletingLastPathComponent())[
                (path as NSString).lastPathComponent]
        }
        var own: [String: TreeEntry] = [:]
        for path in plantedPaths { own[path] = entry(path) }
        let before = TreeSnapshot.take(cli.home, skipping: EngineHomes.outsideTheDataFolder)
        var found: [String] = []
        for args in [
            ["login", "cf"], ["refresh"],
            ["pick", "--engine", "codex", "--caller", "launcher", "--json"],
            ["pick", "--engine", "codex", "--json"], ["run", "--print-command", "cf"],
            ["run", "cf"],
            ["status", "--json"], ["status"], ["logout", "cf"], ["remove", "cf"],
        ] {
            let result = try cli.run(args)
            var places = ["stdout": result.stdout, "stderr": result.stderr]
            for (path, data) in Gathered.regularFiles(under: cli.dataRoot)
            where !plantedPaths.contains(".agent-balancer/" + path) {
                places["data/" + path] = data
            }
            for (place, data) in places {
                for name in Gathered.found(canaries, in: data) {
                    found.append("\(args.joined(separator: " ")): canary \(name) in \(place)")
                }
            }
        }
        let after = TreeSnapshot.take(cli.home, skipping: EngineHomes.outsideTheDataFolder)
        for change in TreeSnapshot.differences(before, after) {
            found.append("outside the data folder: " + change)
        }
        for path in plantedPaths where entry(path) != own[path] {
            found.append("planted file changed: \(path)")
        }
        let masked = found.map { LeakMask.masked($0, canaries) }
        #expect(masked.isEmpty, "\(masked)")
        // The steps did their work: the account was read, started, signed out and removed.
        #expect(lines(cli, "codex-args.log").contains("app-server"))
        #expect(lines(cli, "codex-args.log").contains("logout"))
        #expect(!cli.read("config.json").contains("\"cf\""))
    }

    @Test func everyWriteOfAddLoginLogoutAndRemoveLandsUnderTheDataFolder() throws {
        let cli = try setUp(add: false)
        defer { cli.cleanup() }
        try EngineHomes.plant(EngineHomes.signIns(), under: cli.home)
        let codexHome = cli.home.appendingPathComponent(".codex")
        let vendor = TreeSnapshot.take(codexHome)
        let before = TreeSnapshot.take(cli.home, skipping: EngineHomes.outsideTheDataFolder)
        var data = TreeSnapshot.take(cli.dataRoot)
        var changed: [String: [String]] = [:]
        for args in [
            ["add", "cf", "--engine", "codex", "--kind", "folder"], ["login", "cf"],
            ["logout", "cf"], ["remove", "cf"],
        ] {
            let out = try cli.run(args)
            #expect(out.status == 0, "\(args): \(text(out.stderr))")
            let now = TreeSnapshot.take(cli.dataRoot)
            changed[args[0]] = TreeSnapshot.differences(data, now)
            data = now
        }
        // Nothing outside the data folder changed, and Codex's own folder is byte for byte as it was.
        let after = TreeSnapshot.take(cli.home, skipping: EngineHomes.outsideTheDataFolder)
        #expect(TreeSnapshot.differences(before, after).isEmpty)
        #expect(TreeSnapshot.take(codexHome) == vendor)
        // Each command changed the data folder only where its account lives or the tool keeps
        // its state.
        #expect(changed["add"]?.contains("added engines/codex/cf/config.toml") == true)
        #expect(changed["remove"]?.contains("removed engines/codex/cf/config.toml") == true)
        for (verb, list) in changed {
            for change in list {
                let path = change.split(separator: " ", maxSplits: 1).last.map(String.init) ?? ""
                let allowed = ["engines", "state", "locks", "backups", "logs"].contains {
                    path == $0 || path.hasPrefix($0 + "/")
                }
                #expect(allowed || path == "config.json", "\(verb): \(change)")
            }
        }
    }

    @Test func uninstallLeavesTheFolderAndEverythingInItAsItIs() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let dir = folder(cli)
        let canary = Canary(name: "codex-folder-signin", value: EngineHomes.token("eyJ"))
        try "{\"access_token\":\"\(canary.value)\"}".write(
            to: dir.appendingPathComponent(CredentialDenylist.codexSignIn), atomically: true,
            encoding: .utf8)
        let before = TreeSnapshot.take(dir)
        let out = try cli.run(["uninstall"], stdin: "uninstall\n")
        #expect(out.status == 0, "\(text(out.stdout)) \(text(out.stderr))")
        #expect(TreeSnapshot.take(dir) == before)
        #expect(cli.read("config.json").isEmpty)
        #expect(text(out.stdout).contains("Left 1 entries alone"), "\(text(out.stdout))")
        #expect(Gathered.found([canary], in: out.stdout + out.stderr).isEmpty)
        #expect(cli.fakeRecord("codex-args.log").isEmpty)
    }

    // MARK: Claude Code's folder commands leave it alone

    @Test func runOfAnEndedClaudeAccountNamesTheCommandThatClearsTheDate() throws {
        let cli = try setUp(claude: true)
        defer { cli.cleanup() }
        let context = ToolContext(home: cli.home, ambient: [:])
        var config = try ConfigStore(context: context).loadRequired()
        let index = try #require(config.accounts.firstIndex { $0.label == "main" })
        config.accounts[index].endsAt = "2020-01-01"
        try ConfigStore(context: context).save(config)
        let out = try cli.run(["run", "main"])
        #expect(out.status == 1, "\(text(out.stderr))")
        #expect(
            text(out.stderr).contains(
                "account ended. Run `agent-balancer config set main ends none`"),
            "\(text(out.stderr))")
    }

    /// A pick counts the value for an account of every engine, so `config show` names it.
    @Test func noLimitThatAPersonSetOnACodexAccountShowsUntilItIsCleared() throws {
        let cli = try setUp(claude: true)
        defer { cli.cleanup() }
        #expect(try cli.run(["add", "cx", "--engine", "codex"]).status == 0)
        func shown() throws -> [String] {
            let lines = text(try cli.run(["config", "show"]).stdout).components(separatedBy: "\n")
            let start = try #require(lines.firstIndex { $0.contains("cx") })
            return lines[start...].filter { $0.contains("no-limit:") }
        }
        #expect(try shown() == [])
        #expect(try cli.run(["config", "set", "cx", "no-limit", "five_hour"]).status == 0)
        #expect(try shown() == ["  no-limit: five_hour (set by you)"])
        #expect(try cli.run(["config", "set", "cx", "no-limit", "auto"]).status == 0)
        #expect(try shown() == [])
    }

    @Test func linkNamesTheKindOfAnAccountThatIsNotAClaudeFolderAccount() throws {
        let cli = try setUp(claude: true)
        defer { cli.cleanup() }
        #expect(try cli.run(["add", "cx", "--engine", "codex"]).status == 0)
        for (label, kind) in [("main", "login"), ("cx", "Codex")] {
            let out = try cli.runOnTerminal(["link", label], typing: "\(label)\n")
            #expect(out.status == 1, "\(label)")
            #expect(
                text(out.stdout + out.stderr).contains(
                    "'\(label)' is a \(kind) account. This command is for a Claude Code folder account only."
                ), "\(label): \(text(out.stdout + out.stderr))")
        }
    }

    @Test func linkVerifyUnlinkAndConfigEmailNeverTreatItAsAClaudeFolder() throws {
        let cli = try setUp(claude: true)
        defer { cli.cleanup() }
        for args in [["link", "cf"], ["verify", "cf"], ["link", "--repair", "cf"]] {
            let out = try cli.runOnTerminal(args, typing: "cf\n")
            #expect(out.status == 1, "\(args)")
            #expect(text(out.stdout + out.stderr).contains("is a Codex account"), "\(args)")
        }
        let unlink = try cli.runOnTerminal(["unlink", "cf"], typing: "cf\n")
        #expect(unlink.status == 1)
        #expect(text(unlink.stdout + unlink.stderr).contains("is a Codex account"))
        func checks() -> Int { lines(cli, "args.log").filter { $0.hasPrefix("auth status") }.count }
        #expect(try cli.run(["add", "cx", "--engine", "codex"]).status == 0)
        let before = checks()
        // An email belongs to a Claude Code account, so both are refused before any check.
        for label in ["cf", "cx"] {
            let email = try cli.run(["config", "set", label, "email", "\(label)@example.com"])
            #expect(email.status == 1, "\(label): \(text(email.stderr))")
            #expect(text(email.stderr).contains("email applies only to Claude Code accounts."))
        }
        // No Claude Code check ran for it and no folder of Claude Code's was made for it.
        #expect(checks() == before)
        #expect(
            !FileManager.default.fileExists(
                atPath: cli.dataRoot.appendingPathComponent("accounts/cf").path))
        let doctor = text(try cli.run(["doctor"]).stdout)
        #expect(doctor.contains("account cf (folder, pool)") && doctor.contains("engine: codex"))
    }
}
