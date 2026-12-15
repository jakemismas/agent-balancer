import Core
import Foundation
import Testing

/// The README, the guide, the contract and the orchestrator page say which engines the tool reads
/// and through which documented source, that it is for your own accounts with no pooling and no
/// rollover, that Grok is not supported yet and why, that Antigravity is not verified with a real
/// account yet, is off unless you turn it on and waits for a tested agy version before your click
/// reads it, that the handoff template is docs only and that a resume on another account is
/// untested; and the tool keeps to what they say.
@Suite struct VendorDocsTests {
    static let readme = "README.md"
    static let guide = "docs/GUIDE.md"
    static let contract = "docs/CONTRACT.md"
    static let orchestrators = "docs/ORCHESTRATORS.md"
    static let grok =
        "Grok: not supported yet, because xAI documents no machine-readable quota command."
    static let antigravity =
        "Antigravity: not verified with a real account yet, off unless you turn it on, and waits "
        + "for a tested agy version."
    /// What the pages without the README's word cap add: the click reads it only after that.
    static let antigravityClick = "Once one is recorded, it is read only on your click."

    /// Each engine with a reader, and the source the README names for it.
    static let readmeSources = [
        Engine.claude: "a one-turn probe for Claude Code",
        Engine.codex: "codex app-server rate limits for Codex (being tested)",
    ]

    /// The headings of the handoff template, in order.
    static let handoffHeadings = [
        "1. Intent and goal:", "2. State of play:", "3. Learnings and landmines:", "4. Pointers:",
        "5. Next steps:", "6. Open questions:",
    ]

    static func flat(_ page: String) throws -> String {
        ReadmeTests.flat(try ReadmeTests.read(page))
    }

    static func howItWorks() throws -> String {
        ReadmeTests.flat(try ReadmeTests.section("How it works", of: ReadmeTests.read(readme)))
    }

    // MARK: The README

    @Test func theReadmeSaysYourOwnAccountsOnlyWithNoPoolingAndNoRollover() throws {
        let text = try Self.howItWorks()
        for phrase in [
            "It is for your own accounts only", "with no pooling of usage and no rollover",
            "a running task stays on its account",
        ] {
            #expect(text.contains(phrase), "\(phrase)")
        }
    }

    /// An engine has a reader once its table entry has a tested version window.
    @Test func theReadmeNamesEachEngineThatHasAReaderWithItsSource() throws {
        let readers = Set(EngineTable.specs.filter { $0.testedVersions != nil }.map(\.engine))
        #expect(readers == Set(Self.readmeSources.keys))
        let text = try Self.howItWorks()
        #expect(text.contains("reads usage only from each tool's documented source:"))
        for (engine, source) in Self.readmeSources {
            #expect(text.contains(source), "\(engine)")
        }
    }

    @Test func theReadmeSaysGrokIsNotSupportedAndAntigravityIsNotVerifiedAndOff() throws {
        let text = try Self.howItWorks()
        #expect(text.contains(Self.grok))
        #expect(text.contains(Self.antigravity))
        // Grok has no table entry, Antigravity no tested window, and Antigravity is off by default
        // and read only on a person's click.
        #expect(EngineTable.spec(for: "grok") == nil)
        #expect(EngineTable.spec(for: Engine.antigravity)?.testedVersions == nil)
        #expect(EngineTable.spec(for: Engine.antigravity)?.readPolicy == .personOnly)
        #expect(Config().antigravity.enabled == false)
    }

    // MARK: The other pages

    @Test func theGuideTheContractAndTheOrchestratorPageSayTheSame() throws {
        let points: [(String, [String])] = [
            (
                Self.guide,
                [
                    "agent-balancer is for your own accounts only.",
                    "never pools usage across accounts and never rolls a task over to another account",
                    "It reads each tool's usage only through the source that tool documents:",
                    "Claude Code: a one-turn probe",
                    "Codex, which is being tested: the rate limits that codex app-server reports.",
                    "It never opens, reads or copies a vendor's sign-in, and never asks Codex to refresh one.",
                ]
            ),
            (
                Self.contract,
                [
                    "and Codex is being tested.",
                    "the one-turn probe for `claude`, and the rate limits that `codex app-server` reports (`account/rateLimits/read`) for `codex`.",
                    "`add` refuses Grok, and Antigravity while it is off",
                    "The accounts are the person's own:",
                    "never pools usage across accounts, and the tool never moves a running task to another account.",
                ]
            ),
            (
                Self.orchestrators,
                [
                    "The accounts are the person's own.",
                    "never pools usage across accounts, and the tool never moves a running task to another account",
                    "the probe for `claude`, and the rate limits that `codex app-server` reports for `codex`, which is being tested.",
                ]
            ),
        ]
        for (page, phrases) in points {
            let text = try Self.flat(page)
            for phrase in phrases + [Self.grok, Self.antigravity, Self.antigravityClick] {
                #expect(text.contains(phrase), "\(page): \(phrase)")
            }
        }
    }

    /// Until the live Codex read is recorded as passed, no paragraph of a public doc that names
    /// Codex says "supported", except inside "not supported yet", in any letter case.
    @Test func noPublicDocCallsCodexSupported() throws {
        let pages = [
            Self.readme, Self.guide, Self.contract, Self.orchestrators, "llms.txt",
            "skill/agent-balancer/SKILL.md",
        ]
        for page in pages {
            for paragraph in try ReadmeTests.read(page).components(separatedBy: "\n\n") {
                #expect(!Self.callsCodexSupported(paragraph), "\(page): \(paragraph)")
            }
        }
    }

    static func callsCodexSupported(_ paragraph: String) -> Bool {
        let text = ReadmeTests.flat(paragraph).lowercased()
        guard text.contains("codex") else { return false }
        return text.replacing("not supported yet", with: "").contains("supported")
    }

    /// Until a reply from a real account is recorded, no sentence of a public doc that names
    /// Antigravity, and no sentence right after one, calls it supported or verified, except
    /// inside "not supported yet" or "not verified with a real account yet", in any letter case.
    @Test func noPublicDocCallsAntigravitySupportedOrVerified() throws {
        let pages = [
            Self.readme, Self.guide, Self.contract, Self.orchestrators, "docs/ARCHITECTURE.md",
            "llms.txt", "skill/agent-balancer/SKILL.md",
        ]
        var named = 0
        for page in pages {
            let text = try ReadmeTests.read(page)
            named += Self.sentences(text).filter { $0.contains("antigravity") }.count
            #expect(!Self.callsAntigravityVerified(text), "\(page)")
        }
        #expect(named >= 10)
    }

    /// The sentences of `text`, flattened and in lower case.
    static func sentences(_ text: String) -> [String] {
        ReadmeTests.flat(text).lowercased().components(separatedBy: ". ")
    }

    static func callsAntigravityVerified(_ text: String) -> Bool {
        let all = sentences(text)
        for (index, sentence) in all.enumerated() where sentence.contains("antigravity") {
            for near in all[index..<min(all.count, index + 2)] {
                let kept = near.replacing("not supported yet", with: "")
                    .replacing("not verified with a real account yet", with: "")
                if kept.contains("supported") || kept.contains("verified") { return true }
            }
        }
        return false
    }

    @Test func theAntigravityCheckCatchesASupportedOrVerifiedClaim() {
        #expect(Self.callsAntigravityVerified("Antigravity is supported."))
        #expect(Self.callsAntigravityVerified("Antigravity: verified with a real account."))
        #expect(
            Self.callsAntigravityVerified(
                "Antigravity: not verified with a real account yet.\nIt is Verified now."))
        #expect(!Self.callsAntigravityVerified(Self.antigravity))
        #expect(!Self.callsAntigravityVerified("Codex is verified and supported."))
    }

    @Test func theCodexSupportedCheckCatchesALaterSentenceAndACapital() {
        #expect(Self.callsCodexSupported("Codex is being tested. It is supported."))
        #expect(Self.callsCodexSupported("Codex is being tested.\nSupported by the tool."))
        #expect(!Self.callsCodexSupported("Codex is being tested. Grok: not supported yet."))
    }

    /// llms.txt reads each engine through its documented source and calls Codex a test.
    @Test func llmsTxtSaysTheSameAboutSourcesAndCodex() throws {
        let text = try Self.flat("llms.txt")
        for phrase in [
            "read each account's usage through its tool's documented source.",
            "Codex is being tested.",
        ] {
            #expect(text.contains(phrase), "llms.txt: \(phrase)")
        }
    }

    // MARK: The handoff template

    @Test func theHandoffTemplateIsOptionalAndDocsOnly() throws {
        let section = ReadmeTests.flat(
            try ReadmeTests.section("Hand work to a new session", of: ReadmeTests.read(Self.guide)))
        #expect(section.contains("This handoff template is optional and docs only"))
        #expect(section.contains("agent-balancer never writes a handoff file."))
        let miss = ReadmeTests.outOfOrder(Self.handoffHeadings, in: section)
        #expect(miss == nil, "\(miss ?? "")")
    }

    /// The resume result, in order, in the one paragraph of the handoff section that starts with
    /// its first phrase: the tool never moves a running task, a resume on another account is
    /// untested, and a login account and token accounts share one folder.
    static let resumeResult = [
        "agent-balancer never moves a running task to another account.",
        "Resuming a Claude Code session on another of your accounts is untested:",
        "it was checked against Claude Code's documentation only, not run with real accounts.",
        "A login account and token accounts share the default folder and its session history.",
    ]

    /// What keeps `section` from stating the resume result, or nil: exactly one paragraph starts
    /// with the result's first phrase and holds every phrase in order. Another paragraph may speak
    /// of resuming.
    static func resumeResultMiss(in section: String) -> String? {
        let found = section.components(separatedBy: "\n\n").map(ReadmeTests.flat).filter {
            $0.hasPrefix(resumeResult[0])
        }
        guard found.count == 1 else { return "\(found.count) paragraphs start with the result" }
        return ReadmeTests.outOfOrder(resumeResult, in: found[0])
    }

    @Test func theHandoffSectionStatesTheResumeResultInOneParagraph() throws {
        let section = try ReadmeTests.section(
            "Hand work to a new session", of: ReadmeTests.read(Self.guide))
        let miss = Self.resumeResultMiss(in: section)
        #expect(miss == nil, "\(miss ?? "")")
    }

    /// A later paragraph that speaks of resuming passes; the result split in two, given twice or
    /// saying tested fails.
    @Test func theResumePinReadsOnlyTheResultParagraph() {
        let result = Self.resumeResult.joined(separator: "\n")
        let later = "A session that stops at a limit can resume on the same account."
        #expect(Self.resumeResultMiss(in: "\n\(result)\n\n\(later)\n") == nil)
        let split =
            Self.resumeResult[0] + "\n\n" + Self.resumeResult.dropFirst().joined(separator: "\n")
        #expect(Self.resumeResultMiss(in: "\n\(split)\n") != nil)
        #expect(Self.resumeResultMiss(in: "\n\(result)\n\n\(result)\n") != nil)
        #expect(Self.resumeResultMiss(in: result.replacing("untested", with: "tested")) != nil)
    }

    /// Each file under `root`/Sources, as its path from `root` and its text. Bytes that are not
    /// UTF-8 read as replacement characters, so the scans skip no file.
    static func sourceTexts(under root: URL) throws -> [(path: String, text: String)] {
        let sources = root.appendingPathComponent("Sources")
        guard let walker = FileManager.default.enumerator(atPath: sources.path) else { return [] }
        var texts: [(path: String, text: String)] = []
        while let relative = walker.nextObject() as? String {
            let file = sources.appendingPathComponent(relative)
            var folder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: file.path, isDirectory: &folder),
                !folder.boolValue
            else { continue }
            let data = try Data(contentsOf: file)
            texts.append(("Sources/" + relative, String(decoding: data, as: UTF8.self)))
        }
        return texts
    }

    /// Writes each `(path, text)` under `root`, making its folders.
    static func plant(_ files: [(String, String)], under root: URL) throws {
        for (path, text) in files {
            let file = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: file, atomically: true, encoding: .utf8)
        }
    }

    /// The name shapes of a handoff file, matched in any case: `HANDOFF.md`, `hand-off.md`,
    /// `Hand_Off.txt`, a baton file, `HANDOVER.md` and `hand-over.md` each hold one. Only a name
    /// written whole counts, so one joined from parts at run time is out of the scan's reach; a
    /// writer of the template is still caught by its headings.
    static let handoffNames = ["handoff", "hand-off", "hand_off", "baton", "handover", "hand-over"]

    /// The template's heading names: `handoffHeadings` without number and colon, lowercased.
    static let handoffHeadingNames = handoffHeadings.map {
        String($0.drop { $0 != " " }.dropFirst().dropLast()).lowercased()
    }

    /// A file names a handoff file when its path or text holds a name shape, and writes the
    /// template when they hold two or more of its heading names in template form. One alone, or a
    /// name inside a sentence, is ordinary prose.
    static func namesAHandoff(path: String, text: String) -> Bool {
        let subject = (path + "\n" + text).lowercased()
        if handoffNames.contains(where: { subject.contains($0) }) { return true }
        return handoffHeadingNames.filter { inTemplateForm($0, in: subject) }.count >= 2
    }

    /// Whether `heading` stands in `text` as a heading: before a colon, after `## `, or at the
    /// start of a line or string literal, past indentation and list marks such as `1. ` or `- `.
    /// A line starts after a line break or a `\n` escape, and a string literal after its quote.
    /// Each walk back over marks stops at the first other character, so a check is linear.
    static func inTemplateForm(_ heading: String, in text: String) -> Bool {
        text.ranges(of: heading).contains { found in
            let before = text[..<found.lowerBound]
            if text[found.upperBound...].hasPrefix(":") || before.hasSuffix("## ") { return true }
            let lead = before.reversed().drop { " \t-*.0123456789".contains($0) }
            guard let mark = lead.first else { return true }
            return mark.isNewline || mark == "\"" || (mark == "n" && lead.dropFirst().first == "\\")
        }
    }

    /// The files among `texts` that name a handoff file or write the template.
    static func handoffWriters(in texts: [(path: String, text: String)]) -> [String] {
        texts.filter { namesAHandoff(path: $0.path, text: $0.text) }.map(\.path).sorted()
    }

    /// This tree's files under Sources, once the walk is seen to read a Swift file of each target,
    /// so a scan of an empty or moved tree cannot pass unseen.
    static func treeTexts() throws -> [(path: String, text: String)] {
        let texts = try sourceTexts(under: Support.root)
        for target in ["Sources/Core/", "Sources/AgentBalancerBar/", "Sources/agent-balancer/"] {
            #expect(
                texts.contains { $0.path.hasPrefix(target) && $0.path.hasSuffix(".swift") },
                "\(target)")
        }
        return texts
    }

    @Test func noSourceFileNamesAHandoffFile() throws {
        let texts = try Self.treeTexts()
        #expect(Self.handoffWriters(in: texts) == [])
    }

    @Test func theHandoffHeadingNamesAreTheTemplatesHeadings() {
        #expect(
            Self.handoffHeadingNames == [
                "intent and goal", "state of play", "learnings and landmines", "pointers",
                "next steps", "open questions",
            ])
    }

    /// One planted file per rule: each name shape, a name in the path alone, the template in a
    /// file that is not Swift, and the heading count at its edge (one passes, two fail).
    @Test func theHandoffScanFindsEachPlantedWriter() throws {
        let root = try Support.makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        try Self.plant(
            [
                ("Sources/Core/Notes.swift", "let name = \"HANDOFF.md\"\n"),
                ("Sources/Core/Dash.swift", "let name = \"Hand-Off.md\"\n"),
                ("Sources/Core/Under.swift", "let name = \"hand_off.txt\"\n"),
                ("Sources/Core/Relay.swift", "let name = \"BATON.md\"\n"),
                ("Sources/Core/HandoffWriter.swift", "let name = \"notes.md\"\n"),
                ("Sources/Core/Resources/next.md", "## State of play\n\n## Next steps\n"),
                (
                    "Sources/Core/Two.swift",
                    "let a = \"Learnings and landmines\", b = \"Open questions\"\n"
                ),
                ("Sources/Core/One.swift", "// Pointers stay valid for the whole call.\n"),
                ("Sources/Core/Plain.swift", "let name = \"plain\"\n"),
            ], under: root)
        let texts = try Self.sourceTexts(under: root)
        #expect(
            Self.handoffWriters(in: texts) == [
                "Sources/Core/Dash.swift", "Sources/Core/HandoffWriter.swift",
                "Sources/Core/Notes.swift", "Sources/Core/Relay.swift",
                "Sources/Core/Resources/next.md", "Sources/Core/Two.swift",
                "Sources/Core/Under.swift",
            ])
    }

    /// Each handover name fails, and two heading names fail in each template form: at a line
    /// start past list marks, after a `\n` escape, and before colons. Two inside a sentence pass.
    @Test func theHandoffScanReadsHeadingsOnlyInTemplateForm() throws {
        let root = try Support.makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        try Self.plant(
            [
                ("Sources/Core/Over.swift", "let name = \"HANDOVER.md\"\n"),
                ("Sources/Core/OverDash.swift", "let name = \"Hand-Over.md\"\n"),
                ("Sources/Core/plant-name.json", "{\"file\": \"HANDOFF.md\"}\n"),
                ("Sources/Core/plant-notes.txt", "1. Intent and goal: x\n5. Next steps: y\n"),
                ("Sources/Core/Resources/notes.txt", "1. Intent and goal\n  - Next steps\n"),
                (
                    "Sources/Core/Escape.swift",
                    "let text = \"\\(a)\\nState of play\\nOpen questions\"\n"
                ),
                (
                    "Sources/Core/Colon.swift",
                    "let text = \"\\(a) Intent and goal: \\(b) Next steps: \\(c)\"\n"
                ),
                (
                    "Sources/Core/Sentence.swift",
                    "// Next steps and open questions go to the person, never to a file.\n"
                ),
            ], under: root)
        let texts = try Self.sourceTexts(under: root)
        #expect(
            Self.handoffWriters(in: texts) == [
                "Sources/Core/Colon.swift", "Sources/Core/Escape.swift", "Sources/Core/Over.swift",
                "Sources/Core/OverDash.swift", "Sources/Core/Resources/notes.txt",
                "Sources/Core/plant-name.json", "Sources/Core/plant-notes.txt",
            ])
    }

    // MARK: No resume

    /// The options that resume or continue a session: Claude Code's `--resume` and `--continue`,
    /// their short forms `-r` and `-c`, `--fork-session`, `--from-pr` and `--allow-account-switch`,
    /// and `resume` as a subcommand. `run` already refuses `--teleport`, so it is not listed.
    static let resumeOptions = [
        "--resume", "-r", "--continue", "-c", "--fork-session", "--from-pr",
        "--allow-account-switch", "resume",
    ]

    /// The text the resume scan reads: without the list `run` refuses, since a refused option is
    /// never passed on, and with each `-c` that a `key=value` literal follows, Codex's config
    /// override, read as no option. Each pattern starts with fixed text and stops at a line end or
    /// a bracket, so a replace is linear.
    static func passedText(_ text: String) -> String {
        text.replacing(/static let refusedOptions(: [^=\n]*)? = \[[^\[\]]*\]/, with: "")
            .replacing(/"-c"(?=,\s*"[A-Za-z][A-Za-z0-9_.-]*=)/, with: "\"config\"")
    }

    /// The files among `texts` that hold a resume option as a whole string literal, or as one
    /// with `=` and a value, outside the refusal list and other than Codex's `-c key=value`. Only
    /// whole quoted literals count, so a flag joined from parts at run time, a multi-line literal
    /// or a property list is out of the scan's reach.
    static func resumeStarters(in texts: [(path: String, text: String)]) -> [String] {
        texts.filter { file in
            let text = passedText(file.text)
            return resumeOptions.contains {
                text.contains("\"\($0)\"") || text.contains("\"\($0)=")
            }
        }.map(\.path).sorted()
    }

    /// The tool never resumes or continues a session, so it cannot carry a running task to
    /// another account.
    @Test func noSourceFileNamesAResumeOption() throws {
        let texts = try Self.treeTexts()
        #expect(Self.resumeStarters(in: texts) == [])
    }

    /// One planted file per option and one with a value; a longer key and the word in plain code
    /// pass.
    @Test func theResumeScanFindsEachPlantedOption() throws {
        let root = try Support.makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let options = [
            "--resume", "-r", "--continue", "-c", "--fork-session", "--from-pr",
            "--allow-account-switch", "resume",
        ]
        var planted = options.enumerated().map { index, option in
            ("Sources/Core/Start\(index).swift", "let arguments = [\"\(option)\", \"x\"]\n")
        }
        planted.append(("Sources/Core/Value.swift", "let arguments = [\"--resume=x\"]\n"))
        try Self.plant(
            planted + [
                ("Sources/Core/Key.swift", "let key = \"resumeSessionId\"\n"),
                ("Sources/Core/Word.swift", "// resume the wait when the lock frees\n"),
            ], under: root)
        let texts = try Self.sourceTexts(under: root)
        #expect(Self.resumeStarters(in: texts) == planted.map { $0.0 }.sorted())
    }

    /// A resume option in a launch, probe or recipe argument array, beside the refusal list, or in
    /// a raw, joined or JSON literal fails; the refusal list, also this tree's own with the resume
    /// options added, and Codex's `-c key=value` pass.
    @Test func theResumeScanPassesOnlyTheRefusalListAndACodexConfigPair() throws {
        let root = try Support.makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let refusal =
            "static let refusedOptions: [String] = [\n    \"--bare\", \"--resume\", \"--continue\",\n]\n"
        let service = "Sources/Core/Picker/RunService.swift"
        let refusing = try ReadmeTests.read(service).replacing(
            "\"--bare\", ", with: "\"--bare\", \"--resume\", \"--continue\", ")
        #expect(refusing.contains("\"--resume\", \"--continue\""))
        let caught = [
            (
                "Sources/Core/Launch.swift",
                "arguments: [\"--settings\", path, \"--resume\", id] + rest\n"
            ),
            (
                "Sources/Core/Probe.swift",
                "ProbeContext(extraArguments: [\"--settings\", path, \"--continue\"])\n"
            ),
            (
                "Sources/Core/Recipe.swift",
                "Recipe(program: .claude, arguments: [\"--settings\", file, \"-c\"])\n"
            ),
            ("Sources/Core/Beside.swift", refusal + "let arguments = [\"--fork-session\"]\n"),
            ("Sources/Core/Raw.swift", "let option = #\"--resume\"#\n"),
            ("Sources/Core/Joined.swift", "let option = \"--\" + \"resume\"\n"),
            ("Sources/Core/plant-args.json", "[\"--continue\"]\n"),
        ]
        try Self.plant(
            caught + [
                ("Sources/Core/Refusal.swift", refusal), (service, refusing),
                (
                    "Sources/Core/Config.swift",
                    "let arguments = [\"app-server\", \"-c\", \"key=value\"]\n"
                ),
            ], under: root)
        let texts = try Self.sourceTexts(under: root)
        #expect(Self.resumeStarters(in: texts) == caught.map { $0.0 }.sorted())
    }

    // MARK: The tool keeps to it

    /// A home with a Claude Code login account, the fake `codex` and `agy`, and Codex replies.
    func codexHome() throws -> CLIHome {
        let cli = try CLIHome()
        try cli.installVendorFakes()
        try cli.fakeFixture("logged_in")
        try cli.fakeProbe("ok.jsonl")
        try cli.fake("default.exit", "0")
        let context = ToolContext(home: cli.home, ambient: [:])
        var config = Config(accounts: [Account(label: "main", kind: Kind.login, role: Role.pool)])
        config.fable.probe = false
        try ConfigStore(context: context).save(config)
        try HookRecord(context: context).record(.empty)
        try cli.stageCodex()
        return cli
    }

    /// Grok cannot be added at all, and Antigravity, off by default, not until it is turned on.
    @Test func grokCannotBeAddedAndAntigravityNotWhileItIsOff() throws {
        let cli = try codexHome()
        defer { cli.cleanup() }
        let before = cli.read("config.json")
        let grok = try cli.run(["add", "new", "--engine", "grok"])
        #expect(grok.status == 1)
        let said = String(decoding: grok.stderr, as: UTF8.self)
        #expect(said.contains("The engine must be claude, codex or antigravity."))
        let agy = try cli.run(["add", "new", "--engine", Engine.antigravity, "--free-personal"])
        #expect(agy.status == 1)
        let off = String(decoding: agy.stderr, as: UTF8.self)
        #expect(off.contains(Messages.antigravityOff))
        #expect(off.split(separator: "\n").count == 1, "\(off)")
        #expect(cli.read("config.json") == before)
        #expect(cli.agyStarts.isEmpty)
    }

    /// No rollover: a Codex session that ends at a limit is recorded, and nothing else starts.
    @Test func aCodexRunThatEndsAtALimitStartsNoOtherAccount() throws {
        let cli = try codexHome()
        defer { cli.cleanup() }
        #expect(try cli.run(["add", "cx", "--engine", "codex"]).status == 0)
        try cli.stageCodex(allowed: "false")
        let out = try cli.run(["run", "cx"])
        #expect(out.status == 0, "\(String(decoding: out.stderr, as: UTF8.self))")
        #expect(String(decoding: out.stdout, as: UTF8.self).contains("'cx' is limited until"))
        #expect(cli.fakeRecord("codex-launches.log").split(separator: "\n").count == 1)
        // Claude Code never started and no launch file was made, so no other account took over.
        #expect(cli.fakeRecord("args.log").isEmpty)
        #expect(
            !FileManager.default.fileExists(
                atPath: cli.dataRoot.appendingPathComponent(LeakMatrix.launchFolder).path))
    }
}
