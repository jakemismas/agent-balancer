import Foundation
import Testing

@testable import Core

/// The MCP `status` tool's answer leaves out each account's email and plan name and the names of
/// running sessions, which `status --json --cached` keeps: an MCP answer goes into the client's
/// model context, and so to that client's vendor. Every account and session here is made up, and
/// no test runs a real vendor program.
@Suite struct MCPStatusFieldsTests {
    static let emails = ["person-a@example.com", "person-b@example.com"]
    static let plans = ["max_20x", "madeup_codex_plan"]
    static let sessionName = "made-up roadmap draft"
    static var leftOut: [String] { emails + plans + [sessionName] }

    /// A home with a login and a token account, each with an email, a sign-in check that placed
    /// the login account's plan, fresh readings, a Codex account with a plan, and one named
    /// session running in the default folder.
    static func world() throws -> CLIHome {
        let cli = try CLIHome()
        try cli.installVendorFakes()
        try cli.fake(
            "auth.json",
            "{\"loggedIn\":true,\"email\":\"\(emails[0])\",\"planTier\":\"\(plans[0])\","
                + "\"subscriptionType\":\"max\",\"loginExpiresAt\":\"2099-01-01T00:00:00Z\"}")
        try cli.fake("auth.exit", "0")
        try cli.fakeProbe("ok.jsonl")
        let context = ToolContext(home: cli.home, ambient: [:])
        var config = Config(accounts: [
            Account(
                label: "work", kind: Kind.login, role: Role.pool, email: emails[0],
                expectedPlanTier: plans[0]),
            Account(label: "spare", kind: Kind.token, role: Role.pool, email: emails[1]),
        ])
        config.fable.probe = false
        try ConfigStore(context: context).save(config)
        try HookRecord(context: context).record(.empty)
        try MCPWorld.tokenFile(cli, "spare")
        #expect(try cli.run(["refresh"], env: MCPWorld.zone).status == 0)
        // A use with a decimal, so the answer must print a number as the command does.
        try MCPWorld.reading(cli, "spare", weekly: 41.3, resetDays: 2)
        var saved = try ConfigStore(context: context).loadRequired()
        var codex = Account(
            label: "cx", kind: Kind.login, role: Role.pool, expectedPlanTier: plans[1])
        codex.engine = Engine.codex
        saved.accounts.append(codex)
        try ConfigStore(context: context).save(saved)
        let pid = Int(getpid())
        let record = try JSONSerialization.data(withJSONObject: [
            "pid": pid, "sessionId": "madeup-session-0001", "kind": "interactive",
            "name": sessionName,
        ])
        let file = cli.home.appendingPathComponent(".claude/sessions/\(pid).json")
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        try record.write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        return cli
    }

    static func object(_ text: String) throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
    }

    static func same(_ a: Any?, _ b: Any?) -> Bool {
        guard let a, let b else { return a == nil && b == nil }
        return (a as AnyObject).isEqual(b)
    }

    /// The rows of `document`: `accounts`, or the accounts of one engine.
    static func rows(_ document: [String: Any], engine: String? = nil) -> [[String: Any]] {
        guard let engine else { return document["accounts"] as? [[String: Any]] ?? [] }
        let entry = (document["engines"] as? [String: Any])?[engine] as? [String: Any]
        return entry?["accounts"] as? [[String: Any]] ?? []
    }

    /// What differs between `mcp` and the CLI's `cli` beyond the keys the tool leaves out: a key
    /// missing or added, or a value changed.
    static func differences(_ mcp: [String: Any], _ cli: [String: Any]) -> [String] {
        var out: [String] = []
        if Set(mcp.keys) != Set(cli.keys) { out.append("top keys \(mcp.keys.sorted())") }
        for key in cli.keys.sorted() where !["accounts", "engines"].contains(key) {
            if !same(mcp[key], cli[key]) { out.append(key) }
        }
        let accounts = (rows(mcp), rows(cli))
        if accounts.0.count != accounts.1.count { out.append("account count") }
        for (row, full) in zip(accounts.0, accounts.1) {
            let label = full["label"] as? String ?? "?"
            if Set(row.keys) != Set(full.keys).subtracting(["email", "planTier"]) {
                out.append("\(label) keys")
            }
            for key in row.keys.sorted() where key != "inUse" {
                if !same(row[key], full[key]) { out.append("\(label).\(key)") }
            }
            let inUse = row["inUse"] as? [String: Any] ?? [:]
            let fullInUse = full["inUse"] as? [String: Any] ?? [:]
            if !same(inUse["count"], fullInUse["count"]) { out.append("\(label).inUse.count") }
            let sessions = inUse["sessions"] as? [[String: Any]] ?? []
            let fullSessions = fullInUse["sessions"] as? [[String: Any]] ?? []
            let idOnly: [Set<String>] = fullSessions.map { _ in ["id"] }
            if sessions.map({ Set($0.keys) }) != idOnly {
                out.append("\(label).inUse.sessions keys")
            }
            let ids = (
                sessions.compactMap { $0["id"] as? String },
                fullSessions.compactMap { $0["id"] as? String }
            )
            if ids.0 != ids.1 { out.append("\(label).inUse.sessions ids") }
        }
        for engine in (cli["engines"] as? [String: Any])?.keys.sorted() ?? [] {
            let pair = (rows(mcp, engine: engine), rows(cli, engine: engine))
            if pair.0.count != pair.1.count { out.append("\(engine) count") }
            for (row, full) in zip(pair.0, pair.1) {
                if Set(row.keys) != Set(full.keys).subtracting(["plan"]) {
                    out.append("\(engine) keys")
                }
                for key in row.keys.sorted() where !same(row[key], full[key]) {
                    out.append("\(engine).\(key)")
                }
            }
        }
        return out
    }

    // MARK: The answer

    /// The CLI prints every email, plan and session name of the made-up home; the tool's answer
    /// holds none of them, parses, and keeps every other field in the command's own text: labels,
    /// usage, sign-in state and the next launch. The two reads must fall between two CLI reads
    /// that agree, so a value that moves with the clock held still.
    @Test func theStatusToolLeavesOutEmailsPlansAndSessionNamesAndKeepsTheRest() throws {
        let cli = try Self.world()
        defer { cli.cleanup() }
        var matched = false
        for _ in 0..<20 {
            let before = try cli.run(["status", "--json", "--cached"], env: MCPWorld.zone)
            let server = try MCPWorld.serve(cli, [MCPWire.call(1, "status")])
            let after = try cli.run(["status", "--json", "--cached"], env: MCPWorld.zone)
            #expect(before.status == 0 && server.status == 0 && server.stderr.isEmpty)
            guard before.stdout == after.stdout else { continue }
            let printed = String(decoding: before.stdout, as: UTF8.self)
            // Planted check: the CLI's own document holds every value the tool leaves out.
            for value in Self.leftOut {
                #expect(printed.contains(value), "the fixture lacks \(value)")
            }
            let reply = MCPWire.reply(server, 1)
            #expect(MCPWire.isError(reply) == false)
            let text = try #require(MCPWire.text(reply))
            for value in Self.leftOut {
                #expect(!text.contains(value), "the answer holds \(value)")
            }
            #expect(!text.contains("@"))
            let decimals = { (text: String) in
                Set(text.matches(of: /[0-9]+\.[0-9]+/).map { String($0.output) })
            }
            #expect(decimals(printed).contains("41.3"))
            #expect(decimals(text) == decimals(printed), "\(decimals(text))")
            // Each line of the answer, but for a comma the left-out key took, is the command's.
            let lines = { (text: String) in
                Set(
                    text.split(separator: "\n").map {
                        String($0.hasSuffix(",") ? $0.dropLast() : $0)
                    })
            }
            #expect(lines(text).isSubset(of: lines(printed)))
            let answer = try Self.object(text)
            let full = try Self.object(printed)
            #expect(Self.differences(answer, full).isEmpty, "\(Self.differences(answer, full))")
            let rows = Self.rows(answer)
            #expect(rows.compactMap { $0["label"] as? String } == ["work", "spare"])
            let work = try #require(rows.first)
            let weekly = work["weekly"] as? [String: Any]
            #expect(weekly?["usedPercent"] is NSNumber)
            #expect((work["signIn"] as? [String: Any])?["level"] is String)
            #expect((work["inUse"] as? [String: Any])?["count"] as? Int == 1)
            let next = (answer["next"] as? [String: Any])?["all"] as? [String: Any]
            #expect(next?["label"] is String)
            #expect(Self.rows(answer, engine: Engine.codex).first?["label"] as? String == "cx")
            matched = true
            break
        }
        #expect(matched, "no two status reads agreed in 20 tries")
    }

    /// A document of another shape is refused rather than sent with a field left in.
    @Test func aDocumentOfAnotherShapeIsRefused() throws {
        let shapes = [
            "[]",
            "{\"next\":{}}",
            "{\"accounts\":[{\"label\":\"a\",\"email\":\"person-a@example.com\"}]}",
            "{\"accounts\":[{\"label\":\"a\",\"inUse\":{\"count\":0}}]}",
            "{\"accounts\":[],\"engines\":[]}",
            "{\"accounts\":[],\"engines\":{\"codex\":{\"rows\":[]}}}",
        ]
        for shape in shapes {
            #expect(throws: ToolError.self, "\(shape)") {
                try StatusBuilder.mcpText(of: shape)
            }
        }
        let fits = "{\"accounts\":[{\"inUse\":{\"sessions\":[]},\"label\":\"a\"}]}"
        #expect(try Self.object(StatusBuilder.mcpText(of: fits))["accounts"] is [Any])
    }

    // MARK: The texts

    /// The tool's description and each page that describes the MCP server say what the answer
    /// leaves out and why, and none says it is the command's bytes.
    @Test func theToolAndThePagesSayWhatTheAnswerLeavesOutAndWhy() throws {
        let description = try #require(MCPTool.status.definition["description"] as? String)
        #expect(description.contains("without any account's email or plan name"))
        #expect(description.contains("names of running sessions"))
        #expect(!description.contains("same bytes"))
        var pages = try MCPDocTests.sections.map {
            ($0.0, ReadmeTests.flat(try MCPDocTests.section($0.0, $0.1)))
        }
        pages.append(("docs/ARCHITECTURE.md", ReadmeTests.flat(try Self.architectureItem())))
        for (page, text) in pages {
            #expect(text.contains("model context"), "\(page)")
            #expect(text.contains("email"), "\(page)")
            #expect(text.contains("session"), "\(page)")
            #expect(!text.contains("the same bytes"), "\(page)")
            #expect(!text.contains("the bytes of `status"), "\(page)")
        }
    }

    /// Item 14 of the contract list in docs/ARCHITECTURE.md: the MCP server.
    static func architectureItem() throws -> String {
        let doc = try ReadmeTests.read("docs/ARCHITECTURE.md")
        let start = try #require(doc.range(of: "14. **The MCP server:**"))
        let rest = doc[start.lowerBound...]
        let end = rest.range(of: "\n\n")?.lowerBound ?? rest.endIndex
        return String(rest[..<end])
    }
}
