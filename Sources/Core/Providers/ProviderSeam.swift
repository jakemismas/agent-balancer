import Foundation

/// The one place the runner and the account-kind seam are built. A command, the refresher, the
/// pick and the status rebuild all reach the engine through it, so a second engine swaps one
/// function.
public struct ProviderSeam: Sendable {
    public let runner: ClaudeRunner
    public let provider: ClaudeProvider

    public static func make(context: ToolContext, config: Config? = nil) -> ProviderSeam {
        ProviderSeam(
            runner: ClaudeRunner(context: context),
            provider: ClaudeProvider(context: context, config: config))
    }

    /// The sign-in check of an account kind; nil for a kind with none.
    public func handler(for kind: String) -> AccountKindHandler? {
        AccountKinds.handler(for: kind)
    }
}
