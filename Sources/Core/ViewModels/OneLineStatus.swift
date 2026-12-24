import Foundation

/// The line `status --line` prints for a person's own status line, from the saved status alone:
/// the account the next launch would use with its weekly and five-hour use, then the account for
/// a Fable launch. It names an account by its label only.
public enum OneLineStatus {
    static let wrongField = "The status file has a missing or wrong-typed field."
    static let saveAgain = "Run agent-balancer status to save it again."

    /// The line for the saved status `load`, or a `ToolError` that says why there is none.
    public static func text(_ load: StatusLoad, now: Date) throws -> String {
        switch load {
        case .missing:
            throw ToolError("No status is saved yet. Run agent-balancer status to save one.")
        case .newerSchema:
            throw ToolError(
                "The status file is newer than this tool reads. Update agent-balancer.")
        case .unreadable(let why):
            throw ToolError(why + " " + saveAgain)
        case .loaded(let snapshot):
            return try text(snapshot, now: now)
        }
    }

    /// A status older than this many seconds gets its age at the end of the line.
    static let oldAfterSeconds = 7_200

    static func text(_ snapshot: StatusSnapshot, now: Date) throws -> String {
        guard let next = snapshot.next else { throw ToolError(wrongField + " " + saveAgain) }
        var line = "next: " + (try shown(next.all.label))
        if let label = next.all.label {
            let row = snapshot.accounts.first { $0.label == label }
            line +=
                " week " + percent(row?.weekly, now: now) + " 5h "
                + percent(row?.fiveHour, now: now)
        }
        line += " | next for fable: " + (try shown(next.fable.label))
        let named = snapshot.accounts.first { $0.label == next.all.label }
        let age =
            MenuBuilder.trueAge(
                stored: named?.readingsAge ?? 0, now: now, generatedAt: snapshot.generatedAt) ?? 0
        return age > oldAfterSeconds ? line + " | \(age / 3_600) h old" : line
    }

    /// Only a label the tool could have made is shown, so an edited status file cannot put an
    /// email or any other text into the line.
    static func shown(_ label: String?) throws -> String {
        guard let label else { return "none" }
        guard ConfigValidator.isValidLabel(label) else {
            throw ToolError(wrongField + " " + saveAgain)
        }
        return label
    }

    /// The status reader already reads a percent outside 0 to 100 as missing. A window whose reset
    /// has passed counts as empty, as it does when the next account is chosen.
    static func percent(_ window: SnapshotWindow?, now: Date) -> String {
        if let reset = window?.resetsAt, reset <= now, window?.usedPercent != nil {
            return Display.percent1(0)
        }
        return window?.usedPercent.map(Display.percent1) ?? "n/a"
    }
}
