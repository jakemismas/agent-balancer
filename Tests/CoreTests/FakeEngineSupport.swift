import Foundation

@testable import Core

/// A test-only engine: an engine spec and a provider defined here, so the pick across engines is
/// proven without any real vendor program. It starts nothing and reads nothing.
struct FakeEngine: Provider {
    let spec: EngineSpec
    /// What the recipe adds, so a test can make a provider that breaks the rules of a recipe.
    var extraArguments: [String] = []
    var extraEnvironment: [String: String] = [:]

    static let window: ClosedRange<VendorVersion> = {
        let low = VendorVersion("1.0.0")!
        let high = VendorVersion("1.9.9")!
        return low...high
    }()

    static func spec(
        _ name: String, versions: ClosedRange<VendorVersion>? = FakeEngine.window,
        prefix: String = "", args: String = "--fake-args", kinds: [String] = [Kind.login]
    ) -> EngineSpec {
        EngineSpec(
            engine: name, program: .codex, homeVariable: "CODEX_HOME", kinds: kinds,
            readPolicy: .background(minAgeMinutes: 60), testedVersions: versions,
            sourceDoc: "example.com/docs", launchPrefix: prefix, launchArgs: args)
    }

    init(_ name: String, versions: ClosedRange<VendorVersion>? = FakeEngine.window) {
        spec = Self.spec(name, versions: versions)
    }

    init(spec: EngineSpec) { self.spec = spec }

    func readCommand(for account: Account) -> ChildCommand? { nil }

    func parse(_ output: RunOutput, for account: Account, now: Date) -> ReadOutcome {
        .unavailable(.personOnly)
    }

    /// The sign-in health is chosen by the source the test wrote: `app_server` is `ok`,
    /// `usage_command` is signed out, and any other source is unknown.
    func health(from outcome: ReadOutcome) -> SignInHealth {
        guard case .reading(let reading) = outcome else { return .unknown }
        switch reading.source {
        case ReadingSource.appServer: return .ok
        case ReadingSource.usageCommand: return .signedOut
        default: return .unknown
        }
    }

    func recipe(for account: Account, caller: CallerSettings?) throws -> LaunchRecipe {
        var environment = [
            spec.homeVariable ?? "CODEX_HOME": "/fake/\(spec.engine)/\(account.label)"
        ]
        for (key, value) in extraEnvironment { environment[key] = value }
        return LaunchRecipe(
            program: spec.program, arguments: extraArguments, environment: environment,
            unsetNames: [])
    }
}

/// The world a pick across engines runs in: one home, a registry with test-only engines, and
/// readings written as a reading store keeps them.
struct EngineWorld {
    let home: TestHome
    var service: PickService
    let now: Date

    static let weekFromNow: TimeInterval = 400_000

    /// A world holding `accounts` and the `engines` as the registry's test-only engines.
    init(
        accounts: [Account], engines: [FakeEngine], tasks: [String: [String]] = [:],
        claude: Bool = false, tune: (inout Config) -> Void = { _ in }
    ) throws {
        home = try TestHome()
        // The week's end falls on a whole minute, as a probe's reset times are kept.
        let whole = Int(Date().timeIntervalSince1970)
        now = Date(timeIntervalSince1970: Double(whole - (whole + 400_000) % 60))
        if claude {
            try home.installFake()
            try home.fakeFixture(auth: "logged_in")
            try home.fakeProbe("ok.jsonl", now: now)
        }
        var config = Config(accounts: accounts, tasks: tasks)
        config.fable.probe = false
        tune(&config)
        let context = home.context
        try ConfigStore(context: context).save(config)
        if claude { try HookRecord(context: context).record(.empty) }
        service = PickService(context: context)
        service.registry = EngineRegistry(
            specs: EngineTable.specs + engines.map(\.spec),
            providers: Dictionary(uniqueKeysWithValues: engines.map { ($0.spec.engine, $0) }))
    }

    var context: ToolContext { home.context }

    /// `offset` moved later, to the next whole minute of the clock, so an expiry written as
    /// `aligned(x)` and one written as `aligned(x) + 30` share a minute.
    func aligned(_ offset: TimeInterval) -> TimeInterval {
        let at = Int(now.timeIntervalSince1970 + offset)
        return offset + Double((60 - at % 60) % 60)
    }

    static func account(_ label: String, engine: String, role: String = Role.pool) -> Account {
        var account = Account(label: label, kind: Kind.login, role: role)
        account.engine = engine
        return account
    }

    /// Stores a reading for `label`. `weeklyReset` nil leaves the weekly window without one.
    func read(
        _ label: String, source: String = ReadingSource.appServer, five: Double? = 10,
        weekly: Double? = 20,
        weeklyReset: TimeInterval? = 200_000, fiveReset: TimeInterval = 10_000,
        version: String? = "1.2.0", allowed: Bool? = nil, age: TimeInterval = 0
    ) throws {
        let at = now.addingTimeInterval(-age)
        var windows: [String: WindowReading] = [:]
        if let five {
            windows[WindowName.fiveHour] = WindowReading(
                usedPercent: five, resetsAt: now.addingTimeInterval(fiveReset), readAt: at)
        }
        if let weekly {
            windows[WindowName.sevenDay] = WindowReading(
                usedPercent: weekly, resetsAt: weeklyReset.map { now.addingTimeInterval($0) },
                readAt: at)
        }
        var reading = Reading(source: source, readAt: at, windows: windows)
        reading.vendorVersion = version
        reading.allowed = allowed
        try ReadingStore(context: context).save(reading, label: label)
    }

    func leaseLabels() -> [String] {
        let url = context.dataRoot.appendingPathComponent("state/leases.json")
        guard let data = try? Data(contentsOf: url),
            let file = try? Reading.decoder().decode(LeaseFile.self, from: data)
        else { return [] }
        return file.leases.map(\.label)
    }

    func launchFileCount() -> Int {
        let root = LaunchFiles.rootURL(context: context)
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)
        else { return 0 }
        return walker.compactMap { $0 as? URL }.filter { $0.pathExtension == "json" }.count
    }

    func picksLog() -> String {
        (try? String(
            contentsOf: context.dataRoot.appendingPathComponent("state/picks.log"),
            encoding: .utf8)) ?? ""
    }
}
