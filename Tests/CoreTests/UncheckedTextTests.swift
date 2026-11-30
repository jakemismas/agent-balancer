import Foundation
import Testing

@testable import Core

/// Each text for an entry `lstat` cannot check, or for a count or list that may hold one, names
/// `chmod -h -N`, which acts on the entry itself, never plain `chmod -N`, which acts on what a
/// link points to, and ends with the sentence that no command named there clears a list that
/// also denies its owner `read`. A text for a file `lstat` showed is a regular file of the user's
/// names plain `chmod -N` and no Permission denied.
struct UncheckedTextTests {
    @Test func eachTextForAnEntryTheToolCannotCheckNamesOnlyChmodHNAndEndsWithItsSentence() throws {
        let t = try TestHome()
        let kept = TokenAccounts.Kept.after(tokenFile: true, account: true)
        let tokens = "~/.agent-balancer/" + TokenPaths.folderName
        let file = tokens + "/pool-a.json"
        let lock = "~/.agent-balancer/locks/pick.lock"
        // A launch file's texts name its folder by a glob, which may match a link.
        let launch = "~/.agent-balancer/" + LaunchFiles.folder + "/pool-a"
        let subject = "a launch file in `\(launch)`"
        let glob = launch + "/l-*.json"
        let one: [(String, String)] = [
            ("1", FolderPaths.refusalText(context: t.context, label: "spare")),
            ("2", LaunchFiles.folderCannotCheckText(label: "pool-a", kept: kept)),
            ("6", Messages.uninstallFolderRefused("The token folder", tokens, .cannotCheck)),
            ("7", Messages.fileRefused("`\(file)`", file, .unchecked, "read it")),
            ("8", Messages.doctorFolderProblem(tokens, .cannotCheck)),
            ("9", Messages.doctorFileProblem(file, .unchecked)),
            ("10", Messages.doctorTokenFileUnchecked(file, label: "pool-a")),
            ("13", TokenStore.folderCannotCheckText(label: "pool-a", kept: kept)),
            ("14", TokenStore.fileCannotCheckText(label: "pool-a", kept: kept)),
            (
                "launch file left",
                LaunchFiles.notDiscardedText(
                    label: "pool-a", leaseId: "0a", holdsToken: true, checked: false,
                    command: "run", rerun: "agent-balancer run pool-a")
            ),
            (
                "one not rewritten",
                LaunchFiles.notRewrittenText(label: "pool-a", names: ["l-a.json"])
            ),
            ("one not deleted", Messages.temporariesNotDeleted(place: tokens, names: [".tmp-a"])),
            ("one stuck", Messages.temporariesStuck(place: tokens, names: [".tmp-a"])),
            ("left", Messages.temporaryLeft(place: tokens, name: ".tmp-a", holding: nil)),
            (
                "empty left",
                Messages.emptyTemporaryLeft(place: tokens, name: ".tmp-a", holding: nil)
            ),
            ("item", Messages.uncheckedItem("settings.json", "~/.claude/settings.json")),
            ("lock file", Messages.lockFileUnchecked(lock)),
        ]
        let two = [".tmp-a", ".tmp-b"]
        let each: [(String, String)] = [
            ("3", LaunchFiles.uncheckedFilesText(label: "pool-a", count: 2, kept: kept)),
            ("4", LaunchFiles.uncheckedEntriesText(2)),
            ("5", LaunchFiles.notClearedText),
            ("11", TokenAccounts.undeletedTokenFilesText(2)),
            ("12", TokenAccounts.undeletedTemporariesText(two.map { tokens + "/" + $0 })),
            (
                "not rewritten",
                LaunchFiles.notRewrittenText(label: "pool-a", names: ["l-a", "l-b"])
            ),
            ("not deleted", Messages.temporariesNotDeleted(place: tokens, names: two)),
            ("stuck", Messages.temporariesStuck(place: tokens, names: two)),
            ("not cleared", LaunchFiles.notClearedForRemoveText(label: "pool-a", kept: kept)),
            ("launch files", Messages.doctorLaunchFilesShared(launch)),
            ("launch file not read", Messages.fileNotReadable(subject, glob, glob: true)),
            (
                "launch file not deleted",
                Messages.fileRefused(
                    subject, glob, .deleteDenied, "replace or delete it", glob: true)
            ),
        ]
        for (texts, sentence) in [(one, OwnList.one), (each, OwnList.each)] {
            for (name, text) in texts {
                #expect(text.hasSuffix(" " + sentence), "\(name)")
                #expect(text.contains("`chmod -h -N"), "\(name)")
                #expect(!text.contains("`chmod -N"), "\(name)")
                #expect(!text.contains("chmod -N` if") && !text.contains("chmod -N` where"))
            }
        }
        // `lstat` showed a regular file of the user's, so plain `chmod -N` acts on that file.
        let fifteen = TokenStore.notDeletedText(label: "pool-a", account: true)
        #expect(fifteen.contains("run `chmod -N` on the token file"))
        let checked = LaunchFiles.notDiscardedText(
            label: "pool-a", leaseId: "0a", holdsToken: true, checked: true, command: "run",
            rerun: "agent-balancer run pool-a")
        #expect(checked.contains(" and `chmod -N ~/.agent-balancer/\(LaunchFiles.folder)/pool-a/"))
        for text in [fifteen, checked] {
            #expect(!text.contains("Permission denied"))
            #expect(!text.contains(OwnList.one) && !text.contains(OwnList.each))
        }
        let flags = try #require(NoFollowWriter.FileFlags(UInt32(UF_IMMUTABLE)))
        let locked = Messages.fileRefused(
            subject, glob, .flagged(flags), "replace or delete it", glob: true)
        #expect(locked.hasSuffix("Run `chflags -h nouchg \(glob)` in Terminal."))
    }
}
