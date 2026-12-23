import Foundation
import Testing

@testable import Core

/// One `ProbeForm` function builds a probe's arguments, so the refresher names no model or budget.
@Suite struct ProbeFormArgumentsTests {
    static let plain = [
        "-p", "Reply with the single word OK.", "--model", "haiku", "--tools", "",
        "--disallowedTools", "mcp__*", "--strict-mcp-config", "--max-turns", "1",
        "--no-session-persistence", "--max-budget-usd", "0.05", "--output-format", "stream-json",
        "--verbose", "--safe-mode",
    ]

    static let fable = [
        "-p", "Reply with the single word OK.", "--model", "fable", "--tools", "",
        "--disallowedTools", "mcp__*", "--strict-mcp-config", "--max-turns", "1",
        "--no-session-persistence", "--max-budget-usd", "0.50", "--output-format", "stream-json",
        "--verbose", "--safe-mode",
    ]

    static let extra = ["--settings", "/t/lab.json"]

    @Test func thePlainProbeAtTheDefaultConfig() {
        let config = Config()
        #expect(ProbeForm.arguments(fable: false, config: config, extra: []) == Self.plain)
        #expect(
            ProbeForm.arguments(fable: false, config: config, extra: Self.extra)
                == Self.plain + Self.extra)
    }

    @Test func theFableProbeAtTheDefaultConfig() {
        let config = Config()
        #expect(ProbeForm.arguments(fable: true, config: config, extra: []) == Self.fable)
        #expect(
            ProbeForm.arguments(fable: true, config: config, extra: Self.extra)
                == Self.fable + Self.extra)
    }

    @Test func theFormIsWhatTheRefresherBuiltInline() {
        var other = Config()
        other.probe.safeMode = false
        other.fable.probeBudgetUsd = 1.234
        for config in [Config(), other] {
            for fable in [false, true] {
                let inline =
                    ProbeForm.arguments(
                        model: fable ? ProbeForm.fableModel : "haiku",
                        budgetUsd: fable
                            ? String(format: "%.2f", config.fable.probeBudgetUsd) : "0.05",
                        safeMode: config.probe.safeMode) + Self.extra
                #expect(
                    ProbeForm.arguments(fable: fable, config: config, extra: Self.extra) == inline)
            }
        }
    }

    @Test func theKindsArgumentsComeLast() {
        var config = Config()
        config.probe.safeMode = false
        config.fable.probeBudgetUsd = 1.234
        for fable in [false, true] {
            let args = ProbeForm.arguments(fable: fable, config: config, extra: Self.extra)
            #expect(Array(args.suffix(2)) == Self.extra)
            #expect(!args.contains("--safe-mode"))
            #expect(args.contains("1.23") == fable)
        }
    }

    @Test func aProbeThatDoesNotKnowSafeModeNamesTheOldClaudeCode() {
        let out = RunOutput(
            status: 1, stdout: "", stderr: "error: unknown option '--safe-mode'\n",
            timedOut: false, truncated: false)
        let text = ProbeForm.failure(for: out)?.text ?? ""
        #expect(text.contains("unknown option"))
        #expect(!text.contains("--safe-mode"))
        #expect(text.contains("Your Claude Code is too old"))
        #expect(text.contains("`claude update`"))
        #expect(text.contains("then `agent-balancer refresh`"))
        // Another unknown option says nothing of the age.
        let other = RunOutput(
            status: 1, stdout: "", stderr: "error: unknown option '--x'\n", timedOut: false,
            truncated: false)
        let otherText = ProbeForm.failure(for: other)?.text ?? ""
        #expect(!otherText.contains("too old"))
        #expect(!otherText.contains("--x"))
    }
}
