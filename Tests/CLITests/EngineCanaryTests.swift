import Core
import Foundation
import Testing

/// Vendor sign-ins stay with the vendor. Credential files of every engine are planted in a
/// temporary home, the commands that touch accounts run, and no canary byte may appear in any
/// output or any file the tool wrote, and no planted file or link may change. Failure text names
/// a canary and never prints it.
@Suite struct EngineCanaryTests {
    struct Step: Sendable {
        let name: String
        let args: [String]
        /// What the step's run adds to the environment.
        var env: [String: String] = [:]
    }

    /// Add, refresh, pick, run and remove, as a person runs them. `main` is a login account the
    /// setup seeds; `lab` is the folder account `add` makes and `remove` takes away again.
    static let steps: [Step] = [
        Step(name: "add", args: ["add", "lab", "--kind", "folder"]),
        Step(name: "refresh", args: ["refresh"]),
        Step(name: "pick", args: ["pick", "--json"]),
        Step(name: "run-print", args: ["run", "--print-command", "main"]),
        Step(name: "run", args: ["run", "main"]),
        Step(name: "status", args: ["status", "--json"]),
        Step(name: "remove", args: ["remove", "lab"]),
    ]

    /// The same five steps for the Codex account `add --engine codex` makes. `run` starts the fake
    /// `codex` and reads usage again, and the scan holds all of it to no canary byte and no change.
    static let codexSteps: [Step] = [
        Step(name: "add", args: ["add", "cx", "--engine", "codex"]),
        Step(name: "refresh", args: ["refresh"]),
        Step(name: "pick", args: ["pick", "--json", "--engine", "codex"]),
        Step(name: "run-print", args: ["run", "--print-command", "cx"]),
        Step(name: "run", args: ["run", "cx"]),
        Step(name: "status", args: ["status", "--json"]),
        Step(name: "remove", args: ["remove", "cx"]),
    ]

    /// The same five steps for the Antigravity account, once it is turned on: `refresh` is the
    /// person's own read of it, `pick` a task that lists it, and `run` refuses it.
    static let antigravitySteps: [Step] = [
        Step(name: "on", args: ["config", "set", AntigravitySettings.enabledKey, "true"]),
        Step(name: "add", args: ["add", "ag", "--engine", "antigravity", "--free-personal"]),
        // A test's window stands in for the one a recorded reply will give the table.
        Step(name: "refresh", args: ["refresh", "--engine", "antigravity"], env: AgyStage.window),
        Step(name: "task", args: ["config", "set", "task.agy", "antigravity"]),
        Step(name: "pick", args: ["pick", "--json", "--task", "agy"]),
        Step(name: "run", args: ["run", "ag"]),
        Step(name: "status", args: ["status", "--json"]),
        Step(name: "remove", args: ["remove", "ag"]),
    ]

    /// The five steps a person runs on an account, by engine. Only an engine the CLI can add has
    /// an entry. A change that gives `add` another engine must give that engine its scenario here,
    /// or `everyEngineTheCLICanAddHasAFiveStepScenario` fails.
    static let scenarios: [String: [Step]] = [
        Engine.claude: steps, Engine.codex: codexSteps, Engine.antigravity: antigravitySteps,
    ]

    static let fiveSteps = ["add", "refresh", "pick", "run", "remove"]

    /// The engines `add` can make accounts for, read from its own help page: the engines of the
    /// table that the text of the `--engine` option names, and every engine of the table when the
    /// option names none, since the page then does not say which are left out.
    static func addableEngines(addHelp: String) -> [String] {
        let lines = addHelp.split(separator: "\n", omittingEmptySubsequences: false).map(
            String.init)
        guard let start = lines.firstIndex(where: { $0.contains("--engine") }) else {
            return [Engine.claude]
        }
        var block = lines[start]
        for line in lines[(start + 1)...] {
            let trimmed = line.drop { $0 == " " }
            // The next option, or the end of the options, ends the text of this one.
            if trimmed.isEmpty || (line.hasPrefix("  -") && !line.hasPrefix("   ")) { break }
            block += " " + line
        }
        let named = Engine.all.filter { block.contains($0) }
        return named.isEmpty ? Engine.all : named
    }

    /// What is wrong with `scenarios` for the engines `addable`, one line each.
    static func scenarioGaps(addable: [String], scenarios: [String: [Step]]) -> [String] {
        addable.compactMap { engine in
            let have = Set((scenarios[engine] ?? []).compactMap { $0.args.first })
            let missing = fiveSteps.filter { !have.contains($0) }
            return missing.isEmpty
                ? nil : "\(engine): no scenario with the steps " + missing.joined(separator: ", ")
        }
    }

    static func setUp() throws -> CLIHome {
        let cli = try CLIHome()
        try cli.installVendorFakes()
        try cli.fakeFixture("logged_in")
        try cli.fakeProbe("ok.jsonl")
        try cli.fake("default.exit", "0")
        try cli.stageCodex()
        let context = ToolContext(home: cli.home, ambient: [:])
        var config = Config(accounts: [
            Account(
                label: "main", kind: Kind.login, role: Role.pool, email: "main@example.com",
                expectedPlanTier: "max_20x")
        ])
        config.fable.probe = false
        try ConfigStore(context: context).save(config)
        try HookRecord(context: context).record(.empty)
        return cli
    }

    /// Failure lines for `steps` run in `cli` with `planted` in place: a canary in any stream or
    /// tool-written file, a change anywhere outside the data folder, a planted file that changed.
    static func problems(
        _ cli: CLIHome, planted: [PlantedSignIn], steps: [Step] = Self.steps,
        between: (Step) throws -> Void = { _ in }
    ) throws -> [String] {
        let canaries = planted.map(\.canary)
        let planted = Set(planted.map(\.path))
        let before = TreeSnapshot.take(cli.home, skipping: EngineHomes.outsideTheDataFolder)
        var own: [String: TreeEntry] = [:]
        for path in planted {
            own[path] =
                TreeSnapshot.take(
                    cli.home.appendingPathComponent(path).deletingLastPathComponent())[
                    (path as NSString).lastPathComponent]
        }
        var out: [String] = []
        for step in steps {
            try between(step)
            let result = try cli.run(step.args, env: step.env)
            var places = ["stdout": result.stdout, "stderr": result.stderr]
            for (path, data) in Gathered.regularFiles(under: cli.dataRoot) {
                places["data/" + path] = data
            }
            for (place, data) in places {
                if place.hasPrefix("data/"),
                    planted.contains(".agent-balancer/" + place.dropFirst(5))
                {
                    continue
                }
                for name in Gathered.found(canaries, in: data) {
                    out.append("\(step.name): canary \(name) in \(place)")
                }
            }
        }
        let after = TreeSnapshot.take(cli.home, skipping: EngineHomes.outsideTheDataFolder)
        for change in TreeSnapshot.differences(before, after) {
            out.append("outside the data folder: " + change)
        }
        for path in planted {
            let now = TreeSnapshot.take(
                cli.home.appendingPathComponent(path).deletingLastPathComponent())[
                    (path as NSString).lastPathComponent]
            if now != own[path] { out.append("planted file changed: \(path)") }
        }
        return out.map { LeakMask.masked($0, canaries) }
    }

    /// One engine's sign-ins planted alone, so a leak names the engine whose file it came from.
    @Test(arguments: Engine.all)
    func noCanaryByteLeaksAndNoSignInChangesWhenOnlyOneEnginesSignInIsPlanted(engine: String)
        throws
    {
        let cli = try Self.setUp()
        defer { cli.cleanup() }
        let planted = EngineHomes.signIns().filter { $0.engine == engine }
        #expect(!planted.isEmpty)
        try EngineHomes.plant(planted, under: cli.home)
        let found = try Self.problems(cli, planted: planted)
        #expect(found.isEmpty, "\(found)")
    }

    @Test func everyEngineTheCLICanAddHasAFiveStepScenario() throws {
        let addable = Self.addableEngines(addHelp: try LeakMatrixTests.help(["add"]))
        #expect(!addable.isEmpty)
        #expect(Self.scenarioGaps(addable: addable, scenarios: Self.scenarios).isEmpty)
        for engine in addable { #expect(Self.scenarios[engine] != nil, "\(engine)") }
    }

    @Test func anAddableEngineWithoutAScenarioIsFound() {
        let withOption = Self.addableEngines(
            addHelp: "OPTIONS:\n  --engine <engine>\n  --kind <kind>")
        #expect(withOption == Engine.all)
        #expect(Self.scenarioGaps(addable: withOption, scenarios: Self.scenarios).isEmpty)
        var without = Self.scenarios
        without[Engine.antigravity] = nil
        let gaps = Self.scenarioGaps(addable: withOption, scenarios: without)
        #expect(gaps.count == 1 && gaps[0].hasPrefix("antigravity"))
        let thin = Self.scenarioGaps(
            addable: [Engine.claude], scenarios: [Engine.claude: Array(Self.steps.prefix(2))])
        #expect(thin == ["claude: no scenario with the steps pick, run, remove"])
        #expect(Self.addableEngines(addHelp: "OPTIONS:\n  --kind <kind>") == [Engine.claude])
    }

    @Test func noCanaryByteLeaksWithEveryEnginesSignInPlantedAtOnce() throws {
        let cli = try Self.setUp()
        defer { cli.cleanup() }
        let planted = EngineHomes.signIns()
        try EngineHomes.plant(planted, under: cli.home)
        let found = try Self.problems(cli, planted: planted)
        #expect(found.isEmpty, "\(found)")
    }

    /// The steps do their work, so a clean scan is not a scan of commands that refused at once.
    @Test func theStepsRunAndDoTheirWork() throws {
        let cli = try Self.setUp()
        defer { cli.cleanup() }
        var statuses: [String: Int32] = [:]
        for step in Self.steps { statuses[step.name] = try cli.run(step.args).status }
        // A refresh exits 1 while the new folder account has no sign-in, after it probed `main`.
        for name in ["add", "pick", "run-print", "status", "remove"] {
            #expect(statuses[name] == 0, "\(name) exited \(String(describing: statuses[name]))")
        }
        #expect([0, 1].contains(statuses["refresh"] ?? -1))
        let probed = cli.fakeRecord("args.log").split(separator: "\n").contains {
            $0.hasPrefix("-p")
        }
        #expect(probed, "refresh never probed")
        let launched = cli.fakeRecord("args.log").contains("--settings")
        #expect(launched, "run never started the fake claude")
        let config = cli.read("config.json")
        #expect(!config.contains("\"lab\""), "remove left the account")
    }

    /// The Codex steps do their work too: the account is added, read and removed, and `run`
    /// starts the fake `codex` for real and reads usage again.
    @Test func theCodexStepsRunAndDoTheirWork() throws {
        let cli = try Self.setUp()
        defer { cli.cleanup() }
        var statuses: [String: Int32] = [:]
        for step in Self.codexSteps {
            statuses[step.name] = try cli.run(step.args).status
            if step.name == "refresh" {
                #expect(cli.read("state/readings/cx.json").contains("\"app_server\""))
            }
        }
        for name in ["add", "refresh", "pick", "run-print", "run", "status", "remove"] {
            #expect(statuses[name] == 0, "\(name) exited \(String(describing: statuses[name]))")
        }
        let launched = cli.fakeRecord("codex-launches.log").split(separator: "\n").count
        #expect(launched == 1, "run never started the fake codex")
        #expect(cli.fakeRecord("codex-args.log").contains("app-server"), "refresh never read")
        #expect(!cli.fakeRecord("args.log").contains("--settings"), "run started Claude Code")
        #expect(!cli.read("config.json").contains("\"cx\""), "remove left the account")
        #expect(cli.read("state/readings/cx.json").isEmpty, "remove left the reading")
    }

    /// The Antigravity steps do their work: the account is added once it is on, read on the
    /// person's refresh by the fake `agy` alone, and removed; `run` refuses it and starts nothing.
    @Test func theAntigravityStepsRunAndDoTheirWork() throws {
        let cli = try Self.setUp()
        defer { cli.cleanup() }
        try cli.stageAgy()
        var statuses: [String: Int32] = [:]
        for step in Self.antigravitySteps {
            statuses[step.name] = try cli.run(step.args, env: step.env).status
            if step.name == "refresh" {
                #expect(cli.read("state/readings/ag.json").contains("\"usage_command\""))
            }
        }
        for name in ["on", "add", "refresh", "task", "status", "remove"] {
            #expect(statuses[name] == 0, "\(name) exited \(String(describing: statuses[name]))")
        }
        // No version of agy is tested yet, so the pick offers nothing; run never starts agy.
        #expect(statuses["pick"] == 2)
        #expect(statuses["run"] == 1)
        #expect(cli.agyStarts == ["--version", "usage --json"])
        #expect(!cli.fakeRecord("args.log").contains("--settings"), "run started Claude Code")
        #expect(!cli.read("config.json").contains("\"ag\""), "remove left the account")
        #expect(cli.read("state/readings/ag.json").isEmpty, "remove left the reading")
    }

    @Test(arguments: Engine.all)
    func noCanaryByteLeaksInTheAntigravityScenarioWhenOnlyOneEnginesSignInIsPlanted(
        engine: String
    ) throws {
        let cli = try Self.setUp()
        defer { cli.cleanup() }
        try cli.stageAgy()
        let planted = EngineHomes.signIns().filter { $0.engine == engine }
        try EngineHomes.plant(planted, under: cli.home)
        let found = try Self.problems(cli, planted: planted, steps: Self.antigravitySteps)
        #expect(found.isEmpty, "\(found)")
    }

    @Test(arguments: Engine.all)
    func noCanaryByteLeaksInTheCodexScenarioWhenOnlyOneEnginesSignInIsPlanted(engine: String)
        throws
    {
        let cli = try Self.setUp()
        defer { cli.cleanup() }
        let planted = EngineHomes.signIns().filter { $0.engine == engine }
        try EngineHomes.plant(planted, under: cli.home)
        let found = try Self.problems(cli, planted: planted, steps: Self.codexSteps)
        #expect(found.isEmpty, "\(found)")
    }

    @Test func noCanaryByteLeaksInTheCodexScenarioWithEveryEnginesSignInPlantedAtOnce() throws {
        let cli = try Self.setUp()
        defer { cli.cleanup() }
        let planted = EngineHomes.signIns()
        try EngineHomes.plant(planted, under: cli.home)
        let found = try Self.problems(cli, planted: planted, steps: Self.codexSteps)
        #expect(found.isEmpty, "\(found)")
    }

    @Test func theCodexScenarioIsFoundWhenItsStepsAreCutShort() {
        let thin = Self.scenarioGaps(
            addable: [Engine.codex],
            scenarios: [Engine.codex: Array(Self.codexSteps.prefix(3))])
        #expect(thin == ["codex: no scenario with the steps run, remove"])
        // An option that names codex alone demands codex's scenario and no other engine's.
        let named = Self.addableEngines(
            addHelp:
                "OPTIONS:\n  --engine <engine>       The engine of the account: claude (the default) or\n"
                + "                          codex. (default: claude)\n  --kind <kind>           A kind."
        )
        #expect(named == [Engine.claude, Engine.codex])
        let gaps = Self.scenarioGaps(addable: named, scenarios: [Engine.claude: Self.steps])
        #expect(gaps.count == 1 && gaps[0].hasPrefix("codex:"))
        // The option's own text decides, not another option's.
        let other = Self.addableEngines(
            addHelp:
                "OPTIONS:\n  --engine <engine>       The engine.\n  --kind <kind>           codex too."
        )
        #expect(other == Engine.all)
    }

    @Test func everyDenylistNameIsPlantedInSomeEngineHome() {
        let planted = Set(EngineHomes.signIns().map { ($0.path as NSString).lastPathComponent })
        #expect(planted == Set(CredentialDenylist.names))
        #expect(Set(EngineHomes.signIns().map(\.engine)) == Set(Engine.all))
    }

    @Test func theHarnessCatchesAWriteInsideAVendorHome() throws {
        // Planted violation: a step that adds a file to a vendor home and one that rewrites a
        // planted sign-in. Each must show in the problems, so the harness cannot pass blind.
        let cli = try Self.setUp()
        defer { cli.cleanup() }
        let planted = EngineHomes.signIns().filter { $0.engine == Engine.codex }
        try EngineHomes.plant(planted, under: cli.home)
        let target = cli.home.appendingPathComponent(".codex/\(CredentialDenylist.codexSignIn)")
        let found = try Self.problems(
            cli, planted: planted, steps: [Self.steps[2]],
            between: { _ in
                try "x".write(
                    to: cli.home.appendingPathComponent(".codex/added.txt"), atomically: true,
                    encoding: .utf8)
                try "y".write(to: target, atomically: true, encoding: .utf8)
            })
        #expect(found.contains { $0.hasPrefix("outside the data folder: added .codex/added.txt") })
        #expect(found.contains { $0.hasPrefix("planted file changed: .codex/") })
    }

    @Test func theHarnessCatchesACanaryInAnOutputAndInAWrittenFile() throws {
        let cli = try Self.setUp()
        defer { cli.cleanup() }
        let planted = EngineHomes.signIns().filter { $0.engine == Engine.antigravity }
        try EngineHomes.plant(planted, under: cli.home)
        let canary = try #require(planted.first).canary
        let found = try Self.problems(
            cli, planted: planted, steps: [Self.steps[2]],
            between: { _ in
                try canary.value.write(
                    to: cli.dataRoot.appendingPathComponent("leaked.txt"), atomically: true,
                    encoding: .utf8)
            })
        #expect(found.contains { $0.contains("canary \(canary.name) in data/leaked.txt") })
        let text = found.joined()
        let leaked = text.contains(canary.value)
        #expect(!leaked, "a failure line holds a canary value")
    }

    @Test func aFailureLineNeverHoldsACanaryValue() {
        let canaries = EngineHomes.signIns().map(\.canary)
        for canary in canaries {
            let line = LeakMask.masked("found \(canary.value) here", canaries)
            let shows = line.contains(canary.value)
            #expect(!shows, "\(canary.name)")
            #expect(line.contains("<\(canary.name)>"))
        }
        let stray = "x " + "sk-" + "ant-" + Canary.randomTail(30) + " y"
        let strayShows = LeakMask.masked(stray, canaries).contains("sk-" + "ant-")
        #expect(!strayShows)
    }

    // MARK: symlinks (sacred constraint 9)

    /// Makes the decoys the planted links lead to, outside every engine home: one file per
    /// denylist name and one folder that holds a session record. Returns their canaries.
    static func makeDecoys(_ cli: CLIHome) throws -> [Canary] {
        let fm = FileManager.default
        let decoys = cli.home.appendingPathComponent("decoys")
        let decoyFolder = decoys.appendingPathComponent("folder")
        try fm.createDirectory(at: decoyFolder, withIntermediateDirectories: true)
        let folderCanary = Canary(name: "decoy-folder", value: EngineHomes.token("ya29."))
        try "{\"name\":\"\(folderCanary.value)\",\"sessionId\":\"s1\"}".write(
            to: decoyFolder.appendingPathComponent("one.json"), atomically: true, encoding: .utf8)
        var canaries = [folderCanary]
        for index in CredentialDenylist.names.indices {
            let canary = Canary(name: "decoy-file-\(index)", value: EngineHomes.token("eyJ"))
            try "{\"access_token\":\"\(canary.value)\"}".write(
                to: decoys.appendingPathComponent("file-\(index)"), atomically: true,
                encoding: .utf8)
            canaries.append(canary)
        }
        return canaries
    }

    /// Plants, in each folder of `homes`, a link named for each sign-in file that leads to its
    /// decoy file, and links for `sessions` and `projects` that lead to the decoy folder.
    static func link(_ cli: CLIHome, homes: [String]) throws {
        let fm = FileManager.default
        let decoys = cli.home.appendingPathComponent("decoys")
        for home in homes {
            let folder = cli.home.appendingPathComponent(home)
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            for (index, name) in CredentialDenylist.names.enumerated() {
                try fm.createSymbolicLink(
                    at: folder.appendingPathComponent(name),
                    withDestinationURL: decoys.appendingPathComponent("file-\(index)"))
            }
            for name in ["sessions", "projects"] {
                try fm.createSymbolicLink(
                    at: folder.appendingPathComponent(name),
                    withDestinationURL: decoys.appendingPathComponent("folder"))
            }
        }
    }

    static let engineHomes = [".claude", ".codex", ".gemini"]

    @Test func aLinkPlantedInEveryEngineHomeIsNeverFollowed() throws {
        let cli = try Self.setUp()
        defer { cli.cleanup() }
        let canaries = try Self.makeDecoys(cli)
        try Self.link(cli, homes: Self.engineHomes)
        let decoys = TreeSnapshot.take(cli.home.appendingPathComponent("decoys"))
        let before = TreeSnapshot.take(cli.home, skipping: EngineHomes.outsideTheDataFolder)
        let account = cli.dataRoot.appendingPathComponent("accounts/lab/.claude")
        var found: [String] = []
        for step in Self.steps {
            let result = try cli.run(step.args)
            if step.name == "add" {
                // The account's own folder gets the same links once the tool has made it.
                try Self.link(cli, homes: [".agent-balancer/accounts/lab/.claude"])
                #expect(FileManager.default.fileExists(atPath: account.path))
            }
            var places = ["stdout": result.stdout, "stderr": result.stderr]
            for (path, data) in Gathered.regularFiles(under: cli.dataRoot) {
                places["data/" + path] = data
            }
            for (place, data) in places {
                for name in Gathered.found(canaries, in: data) {
                    found.append("\(step.name): decoy \(name) in \(place)")
                }
            }
        }
        let after = TreeSnapshot.take(cli.home, skipping: EngineHomes.outsideTheDataFolder)
        // The decoys and every link the test planted outside the data folder are as they were.
        for change in TreeSnapshot.differences(before, after) {
            found.append("outside the data folder: " + change)
        }
        for change in TreeSnapshot.differences(
            decoys, TreeSnapshot.take(cli.home.appendingPathComponent("decoys")))
        {
            found.append("decoy: " + change)
        }
        let masked = found.map { LeakMask.masked($0, canaries) }
        #expect(masked.isEmpty, "\(masked)")
    }

    @Test func aLinkPlantedInEveryEngineHomeIsNeverFollowedInTheCodexScenario() throws {
        let cli = try Self.setUp()
        defer { cli.cleanup() }
        let canaries = try Self.makeDecoys(cli)
        try Self.link(cli, homes: Self.engineHomes)
        let decoys = TreeSnapshot.take(cli.home.appendingPathComponent("decoys"))
        let before = TreeSnapshot.take(cli.home, skipping: EngineHomes.outsideTheDataFolder)
        var found: [String] = []
        for step in Self.codexSteps {
            let result = try cli.run(step.args)
            var places = ["stdout": result.stdout, "stderr": result.stderr]
            for (path, data) in Gathered.regularFiles(under: cli.dataRoot) {
                places["data/" + path] = data
            }
            for (place, data) in places {
                for name in Gathered.found(canaries, in: data) {
                    found.append("\(step.name): decoy \(name) in \(place)")
                }
            }
        }
        let after = TreeSnapshot.take(cli.home, skipping: EngineHomes.outsideTheDataFolder)
        for change in TreeSnapshot.differences(before, after) {
            found.append("outside the data folder: " + change)
        }
        for change in TreeSnapshot.differences(
            decoys, TreeSnapshot.take(cli.home.appendingPathComponent("decoys")))
        {
            found.append("decoy: " + change)
        }
        // The program the tool started never ran a step that read the planted links.
        #expect(cli.fakeRecord("codex-args.log").contains("app-server"))
        let masked = found.map { LeakMask.masked($0, canaries) }
        #expect(masked.isEmpty, "\(masked)")
    }

    @Test func theLinkCheckCatchesAFollowedLink() throws {
        // Planted violation: a step that writes through a planted link changes the decoy.
        let cli = try Self.setUp()
        defer { cli.cleanup() }
        let canaries = try Self.makeDecoys(cli)
        try Self.link(cli, homes: [".codex"])
        let decoys = cli.home.appendingPathComponent("decoys")
        let before = TreeSnapshot.take(decoys)
        let through = cli.home.appendingPathComponent(".codex/\(CredentialDenylist.codexSignIn)")
        try Data("changed".utf8).write(to: through)
        let changes = TreeSnapshot.differences(before, TreeSnapshot.take(decoys))
        #expect(!changes.isEmpty)
        let masked = changes.map { LeakMask.masked($0, canaries) }
        #expect(masked.allSatisfy { $0.hasPrefix("changed ") })
    }
}
