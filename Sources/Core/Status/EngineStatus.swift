import Foundation

/// Why an account of another engine shows no usage, and the command that mends it.
public struct EngineUnavailable: Encodable, Equatable, Sendable {
    public var code: String
    public var command: String
}

/// One model group of an account whose engine reports its limits per group, with its windows.
public struct EngineGroupStatus: Encodable, Equatable, Sendable {
    public var name: String
    public var windows: [NamedWindowStatus]
}

/// One account of another engine in `status --json` (`engines.<engine>.accounts[]`).
public struct EngineAccountStatus: Encodable, Equatable, Sendable {
    public var label: String
    public var kind: String
    /// `ok`, `signed_out` or `unknown`.
    public var signIn: String
    public var windows: [NamedWindowStatus]
    public var allowed: Bool?
    public var plan: String?
    public var vendorVersion: String?
    public var unavailable: EngineUnavailable?
    /// For an engine that reports per model group: the group whose windows `windows` holds, nil
    /// when none can be judged, and every group of the reading. Both keys are absent otherwise.
    public var modelGroup: String? = nil
    public var modelGroups: [EngineGroupStatus]? = nil

    private enum CodingKeys: String, CodingKey {
        case label, kind, signIn, windows, allowed, plan, vendorVersion, unavailable, modelGroup,
            modelGroups
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(label, forKey: .label)
        try c.encode(kind, forKey: .kind)
        try c.encode(signIn, forKey: .signIn)
        try c.encode(windows, forKey: .windows)
        try c.encodeNullable(allowed, forKey: .allowed)
        try c.encodeNullable(plan, forKey: .plan)
        try c.encodeNullable(vendorVersion, forKey: .vendorVersion)
        try c.encodeNullable(unavailable, forKey: .unavailable)
        // Only a row of an engine that reports per model group has these, so the others keep
        // the bytes they had.
        if let modelGroups {
            try c.encodeNullable(modelGroup, forKey: .modelGroup)
            try c.encode(modelGroups, forKey: .modelGroups)
        }
    }
}

public struct EngineEntryStatus: Encodable, Equatable, Sendable {
    public var accounts: [EngineAccountStatus]
}

/// The `engines` and `tasks` keys of `status --json`. Both exist only while an engine other than
/// `claude` has an account, so a setup of Claude alone keeps the bytes it always had. While
/// Antigravity is off, its accounts and its place in each task are left out.
public enum EngineStatus {
    public static func build(
        config full: Config, readings: [String: Reading], registry: EngineRegistry
    ) -> (engines: [String: EngineEntryStatus], tasks: [String: [String]])? {
        let config = full.active
        guard config.hasOtherEngine else { return nil }
        var engines: [String: EngineEntryStatus] = [:]
        for spec in registry.specs where spec.engine != Engine.claude {
            let accounts = config.accounts.filter { $0.resolvedEngine == spec.engine }
            guard !accounts.isEmpty else { continue }
            let provider = registry.provider(for: spec.engine)
            engines[spec.engine] = EngineEntryStatus(
                accounts: accounts.map {
                    row($0, reading: readings[$0.label], spec: spec, provider: provider)
                })
        }
        return (engines, config.tasks)
    }

    /// The command that reads an account of `spec`'s engine: Antigravity only on its own refresh.
    static func refreshCommand(_ spec: EngineSpec) -> String {
        spec.readPolicy == .personOnly
            ? "agent-balancer refresh --engine \(spec.engine)" : "agent-balancer refresh"
    }

    /// The command a person runs to sign a signed-out account in: Codex's login account and
    /// Antigravity sign in with the vendor's own program in the person's terminal (`agy login`,
    /// antigravity.google/docs/cli/reference), a Codex folder account through this tool's `login`
    /// in its folder. An engine the table does not name gets `doctor`, which says what it can.
    static func signInCommand(_ account: Account, spec: EngineSpec) -> String {
        switch spec.engine {
        case Engine.codex where account.kind == Kind.folder:
            return "agent-balancer login \(Display.safe(account.label, limit: 32))"
        case Engine.codex: return "codex login"
        case Engine.antigravity: return "agy login"
        default: return "agent-balancer doctor"
        }
    }

    /// The command that judges the most used model group again, for an account whose named group
    /// its reading lacks.
    static func groupResetCommand(_ account: Account) -> String {
        "agent-balancer config set \(Display.safe(account.label, limit: 32)) model-group none"
    }

    static func row(
        _ account: Account, reading stored: Reading?, spec: EngineSpec, provider: (any Provider)?
    ) -> EngineAccountStatus {
        // An engine that reports per model group shows the windows of the group a pick judges.
        let reading = stored.map { provider?.judged($0, for: account) ?? $0 }
        // An account never read says nothing of its sign-in.
        let health =
            reading.flatMap { provider?.health(from: .reading($0)) } ?? .unknown
        let signIn: String
        switch health {
        case .ok: signIn = "ok"
        case .signedOut: signIn = "signed_out"
        case .unknown: signIn = "unknown"
        }
        var named: [String: NamedWindowStatus] = [:]
        for (name, w) in reading?.windows ?? [:] {
            named[name] = NamedWindowStatus(
                name: name, usedPercent: Reading.round1(w.usedPercent), resetsAt: w.resetsAt,
                source: reading?.source ?? "none", readAt: w.readAt)
        }
        let version = reading?.vendorVersion.flatMap { VendorVersion($0) != nil ? $0 : nil }
        var unavailable: EngineUnavailable?
        if spec.testedVersions == nil {
            // Nothing reads an engine before a version of it is tested, so its refresh would
            // refuse; `doctor` runs and says so.
            unavailable = EngineUnavailable(
                code: "no_tested_version", command: "agent-balancer doctor")
        } else if reading == nil {
            unavailable = EngineUnavailable(code: "no_reading", command: refreshCommand(spec))
        } else if health == .signedOut {
            unavailable = EngineUnavailable(
                code: "signed_out", command: signInCommand(account, spec: spec))
        } else if health == .unknown {
            unavailable = EngineUnavailable(code: "unknown", command: "agent-balancer doctor")
        } else if let window = spec.testedVersions, let version,
            let parsed = VendorVersion(version),
            !window.contains(parsed)
        {
            unavailable = EngineUnavailable(
                code: "version_untested", command: "agent-balancer doctor")
        }
        var row = EngineAccountStatus(
            label: account.label, kind: account.kind, signIn: signIn,
            windows: NamedWindowStatus.order(Array(named.keys)).compactMap { named[$0] },
            allowed: reading?.allowed,
            plan: account.expectedPlanTier.map { Display.safe($0, limit: 64) },
            vendorVersion: version, unavailable: unavailable)
        if let stored, let groups = stored.groups {
            row.modelGroup = AntigravityProvider.judgedGroup(stored, named: account.modelGroup)
            // A named group the reading lacks judges none, so the account cannot be picked.
            if row.modelGroup == nil, row.unavailable == nil {
                row.unavailable = EngineUnavailable(
                    code: "model_group_missing", command: groupResetCommand(account))
            }
            row.modelGroups = groups.keys.sorted().map { name in
                let windows = groups[name] ?? [:]
                return EngineGroupStatus(
                    name: name,
                    windows: NamedWindowStatus.order(Array(windows.keys)).compactMap { key in
                        windows[key].map {
                            NamedWindowStatus(
                                name: key, usedPercent: Reading.round1($0.usedPercent),
                                resetsAt: $0.resetsAt, source: stored.source, readAt: $0.readAt)
                        }
                    })
            }
        }
        return row
    }
}
