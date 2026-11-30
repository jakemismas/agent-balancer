import Core
import Foundation
import Testing

@testable import Core

private func output(_ data: Data) -> String { String(decoding: data, as: UTF8.self) }

/// What `uninstall` says when an access list, a lock or a folder mode keeps it from opening a
/// folder of the tool's, from clearing a launch file, from checking an entry where a label's
/// folder belongs, or from deleting a token file or a temporary: each text names commands that
/// clear the case, and once they have run as written on what the text names, a rerun finishes
/// or names what is left. The texts name only the label folders that are real folders, and `-h`
/// acts on a link itself, so a folder a link points to and its files keep their access lists.
extension PersonCommandsCLITests {
    static let launchStop =
        "A launch file could not be cleared, so the token files were kept. On each label's folder in `~/.agent-balancer/"
        + LaunchFiles.folder
        + "/` that is not a link, run `chmod -h -N` and `chmod -h 700`, and run `chmod -h -N` on each file directly in it. Run `chflags -h nouchg` first on any of them that is locked. Then run `agent-balancer uninstall` again. \(OwnList.each)"

    /// Adds an access list entry on `url` that denies its owner `rights`.
    func denyOwnerOf(_ url: URL, _ rights: String) throws {
        #expect(try runChmod(["+a", NSUserName() + " deny " + rights, url.path]) == 0, "\(rights)")
    }

    /// The entries directly in `folder`, by name only, or none when `folder` is not a real
    /// folder, so a link is never followed.
    func entries(in folder: URL) -> [URL] {
        var st = stat()
        guard lstat(folder.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR else { return [] }
        return ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
            .map { folder.appendingPathComponent($0) }
    }

    /// Whether `url` has an access list, read without following a link.
    func holdsAccessList(_ url: URL) -> Bool {
        guard let list = acl_get_link_np(url.path, ACL_TYPE_EXTENDED) else { return false }
        acl_free(UnsafeMutableRawPointer(list))
        return true
    }

    func launchRoot(_ cli: CLIHome) -> URL {
        LaunchFiles.rootURL(context: ToolContext(home: cli.home, ambient: [:]))
    }

    /// The label folders in the launch folder that are not a link, as the stop text names them.
    func realLabelFolders(_ cli: CLIHome) -> [URL] {
        entries(in: launchRoot(cli)).filter(isRealFolder)
    }

    func isRealFolder(_ url: URL) -> Bool {
        var st = stat()
        return lstat(url.path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFDIR
    }

    /// Clears the flags and access lists a test set under the data folder, so the home can be
    /// removed.
    func clearAccessLists(_ cli: CLIHome) {
        let folders =
            [
                cli.dataRoot, cli.dataRoot.appendingPathComponent(TokenPaths.folderName),
                launchRoot(cli),
            ]
            + entries(in: launchRoot(cli))
        clearMarks(folders + folders.dropFirst().flatMap(entries(in:)))
    }

    /// Runs the stop text's fix as written on what it names: each real label folder and each
    /// file directly in it. Returns how many files needed the command for Permission denied.
    func followLaunchStop(_ shown: String, _ cli: CLIHome) throws -> Int? {
        guard let fix = namedFix(shown, "could not be cleared") else { return nil }
        let folders = realLabelFolders(cli)
        return try follow(fix, folders: folders, files: folders.flatMap(entries(in:)))
    }

    @Test
    func
        aLaunchFileAnAccessListKeepsFromBeingClearedStopsWithChmodHNAndARerunFinishesOrStaysRefused()
        throws
    {
        let names = [
            "readattr on the file", "delete on the file", "delete_child", "inherited",
            "read,readattr on the file", "locked",
        ]
        for (which, name) in names.enumerated() {
            let cli = try setUp(token: Canary.realShapeToken())
            defer { cli.cleanup() }
            defer { clearAccessLists(cli) }
            _ = try cli.run(["run", "--print-command", "pool-a"])
            let launch = try #require(launchFiles(cli).first)
            let folder = launch.deletingLastPathComponent()
            switch which {
            case 0: try denyOwnerOf(launch, "readattr")
            case 1: try denyOwnerOf(launch, "delete")
            case 2: try denyOwnerOf(folder, "delete_child")
            case 3:
                // A launch file made after this inherits the entry, and so does a tombstone.
                try denyOwnerOf(folder, "readattr,file_inherit,only_inherit")
                _ = try cli.run(["run", "--print-command", "pool-a"])
            case 4: try denyOwnerOf(launch, "read,readattr")
            default: try lockEntry(launch)
            }
            let token = try TokenPaths.fileURL(
                context: ToolContext(home: cli.home, ambient: [:]), label: "pool-a")
            let stopped = try cli.run(["uninstall"], stdin: "uninstall\n")
            #expect(stopped.status == 1, "\(name)")
            #expect(output(stopped.stderr).contains("Error: " + Self.launchStop + "\n"), "\(name)")
            #expect(FileManager.default.fileExists(atPath: token.path), "\(name)")
            guard let denied = try followLaunchStop(output(stopped.stderr), cli) else {
                Issue.record("the stop names no fix: \(name)")
                continue
            }
            #expect(denied == (which == 4 ? 1 : 0), "\(name)")
            let again = try cli.run(["uninstall"], stdin: "uninstall\n")
            if denied > 0 {
                // No command named clears a list that also denies its owner `read`, and the
                // stop comes before the token files go.
                #expect(again.status == 1, "\(name)")
                #expect(
                    output(again.stderr).contains("Error: " + Self.launchStop + "\n"), "\(name)")
                #expect(FileManager.default.fileExists(atPath: token.path), "\(name)")
                continue
            }
            #expect(again.status == 0, "\(name)")
            #expect(!output(again.stderr).contains("could not be cleared"), "\(name)")
            #expect(!FileManager.default.fileExists(atPath: token.path), "\(name)")
        }
    }

    @Test func theLaunchStopTypedAsWrittenLeavesALinkedFolderAndItsFileTheirModeAndLists() throws {
        let cli = try setUp(token: Canary.realShapeToken())
        defer { cli.cleanup() }
        defer { clearAccessLists(cli) }
        _ = try cli.run(["run", "--print-command", "pool-a"])
        let launch = try #require(launchFiles(cli).first)
        // A folder of the user's outside the data folder, linked where a label's folder belongs.
        let shared = cli.home.appendingPathComponent("shared")
        try FileManager.default.createDirectory(
            at: shared, withIntermediateDirectories: false,
            attributes: [.posixPermissions: 0o755])
        let notes = shared.appendingPathComponent("notes.txt")
        try "mine".write(to: notes, atomically: false, encoding: .utf8)
        #expect(try runChmod(["+a", "user:nobody deny list,search,readattr", shared.path]) == 0)
        #expect(try runChmod(["+a", "user:nobody deny read", notes.path]) == 0)
        defer { clearMarks([shared, notes]) }
        let link = launchRoot(cli).appendingPathComponent("pool-b")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: shared)
        try denyOwnerOf(launch, "delete")

        let stopped = try cli.run(["uninstall"], stdin: "uninstall\n")
        #expect(stopped.status == 1)
        #expect(output(stopped.stderr).contains("Error: " + Self.launchStop + "\n"))
        #expect(try followLaunchStop(output(stopped.stderr), cli) == 0)
        // Its folder commands, `chmod -h 700` included, spare the link's folder even when a
        // person runs them on every entry there, as a glob does.
        let fix = try #require(namedFix(output(stopped.stderr), "could not be cleared"))
        for entry in entries(in: launchRoot(cli)) {
            for command in fix.folder {
                #expect(try runNamedCapturing(command + [entry.path]).status == 0)
            }
        }
        var st = stat()
        #expect(lstat(shared.path, &st) == 0 && st.st_mode & 0o777 == 0o755)
        #expect(holdsAccessList(shared) && holdsAccessList(notes))
        let again = try cli.run(["uninstall"], stdin: "uninstall\n")
        #expect(again.status == 1)
        #expect(output(again.stdout).contains("\n" + LaunchFiles.notFollowedEntriesText(1) + "\n"))
        let token = try TokenPaths.fileURL(
            context: ToolContext(home: cli.home, ambient: [:]), label: "pool-a")
        #expect(!FileManager.default.fileExists(atPath: token.path))
    }

    /// Each folder of the tool's whose access list denies its owner `list`, or that is wider than
    /// 0700, locked or not: the refusal is the literal text, each command it names runs as
    /// printed, its `chflags` first on a locked folder, and the rerun finishes.
    @Test func aFolderRefusedForItsListOrModeLockedOrNotIsNamedLiterallyAndEachCommandRuns() throws
    {
        for (which, mark) in (0..<4).flatMap({ w in
            ["list", "list, locked", "755, locked"].map { (w, $0) }
        }) {
            let cli = try setUp(token: Canary.realShapeToken())
            defer { cli.cleanup() }
            defer { clearAccessLists(cli) }
            _ = try cli.run(["run", "--print-command", "pool-a"])
            let typed = "~/.agent-balancer"
            let places: [(folder: URL, subject: String, place: String)] = [
                (cli.dataRoot, "The data folder", typed),
                (
                    cli.dataRoot.appendingPathComponent(TokenPaths.folderName), "The token folder",
                    typed + "/" + TokenPaths.folderName
                ),
                (launchRoot(cli), "The launch folder", typed + "/" + LaunchFiles.folder),
                (
                    launchRoot(cli).appendingPathComponent("pool-a"), "The launch folder",
                    typed + "/" + LaunchFiles.folder + "/pool-a"
                ),
            ]
            let item = places[which]
            let (p, wide, name) = (item.place, mark.hasPrefix("755"), item.place + " " + mark)
            if wide { chmod(item.folder.path, 0o755) } else { try denyOwnerOf(item.folder, "list") }
            if mark.hasSuffix("locked") { try lockEntry(item.folder) }
            let refused = try cli.run(["uninstall"], stdin: "uninstall\n")
            #expect(refused.status == 1, "\(name)")
            let said =
                wide
                ? "\(item.subject) `\(p)` is wider than 0700, so `uninstall` cannot check what the tool made in it. Nothing was removed. Run `chflags nouchg,nouappnd \(p)` first if it is locked, then `chmod 700 \(p)`, then run `agent-balancer uninstall` again."
                : "\(item.subject) `\(p)` cannot be opened or searched, so `uninstall` cannot check what the tool made in it. Nothing was removed. Run `chflags nouchg,nouappnd \(p)` first if it is locked, then `chmod -N \(p)`, then `chmod 700 \(p)`, then run `agent-balancer uninstall` again."
            #expect(output(refused.stderr) == "Error: " + said + "\n", "\(name)")
            // Each command the text names, run as written: the `chflags` first when the folder
            // is locked, and no `chmod` opens the folder.
            let commands = namedCommands(
                output(refused.stderr), "Nothing was removed", home: cli.home)
            #expect(commands.count == (wide ? 2 : 3), "\(name)")
            #expect(commands.first?.first == "chflags", "\(name)")
            try unlockNamed(commands)
            for command in commands where command.first == "chmod" {
                #expect(try runNamedCapturing(command).status == 0, "\(name): \(command)")
            }
            let again = try cli.run(["uninstall"], stdin: "uninstall\n")
            #expect(again.status == 0, "\(name)")
            let token = try TokenPaths.fileURL(
                context: ToolContext(home: cli.home, ambient: [:]), label: "pool-a")
            #expect(!FileManager.default.fileExists(atPath: token.path), "\(name)")
        }
    }

    @Test func anEntryThatCannotBeCheckedIsNamedWithAChmodThatSparesTheFolderALinkPointsTo()
        throws
    {
        let cli = try setUp(token: Canary.realShapeToken())
        defer { cli.cleanup() }
        let shared = cli.home.appendingPathComponent("shared")
        try FileManager.default.createDirectory(
            at: shared, withIntermediateDirectories: false,
            attributes: [.posixPermissions: 0o755])
        #expect(try runChmod(["+a", "user:nobody deny list,search,readattr", shared.path]) == 0)
        try NoFollowWriter(root: cli.dataRoot).prepare(folders: [LaunchFiles.folder])
        let link = launchRoot(cli).appendingPathComponent("pool-b")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: shared)
        // An entry on the link itself, so `lstat` cannot check it.
        #expect(try runChmod(["-h", "+a", NSUserName() + " deny readattr", link.path]) == 0)
        defer {
            _ = try? runChmod(["-h", "-N", link.path])
            _ = try? runChmod(["-N", shared.path])
        }

        let done = try cli.run(["uninstall"], stdin: "uninstall\n")
        #expect(done.status == 1)
        #expect(output(done.stdout).contains(Self.saidUnchecked(1)))
        #expect(try followUncheckedText(output(done.stdout), launchRoot(cli)) == 0)
        // The folder the link points to keeps its access list, and the rerun names the link.
        #expect(holdsAccessList(shared))
        let again = try cli.run(["uninstall"], stdin: "uninstall\n")
        #expect(again.status == 1)
        #expect(output(again.stdout).contains("\n" + LaunchFiles.notFollowedEntriesText(1) + "\n"))
        #expect(!output(again.stdout).contains("could not be checked"))
    }

    @Test func aLinkWhoseOwnListAlsoDeniesItsOwnerReadStaysRefusedAndItsTargetKeepsItsList()
        throws
    {
        let cli = try setUp(token: Canary.realShapeToken())
        defer { cli.cleanup() }
        let shared = cli.home.appendingPathComponent("shared")
        try FileManager.default.createDirectory(
            at: shared, withIntermediateDirectories: false,
            attributes: [.posixPermissions: 0o755])
        #expect(try runChmod(["+a", "user:nobody deny list,search,readattr", shared.path]) == 0)
        try NoFollowWriter(root: cli.dataRoot).prepare(folders: [LaunchFiles.folder])
        let link = launchRoot(cli).appendingPathComponent("pool-b")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: shared)
        // An entry on the link itself that also denies `read`, so `chmod -h -N` cannot open it.
        #expect(try runChmod(["-h", "+a", NSUserName() + " deny read,readattr", link.path]) == 0)
        defer {
            // `unlink` follows nothing, and the folder is the test's own.
            _ = unlink(link.path)
            _ = try? runChmod(["-N", shared.path])
        }

        let done = try cli.run(["uninstall"], stdin: "uninstall\n")
        #expect(done.status == 1)
        #expect(output(done.stdout).contains(Self.saidUnchecked(1)))
        let commands = namedCommands(
            output(done.stdout), "could not be checked", home: URL(fileURLWithPath: "/"))
        #expect(commands == [["chmod", "-h", "-N"]])
        // The one named command, run as printed on each entry there, fails on the link.
        for entry in entries(in: launchRoot(cli)) {
            #expect(try runNamedCapturing(commands[0] + [entry.path]).status != 0)
        }
        #expect(holdsAccessList(shared))
        let again = try cli.run(["uninstall"], stdin: "uninstall\n")
        #expect(again.status == 1)
        #expect(output(again.stdout).contains(Self.saidUnchecked(1)))
        #expect(holdsAccessList(shared))
    }

    /// Each case that keeps `uninstall` from its pick lock, set in a test home: the mode, an
    /// access list or a lock on `locks/`, and a lock, an access list or a missing file that
    /// cannot be made for the lock file. The text names the folder or the file and the commands
    /// that clear the case; run as printed, the rerun passes the lock step and finishes.
    @Test func eachCaseThatKeepsUninstallFromThePickLockIsClearedByTheCommandsItsTextNames()
        throws
    {
        let folder = "~/.agent-balancer/locks"
        let file = folder + "/pick.lock"
        let cases: [(mark: String, said: String)] = [
            (
                "755",
                "The folder `\(folder)` is wider than 0700, so `uninstall` cannot check what the tool made in it. Nothing was removed. Run `chflags nouchg,nouappnd \(folder)` first if it is locked, then `chmod 700 \(folder)`, then run `agent-balancer uninstall` again."
            ),
            (
                "list",
                "The folder `\(folder)` cannot be opened or searched, so `uninstall` cannot check what the tool made in it. Nothing was removed. Run `chflags nouchg,nouappnd \(folder)` first if it is locked, then `chmod -N \(folder)`, then `chmod 700 \(folder)`, then run `agent-balancer uninstall` again."
            ),
            (
                "file locked",
                "Refused `\(file)`: it has the `uchg` flag set, so the tool cannot open the lock file. Run `chflags nouchg \(file)` in Terminal."
            ),
            (
                "missing, folder locked",
                "Refused `\(file)`: it is missing and could not be made in `\(folder)`. Run `chflags nouchg,nouappnd \(folder)` first if it is locked, then `chmod -N \(folder)`, then `chmod 700 \(folder)` in Terminal."
            ),
            (
                "write,readattr",
                "Refused `\(file)`: it cannot be checked, so the tool cannot tell whether it can open the lock file. Run `chmod -h -N \(file)` in Terminal. \(OwnList.one)"
            ),
        ]
        for item in cases {
            let cli = try setUp(token: Canary.realShapeToken())
            defer { cli.cleanup() }
            defer { clearAccessLists(cli) }
            _ = try cli.run(["run", "--print-command", "pool-a"])
            let locks = cli.dataRoot.appendingPathComponent("locks")
            let lock = locks.appendingPathComponent("pick.lock")
            #expect(FileManager.default.fileExists(atPath: lock.path), "\(item.mark)")
            defer { clearMarks([locks, lock]) }
            switch item.mark {
            case "755": chmod(locks.path, 0o755)
            case "list": try denyOwnerOf(locks, "list")
            case "file locked": try lockEntry(lock)
            case "missing, folder locked":
                try FileManager.default.removeItem(at: lock)
                try lockEntry(locks)
            default: try denyOwnerOf(lock, item.mark)
            }
            let refused = try cli.run(["uninstall"], stdin: "uninstall\n")
            #expect(refused.status == 1, "\(item.mark)")
            let shown = output(refused.stdout) + output(refused.stderr)
            #expect(shown.contains("Error: " + item.said + "\n"), "\(item.mark): \(shown)")
            let commands = namedCommands(shown, "Error: ", home: cli.home)
            #expect(!commands.isEmpty, "\(item.mark)")
            for command in commands {
                if command.first == "chflags", let last = command.last,
                    !isLocked(URL(fileURLWithPath: last))
                {
                    continue
                }
                let done = try runNamedCapturing(command)
                #expect(done.status == 0, "\(item.mark): \(command) \(done.error)")
            }
            let again = try cli.run(["uninstall"], stdin: "uninstall\n")
            #expect(again.status == 0, "\(item.mark): \(output(again.stderr))")
            let token = try TokenPaths.fileURL(
                context: ToolContext(home: cli.home, ambient: [:]), label: "pool-a")
            #expect(!FileManager.default.fileExists(atPath: token.path), "\(item.mark)")
        }
    }

    /// `locks/` its owner cannot search keeps a command other than `uninstall` from checking the
    /// lock file: the text names the folder and its commands, and run as printed, the rerun goes on.
    @Test func aLocksFolderItsOwnerCannotSearchIsNamedWithItsCommandsByRemove() throws {
        let cli = try setUp(token: Canary.realShapeToken())
        defer { cli.cleanup() }
        _ = try cli.run(["run", "--print-command", "pool-a"])
        let folder = "~/.agent-balancer/locks"
        let locks = cli.dataRoot.appendingPathComponent("locks")
        #expect(chmod(locks.path, 0o600) == 0)
        defer { chmod(locks.path, 0o700) }
        let refused = try cli.run(["remove", "pool-a"])
        #expect(refused.status == 1)
        let shown = output(refused.stdout) + output(refused.stderr)
        let said =
            "Error: Refused `\(folder)`: it cannot be opened or searched. Run `chflags nouchg,nouappnd \(folder)` first if it is locked, then `chmod -N \(folder)`, then `chmod 700 \(folder)` in Terminal.\n"
        #expect(shown.contains(said), "\(shown)")
        let commands = namedCommands(shown, "Error: ", home: cli.home)
        #expect(commands.count == 3)
        // The folder is not locked, so only the two `chmod` commands run.
        for command in commands where command.first == "chmod" {
            #expect(try runNamedCapturing(command).status == 0, "\(command)")
        }
        let again = try cli.run(["remove", "pool-a"])
        #expect(again.status == 0, "\(output(again.stderr))")
    }

    @Test func aTokenFolderWhoseAccessListDeniesDeleteIsNamedWithChmodHNAndARerunDeletesItsFile()
        throws
    {
        for mark in ["delete_child", "lock", "lock on the file"] {
            let cli = try setUp(token: Canary.realShapeToken())
            defer { cli.cleanup() }
            defer { clearAccessLists(cli) }
            let file = try TokenPaths.fileURL(
                context: ToolContext(home: cli.home, ambient: [:]), label: "pool-a")
            let folder = file.deletingLastPathComponent()
            switch mark {
            case "delete_child": try denyOwnerOf(folder, "delete_child")
            case "lock": try lockEntry(folder)
            default: try lockEntry(file)
            }
            let done = try cli.run(["uninstall"], stdin: "uninstall\n")
            #expect(done.status == 1, "\(mark)")
            #expect(output(done.stdout).contains("\n" + Self.tokenText(1) + "\n"), "\(mark)")
            let fix = try #require(namedFix(output(done.stdout), "token files could not"))
            #expect(try follow(fix, folders: [folder], files: entries(in: folder)) == 0)
            let again = try cli.run(["uninstall"], stdin: "uninstall\n")
            #expect(again.status == 0, "\(mark)")
            #expect(!FileManager.default.fileExists(atPath: file.path), "\(mark)")
        }
    }

    @Test func aTokenFolderWhoseAccessListDeniesDeleteKeepsATemporaryUntilTheNamedChmodRuns()
        throws
    {
        let cli = try setUp(token: Canary.realShapeToken())
        defer { cli.cleanup() }
        defer { clearAccessLists(cli) }
        let file = try TokenPaths.fileURL(
            context: ToolContext(home: cli.home, ambient: [:]), label: "pool-a")
        let folder = file.deletingLastPathComponent()
        // What a token write stopped before its rename leaves: the whole file under a temporary name.
        let temporary = folder.appendingPathComponent(".tmp-0123456789abcdef")
        try FileManager.default.moveItem(at: file, to: temporary)
        try denyOwnerOf(folder, "delete_child")
        let done = try cli.run(["uninstall"], stdin: "uninstall\n")
        #expect(done.status == 1)
        #expect(
            output(done.stdout).contains("\n" + Self.temporariesText(Self.tokenTemporary) + "\n"))
        let fix = try #require(namedFix(output(done.stdout), "temporary files could not"))
        #expect(try follow(fix, folders: [folder], files: [temporary]) == 0)
        let again = try cli.run(["uninstall"], stdin: "uninstall\n")
        #expect(again.status == 0)
        #expect(!FileManager.default.fileExists(atPath: temporary.path))
    }

    /// The temporary files a person runs the file command on for the closing text, as a shell
    /// expands what it names: a file is itself, a folder its `.tmp-*` files, and the launch
    /// folder every `*/.tmp-*` in it, through a link too, as a glob goes. Read with `readdir`.
    func temporariesNamed(_ shown: String, _ cli: CLIHome) -> [URL] {
        let line = shown.split(separator: "\n").first { $0.contains("temporary files could not") }
        let named = (line ?? "").split(separator: "`", omittingEmptySubsequences: false)
            .enumerated().filter { $0.offset % 2 == 1 && $0.element.hasPrefix("~/") }
            .map { cli.home.path + String($0.element.dropFirst()) }
        func listed(_ folder: String) -> [String] {
            ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).sorted()
                .map { folder + "/" + $0 }
        }
        let launch = launchRoot(cli).path
        return named.flatMap { path -> [String] in
            let place = path.hasSuffix("/") ? String(path.dropLast()) : path
            if URL(fileURLWithPath: place).lastPathComponent.hasPrefix(".tmp-") { return [place] }
            let folders = place == launch ? listed(place) : [place]
            return folders.flatMap(listed).filter {
                URL(fileURLWithPath: $0).lastPathComponent.hasPrefix(".tmp-")
            }
        }.map { URL(fileURLWithPath: $0) }
    }

    @Test func theTemporariesTextNamesEachFileByItsPathSoAFileInALinkedFolderKeepsItsList()
        throws
    {
        let cli = try setUp(token: Canary.realShapeToken())
        defer { cli.cleanup() }
        defer { clearAccessLists(cli) }
        _ = try cli.run(["run", "--print-command", "pool-a"])
        let shared = cli.home.appendingPathComponent("shared")
        try FileManager.default.createDirectory(
            at: shared, withIntermediateDirectories: false,
            attributes: [.posixPermissions: 0o755])
        let notes = shared.appendingPathComponent(".tmp-00000000000000aa")
        try "mine".write(to: notes, atomically: false, encoding: .utf8)
        #expect(try runChmod(["+a", "user:nobody deny read", notes.path]) == 0)
        defer { clearMarks([notes]) }
        try FileManager.default.createSymbolicLink(
            at: launchRoot(cli).appendingPathComponent("pool-b"), withDestinationURL: shared)
        // A temporary a launch write left in pool-a's folder, which an access list keeps.
        let label = launchRoot(cli).appendingPathComponent("pool-a")
        let temporary = label.appendingPathComponent(".tmp-0123456789abcdef")
        try "{}".write(to: temporary, atomically: false, encoding: .utf8)
        try denyOwnerOf(temporary, "delete")
        let done = try cli.run(["uninstall"], stdin: "uninstall\n")
        #expect(done.status == 1)
        let shown = output(done.stdout)
        let typed = "~/.agent-balancer/" + LaunchFiles.folder + "/pool-a/.tmp-0123456789abcdef"
        #expect(shown.contains("\n" + Self.temporariesText(typed) + "\n"))
        let fix = try #require(namedFix(shown, "temporary files could not"))
        // The fix run on what the text names and on each folder that holds one: the file in the
        // folder the link points to keeps its list.
        let files = temporariesNamed(shown, cli)
        #expect(files.map(\.path) == [temporary.path])
        let holders = Set(files.map { $0.deletingLastPathComponent().path }).sorted()
            .map { URL(fileURLWithPath: $0) }
        #expect(try follow(fix, folders: holders, files: files) == 0)
        #expect(holdsAccessList(notes))
        let again = try cli.run(["uninstall"], stdin: "uninstall\n")
        #expect(again.status == 1)
        #expect(!output(again.stdout).contains("temporary files could not"))
        #expect(!FileManager.default.fileExists(atPath: temporary.path))
        #expect(holdsAccessList(notes))
    }
}
