import Foundation

/// The engines the tool knows, as plain strings, as `Kind` is. Nothing here comes from config or
/// a vendor file.
public enum Engine {
    public static let claude = "claude"
    public static let codex = "codex"
    public static let antigravity = "antigravity"
    public static let all = [claude, codex, antigravity]

    /// The engine of a stored value: an absent one is `claude`, so a file written before engines
    /// existed reads as it always did.
    public static func resolved(_ stored: String?) -> String { stored ?? claude }
}

/// The programs the tool may start, one case each.
public enum Program: String, CaseIterable, Sendable {
    case claude, codex, agy

    /// The only places the program is looked for, in order: the install script's folder and the
    /// Homebrew cask's. A copy from npm, a loose download or a custom install folder lies
    /// elsewhere and is not found.
    public func searchPaths(home: URL) -> [URL] {
        [
            home.appendingPathComponent(".local/bin/\(rawValue)"),
            URL(fileURLWithPath: "/opt/homebrew/bin/\(rawValue)"),
            URL(fileURLWithPath: "/usr/local/bin/\(rawValue)"),
        ]
    }
}

/// How often an engine's usage may be read.
public enum ReadPolicy: Equatable, Sendable {
    /// A background read is allowed once the reading is `minAgeMinutes` old.
    case background(minAgeMinutes: Int)
    /// Only a person's Refresh reads it.
    case personOnly
}

/// A program version such as 2.1.341, compared part by part.
public struct VendorVersion: Comparable, Equatable, Sendable {
    public let parts: [Int]

    public init(_ parts: [Int]) { self.parts = parts }

    /// Nil unless `text` is one to four numbers joined by dots.
    public init?(_ text: String) {
        let pieces = text.split(separator: ".", omittingEmptySubsequences: false)
        let numbers = pieces.compactMap { Int($0) }
        guard (1...4).contains(pieces.count), numbers.count == pieces.count,
            numbers.allSatisfy({ $0 >= 0 })
        else { return nil }
        self.parts = numbers
    }

    public static func < (a: VendorVersion, b: VendorVersion) -> Bool {
        let n = max(a.parts.count, b.parts.count)
        for i in 0..<n {
            let x = i < a.parts.count ? a.parts[i] : 0
            let y = i < b.parts.count ? b.parts[i] : 0
            if x != y { return x < y }
        }
        return false
    }

    public static func == (a: VendorVersion, b: VendorVersion) -> Bool { !(a < b) && !(b < a) }
}

/// Everything fixed about one engine.
public struct EngineSpec: Sendable {
    public let engine: String
    public let program: Program
    /// The variable that points the program at an account's folder; nil when it has none.
    public let homeVariable: String?
    /// The account kinds the engine supports.
    public let kinds: [String]
    public let readPolicy: ReadPolicy
    /// The program versions the reader was tested with; nil until the engine's read source is
    /// built and its window is recorded.
    public let testedVersions: ClosedRange<VendorVersion>?
    /// The vendor page the reader relies on, written without a scheme.
    public let sourceDoc: String
    /// The literal a typed line starts with in front of the program; empty when the engine has none.
    public let launchPrefix: String
    /// The literal argument string a typed line carries after the program.
    public let launchArgs: String

    public init(
        engine: String, program: Program, homeVariable: String?, kinds: [String],
        readPolicy: ReadPolicy, testedVersions: ClosedRange<VendorVersion>?, sourceDoc: String,
        launchPrefix: String = "", launchArgs: String = ""
    ) {
        self.engine = engine
        self.program = program
        self.homeVariable = homeVariable
        self.kinds = kinds
        self.readPolicy = readPolicy
        self.testedVersions = testedVersions
        self.sourceDoc = sourceDoc
        self.launchPrefix = launchPrefix
        self.launchArgs = launchArgs
    }

    /// The oldest a stored reading of this engine may be for a pick to use it, in minutes. A
    /// pick of an engine other than Claude starts no program, so a reading waits for the next
    /// background read (`minAgeMinutes`) and then for `readingMaxMinutes` more, so it does not turn
    /// stale while that read runs. An engine that is read only on a person's Refresh keeps
    /// `readingMaxMinutes`. The menu and `status` judge a row of another engine by this age too.
    public func pickAgeMinutes(readingMaxMinutes: Int) -> Int {
        switch readPolicy {
        case .background(let minAgeMinutes):
            let (sum, overflow) = minAgeMinutes.addingReportingOverflow(readingMaxMinutes)
            return overflow ? Int.max : sum
        case .personOnly: return readingMaxMinutes
        }
    }
}

/// The engine table: constants only. Every argument list a program is started with is here, and
/// no argument comes from config, a vendor file or vendor output.
public enum EngineTable {
    /// `claude`: its usage probe is built by `ProbeForm`, which stays as it is.
    public enum ClaudeCommands {
        public static let version = ["--version"]
        public static let authStatusJSON = ["auth", "status", "--json"]
        public static let authStatusText = ["auth", "status", "--text"]
        public static let authLogin = ["auth", "login"]
        public static let setupToken = ["setup-token"]
        /// Reports whether Claude Code has a saved trust record for the folder it starts in.
        public static let trustReport = [
            "--setting-sources", "user", "workspace-trust", "--json", "--trust-only",
        ]
        /// The headless start that records a folder's trust, kept in `TrustForm` with its request.
        public static let trustExchange = TrustForm.arguments
    }

    public enum CodexCommands {
        public static let version = ["--version"]
        public static let appServer = ["app-server"]
        public static let login = ["login"]
        public static let logout = ["logout"]
    }

    public enum AgyCommands {
        public static let version = ["--version"]
        public static let usage = ["usage", "--json"]
    }

    /// Each program's named argument lists. A launch takes no table arguments.
    public static func commands(of program: Program) -> [String: [String]] {
        switch program {
        case .claude:
            return [
                "version": ClaudeCommands.version,
                "authStatusJSON": ClaudeCommands.authStatusJSON,
                "authStatusText": ClaudeCommands.authStatusText,
                "authLogin": ClaudeCommands.authLogin,
                "setupToken": ClaudeCommands.setupToken,
                "trustReport": ClaudeCommands.trustReport,
                "trustExchange": ClaudeCommands.trustExchange,
            ]
        case .codex:
            return [
                "version": CodexCommands.version,
                "appServer": CodexCommands.appServer,
                "login": CodexCommands.login,
                "logout": CodexCommands.logout,
            ]
        case .agy:
            return ["version": AgyCommands.version, "usage": AgyCommands.usage]
        }
    }

    /// The tested version window of `claude`.
    static let claudeTested: ClosedRange<VendorVersion>? = {
        guard let low = VendorVersion("2.1.0"), let high = VendorVersion("2.1.999") else {
            return nil
        }
        return low...high
    }()

    /// The part of that window whose versions have the trust report and the trust exchange. Claude
    /// Code does not document either, so an older version is never asked.
    static let claudeTrustTested: ClosedRange<VendorVersion>? = {
        guard let low = VendorVersion("2.1.353"), let all = claudeTested else { return nil }
        return low...all.upperBound
    }()

    /// The tested version window of `codex`: the minor line of the release whose app-server schema
    /// the fixtures under `Tests/Fixtures/codex` record (0.177.4).
    static let codexTested: ClosedRange<VendorVersion>? = {
        guard let low = VendorVersion("0.177.0"), let high = VendorVersion("0.177.999") else {
            return nil
        }
        return low...high
    }()

    /// The table entry of `claude`.
    public static let claude = EngineSpec(
        engine: Engine.claude, program: .claude, homeVariable: "CLAUDE_CONFIG_DIR",
        kinds: Kind.all, readPolicy: .background(minAgeMinutes: 60),
        testedVersions: claudeTested, sourceDoc: "code.claude.com/docs/en/cli-reference")

    /// The table entry of `codex`: read through its app server.
    public static let codex = EngineSpec(
        engine: Engine.codex, program: .codex, homeVariable: "CODEX_HOME",
        kinds: [Kind.login, Kind.folder], readPolicy: .background(minAgeMinutes: 60),
        testedVersions: codexTested,
        sourceDoc: "github.com/openai/codex/blob/main/codex-rs/app-server/README.md")

    /// The table entry of `agy`: read only on a person's Refresh, in the vendor's default profile,
    /// since no variable that moves it is documented. No version is tested until a capture from a
    /// real account is recorded, so no reading of it is picked before then.
    public static let antigravity = EngineSpec(
        engine: Engine.antigravity, program: .agy, homeVariable: nil, kinds: [Kind.login],
        readPolicy: .personOnly, testedVersions: nil,
        sourceDoc: "antigravity.google/docs/cli/commands/usage")

    public static let specs: [EngineSpec] = [claude, codex, antigravity]

    /// The table entry of `engine`, or nil for a name the table does not list.
    public static func spec(for engine: String) -> EngineSpec? {
        specs.first { $0.engine == engine }
    }
}
