import Foundation

/// Antigravity on the provider layer: its usage comes from `agy usage --json`, which runs only on a
/// person's Refresh, in the vendor's default profile, since no variable that moves the profile is
/// documented. The tool never opens the vendor's profile or sign-in and never asks the program to
/// refresh one.
public struct AntigravityProvider: Provider {
    public init() {}

    public var spec: EngineSpec { EngineTable.antigravity }

    /// One run of the usage command for the login account; another kind has no read.
    public func readCommand(for account: Account) -> ChildCommand? {
        guard account.kind == Kind.login else { return nil }
        return .run(spec.program, arguments: EngineTable.AgyCommands.usage)
    }

    public func parse(_ output: RunOutput, for account: Account, now: Date) -> ReadOutcome {
        AntigravityShape.read(output, now: now)
    }

    public func health(from outcome: ReadOutcome) -> SignInHealth {
        switch outcome {
        case .reading: return .ok
        case .unavailable(.signedOut): return .signedOut
        case .unavailable: return .unknown
        }
    }

    /// The program with no argument, no credential and no home variable: the vendor's default
    /// profile is the only one it has.
    public func recipe(for account: Account, caller: CallerSettings?) throws -> LaunchRecipe {
        guard account.kind == Kind.login else {
            throw ToolError("An Antigravity account must be a login account.")
        }
        return LaunchRecipe(
            program: spec.program, arguments: [], environment: [:],
            unsetNames: EnginePick.unsetNames(spec: spec, environment: [:]))
    }

    /// The windows of the model group the account names, or of the most used group when it names
    /// none. A named group the reading lacks gives no window, so the account is not picked.
    public func judged(_ reading: Reading, for account: Account) -> Reading {
        var out = reading
        out.windows = [:]
        if let name = Self.judgedGroup(reading, named: account.modelGroup),
            let windows = reading.groups?[name]
        {
            out.windows = windows
        }
        return out
    }

    /// The group a pick judges: the one named, matched as written or else in any letter case when
    /// exactly one group matches so, or with none named the most used group. Nil when the reading
    /// has no group or lacks the named one.
    public static func judgedGroup(_ reading: Reading, named: String?) -> String? {
        guard let groups = reading.groups, !groups.isEmpty else { return nil }
        guard let named else { return mostUsed(groups) }
        if groups[named] != nil { return named }
        let alike = groups.keys.filter { $0.lowercased() == named.lowercased() }
        return alike.count == 1 ? alike.first : nil
    }

    /// The group with the highest use in any of its windows, so the pick judges the group nearest
    /// its limit; a tie goes to the higher weekly use, then to the name that sorts first.
    static func mostUsed(_ groups: [String: [String: WindowReading]]) -> String? {
        func uses(_ name: String) -> (top: Double, week: Double) {
            let windows = groups[name] ?? [:]
            return (
                windows.values.map(\.usedPercent).max() ?? -1,
                windows[WindowName.sevenDay]?.usedPercent ?? -1
            )
        }
        return groups.keys.max { a, b in
            let x = uses(a)
            let y = uses(b)
            if x.top != y.top { return x.top < y.top }
            if x.week != y.week { return x.week < y.week }
            return a > b
        }
    }
}
