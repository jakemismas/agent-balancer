import Core
import Foundation
import Testing

/// The README, the guide, the contract and the orchestrator page say which engines the tool reads
/// and through which documented source, that it is for your own accounts with no pooling and no
/// rollover, that Grok is not supported yet and why, that Antigravity is not verified with a real
/// account yet, is off unless you turn it on and waits for a tested agy version before your click
/// reads it, and that the handoff
/// template is docs only; and the tool keeps to what they say.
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

    /// The Swift files under `root`/Sources whose text names a handoff or baton file, any case.
    static func handoffWriters(under root: URL) throws -> [String] {
        let sources = root.appendingPathComponent("Sources")
        guard
            let walker = FileManager.default.enumerator(
                at: sources, includingPropertiesForKeys: nil)
        else { return [] }
        var found: [String] = []
        for case let file as URL in walker where file.pathExtension == "swift" {
            let text = try String(contentsOf: file, encoding: .utf8).lowercased()
            if text.contains("handoff") || text.contains("baton") {
                found.append(file.lastPathComponent)
            }
        }
        return found.sorted()
    }

    @Test func noSourceFileNamesAHandoffFile() throws {
        #expect(try Self.handoffWriters(under: Support.root) == [])
    }

    @Test func theHandoffScanFindsAPlantedWriter() throws {
        let root = try Support.makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("Sources/Core")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "let name = \"HANDOFF.md\"\n".write(
            to: folder.appendingPathComponent("Notes.swift"), atomically: true, encoding: .utf8)
        try "let name = \"plain\"\n".write(
            to: folder.appendingPathComponent("Plain.swift"), atomically: true, encoding: .utf8)
        #expect(try Self.handoffWriters(under: root) == ["Notes.swift"])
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
