import Foundation

/// The three account kinds and two roles of docs/ARCHITECTURE.md section 4A.1. Stored as plain
/// strings so a bad value gives a clear message from the validator instead of a decode failure.
public enum Kind {
    public static let login = "login"
    public static let token = "token"
    public static let folder = "folder"
    public static let all = [login, token, folder]
    /// The kinds whose sign-in `claude auth status` checks; `AccountKinds.handler` serves these.
    public static let signInChecked = [login, folder]
    /// The kinds `add` makes; a login account comes from `init`.
    public static let addable = [token, folder]
    /// The kinds with no full login, whose sessions get no connectors.
    public static let noFullLogin = [token]

    /// Whether an account of `kind` has a full login.
    public static func hasFullLogin(_ kind: String) -> Bool { !noFullLogin.contains(kind) }
}

public enum Role {
    public static let main = "main"
    public static let pool = "pool"
    public static let all = [main, pool]
}

public struct ReservePoint: Codable, Equatable, Sendable {
    public var daysLeft: Int
    public var maxUsedPercent: Int

    public init(daysLeft: Int, maxUsedPercent: Int) {
        self.daysLeft = daysLeft
        self.maxUsedPercent = maxUsedPercent
    }
}

public struct Reserve: Codable, Equatable, Sendable {
    public var points: [ReservePoint]
    public var marginPercent: Int
    public var allowAbove90: Bool?

    public init(points: [ReservePoint], marginPercent: Int, allowAbove90: Bool? = nil) {
        self.points = points
        self.marginPercent = marginPercent
        self.allowAbove90 = allowAbove90
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        points = try c.decode([ReservePoint].self, forKey: .points)
        marginPercent =
            try c.decodeIfPresent(Int.self, forKey: .marginPercent)
            ?? Reserve.standard.marginPercent
        allowAbove90 = try c.decodeIfPresent(Bool.self, forKey: .allowAbove90)
    }

    /// 5 days 50, 2 days 90, margin 5.
    public static let standard = Reserve(
        points: [
            ReservePoint(daysLeft: 5, maxUsedPercent: 50),
            ReservePoint(daysLeft: 2, maxUsedPercent: 90),
        ], marginPercent: 5)

    public var summary: String {
        let pts = points.map { "\($0.daysLeft) days \($0.maxUsedPercent)" }.joined(separator: ", ")
        return "\(pts), margin \(marginPercent)"
    }
}

/// Per-account Fable options (docs/ARCHITECTURE.md section 7.1).
public struct AccountFable: Codable, Equatable, Sendable {
    public var allowLaunches: Bool

    public init(allowLaunches: Bool = true) {
        self.allowLaunches = allowLaunches
    }
}

public struct Account: Codable, Equatable, Sendable {
    public var label: String
    public var kind: String
    public var role: String
    public var email: String?
    public var expectedPlanTier: String?
    /// A random id, no secret. A label removed and added again never mixes with the old one.
    public var accountKey: String
    public var reserve: Reserve?
    public var endsAt: String?
    public var endingSoon: Bool?
    public var fable: AccountFable?
    /// When the account's current token was saved, as an ISO 8601 time. Token accounts only. The
    /// estimate of the token's end counts from it.
    public var tokenCreatedAt: String?
    /// Usage windows, by their reading names, that the user says this plan has no limit on.
    public var noLimit: [String]?
    /// False says the person ran `no-limit none`: the plan has the 5-hour limit and the tool must
    /// not guess otherwise. Absent or true leaves the decision to the tool (`NoLimitDetection`).
    /// A separate key, because the released 1.5.0 refuses an empty `noLimit` list and keeps keys
    /// it does not know.
    public var detectNoLimit: Bool? = nil
    /// The engine of the account; absent means `claude`.
    public var engine: String? = nil
    /// True once the person confirmed at `add` that an Antigravity account is their own free
    /// personal Google account. The tool cannot check it; it only keeps what was confirmed.
    public var freePersonal: Bool? = nil
    /// The model group of an Antigravity account whose windows a pick judges; nil judges the most
    /// used group.
    public var modelGroup: String? = nil

    public var resolvedEngine: String { Engine.resolved(engine) }

    /// Whether the tool may decide from the readings that the plan has no 5-hour limit: the
    /// person set neither `no-limit five_hour` nor `no-limit none`. The list wins over the flag.
    public var toolDecidesNoLimit: Bool { noLimit == nil && detectNoLimit != false }

    /// Whether a pick may give the account a Fable launch (section 7.2 rule 4). With no `fable`
    /// key, the main account takes none and a pool account may.
    public var fableLaunchesAllowed: Bool { fable?.allowLaunches ?? (role != Role.main) }

    public init(
        label: String, kind: String, role: String, email: String? = nil,
        expectedPlanTier: String? = nil, accountKey: String = Account.makeKey(),
        reserve: Reserve? = nil, endsAt: String? = nil, endingSoon: Bool? = nil,
        fable: AccountFable? = nil, tokenCreatedAt: String? = nil, noLimit: [String]? = nil
    ) {
        self.label = label
        self.kind = kind
        self.role = role
        self.email = email
        self.expectedPlanTier = expectedPlanTier
        self.accountKey = accountKey
        self.reserve = reserve
        self.endsAt = endsAt
        self.endingSoon = endingSoon
        self.fable = fable
        self.tokenCreatedAt = tokenCreatedAt
        self.noLimit = noLimit
    }

    public static func makeKey() -> String {
        var generator = SystemRandomNumberGenerator()
        return (0..<16).map { _ in
            String(format: "%02x", UInt8.random(in: 0...255, using: &generator))
        }
        .joined()
    }
}
