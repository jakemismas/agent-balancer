import Foundation

/// The engines a pick and a status may use: each engine's table entry and, for an engine other
/// than `claude`, its provider. `claude` runs through the existing flow, so it needs none here.
/// Tests give a registry a test-only engine; the tool itself always uses `standard`.
public struct EngineRegistry: Sendable {
    public var specs: [EngineSpec]
    public var providers: [String: any Provider]

    public init(specs: [EngineSpec], providers: [String: any Provider] = [:]) {
        self.specs = specs
        self.providers = providers
    }

    /// The table's engines and the provider of each engine with a reader: `claude` runs through its
    /// own flow, so it has none here.
    public static let standard = EngineRegistry(
        specs: EngineTable.specs,
        providers: [Engine.codex: CodexProvider(), Engine.antigravity: AntigravityProvider()])

    public func spec(for engine: String) -> EngineSpec? {
        specs.first { $0.engine == engine }
    }

    public func provider(for engine: String) -> (any Provider)? { providers[engine] }

    /// The engine names the registry lists, in table order.
    public var names: [String] { specs.map(\.engine) }
}
