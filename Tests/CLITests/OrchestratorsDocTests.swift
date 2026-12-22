import Foundation
import Testing

@testable import Core

/// docs/ORCHESTRATORS.md says only what the tool and docs/CONTRACT.md say: each command and flag
/// it names is in the tool's help, each field and exit code it lists is the contract's, its
/// example answer has the keys `pick --json` writes and a folder account's recipe, and its
/// examples are made up.
@Suite struct OrchestratorsDocTests {
    static let page = "docs/ORCHESTRATORS.md"

    /// The help of `agent-balancer <words>`.
    static func help(_ words: [String]) throws -> String {
        let bin = try #require(Support.builtBinary())
        let out = try Support.run(bin, words + ["--help"], env: ["PATH": "/usr/bin:/bin"])
        #expect(out.status == 0, "\(words)")
        return String(decoding: out.stdout, as: UTF8.self)
    }

    /// Whether the help text lists `flag` as an option.
    static func lists(_ help: String, _ flag: String) -> Bool {
        help.split(separator: "\n").contains { raw in
            var line = raw.drop { $0 == " " }
            if line.count > 4, line.first == "-", line.dropFirst(2).hasPrefix(", ") {
                line = line.dropFirst(4)
            }
            return line == flag || line.hasPrefix(flag + " ")
        }
    }

    /// The subcommands `agent-balancer --help` lists.
    static func subcommands() throws -> [String] {
        try help([]).split(separator: "\n")
            .drop { !$0.hasPrefix("SUBCOMMANDS:") }.dropFirst()
            .filter { $0.hasPrefix("  ") && !$0.hasPrefix("   ") }
            .compactMap { $0.split(separator: " ").first.map(String.init) }
    }

    /// The lines of the page outside its fenced blocks.
    static func prose(_ doc: String) -> [String] {
        var lines: [String] = []
        var fence = false
        for line in doc.split(separator: "\n") {
            if line.drop(while: { $0 == " " }).hasPrefix("```") {
                fence.toggle()
            } else if !fence {
                lines.append(String(line))
            }
        }
        return lines
    }

    /// The keys `pick --json` and `events --json` write, and the keys of a candidate.
    static func answerKeys() throws -> Set<String> {
        let pick = PickResult(
            pickedAt: Date(), model: "x", label: "lab", env: [:], args: [], launchPrefix: nil,
            launchArgs: nil, unsetEnv: [], backgroundOnly: false, reason: "",
            candidates: [CandidateResult(label: "lab", eligible: true, reason: "")], dryRun: false)
        let events = EventsAnswer(
            generatedAt: Date(), recordId: nil, cursor: 0, oldestSeq: nil, gap: false, more: false,
            events: [])
        // The answer of `--engine` and `--task` adds `engine` and `program`.
        var scoped = pick
        scoped.schema = PickResult.engineSchema
        scoped.engine = Engine.claude
        scoped.program = Program.claude.rawValue
        scoped.candidates = [
            CandidateResult(label: "lab", eligible: true, reason: "", engine: "claude")
        ]
        var keys: Set<String> = []
        for data in [
            try PickResult.encoder().encode(pick), try PickResult.encoder().encode(scoped),
            try JSONEncoder().encode(events),
        ] {
            let object = try #require(
                try JSONSerialization.jsonObject(with: data) as? [String: Any])
            keys.formUnion(object.keys)
            for candidate in object["candidates"] as? [[String: Any]] ?? [] {
                keys.formUnion(candidate.keys)
            }
        }
        return keys
    }

    /// The names the MCP server uses: its tools, the pick tool's inputs, and the keys of a tool's
    /// answer, read off a real answer the way `answerKeys` reads the encoders.
    static func mcpNames() throws -> Set<String> {
        let home = try Support.makeTempDir()
        defer { try? FileManager.default.removeItem(at: home) }
        let server = MCPServer(context: ToolContext(home: home, ambient: [:]))
        let call =
            "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"tools/call\",\"params\":{\"name\":\"status\"}}"
        let reply = try #require(server.reply(to: Data(call.utf8)))
        let object = try #require(
            try JSONSerialization.jsonObject(with: Data(reply.utf8)) as? [String: Any])
        let result = try #require(object["result"] as? [String: Any])
        var names = Set(result.keys).union(MCPTool.allCases.map(\.rawValue))
            .union(PickInputs.names)
        for item in result["content"] as? [[String: Any]] ?? [] { names.formUnion(item.keys) }
        #expect(names.isSuperset(of: ["content", "isError", "text", "status", "pick", "dryRun"]))
        return names
    }

    /// Each `agent-balancer <subcommand>` the page writes, in a code span, a code line or the
    /// sketch's argument list, is a subcommand, and each flag after it is one of its options. A
    /// flag the page names alone is an option of `pick` or `events`, the commands it explains.
    @Test func everyCommandAndFlagIsInTheToolsHelp() throws {
        let doc = try ReadmeTests.read(Self.page)
        let subcommands = try Self.subcommands()
        #expect(subcommands.contains("pick"))

        var commands: [[String]] = []
        for match in doc.matches(of: /`agent-balancer ([a-z-]+)([^`]*)`/) {
            commands.append(
                [String(match.output.1)] + match.output.2.split(separator: " ").map(String.init))
        }
        // One line at a time, so a command line right below another is read too.
        for line in doc.split(separator: "\n") {
            guard let match = line.wholeMatch(of: /[ ]*agent-balancer ([a-z-]+)([^`]*)/) else {
                continue
            }
            commands.append(
                [String(match.output.1)] + match.output.2.split(separator: " ").map(String.init))
        }
        for match in doc.matches(of: /\["agent-balancer", ([^\]]*)\]/) {
            let words = match.output.1.matches(of: /"([^"]*)"/).map { String($0.output.1) }
            #expect(!words.isEmpty)
            commands.append(words)
        }
        #expect(commands.count >= 8)
        for words in commands {
            let sub = words[0]
            #expect(subcommands.contains(sub), "\(sub)")
            let help = try Self.help([sub])
            for flag in words.dropFirst() where flag.hasPrefix("--") {
                #expect(Self.lists(help, flag), "\(sub) \(flag)")
            }
        }

        let explained = try Self.help(["pick"]) + Self.help(["events"])
        let alone = doc.matches(of: /`(--[a-z][a-z-]*)/).map { String($0.output.1) }
        #expect(alone.count >= 8)
        for flag in alone { #expect(Self.lists(explained, flag), "\(flag)") }

        // Every flag of every span, so one after a bare subcommand or another flag is read too.
        let contract = ReadmeTests.flat(try ReadmeTests.read("docs/CONTRACT.md"))
        var checked = 0
        for span in Self.prose(doc).joined(separator: "\n").matches(of: /`([^`]+)`/) {
            var words = span.output.1.split(whereSeparator: \.isWhitespace).map(String.init)
            if words.first == "agent-balancer" { words.removeFirst() }
            // Claude Code's flags are not in the tool's help, so its span must be the contract's.
            if words.first == "claude" {
                #expect(contract.contains("`\(words.joined(separator: " "))`"), "\(words)")
                continue
            }
            let flags = words.filter { $0.prefixMatch(of: /--[A-Za-z]/) != nil }
            guard !flags.isEmpty else { continue }
            let sub = words.first.flatMap { subcommands.contains($0) ? $0 : nil }
            let help = try sub.map { try Self.help([$0]) } ?? explained
            for flag in flags { #expect(Self.lists(help, flag), "\(span.output.1)") }
            checked += flags.count
        }
        #expect(checked >= 20)
    }

    /// No flag sits in plain text, the rule the README check keeps for the README and the guide.
    @Test func noFlagIsInPlainText() throws {
        var flags: [String] = []
        for line in Self.prose(try ReadmeTests.read(Self.page)) {
            let plain = " " + line.replacing(/`[^`]*`/, with: " ")
            flags += plain.matches(of: /[^A-Za-z0-9-](--[A-Za-z][A-Za-z0-9-]*)/).map {
                String($0.output.1)
            }
        }
        #expect(flags.isEmpty, "\(flags)")
    }

    /// A name alone in code is a contract field, a subcommand, a config key or a listed word.
    @Test func everyNameInCodeIsAFieldACommandOrAKey() throws {
        let contract = try ReadmeTests.read("docs/CONTRACT.md")
        let named = Set(
            contract.matches(of: /`([A-Za-z][A-Za-z0-9.]*)`/).map { String($0.output.1) })
        let fields = try Self.answerKeys().intersection(named)
        // Like a field, a variable the source defines counts only where the contract names it.
        let variables = Set(Recipe.unsetNames).union(ProtectedEnv.credentialNames)
            .union(ProtectedEnv.loginLocationNames).union(EnginePick.protectedNames)
            .union([ProtectedEnv.childSessionVariable, ProtectedEnv.checkpointVariable])
            .union(ChildEnvironment.passNames)
            .intersection(contract.matches(of: /`([A-Z][A-Z0-9_]*)`/).map { String($0.output.1) })
        let subcommands = Set(try Self.subcommands())
        let config = try #require(
            try JSONSerialization.jsonObject(with: JSONEncoder().encode(Config()))
                as? [String: Any])
        var keys: Set<String> = []
        for (section, value) in config {
            guard let settings = value as? [String: Any] else { continue }
            for key in settings.keys { keys.insert(section + "." + key) }
        }
        #expect(keys.contains("picker.leaseMinutes"))
        // The status fields the contract's table lists, each name on its own.
        let statusNames = Set(
            try StatusContractDocTests.tablePaths().flatMap {
                $0.split(whereSeparator: { ".[]".contains($0) }).map(String.init)
            }
        ).union(["accounts", "label", "planTier", "readAt", "resetsAt", "usedPercent"])
        let levels = Set(SignInLevel.allCases.map(\.rawValue))
        let words = Set(Engine.all + ["typed", "fable", "lab", Kind.token]).union(statusNames)
            .union(levels).union(try StatusContractDocTests.tablePaths())
            .union(try Self.mcpNames())
        var names: [String] = []
        for line in Self.prose(try ReadmeTests.read(Self.page)) {
            // With `_` and `-`, so a snake-case or dashed slip of a field is read too.
            names += line.matches(of: /`([A-Za-z][A-Za-z0-9._-]*)`/).map { String($0.output.1) }
        }
        #expect(names.count >= 20)
        for name in names {
            let known =
                fields.contains(name) || subcommands.contains(name) || keys.contains(name)
                || words.contains(name) || variables.contains(name)
            #expect(known, "\(name)")
        }
    }

    /// The page's exit codes are the contract's, with the same meanings.
    @Test func theExitCodesAreTheContracts() throws {
        func codes(_ text: String) -> [String: String] {
            Dictionary(
                text.matches(of: /\n\| ([0-9]) \| ([^|]+) \|/).map {
                    (String($0.output.1), $0.output.2.trimmingCharacters(in: .whitespaces))
                }, uniquingKeysWith: { first, _ in first })
        }
        let page = codes(try ReadmeTests.read(Self.page))
        #expect(Set(page.keys) == ["0", "1", "2"])
        #expect(page == codes(try ReadmeTests.read("docs/CONTRACT.md")))
    }

    /// Each exit code the text names, as in "exit 1" or "Exit 2", is one of the contract's.
    @Test func everyExitTheTextNamesIsTheContracts() throws {
        let contract = try ReadmeTests.read("docs/CONTRACT.md")
        let codes = Set(contract.matches(of: /\n\| ([0-9]+) \|/).map { String($0.output.1) })
        #expect(codes == ["0", "1", "2"])
        let named = try ReadmeTests.read(Self.page).matches(of: /\b[Ee]xit ([0-9]+)\b/).map {
            String($0.output.1)
        }
        #expect(named.count >= 7)
        for code in named { #expect(codes.contains(code), "exit \(code)") }
    }

    /// A caller trusts the version the text names, so it must be the one `pick --json` writes.
    @Test func everySchemaVersionTheTextNamesIsTheEncoders() throws {
        let prose = Self.prose(try ReadmeTests.read(Self.page)).joined(separator: "\n")
        let named = prose.matches(of: /\b[Ss]chema\s+version\s+([0-9]+)/).map {
            String($0.output.1)
        }
        #expect(named.count >= 2)
        for version in named {
            #expect(version == "\(PickResult.currentSchema)", "schema version \(version)")
        }
    }

    /// The page keeps its launch, no-free-account and skill sections and its exit sentences.
    @Test func thePageStatesEveryRequiredPoint() throws {
        try ReadmeTests.expectPoints(
            [
                (
                    "Pick an account",
                    [
                        "When your labels leave one account, your earlier picks no longer count against it, so start only as many workers as it can hold. |"
                    ]
                ),
                (
                    "Read the exit code",
                    [
                        "Treat any other exit code as a failed call, like exit 1.",
                        "At exit 0 and 2 the answer is JSON on standard output; at exit 1 the error text is on standard error.",
                        "| 0 | A recipe, or none with `--dry-run` | Launch with the recipe. With `--dry-run` there is none, so launch nothing |",
                        "| 2 | Nothing fits | Do not launch. Leave the work waiting, show `reason` and pick again later |",
                        "| 1 | No pick: a refused flag, refused settings, a busy lock or another error | Retry a `pick busy:` error as the rule below says; report any other error text. No lease was written, and a launch file stays only when the error names it: never use that file; the commands the error names are for a person in their own terminal |",
                    ]
                ),
                (
                    "Read the answer",
                    [
                        "the environment of `claude`. Null at exit 2 and with `--dry-run`",
                        "always `--settings` and a path. Null at exit 2 and with `--dry-run`",
                        "A list under `--caller launcher`; null at exit 2 and with `--dry-run`",
                        "| `label` | The chosen account, or null when nothing fits |",
                        "| `reason` | Why, in every answer. Show it; do not parse it |",
                        "| `env` | Names and values to add to the environment of `claude`. Null at exit 2 and with `--dry-run` |",
                        "| `args` | Arguments to put after your own flags: always `--settings` and a path. Null at exit 2 and with `--dry-run` |",
                        "| `unsetEnv` | Names to remove from the environment of `claude`: a fixed list that never depends on an environment and names every account home variable, such as `CODEX_HOME`, and every credential and sign-in name the tool lists by name, plus each other protected name but `CLAUDE_CODE_ENABLE_SDK_FILE_CHECKPOINTING` that the environment `pick` runs in holds, less any name `env` sets. Remove the protected families your own environment holds as well (see Launch Claude Code). A list under `--caller launcher`; null at exit 2 and with `--dry-run` |",
                        "| `candidates` | One entry per account, with `label` and `eligible`, and a `reason` to show |",
                    ]
                ),
                (
                    "Launch Claude Code",
                    [
                        "Start `claude` with your own environment, minus every name in `unsetEnv` and each name of the protected families your environment holds, plus every entry of `env`, and with `args` after your own flags, as an argument array.",
                        "The protected families are every `ANTHROPIC_*` name, every `CLAUDE_CODE_*` name but `CLAUDE_CODE_CHILD_SESSION` and `CLAUDE_CODE_ENABLE_SDK_FILE_CHECKPOINTING`, and every `CLAUDE_BG_*`, `CLAUDE_BRIDGE_*`, `CLAUDE_RUNNER_*`, `CCR_*` and `CLAUDE_LOCAL_OAUTH_*` name.",
                        "`unsetEnv` names a family name that the tool does not list by name only when the environment `pick` runs in holds it, and the MCP server's `pick` runs in the server's environment, not yours.",
                        "Never paste any of it into a shell string, and never branch on the account kind: the recipe is the same for every account.",
                        "Launch within the lease window, `picker.leaseMinutes` (10 minutes by default).",
                        "Never reuse a recipe; pick again for the next launch.",
                        "After each launch, check that it landed, as [CONTRACT.md](CONTRACT.md#check-the-launch) says: if its session is missing, stop launching onto that account and report it. A worker that ended for lack of trust is no such case: the next section says what to do.",
                    ]
                ),
                (
                    "When no account is free",
                    [
                        "Exit 2 means no account fits right now, and each entry of `candidates` says why.",
                        "Do not launch, and do not choose a label yourself",
                        "pick again with `--exclude` and that worker's label.",
                    ]
                ),
                (
                    "Install the skill",
                    [
                        "the tool never writes inside `~/.claude`",
                        "run `agent-balancer link --repair <label>` for each folder account; until then `pick` skips it.",
                    ]
                ),
            ], in: ReadmeTests.read(Self.page))
    }

    /// The fields the page lists are stable fields of the contract, and its example answer has
    /// the keys `pick --json` writes, the keys of each candidate, and a folder account's recipe
    /// under `--caller launcher`: the folder in `env`, the names a launcher removes, which leave
    /// out the folder variable that `env` sets, and a launch file.
    @Test func theFieldsAndTheExampleAnswerAreTheContracts() throws {
        let section = try ReadmeTests.section("Read the answer", of: ReadmeTests.read(Self.page))
        let contract = try ReadmeTests.read("docs/CONTRACT.md")
        let stable = Set(
            contract.matches(of: /\n\| `([A-Za-z]+)` \|\s/).map { String($0.output.1) })
        let listed = section.matches(of: /\n\| `([A-Za-z]+)` \|\s/).map { String($0.output.1) }
        #expect(listed.count >= 7)
        for field in listed { #expect(stable.contains(field), "\(field)") }

        let block = try #require(section.firstMatch(of: /```json\n([\s\S]*?)\n```/))
        let answer = try #require(
            try JSONSerialization.jsonObject(with: Data(block.output.1.utf8)) as? [String: Any])
        let sample = PickResult(
            pickedAt: Date(), model: "x", label: "lab", env: [:], args: [], launchPrefix: nil,
            launchArgs: nil, unsetEnv: [], backgroundOnly: false, reason: "",
            candidates: [CandidateResult(label: "lab", eligible: true, reason: "")], dryRun: false)
        let written = try #require(
            try JSONSerialization.jsonObject(with: PickResult.encoder().encode(sample))
                as? [String: Any])
        #expect(Set(answer.keys) == Set(written.keys))
        let candidates = try #require(answer["candidates"] as? [[String: Any]])
        for candidate in candidates {
            #expect(Set(candidate.keys) == ["label", "eligible", "reason"])
        }
        #expect(answer["schemaVersion"] as? Int == PickResult.currentSchema)

        let label = try #require(answer["label"] as? String)
        let env = try #require(answer["env"] as? [String: String])
        #expect(Array(env.keys) == [ProtectedEnv.configDirVariable])
        #expect(answer["unsetEnv"] as? [String] == Recipe.unsetNames(env: env))
        #expect(answer["launchPrefix"] is NSNull && answer["launchArgs"] is NSNull)
        let args = try #require(answer["args"] as? [String])
        #expect(args.count == 2 && args.first == "--settings")
        let file = URL(fileURLWithPath: args[1])
        #expect(LaunchFiles.isFileName(file.lastPathComponent))
        #expect(file.deletingLastPathComponent().path.hasSuffix("/\(LaunchFiles.folder)/\(label)"))
    }

    /// A launcher acts on these rows, so each must say what the contract's row says.
    @Test func eachFieldAndExitRowSaysWhatTheContractsRowSays() throws {
        func rows(_ text: String) -> [String: String] {
            var found: [String: String] = [:]
            for line in text.split(separator: "\n") {
                if let row = line.wholeMatch(of: /\| (`[A-Za-z]+`|[0-9]+) \| (.*) \|/) {
                    found[String(row.output.1)] = String(row.output.2)
                }
            }
            return found
        }
        let doc = try ReadmeTests.read(Self.page)
        let page = rows(
            try ReadmeTests.section("Read the exit code", of: doc)
                + ReadmeTests.section("Read the answer", of: doc))
        let contract = rows(try ReadmeTests.read("docs/CONTRACT.md"))
        let version = "`\(PickResult.currentSchema)`"
        // The contract's words, then the page's; a launcher applies a recipe by launching with it.
        let same = { (words: String) in (words, words) }
        let meaning: [String: [(String, String)]] = [
            "0": [
                ("Apply the recipe", "Launch with the recipe"),
                same("A recipe, or none with `--dry-run`"),
            ],
            "1": [
                same(
                    "Retry a `pick busy:` error as the rule below says; report any other error text. No lease was written"
                ),
                same(
                    "a launch file stays only when the error names it: never use that file; the commands the error names are for a person in their own terminal"
                ),
            ],
            "2": [
                same("Do not launch."), ("Leave the item waiting", "Leave the work waiting"),
                same("show `reason`"),
            ],
            "`schemaVersion`": [same(version)],
            "`label`": [same("The chosen account"), same("null when nothing fits")],
            "`reason`": [
                ("In every answer", "in every answer"),
                ("The text is informational", "do not parse it"),
            ],
            "`env`": [
                ("object of strings", "Names and values"), ("Exit 2: null", "Null at exit 2"),
            ],
            "`args`": [
                same("always `--settings` and a path"), ("Exit 2: null", "Null at exit 2"),
            ],
            "`unsetEnv`": [same("A list under `--caller launcher`")],
            "`candidates`": [
                ("Each entry has", "One entry per account, with"), same("`label` and `eligible`"),
                same("`reason`"),
            ],
        ]
        #expect(Set(page.keys) == Set(meaning.keys))
        for (key, pairs) in meaning {
            let theirs = contract[key] ?? ""
            let ours = page[key] ?? ""
            for (said, written) in pairs {
                #expect(theirs.contains(said), "CONTRACT.md \(key): \(said)")
                #expect(ours.contains(written), "\(key): \(written)")
            }
            #expect(ours.contains("Do not launch") == theirs.contains("Do not launch"), "\(key)")
        }
        #expect(page["`schemaVersion`"] == version)
    }

    /// Each local link of the page names a file, and a heading there when it names one. The
    /// examples use the made-up home only, and the page is printable ASCII.
    @Test func theLinksResolveAndTheExamplesAreMadeUp() throws {
        let doc = try ReadmeTests.read(Self.page)
        let links = doc.matches(of: /\]\(([^)#]+)(#[^)]+)?\)/)
        #expect(links.count >= 3)
        for link in links {
            let target = Support.root.appendingPathComponent("docs/" + link.output.1)
            let text = try String(contentsOf: target, encoding: .utf8)
            guard let anchor = link.output.2 else { continue }
            #expect(
                ReadmeTests.anchors(of: text).contains(String(anchor)),
                "\(link.output.1)\(anchor)")
        }
        for home in doc.matches(of: /\/Users\/([^\/\s"]+)/) {
            #expect(home.output.1 == "example")
        }
        #expect(
            doc.unicodeScalars.allSatisfy { $0.value == 0x0A || (0x20...0x7E).contains($0.value) })
    }

    /// The rows of the tables in `text`: the first column as written, with its type and notes.
    static func fieldRows(_ text: String) -> [String: (type: String, notes: String)] {
        var found: [String: (type: String, notes: String)] = [:]
        for line in text.split(separator: "\n") {
            if let row = line.wholeMatch(of: /\| `([A-Za-z.\[\]]+)` \| ([^|]+) \| (.*) \|/) {
                found[String(row.output.1)] = (
                    String(row.output.2), String(row.output.3)
                )
            }
        }
        return found
    }

    /// The start-to-finish section reads state, picks and launches in that order, as steps and
    /// again in its sketch, and says what an orchestrator does and does not decide.
    @Test func theStartToFinishPathHasTheThreeStepsInOrder() throws {
        let doc = try ReadmeTests.read(Self.page)
        let section = try ReadmeTests.section("Start to finish", of: doc)
        let flat = ReadmeTests.flat(section)
        #expect(
            ReadmeTests.outOfOrder(
                [
                    "1. Read state with `agent-balancer status --json --cached`.",
                    "2. Pick with `agent-balancer pick --json --caller launcher --model <model>`.",
                    "3. Launch `claude` with the recipe in the answer.",
                    "### Step 1: read state", "### Step 2: pick", "### Step 3: launch",
                    "### The whole path in Python",
                ], in: section) == nil)
        for phrase in [
            "It never ranks accounts itself: the tool decides, and one pick is for one launch.",
            "one pick is for one launch",
            "Do not decide a launch from this read: only `pick` applies the checks that gate one.",
            "Read the exit code before anything else: 0 is a recipe (none with `--dry-run`, so launch nothing then), 2 means nothing fits and you do not launch, and 1 is an error with no pick.",
            "Pick again after an exit 1 only when standard error starts with `Error: pick busy:`, by the rule in [Read the exit code](#read-the-exit-code).",
            "Before you start a worker with `claude --bg` or `claude -p`, see that its account trusts the folder: [A worker in a folder its account does not trust](#a-worker-in-a-folder-its-account-does-not-trust).",
            // The sample starts `claude -p`, which never asks for trust.
            "It reads state, picks, picks again for up to 5 minutes while the pick is busy, and launches only when a pick exits 0. It does not check trust: before its `claude -p` starts in a project folder, add the step that [A worker in a folder its account does not trust](#a-worker-in-a-folder-its-account-does-not-trust) shows.",
            "`agent-balancer run <label>` is the other way to start Claude Code, and it is for a person in their own terminal.",
            "It takes the label you give it and does not pick",
            "it prints the line to type in your own terminal and exits 1",
            "`agent-balancer run --print-command <label>` prints that line and starts nothing.",
        ] {
            #expect(flat.contains(phrase), "\(phrase)")
        }

        let code = try #require(section.firstMatch(of: /```python\n([\s\S]*?)\n```/)).output.1
        let sketch = String(code)
        #expect(
            ReadmeTests.outOfOrder(
                [
                    "[\"agent-balancer\", \"status\", \"--json\", \"--cached\"]",
                    "[\"agent-balancer\", \"pick\", \"--json\", \"--caller\", \"launcher\"",
                    "done.stderr.startswith(\"Error: pick busy:\")", "time.sleep(10)",
                    "if done.returncode not in (0, 2):", "answer = json.loads(done.stdout)",
                    "if done.returncode == 2:", "env.update(answer[\"env\"])",
                    "subprocess.run([\"claude\"",
                ], in: sketch) == nil)
        // The status run's exit code is read before its output is parsed.
        #expect(
            ReadmeTests.outOfOrder(
                ["\"status\", \"--json\"", "if read.returncode != 0:", "json.loads(read.stdout)"],
                in: sketch) == nil)
        #expect(
            flat.contains(
                "Exit 0 prints the document; any other exit is an error on standard error with nothing to parse"
            ))
        // Only the keys of a pick answer are read from it, and only before a launch that exited 0.
        let keys = sketch.matches(of: /answer\["([A-Za-z]+)"\]/).map { String($0.output.1) }
        #expect(Set(keys) == ["reason", "unsetEnv", "env", "args"])
        let written = try Self.answerKeys()
        for key in keys { #expect(written.contains(key), "\(key)") }
    }

    /// How the page's whole-path example ended, and the picks, launches and waits it made.
    struct WholePathRun {
        var status: Int32
        var stderr: String
        var picks: [String]
        var launches: [String]
        var waits: [String]
    }

    /// Runs the whole-path example with a fake `agent-balancer` whose pick is busy `busy` times
    /// and then ends with `exit`. The example's `time` is a clock that moves only while it sleeps.
    static func runWholePath(
        busy: Int, exit: Int32 = 0, error: String = "", user: String? = nil
    ) throws -> WholePathRun {
        let doc = try ReadmeTests.read(page)
        let example = try #require(pythonExamples(doc).first { $0.contains("\"pick\"") })
        let fake = try Support.makeTempDir()
        defer { try? FileManager.default.removeItem(at: fake) }
        let answer = """
            {"env": {"AB_ENV": "lab"}, "args": ["--settings", "/x.json"],
             "unsetEnv": ["AB_GONE"], "reason": "All full."}
            """
        let scripts = [
            "agent-balancer": """
            #!/bin/sh
            if [ "$1" = status ]; then echo '{"accounts":[]}'; exit 0; fi
            printf '%s\\n' "$*" >> "$FAKE/picks.log"
            if [ "$(wc -l < "$FAKE/picks.log")" -le \(busy) ]; then
              echo 'Error: \(Messages.pickBusy)' >&2
              exit 1
            fi
            echo '\(answer)'
            echo '\(error)' >&2
            exit \(exit)
            """,
            "claude": """
            #!/bin/sh
            printf '%s\\n' "$* env=$AB_ENV gone=$AB_GONE kept=$\(ProtectedEnv.checkpointVariable) user=$USER" >> "$FAKE/launches.log"
            """,
        ]
        for (name, script) in scripts {
            let url = fake.appendingPathComponent(name)
            try script.write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o755], ofItemAtPath: url.path)
        }
        // `subprocess` is loaded first, so only the example gets this clock.
        let clock = """
            import os, subprocess, sys, types
            clock = types.ModuleType("time")
            clock.now = 0
            def sleep(seconds):
                clock.now += seconds
                with open(os.environ["FAKE"] + "/waits.log", "a") as log:
                    print(seconds, file=log)
            clock.sleep = sleep
            clock.monotonic = lambda: clock.now
            sys.modules["time"] = clock

            """
        var env = [
            "PATH": "\(fake.path):/usr/bin:/bin", "HOME": fake.path, "FAKE": fake.path,
            "AB_GONE": "yes", ProtectedEnv.checkpointVariable: "true",
        ]
        env["USER"] = user
        let out = try Support.run(
            URL(fileURLWithPath: "/usr/bin/python3"), ["-c", clock + example], env: env)
        func lines(_ name: String) -> [String] {
            let log = fake.appendingPathComponent(name)
            return ((try? String(contentsOf: log, encoding: .utf8)) ?? "")
                .split(separator: "\n").map(String.init)
        }
        return WholePathRun(
            status: out.status, stderr: String(decoding: out.stderr, as: UTF8.self),
            picks: lines("picks.log"), launches: lines("launches.log"), waits: lines("waits.log"))
    }

    static let wholePathPick = "pick --json --caller launcher --model opus"

    /// The example picks again with the same arguments, 10 seconds after each busy answer, and
    /// launches once with the recipe of the pick that exits 0. The launch keeps the editor's file
    /// checkpoint switch and has a `USER`, the environment's own when it holds one.
    @Test func theWholePathWaitsOutABusyPickAndLaunchesOnce() throws {
        for (busy, user) in [(0, nil), (2, "someone")] {
            let run = try Self.runWholePath(busy: busy, user: user)
            #expect(run.status == 0, "\(run.stderr)")
            #expect(run.picks == Array(repeating: Self.wholePathPick, count: busy + 1))
            #expect(run.waits == Array(repeating: "10", count: busy))
            #expect(
                run.launches == [
                    "-p --model opus --settings /x.json Summarize the open issues env=lab gone= kept=true user=\(user ?? NSUserName())"
                ])
        }
    }

    /// Five minutes after the first busy answer the example stops with the busy text, and any
    /// other answer that gives no account stops it at once. Neither starts anything.
    @Test func theWholePathStopsAfterFiveBusyMinutesAndAtAnyOtherAnswer() throws {
        let stuck = try Self.runWholePath(busy: 1000)
        #expect(stuck.status == 1)
        #expect(stuck.stderr == "Error: \(Messages.pickBusy)\n")
        #expect(stuck.waits == Array(repeating: "10", count: 30))
        #expect(stuck.picks.count == 31)
        #expect(stuck.launches.isEmpty)

        let refused = try Self.runWholePath(busy: 0, exit: 1, error: "Error: Setup has not run.")
        #expect(refused.status == 1)
        #expect(refused.stderr == "Error: Setup has not run.\n")
        let full = try Self.runWholePath(busy: 1, exit: 2)
        #expect(full.status == 1)
        #expect(full.stderr == "No account has room: All full.\n")
        #expect(refused.picks.count == 1 && full.picks.count == 2)
        #expect(refused.waits.isEmpty && full.waits == ["10"])
        #expect(refused.launches.isEmpty && full.launches.isEmpty)
    }

    /// Each field the section lists is one of the contract's, with its type and meaning.
    @Test func theStartToFinishFieldsAreTheContracts() throws {
        let section = try ReadmeTests.section("Start to finish", of: ReadmeTests.read(Self.page))
        let contract = Self.fieldRows(try ReadmeTests.read("docs/CONTRACT.md"))
        let rows = Self.fieldRows(section)
        let status = [
            "accounts[].windows", "accounts[].windows[].name", "accounts[].windows[].usedPercent",
            "accounts[].windows[].resetsAt", "accounts[].signIn", "accounts[].signIn.level",
            "accounts[].signIn.command", "settings.showFable", "settings.limitedAtPercent",
        ]
        let pick = ["label", "reason", "env", "args", "unsetEnv"]
        #expect(Set(rows.keys) == Set(status + pick))
        #expect(Set(status).isSubset(of: try StatusContractDocTests.tablePaths()))
        for (field, row) in rows {
            let theirs = try #require(contract[field], "\(field)")
            #expect(row.type == theirs.type, "\(field)")
            // Each sentence of the page's note is the contract's own words for that row.
            for sentence in row.notes.split(separator: ". ") {
                let said = sentence.hasSuffix(".") ? String(sentence.dropLast()) : String(sentence)
                #expect(theirs.notes.contains(said), "\(field): \(said)")
            }
        }
    }

    /// Each command line the section shows is a command the help lists, with listed flags.
    @Test func theStartToFinishExamplesAreCommandsTheToolHas() throws {
        let section = try ReadmeTests.section("Start to finish", of: ReadmeTests.read(Self.page))
        var lines: [[String]] = []
        for block in section.matches(of: /```\n([\s\S]*?)\n```/) {
            for line in block.output.1.split(separator: "\n") {
                lines.append(line.split(separator: " ").map(String.init))
            }
        }
        #expect(
            lines.map { $0.prefix(3).joined(separator: " ") } == [
                "agent-balancer status --json", "agent-balancer pick --json",
            ])
        let subcommands = try Self.subcommands()
        for words in lines {
            #expect(words[0] == "agent-balancer" && subcommands.contains(words[1]))
            let help = try Self.help([words[1]])
            for flag in words.filter({ $0.hasPrefix("--") }) {
                #expect(Self.lists(help, flag), "\(words[1]) \(flag)")
            }
        }
        // run takes one label and no pick, as its help says.
        let run = try Self.help(["run"])
        #expect(run.contains("agent-balancer run [--print-command] <label> -- [<arguments> ...]"))
        #expect(Self.lists(run, "--print-command"))
    }

    /// The Python examples on the page: the fenced blocks that start with an import.
    static func pythonExamples(_ doc: String) -> [String] {
        var blocks: [String] = []
        var current: [String]?
        for line in doc.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("```python") {
                current = []
            } else if line.hasPrefix("```"), let done = current {
                blocks.append(done.joined(separator: "\n"))
                current = nil
            } else if current != nil {
                current?.append(String(line))
            }
        }
        return blocks
    }

    /// An example that gives a command a timeout handles the expired one with a plain line, so
    /// a state read is skipped and a pick stops.
    @Test func everyExampleThatPassesATimeoutHandlesItsExpiry() throws {
        let examples = Self.pythonExamples(try ReadmeTests.read(Self.page))
        #expect(examples.count >= 2)
        var runs = 0
        for example in examples {
            let timeouts = example.matches(of: /timeout=/).count
            runs += timeouts
            let handled = example.matches(of: /except subprocess\.TimeoutExpired:/).count
            #expect(handled == timeouts, "\(timeouts) timeouts, \(handled) handled")
        }
        #expect(runs >= 3)
        let doc = try ReadmeTests.read(Self.page)
        #expect(doc.contains("No state report: the read timed out."))
        #expect(doc.contains("The pick timed out. Nothing was launched."))
    }

    /// The type of a window percent allows null, so the page gives it as number or null, says an
    /// account with no reading has an empty list, and no example compares it without a null test.
    @Test func theExamplesAndTableTreatUsedPercentAsNullable() throws {
        let doc = try ReadmeTests.read(Self.page)
        #expect(
            doc.contains(
                "| `accounts[].windows[].usedPercent` | number or null |"))
        #expect(!doc.contains("| `accounts[].windows[].usedPercent` | number |"))
        for example in Self.pythonExamples(doc) {
            for line in example.split(separator: "\n") where line.contains(#"["usedPercent"] >="#) {
                #expect(line.contains(#"["usedPercent"] is not None"#), "\(line)")
            }
        }
        let contract = try ReadmeTests.read("docs/CONTRACT.md")
        #expect(contract.contains("| `accounts[].windows[].usedPercent` | number or null |"))
        #expect(contract.contains("| `accounts[].windows[].readAt` | string or null |"))
        for text in [ReadmeTests.flat(contract), ReadmeTests.flat(doc)] {
            #expect(text.contains("The type allows null, so handle it"))
            #expect(!text.contains("null when the window has no reading"))
        }
        #expect(
            ReadmeTests.flat(doc).contains("an account with no reading has an empty `windows` list")
        )
    }

    /// The busy exit of `status` is on both pages, and the dry-run nulls are in both tables.
    @Test func bothPagesSayWhatStatusAndADryRunDo() throws {
        let line = "status busy: another command is updating the status. Try again."
        let contract = ReadmeTests.flat(try ReadmeTests.read("docs/CONTRACT.md"))
        let page = ReadmeTests.flat(try ReadmeTests.read(Self.page))
        #expect(contract.contains(line))
        #expect(page.contains(line))
        #expect(contract.contains("wait a little and read again"))
        #expect(page.contains("wait a little and read again"))
        for text in [contract, page] {
            #expect(text.contains("possibly empty; null with `--dry-run`. Exit 2: null"))
            #expect(text.contains("a path; null with `--dry-run`. Exit 2: null"))
        }
        let exitZero = "| 0 | A recipe, or none with `--dry-run` |"
        let unset =
            "A list under `--caller launcher`; null otherwise, at exit 2 and with `--dry-run` |"
        for text in [contract, page] {
            #expect(text.contains(exitZero))
            #expect(text.contains(unset))
            #expect(!text.contains("A list under `--caller launcher`, null otherwise"))
        }
        #expect(page.contains("recipe (none with `--dry-run`, so launch nothing then)"))
        #expect(contract.contains("`reserve.daysLeft`"))
        #expect(contract.contains("negative when that time has passed"))
        #expect(contract.contains("0 for a reading stamped in the future"))
    }

}
