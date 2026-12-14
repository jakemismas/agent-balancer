import Foundation
import Testing

@testable import Core

/// Every engine source the table lists has a documentation URL, a recorded fixture and a version
/// window that holds the fixture's captured version. An engine whose read source is not built yet
/// is `pending` and needs only its documentation URL. An engine whose reader is built on its
/// vendor's documentation alone is `docDerived`: its fixture says so in its name, and it has no
/// tested window, so nothing it reads is picked. The change that records a reply from a real
/// account moves it to `fixtures` with its window.
enum SourceRegistry {
    /// The recorded fixture of each engine's source, under `Tests/Fixtures`. The captured version is
    /// the one in the fixture's file name, as in `signin_json_2_1_341.json`.
    static let fixtures: [String: String] = [
        Engine.claude: "auth/signin_json_2_1_341.json",
        Engine.codex: "codex/rate_limits_reply_0_177_4.json",
    ]

    /// Engines whose source arrives with its own change.
    static let pending: Set<String> = []

    /// Engines read in a shape derived from their vendor's documentation, by the fixture of that
    /// shape. No reply from a real account is recorded for them yet.
    static let docDerived: [String: String] = [
        Engine.antigravity: "antigravity/usage_reply_doc_derived.json"
    ]

    /// The mark a doc-derived fixture's name carries, so it is never taken for a recording.
    static let docDerivedMark = "doc_derived"

    /// The version in `fixture`'s file name: three numbers joined by underscores before the
    /// extension.
    static func capturedVersion(of fixture: String) -> VendorVersion? {
        let name = (fixture as NSString).lastPathComponent
        guard
            let range = name.range(of: #"[0-9]+_[0-9]+_[0-9]+"#, options: .regularExpression)
        else { return nil }
        return VendorVersion(String(name[range]).replacingOccurrences(of: "_", with: "."))
    }

    /// What is wrong with the registry of `specs`, one line each, naming the engine and never a
    /// fixture's content.
    static func problems(
        specs: [EngineSpec], fixtures: [String: String], pending: Set<String>,
        docDerived: [String: String] = [:], fixtureExists: (String) -> Bool
    ) -> [String] {
        var found: [String] = []
        for spec in specs {
            let engine = spec.engine
            let doc = spec.sourceDoc
            let hasHost = doc.split(separator: "/").first.map { $0.contains(".") } ?? false
            if doc.isEmpty || doc.contains(":") || !doc.contains("/") || !hasHost {
                found.append("\(engine): no documentation URL")
            }
            if pending.contains(engine) {
                if spec.testedVersions != nil {
                    found.append("\(engine): has a window but is still listed as pending")
                }
                continue
            }
            if let derived = docDerived[engine] {
                // No version is tested against a shape no real reply has shown.
                if spec.testedVersions != nil {
                    found.append("\(engine): has a window but reads a doc-derived shape")
                }
                let name = (derived as NSString).lastPathComponent
                if !fixtureExists(derived) || !name.contains(docDerivedMark) {
                    found.append("\(engine): no doc-derived fixture")
                }
                continue
            }
            guard let window = spec.testedVersions else {
                found.append("\(engine): no version window")
                continue
            }
            guard let fixture = fixtures[engine], fixtureExists(fixture) else {
                found.append("\(engine): no recorded fixture")
                continue
            }
            guard let captured = capturedVersion(of: fixture) else {
                found.append("\(engine): the fixture names no captured version")
                continue
            }
            if !window.contains(captured) {
                found.append("\(engine): the fixture's version is outside the window")
            }
        }
        return found
    }
}

/// The engine providers in `Sources/`, found as text, so the pending set cannot outlive the
/// reader that ends it.
enum ProviderScan {
    static let sources = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Sources")

    /// The names of the types that conform to `Provider`, in any file of `files`.
    static func conformers(in files: [String]) -> Set<String> {
        let pattern = #"(?:struct|class|enum|actor)\s+(\w+)\s*:[^{]*\bProvider\b"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        var found: Set<String> = []
        for text in files {
            let range = NSRange(text.startIndex..., in: text)
            for match in regex.matches(in: text, range: range) {
                if let name = Range(match.range(at: 1), in: text) {
                    found.insert(String(text[name]))
                }
            }
        }
        return found
    }

    static func sourceTexts() -> [String] {
        var out: [String] = []
        let walker = FileManager.default.enumerator(
            at: sources, includingPropertiesForKeys: nil)
        while let url = walker?.nextObject() as? URL {
            guard url.pathExtension == "swift",
                let text = try? String(contentsOf: url, encoding: .utf8)
            else { continue }
            out.append(text)
        }
        return out
    }

    /// The type a provider of `engine` is named: `ClaudeProvider`, `CodexProvider`.
    static func providerName(_ engine: String) -> String { engine.capitalized + "Provider" }

    /// What is wrong with `pending` given the providers found: an engine with a provider that is
    /// still pending, a provider for no engine of the table, and an engine with neither a
    /// provider nor a pending entry.
    static func problems(pending: Set<String>, conformers: Set<String>) -> [String] {
        var found: [String] = []
        let known = Set(Engine.all.map(providerName))
        for name in conformers.subtracting(known).sorted() {
            found.append("\(name): a provider for no engine of the table")
        }
        for engine in Engine.all {
            let has = conformers.contains(providerName(engine))
            if has && pending.contains(engine) {
                found.append("\(engine): has a provider but is still listed as pending")
            }
            if !has && !pending.contains(engine) {
                found.append("\(engine): no provider and not pending")
            }
        }
        return found
    }
}

@Suite struct EngineSourceRegistryTests {
    static let fixtureRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures")

    static func exists(_ fixture: String) -> Bool {
        FileManager.default.fileExists(
            atPath: fixtureRoot.appendingPathComponent(fixture).path)
    }

    static func window(_ low: String, _ high: String) -> ClosedRange<VendorVersion>? {
        guard let a = VendorVersion(low), let b = VendorVersion(high) else { return nil }
        return a...b
    }

    static func spec(
        doc: String = "example.com/docs/cli",
        window: ClosedRange<VendorVersion>? = window(
            "2.1.0", "2.1.999")
    ) -> EngineSpec {
        EngineSpec(
            engine: "claude", program: .claude, homeVariable: nil, kinds: [],
            readPolicy: .personOnly, testedVersions: window, sourceDoc: doc)
    }

    static func problems(_ spec: EngineSpec, fixtures: [String: String]? = nil) -> [String] {
        SourceRegistry.problems(
            specs: [spec], fixtures: fixtures ?? SourceRegistry.fixtures, pending: [],
            fixtureExists: exists)
    }

    @Test func everySourceTheTableListsIsRegistered() {
        let found = SourceRegistry.problems(
            specs: EngineTable.specs, fixtures: SourceRegistry.fixtures,
            pending: SourceRegistry.pending, docDerived: SourceRegistry.docDerived,
            fixtureExists: Self.exists)
        #expect(found.isEmpty, "\(found)")
    }

    @Test func theRegistryNamesEveryEngineOfTheTableOnceAsRecordedDocDerivedOrPending() {
        let recorded = Set(SourceRegistry.fixtures.keys)
        let derived = Set(SourceRegistry.docDerived.keys)
        #expect(recorded.isDisjoint(with: SourceRegistry.pending))
        #expect(recorded.isDisjoint(with: derived))
        #expect(derived.isDisjoint(with: SourceRegistry.pending))
        #expect(recorded.union(SourceRegistry.pending).union(derived) == Set(Engine.all))
    }

    @Test func theClaudeWindowHoldsTheCapturedVersionOfItsRecordedFixture() throws {
        let window = try #require(EngineTable.spec(for: Engine.claude)?.testedVersions)
        let fixture = try #require(SourceRegistry.fixtures[Engine.claude])
        #expect(Self.exists(fixture))
        let captured = try #require(SourceRegistry.capturedVersion(of: fixture))
        #expect(captured == VendorVersion("2.1.341"))
        #expect(window.contains(captured))
    }

    @Test func aPendingOrDocDerivedEngineHasNoWindowYet() {
        for engine in SourceRegistry.pending.union(SourceRegistry.docDerived.keys) {
            #expect(EngineTable.spec(for: engine)?.testedVersions == nil, "\(engine)")
        }
    }

    @Test func everySourceDocumentIsAHostAndAPathWithNoScheme() {
        for spec in EngineTable.specs {
            let host = spec.sourceDoc.split(separator: "/").first.map(String.init) ?? ""
            #expect(host.contains(".") && spec.sourceDoc.contains("/"), "\(spec.engine)")
            #expect(!spec.sourceDoc.contains(":"), "\(spec.engine)")
        }
    }

    @Test func anEngineStaysPendingOnlyWhileNoProviderOfItsNameExists() {
        let found = ProviderScan.problems(
            pending: SourceRegistry.pending,
            conformers: ProviderScan.conformers(
                in: ProviderScan.sourceTexts()))
        #expect(found.isEmpty, "\(found)")
        #expect(ProviderScan.conformers(in: ProviderScan.sourceTexts()).contains("ClaudeProvider"))
    }

    /// Doc-derived means the reader refuses: the reader the tool makes holds the table's window,
    /// none, and with it a read starts nothing, here against a fake in a temporary home.
    @Test func aDocDerivedEngineIsOneTheReaderRefuses() throws {
        #expect(Set(SourceRegistry.docDerived.keys) == [Engine.antigravity])
        let home = try TestHome()
        _ = try FakeEngineTests.fake(.agy, in: home.home)
        try home.fake("agy-version.txt", "agy 1.5.22\n")
        try home.fake("agy-exit", "0")
        let context = home.context(ambient: [:])
        var config = Config(accounts: [AntigravityReaderTests.account()])
        config.antigravity.enabled = true
        try ConfigStore(context: context).save(config)
        let made = try AntigravityReader(context: context, config: config)
        #expect(made.window == nil)
        let reader = try AntigravityReader(
            context: context, config: config, store: nil,
            candidates: [home.home.appendingPathComponent(".local/bin/agy")], window: made.window)
        let results = reader.refresh(accounts: config.accounts)
        #expect(results.map(\.status) == [.unavailable(.noTestedVersion, note: nil)])
        #expect(home.fakeLines("agy-args.log").isEmpty)
    }

    @Test func antigravityIsTheOneEngineReadInADocDerivedShape() throws {
        // No engine waits for its reader. Antigravity reads a shape derived from Google's
        // documentation until a reply from a real account is recorded, which moves it to the
        // recorded fixtures with a window.
        #expect(SourceRegistry.pending.isEmpty)
        #expect(Set(SourceRegistry.docDerived.keys) == [Engine.antigravity])
        let fixture = try #require(SourceRegistry.docDerived[Engine.antigravity])
        #expect(Self.exists(fixture))
        // Its name names no captured version, since nothing was captured.
        #expect(SourceRegistry.capturedVersion(of: fixture) == nil)
    }

    @Test func theCodexWindowHoldsTheCapturedVersionOfItsRecordedFixture() throws {
        let window = try #require(EngineTable.spec(for: Engine.codex)?.testedVersions)
        let fixture = try #require(SourceRegistry.fixtures[Engine.codex])
        #expect(Self.exists(fixture))
        let captured = try #require(SourceRegistry.capturedVersion(of: fixture))
        #expect(captured == VendorVersion("0.177.4"))
        #expect(window.contains(captured))
        // The window is the minor line of the recorded release and no wider.
        #expect(!window.contains(try #require(VendorVersion("0.176.999"))))
        #expect(!window.contains(try #require(VendorVersion("0.178.0"))))
        let sources = EngineTable.spec(for: Engine.codex)?.sourceDoc ?? ""
        #expect(sources == "github.com/openai/codex/blob/main/codex-rs/app-server/README.md")
    }

    @Test func aProviderPlantedForAPendingEngineFailsTheCheck() {
        let planted = "public struct AntigravityProvider: Provider {\n}\n"
        let names = ProviderScan.conformers(in: [planted, "struct ClaudeProvider: Provider {}"])
        #expect(names == ["AntigravityProvider", "ClaudeProvider"])
        let found = ProviderScan.problems(
            pending: [Engine.antigravity, Engine.codex], conformers: names)
        #expect(found == ["antigravity: has a provider but is still listed as pending"])
        let stray = ProviderScan.problems(
            pending: [Engine.antigravity, Engine.codex],
            conformers: ["ClaudeProvider", "GrokProvider"])
        #expect(stray == ["GrokProvider: a provider for no engine of the table"])
        let lost = ProviderScan.problems(pending: [Engine.codex], conformers: ["ClaudeProvider"])
        #expect(lost == ["antigravity: no provider and not pending"])
    }

    // One planted violation per rule.

    @Test func aSourceWithoutADocumentationURLFails() {
        for doc in ["", "code", "https://example.com/x", "nodot/path", "example.com"] {
            let found = Self.problems(Self.spec(doc: doc))
            #expect(found == ["claude: no documentation URL"], "\(doc): \(found)")
        }
    }

    @Test func aSourceWithoutAFixtureFails() {
        #expect(Self.problems(Self.spec(), fixtures: [:]) == ["claude: no recorded fixture"])
        let missing = ["claude": "auth/not_recorded_2_1_341.json"]
        #expect(
            Self.problems(Self.spec(), fixtures: missing) == ["claude: no recorded fixture"])
    }

    @Test func aSourceWithoutAVersionWindowFails() {
        #expect(Self.problems(Self.spec(window: nil)) == ["claude: no version window"])
    }

    @Test func aFixtureOutsideTheWindowFails() {
        let found = Self.problems(Self.spec(window: Self.window("2.2.0", "2.2.9")))
        #expect(found == ["claude: the fixture's version is outside the window"])
        let edge = Self.problems(Self.spec(window: Self.window("2.1.342", "2.1.999")))
        #expect(edge == ["claude: the fixture's version is outside the window"])
        #expect(Self.problems(Self.spec(window: Self.window("2.1.341", "2.1.341"))).isEmpty)
    }

    @Test func aFixtureNamingNoVersionFails() {
        let found = Self.problems(Self.spec(), fixtures: ["claude": "auth/logged_in.json"])
        #expect(found == ["claude: the fixture names no captured version"])
    }

    @Test func aDocDerivedEngineWithAWindowOrWithoutItsFixtureFails() {
        let derived = ["claude": "antigravity/usage_reply_doc_derived.json"]
        func problems(_ spec: EngineSpec, _ list: [String: String]) -> [String] {
            SourceRegistry.problems(
                specs: [spec], fixtures: [:], pending: [], docDerived: list,
                fixtureExists: Self.exists)
        }
        #expect(problems(Self.spec(window: nil), derived).isEmpty)
        #expect(
            problems(Self.spec(), derived) == ["claude: has a window but reads a doc-derived shape"]
        )
        // A recording's name is never taken for a doc-derived fixture, and a missing file fails.
        let recording = ["claude": "codex/rate_limits_reply_0_177_4.json"]
        #expect(problems(Self.spec(window: nil), recording) == ["claude: no doc-derived fixture"])
        let missing = ["claude": "antigravity/missing_doc_derived.json"]
        #expect(problems(Self.spec(window: nil), missing) == ["claude: no doc-derived fixture"])
    }

    @Test func aPendingEngineThatGainedAWindowMustLeaveThePendingList() {
        let found = SourceRegistry.problems(
            specs: [Self.spec()], fixtures: [:], pending: ["claude"], fixtureExists: Self.exists)
        #expect(found == ["claude: has a window but is still listed as pending"])
    }
}
