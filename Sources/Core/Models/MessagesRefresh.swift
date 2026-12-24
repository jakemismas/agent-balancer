import Foundation

/// The texts about what a refresh or a pick does not check, and why.
extension Messages {
    /// What `refresh` says of a folder account whose settings are not shared. A check would start
    /// Claude Code there with its own defaults, so none starts and the stored numbers stand.
    public static func notSharedNoCheck(_ label: String) -> String {
        "not checked: its settings are not shared, so no usage check started and the stored numbers stand. Run `agent-balancer link \(Display.safe(label, limit: 32))` in Terminal."
    }

    /// What `refresh` says of a folder account whose shared settings no check can start in: the
    /// unlinked text, or for a link that is broken the command that repairs it.
    public static func notSharedNoCheck(_ label: String, _ verdict: FolderVerdict) -> String {
        switch verdict {
        case .broken, .olderTarget:
            return
                "not checked: its shared settings are broken, so no usage check started and the stored numbers stand. Run `agent-balancer link --repair \(Display.safe(label, limit: 32))` in Terminal."
        case .unresolved(let name):
            return "not checked: " + unresolvedItem(label, name)
        case .refused(let text), .unchecked(let text):
            return "not checked: " + text
        case .notLinked, .ok:
            return notSharedNoCheck(label)
        }
    }

    /// The step after a `claude` program that does not start or does not answer as Claude Code.
    static let claudeDoesNotStartNextStep = doesNotStartNextStep("claude")

    /// The step after any program that does not start; only `claude` has an update command.
    static func doesNotStartNextStep(_ program: String) -> String {
        program == "claude"
            ? "Run `claude --version` in Terminal to see why; if it fails, run `claude update` or install Claude Code again."
            : "Run `\(program) --version` in Terminal to see why; if it fails, install \(program) again."
    }

    /// `run` could not start `program` at `path`; `reason` is the system's own words.
    static func couldNotStart(_ program: String, path: String, reason: String) -> String {
        let why = Display.firstLine(reason)
        return
            "Could not start \(program). The file at \(Display.safe(path, limit: 240)) did not start\(why.isEmpty ? "" : ": " + why). \(doesNotStartNextStep(program))"
    }

    /// A check that would start `program` with the tool already above it many times over, which a
    /// `claude` that starts the tool again causes without end.
    static func startsAgentBalancerAgain(_ program: String) -> String {
        "This program starts agent-balancer again, without end, so no check started it. Start the real claude by its full path, and keep a script of your own out of ~/.local/bin/claude. Program: \(Display.safe(program, limit: 240))"
    }

    /// A sign-in check whose `auth status` answered with something that is not JSON. Nothing the
    /// program wrote is kept; the text says which command shows its own message.
    static func authStatusNotJSON(exit status: Int32) -> String {
        "Check failed: auth status gave output that is not JSON (exit \(status)). Run `claude auth status` in Terminal to see the program's own message. \(claudeDoesNotStartNextStep)"
    }

    /// Why a Fable pick leaves out an account whose last Fable check was refused for its plan.
    public static let fableNoReading =
        "no Fable reading came back, and its plan may give Fable only with usage credits. Checked again in a day."

    /// Why a pick left out an account whose check failed a moment ago: it did not ask again.
    static let passedOverWhy =
        "its last check failed less than a minute ago, so it was not asked again"

    /// The short cause a pick names when a reply carried no 5-hour usage.
    static let noFiveHourWhy = "the reply had no 5-hour usage"

    /// The step a pick that checked nothing for that cause adds, since no account was refused for use.
    static let noFiveHourStep =
        "If the plan has no 5-hour limit, run `agent-balancer status` for the step."

    /// Why a check failed, in the tool's own short words, for the reason a pick gives an account
    /// whose reading is out of date. A failed check can hold facts of the account or the
    /// organization, so only a text the tool knows is kept, never the rest of the text. An empty
    /// text means that the cause has no fixed words.
    static func checkFailureWhy(_ issue: Issue) -> String {
        let text = issue.text
        let known: [(String, String)] = [
            (ProbeReader.noAnswer, "no answer from the service"),
            (ProbeReader.renewalBusy, "another Claude Code process was renewing the sign-in"),
            (ProbeReader.diskFull, "the account's disk is full"),
            (ProbeReader.planRefused, "the plan was refused"),
            (ProbeReader.usageCredits, "the request needs usage credits"),
            (ProbeReader.noWeekly, "the reply had no weekly usage"),
            (ProbeReader.noFiveHour, noFiveHourWhy),
            ("Check failed: the refresh missed the deadline.", "the check missed its deadline"),
            (
                "Check failed: another probe of this account is still running.",
                "another check was still running"
            ),
        ]
        if let hit = known.first(where: { text.hasPrefix($0.0) }) { return hit.1 }
        let http = "Check failed: the service answered HTTP "
        if text.hasPrefix(http) {
            let digits = text.dropFirst(http.count).prefix { $0.isNumber }
            if (1...3).contains(digits.count) {
                return "the service answered HTTP " + digits
            }
        }
        if text.hasPrefix("Could not write ") {
            let name = text.dropFirst("Could not write ".count).prefix { $0 != " " }
            let full = text.contains(Messages.diskFull) ? " The disk is full." : ""
            return Display.safe("Could not write " + name + full, limit: 80)
        }
        return ""
    }
}
