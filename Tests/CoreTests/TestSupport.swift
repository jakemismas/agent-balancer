import Foundation
import Testing

@testable import Core

/// A temporary home folder with an optional fake `claude`, one per test.
final class TestHome {
    let home: URL
    let fixtures: URL

    /// The folder homes go in: `TMPDIR` when it is set, so a run can keep them, and the access
    /// lists some tests set on them, out of the system's temporary folder, which Foundation picks
    /// whatever `TMPDIR` says.
    static let temporaryFolder: URL = {
        if let set = ProcessInfo.processInfo.environment["TMPDIR"], !set.isEmpty {
            return URL(fileURLWithPath: set, isDirectory: true)
        }
        return FileManager.default.temporaryDirectory
    }()

    init() throws {
        home = Self.temporaryFolder
            .appendingPathComponent("ab-core-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        fixtures = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures")
    }

    private init(home: URL, fixtures: URL) {
        self.home = home
        self.fixtures = fixtures
    }

    /// A view of an existing folder as a home; the folder is not removed with it.
    static func wrapping(_ home: URL, fixtures: URL) -> TestHome {
        TestHome(home: home, fixtures: fixtures)
    }

    deinit { try? FileManager.default.removeItem(at: home) }

    var context: ToolContext { ToolContext(home: home, ambient: [:]) }

    func context(ambient: [String: String]) -> ToolContext {
        ToolContext(home: home, ambient: ambient)
    }

    var fakePath: URL { home.appendingPathComponent(".local/bin/claude") }

    /// Copies the fake `claude` to `.local/bin/claude`, the first entry of the runner's list.
    func installFake() throws {
        let bin = home.appendingPathComponent(".local/bin")
        try FileManager.default.createDirectory(
            at: bin, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        try? FileManager.default.removeItem(at: fakePath)
        try FileManager.default.copyItem(
            at: fixtures.appendingPathComponent("bin/claude"), to: fakePath)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755], ofItemAtPath: fakePath.path)
    }

    private var fakeDir: URL { home.appendingPathComponent(".ab-fake") }

    func fake(_ name: String, _ text: String) throws {
        try FileManager.default.createDirectory(at: fakeDir, withIntermediateDirectories: true)
        try text.write(to: fakeDir.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }

    func fakeFixture(auth fixture: String, exit: Int = 0) throws {
        let text = try String(
            contentsOf: fixtures.appendingPathComponent("auth/\(fixture).json"), encoding: .utf8)
        try fake("auth.json", text)
        try fake("auth.exit", "\(exit)")
    }

    /// Makes the fake `claude` answer a probe with a recorded stream. With a `model`, only a probe
    /// run with that model gets it.
    func fakeProbe(_ fixture: String, model: String? = nil, now: Date = Date()) throws {
        let text = try probeFixture(fixture, now: now)
        try fake(model.map { "probe-\($0).jsonl" } ?? "probe.jsonl", text)
    }

    /// A probe fixture with its reset-time placeholders filled in relative to `now`, so the
    /// reset times sit inside the window bounds whatever the clock.
    func probeFixture(_ name: String, now: Date) throws -> String {
        try String(contentsOf: fixtures.appendingPathComponent("probe/\(name)"), encoding: .utf8)
            .replacingOccurrences(
                of: "@RESET_5H@", with: "\(Int(now.timeIntervalSince1970) + 10_000)"
            )
            .replacingOccurrences(
                of: "@RESET_7D@", with: "\(Int(now.timeIntervalSince1970) + 400_000)"
            )
            .replacingOccurrences(
                of: "@RESET_31D@", with: "\(Int(now.timeIntervalSince1970) + 2_000_000)")
    }

    /// Writes a hand-made token file for `label` with `secret` as its value, at mode 0600.
    func makeTokenFile(label: String, secret: String) throws -> URL {
        try FileManager.default.createDirectory(
            at: context.dataRoot, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        let url = try TokenPaths.fileURL(context: context, label: label)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        let body = "{\"env\":{\"\(ProtectedEnv.tokenVariable)\":\"\(secret)\"}}"
        try body.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        return url
    }

    func fakeLines(_ name: String) -> [String] {
        fakeRecord(name).split(separator: "\n").map(String.init)
    }

    /// The text of every regular file under the home folder except `skipping`.
    func allText(skipping: URL? = nil) -> String {
        guard
            let walker = FileManager.default.enumerator(
                at: home, includingPropertiesForKeys: [.isRegularFileKey])
        else { return "" }
        var text = ""
        for case let url as URL in walker {
            if url.resolvingSymlinksInPath().path == skipping?.resolvingSymlinksInPath().path {
                continue
            }
            text += (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        }
        return text
    }

    func fakeRecord(_ name: String) -> String {
        (try? String(contentsOf: fakeDir.appendingPathComponent(name), encoding: .utf8)) ?? ""
    }

    var runner: ClaudeRunner { ClaudeRunner(context: context) }
}

/// True when neither Homebrew bin folder holds a `claude`, so a test that removes the fake
/// cannot reach the host's own.
enum HostClaude {
    static var absent: Bool {
        ["/opt/homebrew/bin/claude", "/usr/local/bin/claude"].allSatisfy {
            if case .missing = FileFacts.look(URL(fileURLWithPath: $0)) { return true }
            return false
        }
    }
}

enum MainActorWait {
    /// Every suite shares the main actor, which a slow runner can keep busy for many minutes.
    static let ceiling: TimeInterval = 20 * 60
}

/// The last sentence of a text for an entry the tool cannot check, as a person reads it.
enum OwnList {
    static let one =
        "If `chmod -h -N` says Permission denied, its own access list keeps you out too, and it may be a link, so no command named here clears that list."
    static let each =
        "Where `chmod -h -N` says Permission denied, that entry's own access list keeps you out too, and it may be a link, so no command named here clears that list."

    /// `text` without either sentence, whose `chmod -h -N` is no further command to run.
    static func cut(_ text: String) -> String {
        text.replacingOccurrences(of: one, with: "").replacingOccurrences(of: each, with: "")
    }
}

/// Canaries are built at runtime from split strings so no whole token or email is stored.
enum Canaries {
    static func tail(_ n: Int = 40) -> String {
        let alphabet = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        return String((0..<n).map { _ in alphabet.randomElement()! })
    }

    static func oauth() -> String { "sk-" + "ant-" + "oat01-" + tail() }
    /// The shape recorded for a real setup-token: 108 characters with upper, lower, digit and dash.
    static func oauthRealShape() -> String {
        "sk-" + "ant-" + "oat01-" + "Aa0" + tail(27) + "-" + tail(30) + "-" + tail(33)
    }
    static func apiKey() -> String { "sk-" + "ant-" + "api03-" + tail() }
    static func email() -> String { "pat." + tail(6).lowercased() + "@" + "contoso" + ".test" }
    static func orgId() -> String { UUID().uuidString.lowercased() }
    static func homePath() -> String { "/Users/" + "pat" + tail(4).lowercased() + "/work" }
}

/// A clock tests can move.
final class ClockBox: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date
    init(_ start: Date = Date()) { current = start }
    var now: Date {
        lock.lock()
        defer { lock.unlock() }
        return current
    }
    func advance(_ seconds: TimeInterval) {
        lock.lock()
        current = current.addingTimeInterval(seconds)
        lock.unlock()
    }
}

/// Counts calls from the reading cache's hook.
final class HookCalls: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String] = []
    func add(_ label: String) {
        lock.lock()
        items.append(label)
        lock.unlock()
    }
    var labels: [String] {
        lock.lock()
        defer { lock.unlock() }
        return items
    }
}

/// `LocalTime.zone` is the machine's zone unless a task binds its own, and suites run at once. A
/// suite whose expectations depend on local times takes this trait: each of its tests runs with
/// the zone bound to its task, so one suite's zone never reaches another's. Tests never assign
/// `LocalTime.zone`; a block that needs another zone binds it with `LocalTime.$taskZone.withValue`.
/// These tests still run one at a time, so a run's load stays as it was.
struct LocalZone: SuiteTrait, TestTrait, TestScoping {
    let zone: TimeZone
    var isRecursive: Bool { true }

    /// Once per test function, never for the suite, so the gate is never taken twice.
    func scopeProvider(for test: Test, testCase: Test.Case?) -> LocalZone? {
        test.isSuite || testCase != nil ? nil : self
    }

    func provideScope(
        for test: Test, testCase: Test.Case?,
        performing function: @Sendable () async throws -> Void
    ) async throws {
        await ZoneGate.shared.enter()
        do {
            try await LocalTime.$taskZone.withValue(zone) { try await function() }
        } catch {
            await ZoneGate.shared.leave()
            throw error
        }
        await ZoneGate.shared.leave()
    }
}

extension Trait where Self == LocalZone {
    static func localZone(_ identifier: String) -> LocalZone {
        LocalZone(zone: TimeZone(identifier: identifier) ?? .gmt)
    }
}

/// One holder at a time, in arrival order.
actor ZoneGate {
    static let shared = ZoneGate()
    private var held = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func enter() async {
        guard held else {
            held = true
            return
        }
        await withCheckedContinuation { waiting.append($0) }
    }

    func leave() {
        if waiting.isEmpty {
            held = false
        } else {
            waiting.removeFirst().resume()
        }
    }

    var isHeld: Bool { held }
}

@Suite(.localZone("Asia/Tokyo")) struct LocalZoneTraitTests {
    @Test func eachTestRunsHoldingTheGateWithItsZone() async {
        #expect(await ZoneGate.shared.isHeld)
        #expect(LocalTime.zone.identifier == "Asia/Tokyo")
        async let child = LocalTime.zone.identifier
        #expect(await child == "Asia/Tokyo")
    }

    /// Two zones bound at once, taking turns line by line: each task reads only its own.
    @Test func twoZonesBoundAtOnceNeverMix() async throws {
        let monday = try #require(ISO8601DateFormatter().date(from: "2026-11-16T17:00:00Z"))
        let expected = ["UTC": "Mon 5:00 PM", "America/Los_Angeles": "Mon 9:00 AM"]
        let wrong = await withTaskGroup(of: Int.self) { group in
            for (identifier, text) in expected {
                let zone = TimeZone(identifier: identifier)
                group.addTask {
                    await LocalTime.$taskZone.withValue(zone) {
                        var misses = 0
                        for _ in 0..<500 {
                            if MenuFormat.when(monday) != text { misses += 1 }
                            await Task.yield()
                        }
                        return misses
                    }
                }
            }
            return await group.reduce(0, +)
        }
        #expect(wrong == 0)
    }
}

/// The zone with nothing bound, as the shipped app reads it.
@Suite struct LocalTimeUnboundTests {
    @Test func withNoZoneBoundItIsTheSystemZone() {
        #expect(LocalTime.$taskZone.get() == nil)
        #expect(LocalTime.zone == TimeZone.current)
        #expect(LocalTime.zone.identifier == TimeZone.current.identifier)
    }
}
