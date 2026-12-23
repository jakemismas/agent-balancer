import Foundation
import Testing

@testable import Core

/// What a client sends the MCP server and reads back: one JSON-RPC message per line.
enum MCPWire {
    static func request(_ id: Int, _ method: String, _ params: String? = nil) -> String {
        let tail = params.map { ",\"params\":" + $0 } ?? ""
        return "{\"jsonrpc\":\"2.0\",\"id\":\(id),\"method\":\"\(method)\"\(tail)}"
    }

    static let initialize = request(
        0, "initialize",
        "{\"protocolVersion\":\"2025-11-25\",\"capabilities\":{},"
            + "\"clientInfo\":{\"name\":\"test\",\"version\":\"1\"}}")
    static let initialized = "{\"jsonrpc\":\"2.0\",\"method\":\"notifications/initialized\"}"

    static func call(_ id: Int, _ tool: String, _ arguments: String = "{}") -> String {
        request(id, "tools/call", "{\"name\":\"\(tool)\",\"arguments\":\(arguments)}")
    }

    /// The handshake, then `lines`, each ended by a line break.
    static func session(_ lines: [String]) -> String {
        ([initialize, initialized] + lines).joined(separator: "\n") + "\n"
    }

    /// Every line of standard output, parsed; nil when one is not a JSON object.
    static func replies(_ out: Support.Output) -> [[String: Any]]? {
        var found: [[String: Any]] = []
        for line in out.stdout.split(separator: 0x0A, omittingEmptySubsequences: false).dropLast() {
            guard let object = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any]
            else { return nil }
            found.append(object)
        }
        return found
    }

    /// The reply with `id`.
    static func reply(_ out: Support.Output, _ id: Int) -> [String: Any]? {
        replies(out)?.first { $0["id"] as? Int == id }
    }

    /// The text item of a tool's answer.
    static func text(_ reply: [String: Any]?) -> String? {
        let result = reply?["result"] as? [String: Any]
        return (result?["content"] as? [[String: Any]])?.first?["text"] as? String
    }

    static func isError(_ reply: [String: Any]?) -> Bool? {
        (reply?["result"] as? [String: Any])?["isError"] as? Bool
    }

    static func code(_ reply: [String: Any]?) -> Int? {
        (reply?["error"] as? [String: Any])?["code"] as? Int
    }

    /// What is wrong with a server's standard output, given the ids of the requests it must
    /// answer, in order (`nil` for an answer to a line that had no id): a line that is not a
    /// JSON-RPC 2.0 reply, a reply out of order, a missing one or an extra one.
    static func protocolProblems(_ stdout: Data, ids: [Int?]) -> [String] {
        var out: [String] = []
        let lines = stdout.split(separator: 0x0A, omittingEmptySubsequences: false)
        if lines.last?.isEmpty == false { out.append("the last line has no line break") }
        var seen: [Int?] = []
        for (index, line) in lines.dropLast().enumerated() {
            guard
                let object = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                object["jsonrpc"] as? String == "2.0", let id = object["id"],
                (object["result"] != nil) != (object["error"] != nil)
            else {
                out.append("line \(index + 1) is not a JSON-RPC reply")
                continue
            }
            seen.append(id is NSNull ? nil : id as? Int)
        }
        if seen != ids { out.append("replied to \(seen), expected \(ids)") }
        return out
    }
}

/// Homes for the server: the fakes of every vendor program, the hook record and the accounts.
enum MCPWorld {
    static let zone = ["TZ": "UTC"]

    static func make(_ accounts: [Account], tune: (inout Config) -> Void = { _ in }) throws
        -> CLIHome
    {
        let cli = try CLIHome()
        try cli.installVendorFakes()
        try cli.fakeFixture("logged_in")
        try cli.fakeProbe("ok.jsonl")
        let context = ToolContext(home: cli.home, ambient: [:])
        var config = Config(accounts: accounts)
        config.fable.probe = false
        tune(&config)
        try ConfigStore(context: context).save(config)
        try HookRecord(context: context).record(.empty)
        return cli
    }

    static func login() -> Account {
        Account(
            label: "main", kind: Kind.login, role: Role.pool, email: "main@example.com",
            expectedPlanTier: "max_20x")
    }

    static func token(_ label: String) -> Account {
        Account(label: label, kind: Kind.token, role: Role.pool)
    }

    /// A good token file for `label`, the value built from halves.
    static func tokenFile(_ cli: CLIHome, _ label: String) throws {
        let context = ToolContext(home: cli.home, ambient: [:])
        let file = try TokenPaths.fileURL(context: context, label: label)
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        let secret = "sk-" + "ant-" + "oat01-" + String(repeating: "c3", count: 20)
        try "{\"env\":{\"\(ProtectedEnv.tokenVariable)\":\"\(secret)\"}}".write(
            to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    /// A reading stored just now, so no pick probes the account again.
    static func reading(_ cli: CLIHome, _ label: String, weekly: Double, resetDays: Double)
        throws
    {
        let now = Date()
        try ReadingStore(context: ToolContext(home: cli.home, ambient: [:])).save(
            Reading(
                readAt: now,
                windows: [
                    WindowName.sevenDay: WindowReading(
                        usedPercent: weekly, resetsAt: now.addingTimeInterval(resetDays * 86_400),
                        readAt: now),
                    WindowName.fiveHour: WindowReading(
                        usedPercent: 10, resetsAt: now.addingTimeInterval(3_600), readAt: now),
                ]), label: label)
    }

    /// A login account `main` and a token account `a` with a fresh reading that resets first.
    static func pair(tune: (inout Config) -> Void = { _ in }) throws -> CLIHome {
        let cli = try make([login(), token("a")], tune: tune)
        try tokenFile(cli, "a")
        try reading(cli, "a", weekly: 30, resetDays: 2)
        return cli
    }

    /// How many times any fake vendor program has been started in the home.
    static func starts(_ cli: CLIHome) -> Int {
        ["claude-identity.log", "codex-identity.log", "agy-identity.log"].reduce(0) {
            $0 + cli.fakeRecord($1).split(separator: "\n").count
        }
    }

    /// How far a session got, for a failure: the fake programs' starts and the server's errors.
    static func seen(_ cli: CLIHome, _ stderr: Data) -> String {
        "The fake programs started \(starts(cli)) times, and the server printed \(stderr.count)"
            + " bytes to standard error, ending: \(TestChild.TimedOut.tail(stderr))"
    }

    static func serve(_ cli: CLIHome, _ lines: [String]) throws -> Support.Output {
        try cli.run(["mcp"], env: zone, stdin: MCPWire.session(lines))
    }
}

/// Collects values from several threads.
final class ThreadCollected<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [Value] = []

    func add(_ value: Value) {
        lock.lock()
        values.append(value)
        lock.unlock()
    }

    var all: [Value] {
        lock.lock()
        defer { lock.unlock() }
        return values
    }
}

/// The built tool's `mcp` command under a temporary home with the fake vendor programs: the tool
/// list, the status and pick tools against the commands they mirror, the writes, the setup text,
/// the protocol on standard output and the bounds. No test runs a real vendor program.
@Suite struct MCPCLITests {
    @Test func theServerAnswersTheHandshakeAndListsExactlyStatusAndPick() throws {
        let cli = try MCPWorld.make([MCPWorld.login()])
        defer { cli.cleanup() }
        let out = try MCPWorld.serve(cli, [MCPWire.request(1, "tools/list")])
        #expect(out.status == 0 && out.stderr.isEmpty)
        let hello = try #require(MCPWire.reply(out, 0)?["result"] as? [String: Any])
        #expect(hello["protocolVersion"] as? String == "2025-11-25")
        let tools = try #require(
            (MCPWire.reply(out, 1)?["result"] as? [String: Any])?["tools"] as? [[String: Any]])
        #expect(tools.compactMap { $0["name"] as? String } == ["status", "pick"])
        #expect(MCPWire.replies(out)?.count == 2)
    }

    // MARK: status

    /// The tool's text is the document `status --json --cached` prints, less the fields
    /// `mcpText(of:)` leaves out. A status read moves with the clock, so the server's read must
    /// fall between two reads of the command that agree; then any value that moves with time held
    /// still across it.
    @Test func statusAnswersWithTheDocumentOfStatusJsonCachedAndStartsNoChild() throws {
        let cli = try MCPWorld.pair()
        defer { cli.cleanup() }
        #expect(try cli.run(["refresh"], env: MCPWorld.zone).status == 0)
        let started = MCPWorld.starts(cli)
        #expect(started > 0, "the refresh started no fake, so the count proves nothing")
        var matched = false
        for _ in 0..<20 {
            let before = try cli.run(["status", "--json", "--cached"], env: MCPWorld.zone)
            let server = try MCPWorld.serve(cli, [MCPWire.call(1, "status")])
            let after = try cli.run(["status", "--json", "--cached"], env: MCPWorld.zone)
            #expect(before.status == 0 && server.status == 0)
            #expect(MCPWorld.starts(cli) == started, "a status read started a child")
            guard before.stdout == after.stdout else { continue }
            let reply = MCPWire.reply(server, 1)
            #expect(MCPWire.isError(reply) == false)
            let text = try #require(MCPWire.text(reply))
            let printed = String(decoding: before.stdout.dropLast(), as: UTF8.self)
            #expect(text == (try StatusBuilder.mcpText(of: printed)))
            #expect(text.contains("\"accounts\""))
            matched = true
            break
        }
        #expect(matched, "no two status reads agreed in 20 tries")
        // Planted check: the same count sees the children a pick starts.
        _ = try MCPWorld.serve(cli, [MCPWire.call(1, "pick")])
        #expect(MCPWorld.starts(cli) > started, "the count missed the children of a pick")
    }

    // MARK: pick

    struct PickCase: Sendable {
        let name: String
        let flags: [String]
        let inputs: String
        var envNames: [String] = []
        var limitedAt: Int? = nil
    }

    static let pickCases: [PickCase] = [
        PickCase(name: "no input", flags: [], inputs: "{}"),
        PickCase(
            name: "model and exclude", flags: ["--model", "sonnet", "--exclude", "a"],
            inputs: "{\"model\":\"sonnet\",\"exclude\":[\"a\"]}"),
        PickCase(name: "full login", flags: ["--full-login"], inputs: "{\"fullLogin\":true}"),
        PickCase(name: "dry run", flags: ["--dry-run"], inputs: "{\"dryRun\":true}"),
        PickCase(name: "engine", flags: ["--engine", "claude"], inputs: "{\"engine\":\"claude\"}"),
        PickCase(
            name: "settings that pass", flags: ["--settings", "{\"env\":{\"AB_FLAG\":\"1\"}}"],
            inputs: "{\"settings\":{\"env\":{\"AB_FLAG\":\"1\"}}}", envNames: ["AB_FLAG"]),
        PickCase(
            name: "settings refused", flags: ["--settings", "{\"env\":{\"AB_FLAG\":\"1\"}}"],
            inputs: "{\"settings\":{\"env\":{\"AB_FLAG\":\"1\"}}}"),
        PickCase(
            name: "model refused", flags: ["--model", "two words"],
            inputs: "{\"model\":\"two words\"}"),
        PickCase(
            name: "unknown engine", flags: ["--engine", "grok"], inputs: "{\"engine\":\"grok\"}"),
        PickCase(name: "unknown task", flags: ["--task", "none"], inputs: "{\"task\":\"none\"}"),
        PickCase(name: "nothing fits", flags: [], inputs: "{}", limitedAt: 25),
    ]

    /// The launch file an answer names, with its home masked, read only to compare it.
    static func launchFile(_ text: String, home: URL) -> String? {
        guard
            let answer = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
            let args = answer["args"] as? [String], args.count == 2,
            let data = FileManager.default.contents(atPath: args[1])
        else { return nil }
        return Golden.mask(String(decoding: data, as: UTF8.self), home: home)
    }

    /// Two homes made alike: the command picks in one and the server in the other, with the same
    /// inputs. The answers, the pick log and the leases match with times, ids and homes masked;
    /// a launch file holds the same bytes; a refusal is the command's error text.
    @Test(arguments: pickCases)
    func pickAnswersAsTheCommandDoesForTheSameInputs(_ item: PickCase) throws {
        func world() throws -> CLIHome {
            try MCPWorld.pair {
                $0.launch.envNames = item.envNames
                if let limit = item.limitedAt { $0.picker.limitedAtPercent = limit }
            }
        }
        let command = try world()
        defer { command.cleanup() }
        let served = try world()
        defer { served.cleanup() }
        let cli = try command.run(
            ["pick", "--json", "--caller", "launcher"] + item.flags, env: MCPWorld.zone)
        let out = try MCPWorld.serve(served, [MCPWire.call(1, "pick", item.inputs)])
        #expect(out.status == 0 && out.stderr.isEmpty, "\(item.name)")
        let reply = MCPWire.reply(out, 1)
        let text = try #require(MCPWire.text(reply), "\(item.name)")
        if cli.status == 1 {
            #expect(MCPWire.isError(reply) == true, "\(item.name)")
            let said = String(decoding: cli.stderr, as: UTF8.self)
            #expect(said == "Error: " + text + "\n", "\(item.name)")
            #expect(cli.stdout.isEmpty, "\(item.name)")
        } else {
            #expect([0, 2].contains(cli.status), "\(item.name) exited \(cli.status)")
            #expect(MCPWire.isError(reply) == false, "\(item.name)")
            let ours = Golden.mask(String(decoding: cli.stdout, as: UTF8.self), home: command.home)
            let theirs = Golden.mask(text + "\n", home: served.home)
            #expect(ours == theirs, "\(item.name)")
            let file = Self.launchFile(
                String(decoding: cli.stdout, as: UTF8.self), home: command.home)
            let same = file == Self.launchFile(text, home: served.home)
            #expect(same, "\(item.name): the launch files differ")
            #expect((file != nil) == (cli.status == 0 && !item.flags.contains("--dry-run")))
        }
        for record in ["state/picks.log", "state/leases.json"] {
            let ours = Golden.mask(command.read(record), home: command.home)
            let theirs = Golden.mask(served.read(record), home: served.home)
            #expect(ours == theirs, "\(item.name) \(record)")
        }
    }

    /// The server runs in its client's environment, which may hold none of the names a launcher
    /// must remove, so its answer names them as the command run in the launcher's own environment
    /// does: every home variable a Claude child loses and every credential, sign-in and shell-file
    /// name the code lists by name, and none of the keys that child keeps. Only a family name the
    /// code does not list comes from the environment the pick runs in, which the launcher's own
    /// removal of the families covers.
    @Test func aLauncherAnswerNamesEveryListedNameWhateverTheServersEnvironmentHolds() throws {
        let command = try MCPWorld.pair()
        defer { command.cleanup() }
        let served = try MCPWorld.pair()
        defer { served.cleanup() }
        let homes = ChildEnvironment.strippedNames(for: EngineTable.claude)
        let named = ProtectedEnv.credentialNames.union(ProtectedEnv.loginLocationNames)
            .union([ProtectedEnv.envFileVariable])
        var held = MCPWorld.zone
        for name in EnginePick.protectedNames { held[name] = "/elsewhere" }
        for name in named { held[name] = "planted" }
        // Every account of the pair has an empty `env`, so each answer lists the same names.
        func answer(_ out: Support.Output) throws -> [String] {
            #expect(out.status == 0)
            let json = try #require(
                try JSONSerialization.jsonObject(with: out.stdout) as? [String: Any])
            #expect(json["env"] as? [String: String] == [:])
            return try #require(json["unsetEnv"] as? [String])
        }
        let launcher = ["pick", "--json", "--caller", "launcher"]
        let ours = try answer(try command.run(launcher, env: held))
        let out = try MCPWorld.serve(served, [MCPWire.call(1, "pick")])
        let text = try #require(MCPWire.text(MCPWire.reply(out, 1)))
        let theirs = try #require(
            try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        #expect(theirs["label"] as? String == "a")
        let unset = try #require(theirs["unsetEnv"] as? [String])
        #expect(unset == ours, "\(unset)")
        for name in ProtectedEnv.baselineUnset + homes + named.sorted() {
            #expect(unset.contains(name), "\(name)")
        }
        for name in EnginePick.protectedNames where !homes.contains(name) {
            #expect(!unset.contains(name), "\(name)")
        }
        // A family name no list holds is named only from the environment the pick runs in.
        let family = ProtectedEnv.codePrefix + "NOT_LISTED_ANYWHERE"
        held[family] = "1"
        let more = try answer(try command.run(launcher, env: held))
        #expect(more == unset + [family])
    }

    /// The server hands the recipe back and never starts it: no fake was started with the launch
    /// file, and no launch of any vendor program happened.
    @Test func pickNeverRunsTheRecipe() throws {
        let cli = try MCPWorld.pair()
        defer { cli.cleanup() }
        let out = try MCPWorld.serve(cli, [MCPWire.call(1, "pick")])
        let text = try #require(MCPWire.text(MCPWire.reply(out, 1)))
        let answer = try #require(
            try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        let args = try #require(answer["args"] as? [String])
        #expect(answer["label"] as? String == "a" && args.count == 2)
        #expect(FileManager.default.fileExists(atPath: args[1]))
        #expect(!cli.fakeRecord("args.log").contains(args[1]))
        // Only sign-in checks and usage probes ran; a launch would start the program another way.
        let runs = cli.fakeRecord("args.log").split(separator: "\n")
        #expect(runs.allSatisfy { $0.hasPrefix("auth ") || $0.hasPrefix("-p ") }, "\(runs)")
        #expect(cli.fakeRecord("codex-launches.log").isEmpty)
        #expect(cli.fakeRecord("agy-args.log").isEmpty)
    }

    /// MCP picks are never weaker than CLI picks: no account is handed out past its room. Three
    /// accounts with room for one run each and four servers that pick at once: the pick lock and
    /// the lease give each account to one server, and the fourth finds nothing.
    @Test func concurrentPicksNeverHandAnAccountOutPastItsRoom() throws {
        for round in 0..<2 {
            let cli = try MCPWorld.make([
                MCPWorld.token("a"), MCPWorld.token("b"), MCPWorld.token("c"),
            ])
            defer { cli.cleanup() }
            for (index, label) in ["a", "b", "c"].enumerated() {
                try MCPWorld.tokenFile(cli, label)
                try MCPWorld.reading(cli, label, weekly: 88, resetDays: Double(index + 1))
            }
            let session = MCPWire.session([MCPWire.call(1, "pick")])
            let outputs = ThreadCollected<Support.Output>()
            let group = DispatchGroup()
            for _ in 0..<4 {
                group.enter()
                Thread {
                    if let out = try? cli.run(["mcp"], env: MCPWorld.zone, stdin: session) {
                        outputs.add(out)
                    }
                    group.leave()
                }.start()
            }
            #expect(group.wait(timeout: .now() + 300) == .success, "round \(round)")
            var labels: [String?] = []
            for out in outputs.all {
                let reply = MCPWire.reply(out, 1)
                #expect(MCPWire.isError(reply) == false, "round \(round)")
                let text = MCPWire.text(reply) ?? "{}"
                let answer =
                    try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
                labels.append(answer?["label"] as? String)
            }
            #expect(labels.count == 4, "round \(round)")
            #expect(labels.compactMap { $0 }.sorted() == ["a", "b", "c"], "round \(round)")
            #expect(labels.filter { $0 == nil }.count == 1, "round \(round)")
            let logged = cli.read("state/picks.log").split(separator: "\n").map {
                $0.split(separator: " ").dropFirst(2).first.map(String.init) ?? ""
            }
            #expect(logged.sorted() == ["a", "b", "c", "none"], "round \(round)")
        }
    }

    // MARK: writes

    static func sessions() -> [[String]] {
        [
            [MCPWire.call(1, "status")], [MCPWire.call(1, "pick")],
            [MCPWire.call(1, "pick", "{\"exclude\":[\"a\"]}")], [MCPWire.call(1, "pick")],
        ]
    }

    /// With a sign-in planted in every engine home, the status and pick tools and the setup text
    /// change nothing outside `~/.agent-balancer/`, and no planted file.
    @Test func theServerWritesOnlyUnderTheToolsOwnFolder() throws {
        let cli = try MCPWorld.pair()
        defer { cli.cleanup() }
        let planted = EngineHomes.signIns()
        let canaries = planted.map(\.canary)
        try EngineHomes.plant(planted, under: cli.home)
        let before = TreeSnapshot.take(cli.home, skipping: EngineHomes.outsideTheDataFolder)
        var found: [String] = []
        for lines in Self.sessions() {
            let out = try MCPWorld.serve(cli, lines)
            #expect(out.status == 0)
            #expect(MCPWire.isError(MCPWire.reply(out, 1)) == false)
            for name in Gathered.found(canaries, in: out.stdout + out.stderr) {
                found.append("canary \(name) in a reply")
            }
        }
        let setup = try cli.run(["mcp", "--print-config"])
        #expect(setup.status == 0)
        for (path, data) in Gathered.regularFiles(under: cli.dataRoot) {
            for name in Gathered.found(canaries, in: data + setup.stdout) {
                found.append("canary \(name) in \(path)")
            }
        }
        #expect(found.isEmpty, "\(found)")
        let after = TreeSnapshot.take(cli.home, skipping: EngineHomes.outsideTheDataFolder)
        let changes = TreeSnapshot.differences(before, after)
        #expect(changes.isEmpty, "\(changes.map { LeakMask.masked($0, canaries) })")
        #expect(cli.read("state/picks.log").split(separator: "\n").count == 3)
    }

    /// The writer's journal of the server's own writes, in process: each one lands below the
    /// data folder, none under any other root, and the home outside it is unchanged.
    @Test func theWriterJournalOfTheServerHoldsOnlyTheDataFolder() throws {
        let cli = try MCPWorld.pair()
        defer { cli.cleanup() }
        try EngineHomes.plant(EngineHomes.signIns(), under: cli.home)
        let context = ToolContext(home: cli.home, ambient: [:])
        let roots = [context.dataRoot, context.home, context.defaultClaudeFolder]
        let before = TreeSnapshot.take(cli.home, skipping: EngineHomes.outsideTheDataFolder)
        for root in roots { NoFollowWriter.trace.watch(root) }
        defer { for root in roots { NoFollowWriter.trace.stop(root) } }
        let server = MCPServer(context: context)
        for line in [MCPWire.call(1, "status"), MCPWire.call(2, "pick")] {
            let reply = try #require(server.reply(to: Data(line.utf8)))
            #expect(reply.contains("\"isError\":false"), "\(line)")
        }
        var written: [String] = []
        for event in NoFollowWriter.trace.events(context.dataRoot) {
            if case .file(let path, let change) = event, change != .lockOpen {
                written.append(path)
            }
        }
        for record in ["state/status.json", "state/leases.json", "state/picks.log"] {
            #expect(written.contains(record), "\(record) is not in the journal: \(written)")
        }
        for path in written {
            #expect(!path.isEmpty && !path.hasPrefix("/"), "\(path)")
            #expect(!path.split(separator: "/").contains(".."), "\(path)")
        }
        #expect(NoFollowWriter.trace.events(context.home).isEmpty)
        #expect(NoFollowWriter.trace.events(context.defaultClaudeFolder).isEmpty)
        let after = TreeSnapshot.take(cli.home, skipping: EngineHomes.outsideTheDataFolder)
        #expect(TreeSnapshot.differences(before, after).isEmpty)
    }

    // MARK: the setup text

    @Test func theJournalCheckCatchesAWriteOutsideTheDataFolder() throws {
        // Planted violation: a write rooted in the default Claude folder shows in its journal and
        // in the snapshot of the home outside the data folder.
        let cli = try MCPWorld.make([MCPWorld.login()])
        defer { cli.cleanup() }
        let context = ToolContext(home: cli.home, ambient: [:])
        let before = TreeSnapshot.take(cli.home, skipping: EngineHomes.outsideTheDataFolder)
        NoFollowWriter.trace.watch(context.defaultClaudeFolder)
        defer { NoFollowWriter.trace.stop(context.defaultClaudeFolder) }
        try NoFollowWriter(root: context.defaultClaudeFolder).put(
            Data("x".utf8), folders: [], name: "planted.txt")
        #expect(!NoFollowWriter.trace.events(context.defaultClaudeFolder).isEmpty)
        let after = TreeSnapshot.take(cli.home, skipping: EngineHomes.outsideTheDataFolder)
        #expect(TreeSnapshot.differences(before, after).contains("added .claude/planted.txt"))
    }

    @Test func printConfigPrintsTheSetupAndWritesNothingAnywhere() throws {
        let cli = try CLIHome()
        defer { cli.cleanup() }
        try cli.installVendorFakes()
        try EngineHomes.plant(EngineHomes.signIns(), under: cli.home)
        let before = TreeSnapshot.take(cli.home)
        let out = try cli.run(["mcp", "--print-config"])
        #expect(out.status == 0 && out.stderr.isEmpty)
        let program = MCPSetup.program(context: ToolContext(home: cli.home, ambient: [:]))
        #expect(CLIRunner.fixedPaths.contains(program))
        let printed = String(decoding: out.stdout, as: UTF8.self)
        #expect(printed == MCPSetup.text(program: program))
        for line in [
            "claude mcp add --scope user agent-balancer -- \(program) mcp",
            "[mcp_servers.agent-balancer]", "command = \"\(program)\"", "args = [\"mcp\"]",
        ] {
            #expect(printed.split(separator: "\n").contains(Substring(line)), "\(line)")
        }
        // A folder account has its own list of servers, so the line is said to need one run each.
        #expect(
            printed.contains(
                "# A folder account keeps its own list: run the line once more for each, with CLAUDE_CONFIG_DIR='<its folder>' in front."
            ))
        #expect(TreeSnapshot.differences(before, TreeSnapshot.take(cli.home)).isEmpty)
        #expect(!FileManager.default.fileExists(atPath: cli.dataRoot.path))
    }

    // MARK: the protocol on standard output

    @Test func standardOutputCarriesOnlyTheReplies() throws {
        let cli = try MCPWorld.pair()
        defer { cli.cleanup() }
        let out = try MCPWorld.serve(
            cli,
            [
                MCPWire.request(1, "ping"), "{not json", MCPWire.request(2, "no/such"),
                "{\"jsonrpc\":\"2.0\",\"method\":\"no/such\"}", MCPWire.request(3, "tools/list"),
                MCPWire.call(4, "status"), MCPWire.call(5, "pick", "{\"model\":\"two words\"}"),
                MCPWire.call(6, "pick"), MCPWire.call(7, "start"),
                "{\"jsonrpc\":\"2.0\",\"id\":99,\"result\":{}}", "",
            ])
        #expect(out.status == 0)
        #expect(out.stderr.isEmpty, "\(String(decoding: out.stderr, as: UTF8.self))")
        let problems = MCPWire.protocolProblems(out.stdout, ids: [0, 1, nil, 2, 3, 4, 5, 6, 7])
        #expect(problems.isEmpty, "\(problems)")
        #expect(MCPWire.code(MCPWire.reply(out, 2)) == -32601)
        #expect(MCPWire.code(MCPWire.reply(out, 7)) == -32602)
        #expect(MCPWire.isError(MCPWire.reply(out, 5)) == true)
        #expect(MCPWire.isError(MCPWire.reply(out, 6)) == false)
    }

    @Test func theProtocolCheckCatchesAStrayLineAnOutOfOrderReplyAndAMissingOne() {
        // Planted violations of the check above.
        let good = MCPWire.request(1, "ping")
        let one = "{\"jsonrpc\":\"2.0\",\"id\":1,\"result\":{}}\n"
        let two = "{\"jsonrpc\":\"2.0\",\"id\":2,\"result\":{}}\n"
        #expect(MCPWire.protocolProblems(Data((one + two).utf8), ids: [1, 2]).isEmpty)
        #expect(
            MCPWire.protocolProblems(Data((one + "Warning: x\n" + two).utf8), ids: [1, 2])
                == ["line 2 is not a JSON-RPC reply"])
        #expect(!MCPWire.protocolProblems(Data((two + one).utf8), ids: [1, 2]).isEmpty)
        #expect(!MCPWire.protocolProblems(Data(one.utf8), ids: [1, 2]).isEmpty)
        #expect(!MCPWire.protocolProblems(Data((good + "\n").utf8), ids: [1]).isEmpty)
        #expect(!MCPWire.protocolProblems(Data(one.dropLast().utf8), ids: [1]).isEmpty)
    }

    // MARK: the end of input and the bounds

    /// The server answers while its input stays open, and exits 0 once it closes.
    @Test func theServerExitsWhenItsInputCloses() throws {
        let cli = try MCPWorld.make([MCPWorld.login()])
        defer { cli.cleanup() }
        let task = Process()
        task.executableURL = cli.exe
        task.arguments = ["mcp"]
        task.environment = ["HOME": cli.home.path, "PATH": "/usr/bin:/bin"]
        let input = Pipe()
        let output = Pipe()
        task.standardInput = input
        task.standardOutput = output
        task.standardError = FileHandle.nullDevice
        try task.run()
        defer { if task.isRunning { task.terminate() } }
        _ = Support.feed(
            Data((MCPWire.request(1, "ping") + "\n").utf8),
            to: input.fileHandleForWriting.fileDescriptor)
        var shown = Data()
        let reader = output.fileHandleForReading.fileDescriptor
        let end = Date().addingTimeInterval(30)
        while !shown.contains(0x0A), Date() < end {
            var watch = pollfd(fd: reader, events: Int16(POLLIN), revents: 0)
            let count: nfds_t = 1
            if poll(&watch, count, 500) <= 0 { continue }
            let chunk = output.fileHandleForReading.availableData
            if chunk.isEmpty { break }
            shown.append(chunk)
        }
        let line = String(decoding: shown, as: UTF8.self)
        #expect(line.hasPrefix("{") && line.contains("\"id\":1") && line.hasSuffix("}\n"))
        #expect(task.isRunning, "the server ended while its input was open")
        try input.fileHandleForWriting.close()
        let stop = Date().addingTimeInterval(30)
        while task.isRunning && Date() < stop { usleep(20_000) }
        #expect(!task.isRunning, "the server outlived its input by 30 seconds")
        if !task.isRunning {
            #expect(task.terminationStatus == 0 && task.terminationReason == .exit)
        }
    }

    /// A ping padded to one byte over the limit, an array nested 40,000 deep and a
    /// 40,000-character model are each refused with their error, in bounded time, and the next
    /// request is answered. Only the limit keeps the padded ping from being answered as a ping.
    @Test func adversarialInputIsRefusedInBoundedTimeAndTheServerGoesOn() throws {
        let cli = try MCPWorld.pair()
        defer { cli.cleanup() }
        let ping = MCPWire.request(9, "ping")
        let padded =
            String(repeating: " ", count: MCPServer.maxMessageBytes + 1 - ping.utf8.count) + ping
        #expect(padded.utf8.count == MCPServer.maxMessageBytes + 1)
        let started = Date()
        let out = try MCPWorld.serve(
            cli,
            [
                padded,
                String(repeating: "[", count: 40_000) + String(repeating: "]", count: 40_000),
                MCPWire.call(1, "pick", "{\"model\":\"\(String(repeating: "m", count: 40_000))\"}"),
                MCPWire.request(2, "ping"),
            ])
        #expect(Date().timeIntervalSince(started) < 60)
        #expect(out.status == 0)
        let replies = try #require(MCPWire.replies(out))
        #expect(replies.count == 5)
        #expect(MCPWire.code(replies.dropFirst().first) == -32600)
        #expect(MCPWire.reply(out, 9) == nil, "the padded ping was answered")
        // Foundation refuses the nesting as too deep or reads an array; either is no request.
        #expect([-32700, -32600].contains(MCPWire.code(replies.dropFirst(2).first) ?? 0))
        #expect(MCPWire.isError(MCPWire.reply(out, 1)) == true)
        #expect(MCPWire.text(MCPWire.reply(out, 1)) == "--model is not a valid model name.")
        #expect((MCPWire.reply(out, 2)?["result"] as? [String: Any])?.isEmpty == true)
        #expect(out.stdout.count < 20_000, "a refusal echoed the long input")
    }

    /// One server answers 60 dry-run picks with its descriptor limit at 96, set for it alone by
    /// the shell that becomes it. Each pick starts children, and their pipes are freed once its
    /// message is answered, so the last pick finds the account as the first one did.
    @Test func sixtyPicksInOneSessionUnderALowDescriptorLimitAllFindTheAccount() throws {
        let cli = try MCPWorld.make([MCPWorld.login()])
        defer { cli.cleanup() }
        let picks = 60
        let lines = (1...picks).map { MCPWire.call($0, "pick", "{\"dryRun\":true}") }
        var env = ["HOME": cli.home.path, "PATH": "/usr/bin:/bin"]
        for (name, value) in MCPWorld.zone { env[name] = value }
        let out: Support.Output
        do {
            // Over twice the slowest run seen, 405.5 seconds in a full run on a loaded machine.
            out = try Support.run(
                URL(fileURLWithPath: "/bin/sh"),
                ["-c", "ulimit -n 96 && exec \"$0\" mcp", cli.exe.path],
                env: env, stdin: Data(MCPWire.session(lines).utf8), deadline: 900)
        } catch let error as TestChild.TimedOut {
            Issue.record(error, "The fake programs started \(MCPWorld.starts(cli)) times.")
            return
        }
        let seen = MCPWorld.seen(cli, out.stderr)
        #expect(out.status == 0 && out.stderr.isEmpty, "\(seen)")
        var missed: [Int] = []
        for id in 1...picks {
            let text = MCPWire.text(MCPWire.reply(out, id)) ?? "{}"
            let answer = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
            if answer?["label"] as? String != "main" { missed.append(id) }
        }
        #expect(missed.isEmpty, "picks \(missed) of \(picks) found no account. \(seen)")
        // Without a pool per message each child leaves two descriptors open: this many fill 96.
        let started = MCPWorld.starts(cli)
        #expect(started >= picks, "the picks started only \(started) children")
    }

    // MARK: the safety scan

    @Test func aSocketPlantedInAServerFileFailsTheNetworkScan() throws {
        let root = try Support.makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        for name in ["MCPServer", "MCPTools", "MCPSetup"] {
            try SafetyScriptTests.write(
                SafetyScriptTests.Plant(
                    rule: "network", path: "Sources/Core/MCP/\(name).swift",
                    body: "let s = sock" + "et(AF_INET, SOCK_STREAM, 0)\n"),
                into: root)
        }
        let result = try SafetyScriptTests.runScript(root: root)
        let text = String(decoding: result.stdout, as: UTF8.self)
        #expect(result.status == 1, "\(text)")
        for name in ["MCPServer", "MCPTools", "MCPSetup"] {
            #expect(text.contains("FAIL network: Sources/Core/MCP/\(name).swift"), "\(text)")
        }
    }

    @Test func theServerFilesAsTheyArePassEveryScan() throws {
        let root = try Support.makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = Support.root.appendingPathComponent("Sources/Core/MCP")
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        #expect(names == ["MCPServer.swift", "MCPSetup.swift", "MCPTools.swift"])
        var paths = names.map { "Sources/Core/MCP/" + $0 }
        paths += [
            "Sources/agent-balancer/Commands/MCP.swift", "Sources/Core/Status/StatusJSON.swift",
        ]
        for path in paths {
            let source = try String(
                contentsOf: Support.root.appendingPathComponent(path), encoding: .utf8)
            try SafetyScriptTests.write(
                SafetyScriptTests.Plant(rule: "none", path: path, body: source), into: root)
        }
        let result = try SafetyScriptTests.runScript(root: root)
        let text = String(decoding: result.stdout, as: UTF8.self)
        #expect(result.status == 0 && !text.contains("FAIL"), "\(text)")
    }
}
