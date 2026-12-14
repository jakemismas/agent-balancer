import Foundation

/// Why an account of another engine shows no usage, and the command that mends it.
public struct EngineUnavailable: Encodable, Equatable, Sendable {
    public var code: String
    public var command: String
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

    private enum CodingKeys: String, CodingKey {
        case label, kind, signIn, windows, allowed, plan, vendorVersion, unavailable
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
    }
}

public struct EngineEntryStatus: Encodable, Equatable, Sendable {
    public var accounts: [EngineAccountStatus]
}

/// The `engines` and `tasks` keys of `status --json`. Both exist only while an engine other than
/// `claude` has an account, so a setup of Claude alone keeps the bytes it always had.
public enum EngineStatus {
    public static func build(
        config: Config, readings: [String: Reading], registry: EngineRegistry
    ) -> (engines: [String: EngineEntryStatus], tasks: [String: [String]])? {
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

    static func row(
        _ account: Account, reading: Reading?, spec: EngineSpec, provider: (any Provider)?
    ) -> EngineAccountStatus {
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
        if reading == nil {
            unavailable = EngineUnavailable(code: "no_reading", command: "agent-balancer refresh")
        } else if health == .signedOut {
            // Codex's login account signs in with its own program, a Codex folder account through
            // this tool's `login` in its folder, and the others through this tool's `login`.
            let command: String
            if spec.engine != Engine.codex {
                command = "agent-balancer login"
            } else if account.kind == Kind.folder {
                command = "agent-balancer login \(Display.safe(account.label, limit: 32))"
            } else {
                command = "codex login"
            }
            unavailable = EngineUnavailable(code: "signed_out", command: command)
        } else if health == .unknown {
            unavailable = EngineUnavailable(code: "unknown", command: "agent-balancer doctor")
        } else if let window = spec.testedVersions, let version,
            let parsed = VendorVersion(version),
            !window.contains(parsed)
        {
            unavailable = EngineUnavailable(
                code: "version_untested", command: "agent-balancer doctor")
        }
        return EngineAccountStatus(
            label: account.label, kind: account.kind, signIn: signIn,
            windows: NamedWindowStatus.order(Array(named.keys)).compactMap { named[$0] },
            allowed: reading?.allowed,
            plan: account.expectedPlanTier.map { Display.safe($0, limit: 64) },
            vendorVersion: version, unavailable: unavailable)
    }
}
