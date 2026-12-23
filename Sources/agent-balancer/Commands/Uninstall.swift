import ArgumentParser
import Core
import Foundation

struct UninstallCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "uninstall",
        abstract: "Remove the files this tool made. Account folders, their chats and logins stay.")

    func run() throws {
        let context = try ToolContext.current()
        try Shared.requireOwnTerminal(context)
        try Shared.requireTerminal()
        let leaseMinutes = Uninstall.leaseWindow(context: context)
        let plan = try Uninstall.plan(context: context, leaseMinutes: leaseMinutes)
        if plan.isEmpty {
            print("Nothing to remove: the tool has made no files.")
            return
        }

        for line in Self.listing(plan, leaseMinutes: leaseMinutes) { print(line) }
        guard Shared.ask("Type uninstall to remove these: ") == "uninstall" else {
            throw ToolError("Not confirmed. Nothing was removed.")
        }
        // The removal reads the session records again under the lock, not the ones listed above.
        let done = try Uninstall.run(context: context, leaseMinutes: leaseMinutes)
        // A rerun starts from the window it can read then: the default once the config is gone.
        let rerun = Uninstall.leaseWindow(context: context)
        for line in Self.closing(done, rerunMinutes: rerun) { print(line) }
        // A file that may still hold a token means the removal is not done.
        let mayHoldAToken =
            done.tokenFilesLeft + done.temporariesLeft + done.otherCaseEntries
            + done.launchEntriesNotFollowed
        if mayHoldAToken > 0 { throw ExitCode.failure }
    }

    /// What `uninstall` shows before the typed word: counts only, never a name or a path.
    static func listing(_ plan: Uninstall.Plan, leaseMinutes: Int) -> [String] {
        let named =
            plan.recordsReadable ? "\(plan.launchFilesNamed)" : "\(plan.launchFilesNamed) or more"
        var lines = [
            "agent-balancer uninstall removes these files the tool made:",
            "  launch files: \(plan.launchFiles)",
            "  launch files a session record still names: \(named)",
            "  token files: \(plan.tokenFiles)",
            "  temporary files that may hold a token: \(plan.temporaries)",
            "  state files, events and history included: \(plan.stateFiles)",
            "  log files: \(plan.logFiles)",
            "  backup files: \(plan.backupFiles)",
            "  probe files: \(plan.probeFiles)",
            "  links: \(plan.links) listed, \(plan.linksIntact) still in place",
            "  link manifest: \(plan.hasLinksFile ? "yes" : "no")",
            "  config: \(plan.hasConfig ? "yes" : "no")",
            "  temporary files of the config and the link manifest: \(plan.dataFolderTemporaries)",
            "  lock files: \(plan.lockFiles)",
        ]
        if !plan.recordsReadable {
            lines.append(
                "Some session records could not be read, so every launch file is kept with no token in it."
            )
        }
        if !plan.leasesReadable {
            lines.append(
                "The lease file could not be read, so every launch file is kept with no token in it."
            )
        }
        if plan.otherCaseEntries > 0 {
            lines.append(
                "\(plan.otherCaseEntries) entries in the token or launch folder are named like the tool's own in other letter case and may hold a token. They are left unopened, and the closing text says what to do."
            )
        }
        // An entry `lstat` cannot check may be the user's own folder, so it is not called a link.
        let unchecked = plan.launchEntriesUnchecked
        let notFollowed = plan.launchEntriesNotFollowed - unchecked
        if notFollowed > 0 {
            lines.append(
                "\(notFollowed) entries in the launch folder where a label's folder belongs are a link, a file or another user's folder, and a launch file with a token may be behind them. They are not followed, and the closing text says what to do."
            )
        }
        if unchecked > 0 {
            lines.append(
                "\(unchecked) entries in the launch folder where a label's folder belongs cannot be checked, and a launch file with a token may be in them. They are not opened, and the closing text says what to do."
            )
        }
        if plan.stateTemporariesInUse > 0 {
            lines.append(
                "\(plan.stateTemporariesInUse) temporary files in `~/.agent-balancer/state/` are younger than a minute or dated ahead of the clock, so a save may still be using them. They stay until a run finds them a minute old, and the closing text says what to do."
            )
        }
        lines.append(
            "A launch file that a session record names, that an open lease holds or that is younger than \(leaseMinutes) minutes is kept with no token in it: overwritten with a tombstone or, for an account with no token file, left as a pick wrote it, and kept with its folders."
        )
        if !plan.linksReadable { lines.append(Messages.uninstallLinksUnreadable) }
        if let chats = plan.chatsLoseLinks { lines.append(chats) }
        if plan.sessionsFoldersGoingBack > 0 {
            lines.append(Messages.uninstallPutsFoldersBack(plan.sessionsFoldersGoingBack))
        }
        lines.append(
            "Account folders with their chats, every login and anything \(plan.sessionsFoldersGoingBack > 0 ? "else " : "")the tool did not make stay where they are. The data folder goes too when nothing is left in it."
        )
        return lines
    }

    /// What `uninstall` says once it is done. `rerunMinutes` is the lease window a rerun starts
    /// from.
    static func closing(_ done: Uninstall.Result, rerunMinutes: Int) -> [String] {
        var lines = [
            "Removed \(Display.count(done.linksRemoved, "link")). Kept \(Display.count(done.linksKept, "listed path")) that \(done.linksKept == 1 ? "is" : "are") no longer the link the tool made.",
            "Deleted \(Display.count(done.tokenFiles, "token file")) and \(Display.count(done.launchFiles, "launch file")).",
        ]
        if !done.linksReadable { lines.append(Messages.uninstallLinksUnreadable) }
        if !done.sessionsLinksLeft.isEmpty {
            lines.append(Messages.uninstallSessionsLinksLeft(done.sessionsLinksLeft))
        }
        if !done.sessionsFoldersLeft.isEmpty {
            lines.append(Messages.uninstallFoldersKept(done.sessionsFoldersLeft))
        }
        if done.tokenFilesLeft > 0 {
            lines.append(TokenAccounts.undeletedTokenFilesText(done.tokenFilesLeft))
        }
        if done.temporariesLeft > 0 {
            lines.append(TokenAccounts.undeletedTemporariesText(done.temporaryPathsLeft))
        }
        if done.otherCaseEntries > 0 {
            lines.append(TokenAccounts.otherCaseEntriesText(done.otherCaseEntries))
        }
        let unchecked = done.launchEntriesUnchecked
        if done.launchEntriesNotFollowed - unchecked > 0 {
            lines.append(
                LaunchFiles.notFollowedEntriesText(done.launchEntriesNotFollowed - unchecked))
        }
        if unchecked > 0 { lines.append(LaunchFiles.uncheckedEntriesText(unchecked)) }
        if done.launchFilesKept > 0 {
            let kept = done.launchFilesKept
            let (made, they, them) =
                kept == 1
                ? ("a tombstone or as a pick wrote it", "It holds", "it")
                : ("tombstones or as a pick wrote them", "They hold", "them")
            let passed = rerunMinutes == 1 ? "has" : "have"
            lines.append(
                "Kept \(Display.count(kept, "launch file")), as \(made). \(they) no token, and a rerun of `agent-balancer uninstall` deletes \(them) once nothing names \(them) and \(Display.count(rerunMinutes, "minute")) \(passed) passed since this run."
            )
        }
        lines.append(
            "Deleted \(Display.count(done.otherFiles, "other file")) (state, logs, backups, probe, locks, the link manifest, the config and their temporary files)."
        )
        if done.stateTemporariesKept > 0 {
            lines.append(
                "Kept \(Display.count(done.stateTemporariesKept, "temporary file")) in `~/.agent-balancer/state/` that a save may still be using. Quit the menu bar app, then run `agent-balancer uninstall` again in a minute to delete \(done.stateTemporariesKept == 1 ? "it" : "them"). One dated ahead of the clock goes only on a run a minute or more after that date."
            )
        }
        if done.entriesLeft > 0 {
            lines.append(
                "Left \(done.entriesLeft) entries alone: the tool did not make them, or could not delete them."
            )
        }
        if done.dataFolderRemoved {
            lines.append("Removed the data folder, since nothing was left in it.")
        }
        lines.append(
            "The tokens themselves may keep working until their year ends, because no way to cancel one is documented."
        )
        // Launch files that are still kept go only on a rerun, which `brew uninstall` would end.
        if done.launchFilesKept > 0 {
            lines.append(
                "Wait \(Display.count(rerunMinutes, "minute")), run `agent-balancer uninstall` again, then delete the app from Applications and run `brew uninstall agent-balancer`."
            )
        } else {
            lines.append(
                "Next, delete the app from Applications and run `brew uninstall agent-balancer`.")
        }
        return lines
    }
}
