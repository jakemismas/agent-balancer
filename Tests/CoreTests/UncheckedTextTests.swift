import Foundation
import Testing

@testable import Core

/// Each text for an entry `lstat` cannot check, or for a count or list that may hold one, names
/// `chmod -h -N`, which acts on the entry itself, never plain `chmod -N`, which acts on what a
/// link points to, and ends with the sentence that no command named there clears a list that
/// also denies its owner `read`. A text for a file `lstat` showed is a regular file of the user's
/// names plain `chmod -N` and no Permission denied.
struct UncheckedTextTests {
    /// Runs `tool` with `arguments` and returns its exit status.
    private func runTool(_ tool: String, _ arguments: [String]) throws -> Int32 {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: tool)
        task.arguments = arguments
        task.standardError = Pipe()
        try task.run()
        task.waitUntilExit()
        return task.terminationStatus
    }

    @Test func theSentenceNamesTheModeAsASecondCauseAndItsFixAndTheFixClearsAFileAtModeZero()
        throws
    {
        for sentence in [Messages.ownListBlocksOne, Messages.ownListBlocksEach] {
            #expect(sentence.contains("`chmod -h 600`") && sentence.contains("`chmod -h 700`"))
            #expect(sentence.contains("`readlink`") && sentence.contains("plain `chmod -N`"))
            #expect(sentence.contains("mode that denies you read"))
        }
        let t = try TestHome()
        let file = t.home.appendingPathComponent("entry.json").path
        let folder = t.home.appendingPathComponent("entry-folder").path
        try Data("{}".utf8).write(to: URL(fileURLWithPath: file))
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        // The sentence's first step fails on an entry at mode 000 that has no access list.
        for (path, mode, fix) in [(file, 0o600, "600"), (folder, 0o700, "700")] {
            #expect(chmod(path, 0) == 0)
            #expect(try runTool("/bin/chmod", ["-h", "-N", path]) != 0, "\(path)")
            #expect(try runTool("/bin/chmod", ["-h", fix, path]) == 0)
            #expect(try runTool("/bin/chmod", ["-h", "-N", path]) == 0)
            var st = stat()
            #expect(lstat(path, &st) == 0 && Int(st.st_mode & 0o777) == mode)
        }
        // `readlink` prints nothing for a file that is no link, and plain `chmod -N` acts on it.
        #expect(try runTool("/usr/bin/readlink", [file]) == 1)
        #expect(try runTool("/bin/chmod", ["-N", file]) == 0)
    }

    /// The `chmod` and `chflags` commands of `text` in backticks, with `place` for `~`, run in
    /// the order printed; each exits 0 on `entry`, which stands for every path they name.
    private func runPrinted(_ text: String, entry: String, place: String) throws -> [String] {
        let spans = OwnList.cut(text).split(separator: "`", omittingEmptySubsequences: false)
            .enumerated().filter { $0.offset % 2 == 1 }.map { String($0.element) }
        var ran: [String] = []
        for span in spans where span.hasPrefix("chmod ") || span.hasPrefix("chflags ") {
            let words = span.split(separator: " ").map(String.init)
            let arguments = words.dropFirst().map { word -> String in
                word.hasPrefix("~") || word.contains("<") ? entry : word
            }
            let tool = words[0] == "chflags" ? "/usr/bin/chflags" : "/bin/chmod"
            #expect(try runTool(tool, Array(arguments)) == 0, "\(span)")
            ran.append(span)
        }
        return ran
    }

    /// Like `runPrinted`, for a state the tool really refused: a `chflags` that the text offers
    /// only "if it is locked" may fail on an entry that is not locked, and every other command
    /// must exit 0.
    private func runRefusedState(_ text: String, entry: String) throws {
        let spans = OwnList.cut(text).split(separator: "`", omittingEmptySubsequences: false)
            .enumerated().filter { $0.offset % 2 == 1 }.map { String($0.element) }
        for span in spans where span.hasPrefix("chmod ") || span.hasPrefix("chflags ") {
            let words = span.split(separator: " ").map(String.init)
            let arguments = words.dropFirst().map { word -> String in
                word.hasPrefix("~") || word.contains("<") ? entry : word
            }
            let flags = words[0] == "chflags"
            let status = try runTool(flags ? "/usr/bin/chflags" : "/bin/chmod", Array(arguments))
            #expect(status == 0 || (flags && text.contains("if it is locked")), "\(span)")
        }
    }

    private func denyReadattr(_ path: String) throws {
        #expect(try runTool("/bin/chmod", ["+a", "\(NSUserName()) deny readattr", path]) == 0)
    }

    /// The data folder of a test home, private, with its `locks` folder made.
    private func dataFolder(_ t: TestHome) throws -> (root: URL, locks: URL) {
        let root = t.context.dataRoot
        let locks = root.appendingPathComponent("locks")
        try FileManager.default.createDirectory(
            at: locks, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        #expect(chmod(root.path, 0o700) == 0)
        return (root, locks)
    }

    /// The tool is run again after the printed commands: `doctor` finds nothing in the folder, and
    /// a lock is taken again, instead of the commands only exiting 0.
    @Test func theToolRunsAgainAfterEachPrintedCommandThatATestHomeCanHold() throws {
        // A folder that cannot be opened: its text names `chflags`, `chmod -N` and `chmod 700`.
        do {
            let t = try TestHome()
            let (_, locks) = try dataFolder(t)
            #expect(DoctorChecks.accessListProblems(context: t.context).isEmpty)
            #expect(chmod(locks.path, 0) == 0)
            defer { _ = chmod(locks.path, 0o700) }
            let place = NoFollowWriter.place(Layout.locksFolders)
            let said = DoctorChecks.accessListProblems(context: t.context)
            #expect(said.contains(Messages.doctorFolderProblem(place, .cannotOpen)), "\(said)")
            try runRefusedState(Messages.doctorFolderProblem(place, .cannotOpen), entry: locks.path)
            #expect(DoctorChecks.accessListProblems(context: t.context).isEmpty)
        }
        // A folder whose own list denies `readattr` is refused for its list, and `chmod -N`
        // clears it. The `chflags -h` of the cannot-check text fails on it, as that text allows.
        do {
            let t = try TestHome()
            let (_, locks) = try dataFolder(t)
            try denyReadattr(locks.path)
            defer { _ = try? runTool("/bin/chmod", ["-h", "-N", locks.path]) }
            let place = NoFollowWriter.place(Layout.locksFolders)
            let said = DoctorChecks.accessListProblems(context: t.context)
            #expect(said == [Messages.doctorFolderShared(place, locked: false)], "\(said)")
            #expect(try runTool("/usr/bin/chflags", ["-h", "nouchg,nouappnd", locks.path]) != 0)
            try runRefusedState(said[0], entry: locks.path)
            #expect(DoctorChecks.accessListProblems(context: t.context).isEmpty)
        }
        // A lock file at mode 000 is refused with `chmod -N` and `chmod 600`, and the lock is
        // taken after them.
        do {
            let t = try TestHome()
            let (_, locks) = try dataFolder(t)
            let writer = NoFollowWriter(root: t.context.dataRoot)
            try #require(try writer.acquireLock(folders: ["locks"], name: "pick.lock", wait: 0))
                .release()
            let file = locks.appendingPathComponent("pick.lock").path
            #expect(chmod(file, 0) == 0)
            defer { _ = chmod(file, 0o600) }
            let place = NoFollowWriter.place(["locks", "pick.lock"])
            do {
                _ = try writer.acquireLock(folders: ["locks"], name: "pick.lock", wait: 0)
                Issue.record("a lock file at mode 000 was opened")
            } catch let error as ToolError {
                #expect(error.message == Messages.lockFileNotOpened(place), "\(error.message)")
                try runRefusedState(error.message, entry: file)
            }
            let again = try writer.acquireLock(folders: ["locks"], name: "pick.lock", wait: 0)
            #expect(again != nil)
            again?.release()
        }
        // A token file at mode 000: `chmod -h 600` clears it, and the file reads again.
        do {
            let t = try TestHome()
            let (root, _) = try dataFolder(t)
            let reader = NoFollowReader(root: root)
            try NoFollowWriter(root: root).put(Data("{}".utf8), folders: ["locks"], name: "a.json")
            let file = root.appendingPathComponent("locks/a.json").path
            #expect(chmod(file, 0) == 0)
            defer { _ = chmod(file, 0o600) }
            #expect(throws: (any Error).self) {
                try reader.read(folders: ["locks"], name: "a.json")
            }
            #expect(try runTool("/bin/chmod", ["-h", "600", file]) == 0)
            #expect(try reader.read(folders: ["locks"], name: "a.json") == Data("{}".utf8))
        }
    }

    @Test func eachChangedTextNamesItsCausesAndItsCommandsRunAsPrinted() throws {
        let t = try TestHome()
        let folder = t.home.appendingPathComponent("folder").path
        let file = t.home.appendingPathComponent("lock.lock").path
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        try Data().write(to: URL(fileURLWithPath: file))
        // 2: a check that fails for a reason no list causes names that reason too.
        let item = Messages.uncheckedItem("settings.json", folder)
        #expect(item.contains("deny you search") && item.contains("`readattr`"))
        // 3: the open showed a regular file, so the text does not call it a link and names plain chmod.
        let regular = Messages.lockFileUnchecked(file, openedAsFile: true)
        #expect(
            !regular.contains("may be a link")
                && regular.hasSuffix("`chmod -N \(file)` in Terminal."))
        #expect(!regular.contains("`chmod -h"))
        #expect(try runPrinted(regular, entry: file, place: folder) == ["chmod -N \(file)"])
        let unknown = Messages.lockFileUnchecked(file)
        #expect(unknown.contains("`chmod -h -N \(file)`") && unknown.hasSuffix(OwnList.one))
        // 5: a flag may hold the folder, so `chflags` goes first and runs on it.
        for problem in [NoFollowWriter.FolderProblem.cannotCheck, .cannotOpen] {
            let text = Messages.doctorFolderProblem(folder, problem)
            let ran = try runPrinted(text, entry: folder, place: folder)
            #expect(
                ran.first?.hasPrefix("chflags ") == true
                    && ran.first?.contains("nouchg,nouappnd") == true, "\(problem)")
            #expect(text.contains("first if it is locked") || text.contains("first, then"))
        }
        // 6: the "could not be checked" branch names the folder's mode too.
        let left = LaunchFiles.notDiscardedText(
            label: "pool-a", leaseId: "0a", holdsToken: true, checked: false, command: "run",
            rerun: "agent-balancer run pool-a")
        let place = "~/.agent-balancer/" + LaunchFiles.folder + "/pool-a"
        #expect(left.contains("`chmod -h 700 \(place)`"))
        // 7: on a full disk no lock or permission command helps.
        let full = LaunchFiles.notClearedForRemoveText(
            label: "pool-a", kept: TokenAccounts.Kept.after(tokenFile: true, account: true))
        #expect(
            full.contains(
                "If the disk is full, no lock or permission command below helps: free space on it first."
            ))
    }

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
                #expect(!OwnList.cut(text).contains("`chmod -N"), "\(name)")
                #expect(
                    !OwnList.cut(text).contains("chmod -N` if")
                        && !OwnList.cut(text).contains("chmod -N` where"))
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
