import Foundation
import Testing

/// The skill file for a user's Claude and the public contract carry the commands and rules a
/// caller needs.
@Suite struct SkillFileTests {
    static func read(_ relative: String) throws -> String {
        try String(
            contentsOf: Support.root.appendingPathComponent(relative), encoding: .utf8)
    }

    @Test func frontMatterHasANameAndAOneSentenceDescription() throws {
        let skill = try Self.read("skill/agent-balancer/SKILL.md")
        let lines = skill.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        #expect(lines.first == "---")
        let end = try #require(lines.dropFirst().firstIndex(of: "---"))
        let front = lines[1..<end]
        #expect(front.contains("name: agent-balancer"))
        let description = try #require(
            front.first { $0.hasPrefix("description: ") }
        ).dropFirst("description: ".count)
        #expect(description.hasSuffix("."))
        #expect(description.dropLast().contains(". ") == false)
    }

    @Test func theSkillNamesEachCommandAndRule() throws {
        let skill = try Self.read("skill/agent-balancer/SKILL.md")
        let required = [
            "agent-balancer status --json --cached",
            "agent-balancer pick --json",
            "`env` and `args`",
            "launchPrefix",
            "launchArgs",
            "pick --settings",
            "Never pass `--settings` to `claude`",
            "Never branch on the account `kind`",
            "Never open, copy, print or keep a launch file",
            "--full-login",
            "Information is not authority",
            "the same `--model <model>` you gave `pick`",
            "Before a `claude --bg` or `claude -p` launch, run `agent-balancer trust ensure <label>` in",
            "Exit 0: the account trusts the folder.",
            "Never run `agent-balancer run`, `uninstall`, `remove`, `login`, `link` or `share-sessions`.",
        ]
        for phrase in required { #expect(skill.contains(phrase), "\(phrase)") }
    }

    /// A caller works through the steps in order, so the check comes after the pick whose account
    /// it launches, for both kinds of caller, and before the launch.
    @Test func theTrustCheckIsForTheAccountThatIsLaunched() throws {
        let skill = try PickRulesDocTests.prose("skill/agent-balancer/SKILL.md")
        let launcher = try #require(skill.range(of: "add `--caller launcher`"))
        let check = try #require(skill.range(of: "agent-balancer trust ensure"))
        let launch = try #require(skill.range(of: "Typing a line:"))
        let end = try #require(skill.range(of: "One pick is for one launch"))
        #expect(launcher.lowerBound < check.lowerBound)
        #expect(check.lowerBound < launch.lowerBound)
        try #require(launch.lowerBound < end.lowerBound)
        #expect(!skill[launch.lowerBound..<end.lowerBound].contains("pick --json"))
    }

    /// The page that says what ships lists the trust step the skill carries.
    @Test func theArchitectureListsTheTrustStepOfTheSkill() throws {
        let doc = try PickRulesDocTests.section(
            "docs/ARCHITECTURE.md", "### 4A.7 What ships for other people's Claude", level: "###")
        #expect(doc.contains("to run `trust ensure` before a `claude --bg` launch"))
    }

    /// A check that got no answer exits 1 too, and every pick of a search holds room on its account.
    /// So a launch goes on where Claude Code checks trust itself. Before 2.1.281 `claude --bg` ran
    /// the hooks of a project that nobody trusted, and `claude -p` still does.
    @Test func onlyALaunchThatClaudeCodeChecksGoesOnWithoutAnExitZero() throws {
        let skill = try PickRulesDocTests.prose("skill/agent-balancer/SKILL.md")
        for phrase in [
            "Exit 1 for `claude --bg`, when `claude` is 2.1.281 or later: go on. It checks trust itself. Try another account only when it ends with `Workspace not trusted` or refuses an added folder.",
            "Exit 1 for `claude -p`, or for an older `claude --bg`: try another account first, and go on only after an exit 0. By Claude Code's own pages neither asks, and both run the project's hooks.",
            "When that pick exits 2, none is left.",
            "Try none in the user's home folder or above it: the command exits 1 for every account there.",
        ] {
            #expect(skill.contains(phrase), "\(phrase)")
        }
    }

    /// In a terminal Claude Code asks for trust. The line of the check says to accept that question,
    /// which reads like an order to the caller. Only the user gives trust.
    @Test func noStepHasTheCallerRecordOrAcceptTrust() throws {
        let steps = try PickRulesDocTests.section(
            "skill/agent-balancer/SKILL.md", "## Before every launch", level: "##")
        let users =
            "If `claude` asks for trust, or no account is left to try, start nothing more. Show the user that and the last line of `trust ensure`: only they can do what it says, such as run `agent-balancer run <label>` in this folder once, for any of their accounts, and accept Claude Code's question."
        #expect(steps.contains(users))
        // The launcher's note on the editor's entry point says what Claude Code records, not trust.
        let entry = try #require(steps.range(of: "- `CLAUDE_CODE_ENTRYPOINT`:"))
        let after = try #require(steps.range(of: "One pick is for one launch"))
        var rest = steps
        rest.removeSubrange(entry.lowerBound..<after.lowerBound)
        let others = rest.replacingOccurrences(of: users, with: "").lowercased()
        for word in ["accept", "record", "yes"] { #expect(!others.contains(word), "\(word)") }
    }

    /// The skill says how long a label stays out after a limit hit, what a pick cannot see, which
    /// settings can pass, and to read on while the events have more.
    @Test func theSkillSaysWhatToDoAfterALimitAndWhileMoreIsTrue() throws {
        let skill = try PickRulesDocTests.prose("skill/agent-balancer/SKILL.md")
        for phrase in [
            "After a limit hit, leave the label out of every pick until the reset time that the worker's message names.",
            "Some plans have a limit for Opus or Sonnet alone, and `pick` cannot see it. When a worker stops with `You've hit your Opus limit`, leave that label out for this model until the reset time in the message.",
            "Only `env` and `crossSessionInbound` can pass, and `crossSessionInbound` only when the user added it to `launch.settingsKeys`. A name inside `env` passes only when the user listed it under `launch.envNames`, which starts empty. Any other key is refused with exit 1.",
            "While `more` is true, call again at once with the new cursor before you use the events.",
        ] {
            #expect(skill.contains(phrase), "\(phrase)")
        }
    }

    @Test func theContractCoversBothCallersAndTheStableFields() throws {
        let contract = try Self.read("docs/CONTRACT.md")
        let required = [
            "launchPrefix", "launchArgs", "unsetEnv", "`env`", "`args`", "--exclude",
            "--full-login", "schema version 1", "events --json", "history --json",
            "Information is not authority", "`configDir` is not a contract field",
            "| 0 |", "| 2 |", "| 1 |",
        ]
        for phrase in required { #expect(contract.contains(phrase), "\(phrase)") }
    }

    @Test func neitherFileHasADashOrAnEmoji() throws {
        for file in ["skill/agent-balancer/SKILL.md", "docs/CONTRACT.md"] {
            let text = try Self.read(file)
            let bad = text.unicodeScalars.filter {
                $0.value == 0x2014 || $0.value == 0x2013 || $0.value >= 0x1F000
            }
            #expect(bad.isEmpty, "\(file)")
        }
    }
}
