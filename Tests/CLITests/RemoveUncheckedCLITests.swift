import Core
import Foundation
import Testing

@testable import Core

private func said(_ data: Data) -> String { String(decoding: data, as: UTF8.self) }

/// Runs `/bin/chmod` with `arguments` and returns its exit status.
private func runChmodTool(_ arguments: [String]) throws -> Int32 {
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/bin/chmod")
    task.arguments = arguments
    try task.run()
    task.waitUntilExit()
    return task.terminationStatus
}

/// `remove` with a launch file, or a label's launch folder, that it cannot check: it stops before
/// it deletes anything and exits 1 with the token file and the account kept, and its text names
/// the label's launch folder and the commands that let it check again. Once they run as written,
/// a rerun finishes and no launch file of the label holds the token.
extension PersonCommandsCLITests {
    static let removePlace = "~/.agent-balancer/" + LaunchFiles.folder + "/pool-a"

    /// The cause the writer names when it cannot make a file in the launch folder.
    static func folderCause(_ mark: String) -> String {
        switch mark {
        case "500 on the folder":
            return Messages.folderNotWritable(removePlace) + " "
        case "lock on the folder":
            return
                "Refused `\(removePlace)`: it has the `uchg` flag set, so the tool cannot make and delete what it writes in it. Run `chflags nouchg \(removePlace)` in Terminal. "
        default: return ""
        }
    }

    /// What a stop says when it comes before anything is deleted.
    static let nothingDeleted = " Nothing was deleted."

    static func removeUncheckedFiles(_ count: Int, _ kept: String = nothingDeleted) -> String {
        "\(count) launch files of 'pool-a' could not be checked and may hold a token.\(kept) Run `chmod -h -N "
            + removePlace
            + "`, and run `chmod -h -N` on each file directly in it. Run `chflags -h nouchg,nouappnd "
            + removePlace
            + "` first if it is locked. Then run `agent-balancer remove pool-a` again. \(OwnList.each)"
    }

    static let removeFolderUnopened =
        "The launch folder `" + removePlace
        + "` cannot be opened or searched, so `remove` cannot check whether a launch file in it holds a token. Nothing was deleted. Run `chmod -N "
        + removePlace + "`, then `chmod 700 " + removePlace + "`, and `chflags nouchg,nouappnd "
        + removePlace + "` first if it is locked, then run `agent-balancer remove pool-a` again."

    static let removeFolderUnchecked =
        "The launch folder `" + removePlace
        + "` cannot be checked, so `remove` cannot tell what it is or whether a launch file in it holds a token. Nothing was deleted. Run `chmod -h -N "
        + removePlace + "`, then `chmod -h 700 " + removePlace
        + "`, then run `agent-balancer remove pool-a` again. \(OwnList.one)"

    /// What the writer says when it refuses the folder at `place` for `why`.
    static func writerRefusal(_ place: String, _ why: String) -> String {
        switch why {
        case "link":
            return
                "Refused `\(place)`: it is a link or not a folder, and the tool never follows a link. Move what is there out of the way, or move the folder a link points to back in its place."
        case "wide":
            return
                "Refused `\(place)`: it is wider than 0700. Run `chflags nouchg,nouappnd \(place)` first if it is locked, then `chmod 700 \(place)` in Terminal."
        case "shared":
            return
                "Refused `\(place)`: its access list lets another user or group in, or cannot be read. Run `chflags nouchg,nouappnd \(place)` first if it is locked, then `chmod -N \(place)` in Terminal."
        default:
            return
                "Refused `\(place)`: it cannot be opened or searched. Run `chflags nouchg,nouappnd \(place)` first if it is locked, then `chmod -N \(place)`, then `chmod 700 \(place)` in Terminal."
        }
    }

    func removeTokenFile(_ cli: CLIHome) throws -> URL {
        try TokenPaths.fileURL(context: ToolContext(home: cli.home, ambient: [:]), label: "pool-a")
    }

    func registryHoldsPoolA(_ cli: CLIHome) throws -> Bool {
        try ConfigStore(context: ToolContext(home: cli.home, ambient: [:])).load()?
            .account("pool-a") != nil
    }

    /// How many launch files under the data folder hold `secret`.
    func launchFilesHolding(_ cli: CLIHome, _ secret: String) -> Int {
        launchFiles(cli).filter {
            ((try? String(contentsOf: $0, encoding: .utf8)) ?? "").contains(secret)
        }.count
    }

    /// How many files directly in `folder` hold `secret`.
    func filesHolding(_ folder: URL, _ secret: String) -> Int {
        entries(in: folder).filter {
            ((try? String(contentsOf: $0, encoding: .utf8)) ?? "").contains(secret)
        }.count
    }

    /// How many leases `pool-a` holds, open or not.
    func poolALeases(_ cli: CLIHome) throws -> Int {
        try LeaseStore(context: ToolContext(home: cli.home, ambient: [:]))
            .current(now: Date(), leaseMinutes: 525_600).filter { $0.label == "pool-a" }.count
    }

    /// The spans of `shown` in backticks.
    func spans(_ shown: String) -> [String] {
        OwnList.cut(shown).split(separator: "`", omittingEmptySubsequences: false).enumerated()
            .filter { $0.offset % 2 == 1 }.map { String($0.element) }
    }

    /// Whether `url` has a flag set that keeps `chmod` and a delete off it, the user's lock or
    /// append-only flag, read without following a link.
    func isFlagged(_ url: URL) -> Bool {
        var st = stat()
        return lstat(url.path, &st) == 0
            && st.st_flags & UInt32(UF_IMMUTABLE | UF_APPEND) != 0
    }

    /// Runs each `chflags` command of `commands` whose last word names an entry that is locked,
    /// as the texts say to run it first.
    func unlockNamed(_ commands: [[String]]) throws {
        for unlock in commands where unlock.first == "chflags" {
            guard let last = unlock.last, isFlagged(URL(fileURLWithPath: last)) else { continue }
            let done = try runNamedCapturing(unlock)
            #expect(done.status == 0, "\(unlock): \(done.error)")
        }
    }

    /// Does what the stop for launch files says, as a person reads it: the `chflags` on the folder
    /// first when it is locked, the folder command, then the file command on each file directly in
    /// it. Returns how many files the file command said Permission denied on.
    func followRemoveStop(_ shown: String, _ cli: CLIHome) throws -> Int? {
        let named = namedCommands(shown, "could not be checked", home: cli.home)
        let commands = named.filter { $0.first == "chmod" }
        guard commands.count == 2, commands[0].count == 4, let path = commands[0].last else {
            return nil
        }
        try unlockNamed(named)
        let done = try runNamedCapturing(commands[0])
        #expect(done.status == 0, "\(done.error)")
        return try entries(in: URL(fileURLWithPath: path)).filter {
            try runOrDenied(commands[1], $0)
        }.count
    }

    /// Runs `remove pool-a` again after a fix whose command said Permission denied: it stops
    /// with the same text, keeps the account and removes nothing more.
    func expectRemoveStaysRefused(_ cli: CLIHome, _ text: String, _ name: String) throws {
        let left = everyPath(under: cli.home)
        let again = try cli.run(["remove", "pool-a"])
        #expect(again.status == 1, "\(name)")
        #expect(said(again.stderr).contains("Error: " + text + "\n"), "\(name)")
        #expect(left.isSubset(of: everyPath(under: cli.home)), "\(name)")
        #expect(try registryHoldsPoolA(cli), "\(name)")
    }

    /// Runs each command a folder stop names, as written: its `chflags` first when the folder it
    /// names is locked, then its two `chmod` commands in order, up to one that says Permission
    /// denied, the case for which the texts name no other command. Returns whether one did.
    func followFolderStop(_ shown: String, _ cli: CLIHome, marker: String = "launch folder")
        throws -> Bool?
    {
        let named = namedCommands(shown, marker, home: cli.home)
        let commands = named.filter { $0.first == "chmod" }
        guard commands.count == 2 else { return nil }
        try unlockNamed(named)
        for command in commands {
            let done = try runNamedCapturing(command)
            if done.status != 0, done.error.contains("Permission denied") { return true }
            #expect(done.status == 0, "\(command): \(done.error)")
        }
        return false
    }

    @Test func aLaunchFileThatCannotBeCheckedStopsRemoveUntilItsAccessListIsCleared() throws {
        let secret = Canary.realShapeToken()
        let cli = try setUp(token: secret)
        defer { cli.cleanup() }
        _ = try cli.run(["run", "--print-command", "pool-a"])
        let launch = try #require(launchFiles(cli).first)
        try denyAttributes(launch)
        defer { clearMarks([launch]) }
        let token = try removeTokenFile(cli)

        let stopped = try cli.run(["remove", "pool-a"])
        #expect(stopped.status == 1)
        #expect(said(stopped.stderr).contains("Error: " + Self.removeUncheckedFiles(1) + "\n"))
        #expect(!said(stopped.stdout).contains("the tool did not make them"))
        #expect(FileManager.default.fileExists(atPath: token.path))
        #expect(try registryHoldsPoolA(cli))

        #expect(try removeAccessList(launch) == 0)
        let again = try cli.run(["remove", "pool-a"])
        #expect(again.status == 0)
        #expect(!FileManager.default.fileExists(atPath: token.path))
        #expect(try registryHoldsPoolA(cli) == false)
        let holding = launchFilesHolding(cli, secret)
        #expect(holding == 0)
    }

    @Test func theRemoveStopNamesAChmodThatLetsARerunCheckEachLaunchFileAndFinishOrStaysRefused()
        throws
    {
        let cases: [(rights: String, flag: String?, denied: Int)] = [
            ("readattr", nil, 0), ("read,readattr", nil, 1), ("inherited", nil, 0),
            ("readattr", "uchg", 0), ("readattr", "uappnd", 0),
        ]
        for item in cases {
            let name = item.rights + " " + (item.flag ?? "")
            let secret = Canary.realShapeToken()
            let cli = try setUp(token: secret)
            defer { cli.cleanup() }
            defer { clearAccessLists(cli) }
            _ = try cli.run(["run", "--print-command", "pool-a"])
            let launch = try #require(launchFiles(cli).first)
            let folder = launch.deletingLastPathComponent()
            if item.rights == "inherited" {
                // A launch file made after this inherits the entry, and so does each tombstone.
                try denyOwnerOf(folder, "readattr,file_inherit,only_inherit")
                _ = try cli.run(["run", "--print-command", "pool-a"])
            } else {
                try denyOwnerOf(launch, item.rights)
            }
            if let flag = item.flag {
                #expect(try runNamedCapturing(["chflags", flag, folder.path]).status == 0)
            }
            defer { _ = try? runNamedCapturing(["chflags", "nouchg,nouappnd", folder.path]) }
            let token = try removeTokenFile(cli)

            let stopped = try cli.run(["remove", "pool-a"])
            #expect(stopped.status == 1, "\(name)")
            #expect(
                said(stopped.stderr).contains("Error: " + Self.removeUncheckedFiles(1) + "\n"),
                "\(name)")
            #expect(FileManager.default.fileExists(atPath: token.path), "\(name)")
            guard let denied = try followRemoveStop(said(stopped.stderr), cli) else {
                Issue.record("the stop names no fix: \(name)")
                continue
            }
            #expect(denied == item.denied, "\(name)")
            if denied > 0 {
                try expectRemoveStaysRefused(cli, Self.removeUncheckedFiles(1), name)
                #expect(FileManager.default.fileExists(atPath: token.path), "\(name)")
                continue
            }
            let again = try cli.run(["remove", "pool-a"])
            #expect(again.status == 0, "\(name)")
            #expect(!FileManager.default.fileExists(atPath: token.path), "\(name)")
            #expect(try registryHoldsPoolA(cli) == false, "\(name)")
            let holding = launchFilesHolding(cli, secret)
            #expect(holding == 0, "\(name)")
        }
    }

    @Test func aLaunchFolderRemoveCannotListOrSearchStopsItUntilTheNamedChmodRunsOrStaysRefused()
        throws
    {
        let cases: [(mark: String, flag: String?, said: String, denied: Bool)] = [
            ("search", nil, Self.removeFolderUnopened, false),
            ("list", nil, Self.removeFolderUnopened, false),
            ("600", nil, Self.removeFolderUnopened, false),
            ("300", nil, Self.removeFolderUnopened, false),
            ("search", "uchg", Self.removeFolderUnopened, false),
            ("search", "uappnd", Self.removeFolderUnopened, false),
            ("readattr", nil, Self.removeFolderUnchecked, false),
            ("search,readattr", nil, Self.removeFolderUnchecked, false),
            ("list,readattr", nil, Self.removeFolderUnchecked, true),
        ]
        for item in cases {
            let name = item.mark + " " + (item.flag ?? "")
            let secret = Canary.realShapeToken()
            let cli = try setUp(token: secret)
            defer { cli.cleanup() }
            defer { clearAccessLists(cli) }
            _ = try cli.run(["run", "--print-command", "pool-a"])
            let folder = launchRoot(cli).appendingPathComponent("pool-a")
            defer { _ = try? runChmod(["700", folder.path]) }
            if item.mark.first?.isNumber == true {
                #expect(try runChmod([item.mark, folder.path]) == 0, "\(name)")
            } else {
                try denyOwnerOf(folder, item.mark)
            }
            if let flag = item.flag {
                #expect(try runNamedCapturing(["chflags", flag, folder.path]).status == 0)
            }
            defer { _ = try? runNamedCapturing(["chflags", "nouchg,nouappnd", folder.path]) }
            let token = try removeTokenFile(cli)

            let stopped = try cli.run(["remove", "pool-a"])
            #expect(stopped.status == 1, "\(name)")
            #expect(said(stopped.stderr).contains("Error: " + item.said + "\n"), "\(name)")
            #expect(FileManager.default.fileExists(atPath: token.path), "\(name)")
            #expect(try registryHoldsPoolA(cli), "\(name)")
            #expect(try poolALeases(cli) == 1, "\(name)")
            guard let denied = try followFolderStop(said(stopped.stderr), cli) else {
                Issue.record("the stop names no fix: \(name)")
                continue
            }
            #expect(denied == item.denied, "\(name)")
            if denied {
                try expectRemoveStaysRefused(cli, item.said, name)
                #expect(FileManager.default.fileExists(atPath: token.path), "\(name)")
                continue
            }
            // The stop came before anything was deleted: the pick's file still holds the token.
            let before = launchFilesHolding(cli, secret)
            #expect(before == 1, "\(name)")
            let again = try cli.run(["remove", "pool-a"])
            #expect(again.status == 0, "\(name)")
            #expect(!FileManager.default.fileExists(atPath: token.path), "\(name)")
            let holding = launchFilesHolding(cli, secret)
            #expect(holding == 0, "\(name)")
        }
    }

    @Test func aRemoveOfALabelWithNoAccountLeftStopsOnALaunchFileItCannotCheck() throws {
        let secret = Canary.realShapeToken()
        let cli = try setUp(token: secret)
        defer { cli.cleanup() }
        _ = try cli.run(["run", "--print-command", "pool-a"])
        let launch = try #require(launchFiles(cli).first)
        // What a remove that counted the file as not the tool's left: only the file.
        let context = ToolContext(home: cli.home, ambient: [:])
        let store = ConfigStore(context: context)
        var registry = try store.loadRequired()
        registry.accounts.removeAll { $0.label == "pool-a" }
        try store.save(registry)
        try FileManager.default.removeItem(at: try removeTokenFile(cli))
        try LeaseStore(context: context).save([])
        try ReadingStore(context: context).delete(label: "pool-a")
        try denyAttributes(launch)
        defer { clearMarks([launch]) }

        let stopped = try cli.run(["remove", "pool-a"])
        #expect(stopped.status == 1)
        #expect(said(stopped.stderr).contains("Error: " + Self.removeUncheckedFiles(1) + "\n"))
        #expect(try removeAccessList(launch) == 0)
        let again = try cli.run(["remove", "pool-a"])
        #expect(again.status == 0)
        #expect(said(again.stdout).contains("Removed what was left of 'pool-a'."))
        let holding = launchFilesHolding(cli, secret)
        #expect(holding == 0)
    }

    @Test func aTombstoneThatTakesAnAccessListStopsTheReadBackAndNamesWhatItKept() throws {
        let secret = Canary.realShapeToken()
        let cli = try setUp(token: secret)
        defer { cli.cleanup() }
        defer { clearAccessLists(cli) }
        _ = try cli.run(["run", "--print-command", "pool-a"])
        let launch = try #require(launchFiles(cli).first)
        // Passed on only to a file written after this: the recent pick's tombstone.
        try denyOwnerOf(launch.deletingLastPathComponent(), "readattr,file_inherit,only_inherit")
        let token = try removeTokenFile(cli)

        let stopped = try cli.run(["remove", "pool-a"])
        #expect(stopped.status == 1)
        let kept = " The token file and the account were kept."
        #expect(
            said(stopped.stderr).contains("Error: " + Self.removeUncheckedFiles(1, kept) + "\n"))
        #expect(FileManager.default.fileExists(atPath: token.path))
        #expect(try registryHoldsPoolA(cli))
        #expect(try poolALeases(cli) == 1)
        guard try followRemoveStop(said(stopped.stderr), cli) != nil else {
            Issue.record("the stop names no fix")
            return
        }
        let again = try cli.run(["remove", "pool-a"])
        #expect(again.status == 0)
        #expect(said(again.stdout).contains("Kept 1 launch file"))
        #expect(!FileManager.default.fileExists(atPath: token.path))
        #expect(try registryHoldsPoolA(cli) == false)
        let holding = launchFilesHolding(cli, secret)
        #expect(holding == 0)
    }

    @Test func aLaunchFolderTheWriterRefusesStopsRemoveBeforeAnythingIsDeleted() throws {
        let launchPlace = "~/.agent-balancer/" + LaunchFiles.folder
        let cases: [(mark: String, said: String)] = [
            ("link", Self.writerRefusal(Self.removePlace, "link")),
            ("755", Self.writerRefusal(Self.removePlace, "wide")),
            ("everyone allow list", Self.writerRefusal(Self.removePlace, "shared")),
            ("search on the launch folder", Self.writerRefusal(launchPlace, "unopened")),
        ]
        for item in cases {
            let secret = Canary.realShapeToken()
            let cli = try setUp(token: secret)
            defer { cli.cleanup() }
            defer { clearAccessLists(cli) }
            _ = try cli.run(["run", "--print-command", "pool-a"])
            let folder = launchRoot(cli).appendingPathComponent("pool-a")
            let moved = cli.home.appendingPathComponent("moved-pool-a")
            defer { _ = try? runChmod(["700", folder.path]) }
            switch item.mark {
            case "link":
                try FileManager.default.moveItem(at: folder, to: moved)
                try FileManager.default.createSymbolicLink(at: folder, withDestinationURL: moved)
            case "755":
                #expect(try runChmod(["755", folder.path]) == 0)
            case "everyone allow list":
                #expect(try runChmod(["+a", "everyone allow list", folder.path]) == 0)
            default:
                try denyOwnerOf(launchRoot(cli), "search")
            }
            let token = try removeTokenFile(cli)

            let stopped = try cli.run(["remove", "pool-a"])
            #expect(stopped.status == 1, "\(item.mark)")
            #expect(
                said(stopped.stderr).contains("Error: " + item.said + "\n"), "\(item.mark)")
            #expect(FileManager.default.fileExists(atPath: token.path), "\(item.mark)")
            #expect(try registryHoldsPoolA(cli), "\(item.mark)")
            #expect(try poolALeases(cli) == 1, "\(item.mark)")
            // The stop came before anything was deleted: the pick's file still holds the token.
            clearAccessLists(cli)
            let holding =
                item.mark == "link"
                ? filesHolding(moved, secret) : launchFilesHolding(cli, secret)
            #expect(holding == 1, "\(item.mark)")
        }
    }
}

/// `remove` with a token file, or a token folder, that it cannot check or delete: it stops before
/// it deletes the account and exits 1, and its text names the token file or its folder and the
/// commands that let it check or delete the file again. Once they run as written, a rerun
/// finishes with the token file gone. Every stop keeps the leases.
extension PersonCommandsCLITests {
    static let typedTokens = "~/.agent-balancer/" + TokenPaths.folderName
    static let typedTokenFile = typedTokens + "/pool-a.json"

    static let removeTokenFileUnchecked =
        "The token file `" + typedTokenFile
        + "` cannot be checked, so `remove` cannot tell what it is or whether it still holds the token of 'pool-a'. Nothing was deleted. Run `chmod -h -N "
        + typedTokenFile
        + "`, then run `agent-balancer remove pool-a` again. \(OwnList.one)"

    static let removeTokensUnopened =
        "The token folder `" + typedTokens
        + "` cannot be opened or searched, so `remove` cannot check whether a token file of 'pool-a' is in it. Nothing was deleted. Run `chmod -N "
        + typedTokens + "`, then `chmod 700 " + typedTokens + "`, and `chflags nouchg,nouappnd "
        + typedTokens + "` first if it is locked, then run `agent-balancer remove pool-a` again."

    static let removeTokensUnchecked =
        "The token folder `" + typedTokens
        + "` cannot be checked, so `remove` cannot tell what it is or whether a token file of 'pool-a' is in it. Nothing was deleted. Run `chmod -h -N "
        + typedTokens + "`, then `chmod -h 700 " + typedTokens
        + "`, then run `agent-balancer remove pool-a` again. \(OwnList.one)"

    /// What `remove` stops with when the token file is still there after its delete; `account`
    /// when the label has a registry entry.
    static func removeTokenFileKept(account: Bool) -> String {
        let kept = account ? ", and the account was kept" : ""
        return "The token file `" + typedTokenFile
            + "` could not be deleted, so it still holds the token of 'pool-a'" + kept + ". On `"
            + typedTokens
            + "`, run `chmod -h -N` and `chmod -h 700`, and run `chmod -N` on the token file. Run `chflags -h nouchg,nouappnd` first on either of them that is locked. Then run `agent-balancer remove pool-a` again."
    }

    /// Runs the one command the stop for the token file names, as written. Returns whether it
    /// said Permission denied, the case for which the text names no other command.
    func followTokenFileStop(_ shown: String, _ cli: CLIHome) throws -> Bool? {
        let commands = namedCommands(shown, "token file", home: cli.home)
        guard commands.count == 1 else { return nil }
        let done = try runNamedCapturing(commands[0])
        if done.status != 0, done.error.contains("Permission denied") { return true }
        #expect(done.status == 0, "\(done.error)")
        return false
    }

    /// Does what the stop for a token file still there after its delete says, on the token file
    /// and the folder it names: the `chflags` first on either that is locked, the two folder
    /// commands on the folder, then the file command on the file. Returns whether that said
    /// Permission denied.
    func followTokenFileKept(_ shown: String, _ cli: CLIHome) throws -> Bool? {
        guard let fix = namedFix(shown, "could not be deleted") else { return nil }
        let places = spans(shown).filter { $0.hasPrefix("~/") }.map {
            URL(fileURLWithPath: cli.home.path + String($0.dropFirst()))
        }
        guard places.count == 2 else { return nil }
        let (file, folder) = (places[0], places[1])
        for entry in [folder, file] where isFlagged(entry) {
            let done = try runNamedCapturing(fix.locked + [entry.path])
            #expect(done.status == 0, "\(entry.lastPathComponent): \(done.error)")
        }
        for command in fix.folder {
            let done = try runNamedCapturing(command + [folder.path])
            #expect(done.status == 0, "\(command): \(done.error)")
        }
        return try runOrDenied(fix.file, file)
    }

    /// Whether the token folder lists the token file by name, which needs no `lstat` of the file.
    func tokenFileListed(_ cli: CLIHome) throws -> Bool {
        let file = try removeTokenFile(cli)
        let folder = file.deletingLastPathComponent().path
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
        return names.contains(file.lastPathComponent)
    }

    @Test func aTokenFileThatCannotBeCheckedStopsRemoveUntilItsAccessListIsCleared() throws {
        let secret = Canary.realShapeToken()
        let cli = try setUp(token: secret)
        defer { cli.cleanup() }
        _ = try cli.run(["run", "--print-command", "pool-a"])
        let token = try removeTokenFile(cli)
        try denyAttributes(token)
        defer { clearMarks([token]) }

        let stopped = try cli.run(["remove", "pool-a"])
        #expect(stopped.status == 1)
        #expect(said(stopped.stderr).contains("Error: " + Self.removeTokenFileUnchecked + "\n"))
        #expect(try registryHoldsPoolA(cli))
        #expect(try tokenFileListed(cli))
        // The stop came before any delete: the pick's launch file still holds the token.
        let before = launchFilesHolding(cli, secret)
        #expect(before == 1)

        #expect(try removeAccessList(token) == 0)
        #expect(FileManager.default.fileExists(atPath: token.path))
        let again = try cli.run(["remove", "pool-a"])
        #expect(again.status == 0)
        #expect(!FileManager.default.fileExists(atPath: token.path))
        #expect(try registryHoldsPoolA(cli) == false)
    }

    @Test func theTokenFileStopNamesAChmodThatLetsARerunDeleteTheFileOrStaysRefused() throws {
        for (rights, denied) in [("readattr", false), ("read,readattr", true)] {
            let cli = try setUp(token: Canary.realShapeToken())
            defer { cli.cleanup() }
            let token = try removeTokenFile(cli)
            try denyOwnerOf(token, rights)
            defer { clearMarks([token]) }

            let stopped = try cli.run(["remove", "pool-a"])
            #expect(stopped.status == 1, "\(rights)")
            #expect(
                said(stopped.stderr).contains("Error: " + Self.removeTokenFileUnchecked + "\n"),
                "\(rights)")
            #expect(try followTokenFileStop(said(stopped.stderr), cli) == denied, "\(rights)")
            if denied {
                try expectRemoveStaysRefused(cli, Self.removeTokenFileUnchecked, rights)
                continue
            }
            let again = try cli.run(["remove", "pool-a"])
            #expect(again.status == 0, "\(rights)")
            #expect(!FileManager.default.fileExists(atPath: token.path), "\(rights)")
            #expect(try registryHoldsPoolA(cli) == false, "\(rights)")
        }
    }

    @Test
    func aTokenFileLinkWhoseOwnListAlsoDeniesItsOwnerReadStaysRefusedAndItsTargetKeepsItsList()
        throws
    {
        let cli = try setUp(token: Canary.realShapeToken())
        defer { cli.cleanup() }
        let token = try removeTokenFile(cli)
        let outside = cli.home.appendingPathComponent("outside.json")
        try FileManager.default.moveItem(at: token, to: outside)
        #expect(try runChmod(["+a", "user:nobody deny read", outside.path]) == 0)
        try FileManager.default.createSymbolicLink(at: token, withDestinationURL: outside)
        // An entry on the link itself that also denies `read`, so `chmod -h -N` cannot open it.
        #expect(try runChmod(["-h", "+a", NSUserName() + " deny read,readattr", token.path]) == 0)
        defer {
            // `unlink` follows nothing, and the file is the test's own.
            _ = unlink(token.path)
            _ = try? runChmod(["-N", outside.path])
        }

        let stopped = try cli.run(["remove", "pool-a"])
        #expect(stopped.status == 1)
        #expect(said(stopped.stderr).contains("Error: " + Self.removeTokenFileUnchecked + "\n"))
        // The one named command, run as printed, fails on the link.
        #expect(try followTokenFileStop(said(stopped.stderr), cli) == true)
        #expect(holdsAccessList(outside))
        try expectRemoveStaysRefused(cli, Self.removeTokenFileUnchecked, "link")
        #expect(holdsAccessList(outside))
    }

    @Test func aTokenFolderRemoveCannotListOrSearchStopsItUntilTheNamedChmodRunsOrStaysRefused()
        throws
    {
        let cases: [(mark: String, flag: String?, said: String, denied: Bool)] = [
            ("search", nil, Self.removeTokensUnopened, false),
            ("list", nil, Self.removeTokensUnopened, false),
            ("600", nil, Self.removeTokensUnopened, false),
            ("300", nil, Self.removeTokensUnopened, false),
            ("search", "uchg", Self.removeTokensUnopened, false),
            ("search", "uappnd", Self.removeTokensUnopened, false),
            ("readattr", nil, Self.removeTokensUnchecked, false),
            ("search,readattr", nil, Self.removeTokensUnchecked, false),
            ("list,readattr", nil, Self.removeTokensUnchecked, true),
        ]
        for item in cases {
            let name = item.mark + " " + (item.flag ?? "")
            let secret = Canary.realShapeToken()
            let cli = try setUp(token: secret)
            defer { cli.cleanup() }
            defer { clearAccessLists(cli) }
            _ = try cli.run(["run", "--print-command", "pool-a"])
            let token = try removeTokenFile(cli)
            let folder = token.deletingLastPathComponent()
            defer { _ = try? runChmod(["700", folder.path]) }
            if item.mark.first?.isNumber == true {
                #expect(try runChmod([item.mark, folder.path]) == 0, "\(name)")
            } else {
                try denyOwnerOf(folder, item.mark)
            }
            if let flag = item.flag {
                #expect(try runNamedCapturing(["chflags", flag, folder.path]).status == 0)
            }
            defer { _ = try? runNamedCapturing(["chflags", "nouchg,nouappnd", folder.path]) }

            let stopped = try cli.run(["remove", "pool-a"])
            #expect(stopped.status == 1, "\(name)")
            #expect(said(stopped.stderr).contains("Error: " + item.said + "\n"), "\(name)")
            #expect(try registryHoldsPoolA(cli), "\(name)")
            #expect(try poolALeases(cli) == 1, "\(name)")
            guard
                let denied = try followFolderStop(
                    said(stopped.stderr), cli, marker: "token folder")
            else {
                Issue.record("the stop names no fix: \(name)")
                continue
            }
            #expect(denied == item.denied, "\(name)")
            if denied {
                try expectRemoveStaysRefused(cli, item.said, name)
                continue
            }
            // The stop came before any delete: the token file and the pick's file are both there.
            #expect(FileManager.default.fileExists(atPath: token.path), "\(name)")
            let before = launchFilesHolding(cli, secret)
            #expect(before == 1, "\(name)")
            let again = try cli.run(["remove", "pool-a"])
            #expect(again.status == 0, "\(name)")
            #expect(!FileManager.default.fileExists(atPath: token.path), "\(name)")
        }
    }

    @Test func aTokenFolderTheWriterRefusesStopsRemoveBeforeAnythingIsDeleted() throws {
        let cases: [(mark: String, said: String)] = [
            ("link", Self.writerRefusal(Self.typedTokens, "link")),
            ("file", Self.writerRefusal(Self.typedTokens, "link")),
            ("755", Self.writerRefusal(Self.typedTokens, "wide")),
            ("everyone allow list", Self.writerRefusal(Self.typedTokens, "shared")),
        ]
        for item in cases {
            let secret = Canary.realShapeToken()
            let cli = try setUp(token: secret)
            defer { cli.cleanup() }
            defer { clearAccessLists(cli) }
            _ = try cli.run(["run", "--print-command", "pool-a"])
            let token = try removeTokenFile(cli)
            let tokens = token.deletingLastPathComponent()
            let moved = cli.home.appendingPathComponent("moved-tokens")
            defer { _ = try? runChmod(["700", tokens.path]) }
            switch item.mark {
            case "link":
                try FileManager.default.moveItem(at: tokens, to: moved)
                try FileManager.default.createSymbolicLink(at: tokens, withDestinationURL: moved)
            case "file":
                try FileManager.default.moveItem(at: tokens, to: moved)
                try Data("x".utf8).write(to: tokens)
            case "755":
                #expect(try runChmod(["755", tokens.path]) == 0)
            default:
                #expect(try runChmod(["+a", "everyone allow list", tokens.path]) == 0)
            }

            let stopped = try cli.run(["remove", "pool-a"])
            #expect(stopped.status == 1, "\(item.mark)")
            #expect(
                said(stopped.stderr).contains("Error: " + item.said + "\n"), "\(item.mark)")
            #expect(try registryHoldsPoolA(cli), "\(item.mark)")
            #expect(try poolALeases(cli) == 1, "\(item.mark)")
            // The stop came before anything was deleted: the pick's file still holds the token.
            let before = launchFilesHolding(cli, secret)
            #expect(before == 1, "\(item.mark)")

            // Put right, the rerun keeps the recent pick's file as a tombstone.
            switch item.mark {
            case "link", "file":
                try FileManager.default.removeItem(at: tokens)
                try FileManager.default.moveItem(at: moved, to: tokens)
            case "755":
                #expect(try runChmod(["700", tokens.path]) == 0)
            default:
                #expect(try runChmod(["-N", tokens.path]) == 0)
            }
            #expect(FileManager.default.fileExists(atPath: token.path), "\(item.mark)")
            let again = try cli.run(["remove", "pool-a"])
            #expect(again.status == 0, "\(item.mark)")
            #expect(said(again.stdout).contains("Kept 1 launch file"), "\(item.mark)")
            #expect(!FileManager.default.fileExists(atPath: token.path), "\(item.mark)")
            let holding = launchFilesHolding(cli, secret)
            #expect(holding == 0, "\(item.mark)")
        }
    }

    @Test func aTokenFileRemoveCannotDeleteKeepsTheAccountUntilTheNamedCommandsRun() throws {
        let marks = [
            "lock on the file", "append-only on the file", "delete on the file", "delete_child",
            "lock on the folder", "append-only on the folder", "read,delete on the file",
        ]
        for mark in marks {
            let cli = try setUp(token: Canary.realShapeToken())
            defer { cli.cleanup() }
            defer { clearAccessLists(cli) }
            let file = try removeTokenFile(cli)
            let folder = file.deletingLastPathComponent()
            switch mark {
            case "lock on the file": try lockEntry(file)
            case "append-only on the file":
                #expect(try runNamedCapturing(["chflags", "uappnd", file.path]).status == 0)
            case "delete on the file": try denyOwnerOf(file, "delete")
            // `lstat` showed a regular file of yours, so plain `chmod -N` clears even this list.
            case "read,delete on the file": try denyOwnerOf(file, "read,delete")
            case "delete_child": try denyOwnerOf(folder, "delete_child")
            case "lock on the folder": try lockEntry(folder)
            default:
                #expect(try runNamedCapturing(["chflags", "uappnd", folder.path]).status == 0)
            }
            defer {
                for entry in [file, folder] {
                    _ = try? runNamedCapturing(["chflags", "nouchg,nouappnd", entry.path])
                }
            }

            let stopped = try cli.run(["remove", "pool-a"])
            #expect(stopped.status == 1, "\(mark)")
            #expect(
                said(stopped.stderr).contains(
                    "Error: " + Self.removeTokenFileKept(account: true) + "\n"),
                "\(mark)")
            #expect(try registryHoldsPoolA(cli), "\(mark)")
            #expect(FileManager.default.fileExists(atPath: file.path), "\(mark)")
            #expect(try followTokenFileKept(said(stopped.stderr), cli) == false, "\(mark)")
            let again = try cli.run(["remove", "pool-a"])
            #expect(again.status == 0, "\(mark)")
            #expect(!FileManager.default.fileExists(atPath: file.path), "\(mark)")
            #expect(try registryHoldsPoolA(cli) == false, "\(mark)")
        }
    }

    @Test func aStopAtALockedTokenFileKeepsTheLeasesSoTheRerunKeepsARecentPicksFile() throws {
        let secret = Canary.realShapeToken()
        let cli = try setUp(token: secret)
        defer { cli.cleanup() }
        _ = try cli.run(["run", "--print-command", "pool-a"])
        let launch = try #require(launchFiles(cli).first)
        let file = try removeTokenFile(cli)
        try lockEntry(file)
        defer { _ = try? runNamedCapturing(["chflags", "nouchg", file.path]) }

        let stopped = try cli.run(["remove", "pool-a"])
        #expect(stopped.status == 1)
        #expect(
            said(stopped.stderr).contains(
                "Error: " + Self.removeTokenFileKept(account: true) + "\n"))
        #expect(try registryHoldsPoolA(cli))
        #expect(try poolALeases(cli) == 1)
        #expect(try runNamedCapturing(["chflags", "nouchg", file.path]).status == 0)
        let again = try cli.run(["remove", "pool-a"])
        #expect(again.status == 0)
        #expect(
            said(again.stdout).contains(
                "Kept 1 launch file that a session still names or a recent pick returned."))
        #expect(!said(again.stdout).contains("Deleted 1 launch file."))
        #expect(FileManager.default.fileExists(atPath: launch.path))
        #expect(try poolALeases(cli) == 0)
        let holding = launchFilesHolding(cli, secret)
        #expect(holding == 0)
    }

    @Test func aRemoveOfALabelWithNoAccountLeftNamesNoAccountWhenItCannotDeleteTheTokenFile()
        throws
    {
        let cli = try setUp(token: Canary.realShapeToken())
        defer { cli.cleanup() }
        let store = ConfigStore(context: ToolContext(home: cli.home, ambient: [:]))
        var registry = try store.loadRequired()
        registry.accounts.removeAll { $0.label == "pool-a" }
        try store.save(registry)
        let file = try removeTokenFile(cli)
        try lockEntry(file)
        defer { _ = try? runNamedCapturing(["chflags", "nouchg", file.path]) }

        let stopped = try cli.run(["remove", "pool-a"])
        #expect(stopped.status == 1)
        #expect(
            said(stopped.stderr).contains(
                "Error: " + Self.removeTokenFileKept(account: false) + "\n"))
        #expect(try followTokenFileKept(said(stopped.stderr), cli) == false)
        let again = try cli.run(["remove", "pool-a"])
        #expect(again.status == 0)
        #expect(said(again.stdout).contains("Removed what was left of 'pool-a'."))
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }
}

/// A folder account's `remove` that stops before anything is deleted writes nothing either: the
/// links it lists stay recorded, so the account still counts as linked.
extension FolderAccountsCLITests {
    @Test func aFolderAccountRemoveThatStopsBeforeAnyDeleteKeepsItsLinks() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try linked(cli)
        #expect(try cli.run(["pick", "--json", "--exclude", "main"]).status == 0)
        let launch = try #require(
            cli.dataEntries().first { $0.lastPathComponent.hasPrefix("l-") })
        #expect(try runChmodTool(["+a", NSUserName() + " deny readattr", launch.path]) == 0)
        defer { _ = try? runChmodTool(["-N", launch.path]) }
        let place = "~/.agent-balancer/" + LaunchFiles.folder + "/spare"

        let stopped = try cli.run(["remove", "spare"])
        #expect(stopped.status == 1)
        #expect(
            said(stopped.stderr).contains(
                "Error: 1 launch files of 'spare' could not be checked and may hold a token. Nothing was deleted. Run `chmod -h -N "
                    + place
                    + "`, and run `chmod -h -N` on each file directly in it. Run `chflags -h nouchg,nouappnd "
                    + place
                    + "` first if it is locked. Then run `agent-balancer remove spare` again. \(OwnList.each)\n"
            ))
        let links = HookRecord(context: context(cli)).linkState(for: "spare")
        #expect(links.linked && !links.entries.isEmpty)
        #expect(try ConfigStore(context: context(cli)).loadRequired().account("spare") != nil)

        #expect(try runChmodTool(["-N", launch.path]) == 0)
        let again = try cli.run(["remove", "spare"])
        #expect(again.status == 0)
        #expect(try ConfigStore(context: context(cli)).loadRequired().account("spare") == nil)
    }
}

extension ContractAndArchitectureTextTests {
    @Test func theArchitectureAndTheGuideSayWhatRemoveDoesWithAFileItCannotCheckOrDelete() throws {
        let removing = try Self.section("### 4A.4 The token kind", level: "###")
        let tokenFile = "`" + TokenPaths.folderName + "/<label>.json`"
        for phrase in [
            "Before it writes or deletes anything, it stops when it cannot check the token file or a launch file of the label, since such a file may hold the token",
            "or when `lstat` cannot check " + tokenFile
                + " or a name of a launch file's shape in the label's launch folder, such as a file whose access list denies you `readattr`",
            "A folder that `lstat` cannot check, such as one whose access list denies you `readattr`, stops it too: its list cannot be read either, so it fails the folder checks.",
            "Such a stop says that nothing was deleted, exits 1, and names that folder or the token file and the commands that let it check again",
            "on a folder that cannot be opened or searched, `chmod -N` and then `chmod 700`, with `chflags nouchg,nouappnd` first if it is locked;",
            "on the token file, `chmod -h -N`;",
            "with `chflags -h nouchg,nouappnd` on the folder first if it is locked.",
            "A rerun after those commands goes on with the remove: it finishes, stops on the next entry it cannot check or delete with that entry's text, or, when nothing of the label is left, says that no account is labelled so.",
            "When the folder checks refuse `" + TokenPaths.folderName + "/`, `"
                + LaunchFiles.folder
                + "/` or the label's launch folder for another reason, such as a link, a file, another user's folder, one wider than 0700 or a `"
                + LaunchFiles.folder
                + "/` that cannot be searched, the remove also stops before it writes or deletes anything, with the writer's refusal, so a `folder` account keeps its links.",
            "So does a lease file that cannot be read.",
            "When the label has leases, a lease file or a `state/` folder in which the writer could not save it, such as a locked one, stops it before it deletes anything too, with the writer's refusal for it, and a `folder` account keeps its links there as well.",
            "That check makes and deletes an empty file in `state/`, and where it cannot delete that file, its text names it. So a refusal the check can see never comes after the token file is deleted;",
            "Each of the writer's folder refusals that names a `chmod` names `chflags nouchg,nouappnd` first on the folder that `chmod` changes, if it is locked",
            "except one that comes only after the tool made an entry in that folder, which a lock prevents: the one for a folder whose new entries take an access list that keeps the tool out, which names `chmod -N` alone.",
            "The refusal for a folder in which a probe folder cannot be locked names `chflags nouchg,nouappnd` first too, since an append-only folder can meet it.",
            "the remove stops when one still holds a token or when a launch file that (a) could not overwrite is still there, whatever it holds,",
            "names `chflags -h nouchg,nouappnd` first on the folder and on each file directly in it that is locked, then `chmod -h -N` and `chmod -h 700` on the folder and `chmod -h -N` on each file directly in it, after which a rerun clears the file;",
            "The texts name no command that clears a lock a program set on an entry whose access list denies you `readattr`",
            "and when the token file is still there, such as a locked one or one whose access list denies you `delete`, the remove stops",
            "with `chflags -h nouchg,nouappnd` first on either of them that is locked; when it can no longer check the token file or `"
                + TokenPaths.folderName
                + "/` by then, it stops with the text of the check before any delete;",
            "(f) the config entry is deleted, still under the pick lock, and a config save that refuses, such as while another folder account's folder is wider than 0700, stops the remove with the leases kept, so the account it keeps still counts its open picks,",
            "(g) the label's leases are dropped last, and a lease save that fails after its check passed, such as on a full disk or after a change to `state/` made since the check, stops the remove there with a text that says what it deleted by then, such as the token file and the account, that the label's open picks stay in `~/.agent-balancer/state/leases.json`, where an account labelled `<label>` counts them until they end on their own within the lease time (`picker.leaseMinutes`), and that while no account has taken the label, a rerun of `agent-balancer remove <label>` once the lease file can be saved drops them sooner.",
            "A `folder` account that was linked has its links forgotten just before (a) (5.1), so each stop from (a) to (f) also says that they were forgotten and that `agent-balancer link <label>` records them again.",
            "Stop (g) is the exception: the registry no longer holds the account, so for a `folder` account it says instead, as a remove that finishes does, that the folder stays, with the account's chats, and the links in it when some were listed, that its login stays too, and that deleting the folder deletes those chats, unless `projects` in it is a link, which leads to where the chats lie. It names no folder that is gone.",
            "A stop at (c) or (d) keeps the leases, so a rerun still keeps a recent pick's file as a tombstone, and its text says it kept the token file or the config entry only when that one is there.",
            "a name of a launch file's shape that `lstat` cannot check is not among them, since the remove stops on it",
        ] {
            #expect(removing.contains(phrase), "\(phrase)")
        }
        #expect(!removing.contains("is checked through that handle"))
        #expect(!removing.contains("A rerun after those commands finishes the remove."))
        #expect(!removing.contains("so the token file is never deleted before such a stop"))
        let folderRule = try Self.section("### 5.1 Folder layout", level: "###")
        #expect(
            folderRule.contains(
                "It forgets the entries before it deletes anything, so a stop part way leaves an account that counts as not linked, which fails closed, and when the account was linked, the stop's text says its links were forgotten and that `agent-balancer link <label>` records them again."
            ))
        let threats = try Self.prose("docs/ARCHITECTURE.md")
        for phrase in [
            "`remove` deletes every file of the label, or stops, keeping the account, while a file it cannot check or delete may hold a token (4A.4)",
            "through the display-safe pass, cut at 240 characters, except a failed `remove`'s, which the bar shows whole and wrapped.",
            "and so does the tool's output in the bar, cut at 240 characters except a failed `remove`'s, which the bar shows whole and wrapped.",
        ] {
            #expect(threats.contains(phrase), "\(phrase)")
        }
        let guide = try Self.prose("docs/GUIDE.md")
        for phrase in [
            "When an access list, a folder mode or a lock keeps it from checking the token file, a launch file of the label or their folders, or from saving the lease file, it stops before it deletes anything and names that folder or file and the commands that let it go on, the one that unlocks a locked entry first.",
            "The check of the lease file's folder may leave an empty file there, which the text names, and a refusal that check can see never comes after the token file is deleted.",
            "When the registry cannot be saved after the token file is deleted, as while another folder account's folder is wider than 0700, it says that the token file was deleted and the account was kept. The account's open picks still count then.",
            "When the lease file cannot be saved after the registry save, such as on a full disk, it says that the account was removed, that its open picks stay in the lease file until they end on their own within the lease time, and that while no account has taken the label, a rerun of `agent-balancer remove <label>` drops them sooner.",
            "When a lock, an access list or a folder mode keeps it from deleting the token file or clearing a launch file, it stops, keeps the token file and the account, and names the commands that let it finish.",
            "The Manage accounts window shows its whole text.",
            "Those commands cannot clear a lock that a program set on a file or folder whose access list keeps you from reading its attributes.",
        ] {
            #expect(guide.contains(phrase), "\(phrase)")
        }
    }
}

/// The stops of `remove` that came after a write or named commands that did not let a rerun
/// finish: a launch folder the writer refuses stops a folder account's remove with its links
/// kept, a launch file it cannot overwrite or delete stops it with the commands that let a rerun
/// clear the file, a lock on a folder comes first in the writer's text, and a lease file the
/// writer cannot save stops it before anything is deleted. Each printed command runs as printed.
extension PersonCommandsCLITests {
    static func removeNotCleared(_ kept: String, label: String = "pool-a") -> String {
        let place = "~/.agent-balancer/" + LaunchFiles.folder + "/" + label
        return
            "A launch file of '\(label)' could not be cleared.\(kept) If the disk is full, no lock or permission command below helps: free space on it first. Run `chflags -h nouchg,nouappnd "
            + place
            + "` first if it is locked, and `chflags -h nouchg,nouappnd` on each file directly in it that is locked. Then run `chmod -h -N "
            + place + "` and `chmod -h 700 " + place
            + "`, and run `chmod -h -N` on each file directly in it. Then run `agent-balancer remove \(label)` again. \(OwnList.each)"
    }

    /// Does what the read-back stop says, as a person reads it: the `chflags` on the folder and
    /// on each file directly in it that is locked, the two folder commands, then the file command
    /// on each file. Returns how many files it said Permission denied on, or nil when the text
    /// names other commands. The writer's
    /// refusal before the stop's own text may name commands of its own, which are not run.
    func followNotCleared(_ shown: String, _ cli: CLIHome) throws -> Int? {
        let stop = shown.range(of: "A launch file of '").map { String(shown[$0.lowerBound...]) }
        let named = namedCommands(stop ?? shown, "could not be cleared", home: cli.home)
        let unlocks = named.filter { $0.first == "chflags" }
        let chmods = named.filter { $0.first == "chmod" }
        guard unlocks.count == 2, chmods.count == 3, chmods[0].count == 4,
            let path = chmods[0].last
        else { return nil }
        let folder = URL(fileURLWithPath: path)
        if isFlagged(folder) {
            let done = try runNamedCapturing(unlocks[0])
            #expect(done.status == 0, "\(done.error)")
        }
        for file in entries(in: folder) where isFlagged(file) {
            let done = try runNamedCapturing(unlocks[1] + [file.path])
            #expect(done.status == 0, "\(done.error)")
        }
        for command in chmods.prefix(2) {
            let done = try runNamedCapturing(command)
            #expect(done.status == 0, "\(command): \(done.error)")
        }
        return try entries(in: folder).filter { try runOrDenied(chmods[2], $0) }.count
    }

    /// Runs each command of a writer's refusal as written: its `chflags` first when the entry it
    /// names is locked, then each `chmod` in order.
    func followRefusal(_ shown: String, _ cli: CLIHome) throws {
        let named = namedCommands(shown, "Refused", home: cli.home)
        try unlockNamed(named)
        for command in named where command.first == "chmod" {
            let done = try runNamedCapturing(command)
            #expect(done.status == 0, "\(command): \(done.error)")
        }
    }

    @Test func theReadBackStopNamesTheCommandsThatLetARerunClearTheLaunchFile() throws {
        let marks = [
            "500 on the folder", "lock on the folder", "append-only on the folder",
            "lock on the file", "append-only on the file", "delete_child", "delete on the file",
        ]
        for mark in marks {
            for recent in [true, false] {
                let name = mark + (recent ? ", recent pick" : ", no lease")
                let secret = Canary.realShapeToken()
                let cli = try setUp(token: secret)
                defer { cli.cleanup() }
                defer { clearAccessLists(cli) }
                _ = try cli.run(["run", "--print-command", "pool-a"])
                let launch = try #require(launchFiles(cli).first)
                let folder = launch.deletingLastPathComponent()
                // A recent pick's file is overwritten with a tombstone; with no lease it is deleted.
                if !recent { try LeaseStore(context: context(cli)).save([]) }
                switch mark {
                case "500 on the folder": #expect(try runChmod(["500", folder.path]) == 0)
                case "lock on the folder": try lockEntry(folder)
                case "append-only on the folder":
                    #expect(try runNamedCapturing(["chflags", "uappnd", folder.path]).status == 0)
                case "lock on the file": try lockEntry(launch)
                case "append-only on the file":
                    #expect(try runNamedCapturing(["chflags", "uappnd", launch.path]).status == 0)
                case "delete_child": try denyOwnerOf(folder, "delete_child")
                default: try denyOwnerOf(launch, "delete")
                }
                defer {
                    for entry in [folder] + entries(in: folder) {
                        _ = try? runNamedCapturing(["chflags", "nouchg,nouappnd", entry.path])
                    }
                    _ = try? runChmod(["700", folder.path])
                }
                let token = try removeTokenFile(cli)

                let stopped = try cli.run(["remove", "pool-a"])
                #expect(stopped.status == 1, "\(name)")
                let kept = " The token file and the account were kept."
                let stop = Self.removeNotCleared(kept) + "\n"
                let shown = said(stopped.stderr)
                if recent {
                    // The stop follows the writer's whole refusal, so a cause it does not list is
                    // named, as is a temporary file the writer could not delete.
                    let temporaries = entries(in: folder).map(\.lastPathComponent)
                        .filter(NoFollowWriter.isTemporaryName).map {
                            Messages.temporaryLeft(place: Self.removePlace, name: $0, holding: nil)
                                + " "
                        }
                    // A flag on the file itself is named, with the command that clears it.
                    let flag = ["lock on the file": "uchg", "append-only on the file": "uappnd"][
                        mark]
                    let shownPath = Self.removePlace + "/" + launch.lastPathComponent
                    let refusal =
                        (flag.map {
                            "Error: Refused `\(shownPath)`: it has the `\($0)` flag set, so the tool cannot replace or delete it. Run `chflags no\($0) \(shownPath)` in Terminal. "
                        } ?? "Error: Could not write \(launch.lastPathComponent). "
                            + Self.folderCause(mark))
                        + temporaries.joined()
                    #expect(shown.contains(refusal + stop), "\(name)")
                } else {
                    #expect(shown.contains("Error: " + stop), "\(name)")
                }
                #expect(FileManager.default.fileExists(atPath: token.path), "\(name)")
                #expect(try registryHoldsPoolA(cli), "\(name)")
                #expect(try poolALeases(cli) == (recent ? 1 : 0), "\(name)")
                guard try followNotCleared(said(stopped.stderr), cli) != nil else {
                    Issue.record("the stop names no fix: \(name)")
                    continue
                }
                let again = try cli.run(["remove", "pool-a"])
                #expect(again.status == 0, "\(name)")
                #expect(!FileManager.default.fileExists(atPath: token.path), "\(name)")
                #expect(try registryHoldsPoolA(cli) == false, "\(name)")
                let holding = launchFilesHolding(cli, secret)
                #expect(holding == 0, "\(name)")
            }
        }
    }

    @Test func aLaunchFileRemoveCannotOverwriteStopsItWhateverItHolds() throws {
        for shape in ["a tombstone's shape with a token", "a tombstone"] {
            let secret = Canary.realShapeToken()
            let cli = try setUp(token: secret)
            defer { cli.cleanup() }
            _ = try cli.run(["run", "--print-command", "pool-a"])
            let launch = try #require(launchFiles(cli).first)
            // A recent pick's file, which the remove overwrites, made by hand and locked.
            var env: [String: Any] = [
                ProtectedEnv.tokenVariable: LaunchFiles.tombstoneValue,
                LaunchFiles.accountVariable: "pool-a",
            ]
            if shape != "a tombstone" { env["ANTHROPIC_AUTH_TOKEN"] = secret }
            try JSONSerialization.data(withJSONObject: ["env": env]).write(to: launch)
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o600], ofItemAtPath: launch.path)
            try lockEntry(launch)
            defer { _ = try? runNamedCapturing(["chflags", "nouchg,nouappnd", launch.path]) }
            let token = try removeTokenFile(cli)

            let stopped = try cli.run(["remove", "pool-a"])
            #expect(stopped.status == 1, "\(shape)")
            let kept = " The token file and the account were kept."
            let shownPath = Self.removePlace + "/" + launch.lastPathComponent
            #expect(
                said(stopped.stderr).contains(
                    "Error: Refused `\(shownPath)`: it has the `uchg` flag set, so the tool cannot replace or delete it. Run `chflags nouchg \(shownPath)` in Terminal. "
                        + Self.removeNotCleared(kept) + "\n"), "\(shape)")
            #expect(FileManager.default.fileExists(atPath: token.path), "\(shape)")
            #expect(try registryHoldsPoolA(cli), "\(shape)")
            #expect(try poolALeases(cli) == 1, "\(shape)")
            guard try followNotCleared(said(stopped.stderr), cli) != nil else {
                Issue.record("the stop names no fix: \(shape)")
                continue
            }
            let again = try cli.run(["remove", "pool-a"])
            #expect(again.status == 0, "\(shape)")
            #expect(!FileManager.default.fileExists(atPath: token.path), "\(shape)")
            #expect(try registryHoldsPoolA(cli) == false, "\(shape)")
            let holding = launchFilesHolding(cli, secret)
            #expect(holding == 0, "\(shape)")
        }
    }

    func context(_ cli: CLIHome) -> ToolContext { ToolContext(home: cli.home, ambient: [:]) }

    @Test func aFolderAccountRemoveThatStopsOnALaunchFolderItCannotCheckKeepsItsLinks() throws {
        let launchPlace = "~/.agent-balancer/" + LaunchFiles.folder
        let place = launchPlace + "/spare"
        let folders = FolderAccountsCLITests()
        let cases: [(mark: String, said: String)] = [
            ("search on the launch folder", Self.writerRefusal(launchPlace, "unopened")),
            ("locked launch folder at 600", Self.writerRefusal(launchPlace, "unopened")),
            ("link", Self.writerRefusal(place, "link")),
            ("file", Self.writerRefusal(place, "link")),
            ("755", Self.writerRefusal(place, "wide")),
        ]
        for item in cases {
            let cli = try folders.setUp()
            defer { cli.cleanup() }
            defer { clearAccessLists(cli) }
            try folders.linked(cli)
            #expect(try cli.run(["pick", "--json", "--exclude", "main"]).status == 0)
            let root = launchRoot(cli)
            let folder = root.appendingPathComponent("spare")
            let moved = cli.home.appendingPathComponent("moved-spare")
            defer {
                _ = try? runNamedCapturing(["chflags", "nouchg,nouappnd", root.path])
                _ = try? runChmod(["700", root.path])
            }
            switch item.mark {
            case "search on the launch folder": try denyOwnerOf(root, "search")
            case "locked launch folder at 600":
                #expect(try runChmod(["600", root.path]) == 0)
                try lockEntry(root)
            case "755": #expect(try runChmod(["755", folder.path]) == 0)
            default:
                try FileManager.default.moveItem(at: folder, to: moved)
                if item.mark == "link" {
                    try FileManager.default.createSymbolicLink(
                        at: folder, withDestinationURL: moved)
                } else {
                    try Data("x".utf8).write(to: folder)
                }
            }

            let stopped = try cli.run(["remove", "spare"])
            #expect(stopped.status == 1, "\(item.mark)")
            #expect(said(stopped.stderr).contains("Error: " + item.said + "\n"), "\(item.mark)")
            let links = HookRecord(context: context(cli)).linkState(for: "spare")
            #expect(links.linked && !links.entries.isEmpty, "\(item.mark)")
            #expect(
                try ConfigStore(context: context(cli)).loadRequired().account("spare") != nil,
                "\(item.mark)")
            if item.mark == "link" || item.mark == "file" {
                // The text says to move what is there out of the way and the folder back.
                try FileManager.default.removeItem(at: folder)
                try FileManager.default.moveItem(at: moved, to: folder)
            } else {
                try followRefusal(said(stopped.stderr), cli)
            }
            let again = try cli.run(["remove", "spare"])
            #expect(again.status == 0, "\(item.mark)")
            #expect(
                try ConfigStore(context: context(cli)).loadRequired().account("spare") == nil,
                "\(item.mark)")
        }
    }

    @Test func aFolderAccountRemoveThatStopsOnALeaseFileItCannotReadKeepsItsLinks() throws {
        let folders = FolderAccountsCLITests()
        let cli = try folders.setUp()
        defer { cli.cleanup() }
        try folders.linked(cli)
        #expect(try cli.run(["pick", "--json", "--exclude", "main"]).status == 0)
        let had = HookRecord(context: context(cli)).linkState(for: "spare")
        #expect(had.linked && !had.entries.isEmpty)
        let leases = cli.dataRoot.appendingPathComponent("state/leases.json")
        let written = try Data(contentsOf: leases)
        try Data("{".utf8).write(to: leases)

        let stopped = try cli.run(["remove", "spare"])
        #expect(stopped.status == 1)
        #expect(
            said(stopped.stderr).contains(
                "Error: state/leases.json cannot be read, so the open picks are unknown. Fix or remove it, then try again.\n"
            ))
        // The read comes before the links are forgotten, so they and the entry stay.
        #expect(HookRecord(context: context(cli)).linkState(for: "spare") == had)
        #expect(try ConfigStore(context: context(cli)).loadRequired().account("spare") != nil)
        #expect(launchFiles(cli).count == 1)
        // Fixed as the text says, with the bytes the pick wrote.
        try written.write(to: leases)
        let again = try cli.run(["remove", "spare"])
        #expect(again.status == 0)
        #expect(try ConfigStore(context: context(cli)).loadRequired().account("spare") == nil)
    }

    @Test func aLeaseFileRemoveCannotSaveStopsItBeforeTheTokenFileIsDeleted() throws {
        let marks = [
            "lock on the file", "delete on the file", "lock on the folder", "500 on the folder",
        ]
        for mark in marks {
            let secret = Canary.realShapeToken()
            let cli = try setUp(token: secret)
            defer { cli.cleanup() }
            defer { clearAccessLists(cli) }
            _ = try cli.run(["run", "--print-command", "pool-a"])
            let state = cli.dataRoot.appendingPathComponent("state")
            let leases = state.appendingPathComponent("leases.json")
            switch mark {
            case "lock on the file": try lockEntry(leases)
            case "delete on the file": try denyOwnerOf(leases, "delete")
            case "lock on the folder": try lockEntry(state)
            default: #expect(try runChmod(["500", state.path]) == 0)
            }
            defer {
                for entry in [state, leases] {
                    _ = try? runNamedCapturing(["chflags", "nouchg,nouappnd", entry.path])
                }
                _ = try? runChmod(["-N", leases.path])
                _ = try? runChmod(["700", state.path])
            }
            let token = try removeTokenFile(cli)

            let stopped = try cli.run(["remove", "pool-a"])
            #expect(stopped.status == 1, "\(mark)")
            #expect(
                said(stopped.stderr).contains("Error: Refused `~/.agent-balancer/state"),
                "\(mark)")
            // Nothing was deleted: the token file, the account, the lease and the pick's file stay.
            #expect(FileManager.default.fileExists(atPath: token.path), "\(mark)")
            #expect(try registryHoldsPoolA(cli), "\(mark)")
            #expect(try poolALeases(cli) == 1, "\(mark)")
            let before = launchFilesHolding(cli, secret)
            #expect(before == 1, "\(mark)")
            try followRefusal(said(stopped.stderr), cli)
            let again = try cli.run(["remove", "pool-a"])
            #expect(again.status == 0, "\(mark)")
            #expect(!FileManager.default.fileExists(atPath: token.path), "\(mark)")
            #expect(try poolALeases(cli) == 0, "\(mark)")
            let holding = launchFilesHolding(cli, secret)
            #expect(holding == 0, "\(mark)")
        }
        // A folder account's links are forgotten only after these checks, so the stop keeps them.
        let folders = FolderAccountsCLITests()
        for mark in ["lock on the file", "lock on the folder"] {
            let cli = try folders.setUp()
            defer { cli.cleanup() }
            try folders.linked(cli)
            #expect(try cli.run(["pick", "--json", "--exclude", "main"]).status == 0, "\(mark)")
            let links = HookRecord(context: context(cli)).linkState(for: "spare")
            #expect(links.linked && !links.entries.isEmpty, "\(mark)")
            let state = cli.dataRoot.appendingPathComponent("state")
            let entry =
                mark == "lock on the file" ? state.appendingPathComponent("leases.json") : state
            try lockEntry(entry)
            defer { _ = try? runNamedCapturing(["chflags", "nouchg,nouappnd", entry.path]) }

            let stopped = try cli.run(["remove", "spare"])
            #expect(stopped.status == 1, "\(mark)")
            #expect(
                said(stopped.stderr).contains("Error: Refused `~/.agent-balancer/state"),
                "\(mark)")
            #expect(HookRecord(context: context(cli)).linkState(for: "spare") == links, "\(mark)")
            #expect(
                try ConfigStore(context: context(cli)).loadRequired().account("spare") != nil,
                "\(mark)")
            try followRefusal(said(stopped.stderr), cli)
            let again = try cli.run(["remove", "spare"])
            #expect(again.status == 0, "\(mark)")
            #expect(
                try ConfigStore(context: context(cli)).loadRequired().account("spare") == nil,
                "\(mark)")
        }
    }

    @Test func aLeaseSaveThatFailsAfterTheRegistrySaveSaysWhatWasDeletedAndThatARerunFinishes()
        throws
    {
        let secret = Canary.realShapeToken()
        let cli = try setUp(token: secret)
        defer { cli.cleanup() }
        _ = try cli.run(["run", "--print-command", "pool-a"])
        let state = cli.dataRoot.appendingPathComponent("state")
        defer { _ = try? runChmod(["700", state.path]) }
        let token = try removeTokenFile(cli)
        let config = try ConfigStore(context: context(cli)).loadRequired()

        do {
            _ = try TokenAccounts.removeAccount(
                context: context(cli), label: "pool-a", config: config
            ) { _ in
                // A change to `state/` after the check, which only the save meets.
                let narrowed = try runChmod(["500", state.path])
                #expect(narrowed == 0)
            }
            Issue.record("the remove did not stop")
        } catch let error as TokenAccounts.LeasesKept {
            #expect(
                error.message
                    == "Could not write leases.json. \(Messages.folderNotWritable("~/.agent-balancer/state")) The token file was deleted and the account was removed. Its open picks stay in `~/.agent-balancer/state/leases.json`, where an account labelled 'pool-a' counts them until they end on their own within the lease time, 10 minutes. While no account has taken the label, run `agent-balancer remove pool-a` again once the lease file can be saved to drop them sooner."
            )
        }
        #expect(!FileManager.default.fileExists(atPath: token.path))
        #expect(try registryHoldsPoolA(cli) == false)
        #expect(try poolALeases(cli) == 1)
        let holding = launchFilesHolding(cli, secret)
        #expect(holding == 0)
        // The rerun's check names the fix, and the rerun after it finishes.
        let stopped = try cli.run(["remove", "pool-a"])
        #expect(stopped.status == 1)
        #expect(said(stopped.stderr).contains("Error: Refused `~/.agent-balancer/state`"))
        try followRefusal(said(stopped.stderr), cli)
        let again = try cli.run(["remove", "pool-a"])
        #expect(again.status == 0)
        #expect(try poolALeases(cli) == 0)
        #expect(try registryHoldsPoolA(cli) == false)

        // A folder account has no token file, so the text names only the account it kept.
        let folders = FolderAccountsCLITests()
        let spare = try folders.setUp()
        defer { spare.cleanup() }
        try folders.linked(spare)
        #expect(try spare.run(["pick", "--json", "--exclude", "main"]).status == 0)
        let spareState = spare.dataRoot.appendingPathComponent("state")
        defer { _ = try? runChmod(["700", spareState.path]) }
        let spareConfig = try ConfigStore(context: context(spare)).loadRequired()
        do {
            _ = try TokenAccounts.removeAccount(
                context: context(spare), label: "spare", config: spareConfig
            ) { _ in
                let narrowed = try runChmod(["500", spareState.path])
                #expect(narrowed == 0)
            }
            Issue.record("the folder account's remove did not stop")
        } catch let error as TokenAccounts.LeasesKept {
            #expect(
                error.message
                    == "Could not write leases.json. \(Messages.folderNotWritable("~/.agent-balancer/state")) The account was removed. Its open picks stay in `~/.agent-balancer/state/leases.json`, where an account labelled 'spare' counts them until they end on their own within the lease time, 10 minutes. While no account has taken the label, run `agent-balancer remove spare` again once the lease file can be saved to drop them sooner."
            )
        }
        #expect(try ConfigStore(context: context(spare)).loadRequired().account("spare") == nil)
    }

    @Test func aLateLeaseSaveWithNoAccountLeftNamesOnlyWhatWasDeleted() {
        let rerun =
            "Its open picks stay in `~/.agent-balancer/state/leases.json`, where an account labelled 'pool-a' counts them until they end on their own within the lease time, 10 minutes. While no account has taken the label, run `agent-balancer remove pool-a` again once the lease file can be saved to drop them sooner."
        #expect(
            TokenAccounts.leasesNotDroppedText(
                label: "pool-a", tokenFile: true, account: false, leaseMinutes: 10)
                == "The token file was deleted. " + rerun)
        #expect(
            TokenAccounts.leasesNotDroppedText(
                label: "pool-a", tokenFile: false, account: false, leaseMinutes: 10)
                == rerun)
        #expect(
            TokenAccounts.leasesNotDroppedText(
                label: "pool-a", tokenFile: false, account: false, leaseMinutes: 1
            )
            .contains("within the lease time, 1 minute. "))
    }

    @Test func aFolderAccountsStopAfterItsLinksWereForgottenNamesTheLinkCommand() throws {
        let folders = FolderAccountsCLITests()
        let cli = try folders.setUp()
        defer { cli.cleanup() }
        try folders.linked(cli)
        let had = HookRecord(context: context(cli)).linkState(for: "spare")
        #expect(had.linked && !had.entries.isEmpty)
        #expect(try cli.run(["pick", "--json", "--exclude", "main"]).status == 0)
        let launch = try #require(launchFiles(cli).first)
        // Bytes that are not exactly a pick's may hold a token, so the remove must stop on it.
        try (Data(contentsOf: launch) + Data([0x0A])).write(to: launch)
        try lockEntry(launch)
        defer { _ = try? runNamedCapturing(["chflags", "nouchg,nouappnd", launch.path]) }

        let stopped = try cli.run(["remove", "spare"])
        #expect(stopped.status == 1)
        // The pick is recent, so its file is overwritten, and the flag on it is named first.
        let shownPath =
            "~/.agent-balancer/" + LaunchFiles.folder + "/spare/" + launch.lastPathComponent
        let refusal =
            "Error: Refused `\(shownPath)`: it has the `uchg` flag set, so the tool cannot replace or delete it. Run `chflags nouchg \(shownPath)` in Terminal. "
        let forgot =
            "The links of 'spare' were forgotten, so the account counts as not linked until `agent-balancer link spare` records them again."
        #expect(
            said(stopped.stderr).contains(
                refusal + Self.removeNotCleared(" The account was kept.", label: "spare") + " "
                    + forgot + "\n"))
        let left = HookRecord(context: context(cli)).linkState(for: "spare")
        #expect(!left.linked && left.entries.isEmpty)
        #expect(try ConfigStore(context: context(cli)).loadRequired().account("spare") != nil)
        // The command it names records the links again.
        let named = spans(said(stopped.stderr)).filter { $0.hasPrefix("agent-balancer link") }
        #expect(named == ["agent-balancer link spare"])
        let relinked = try cli.runOnTerminal(["link", "spare"], typing: "spare\n")
        #expect(relinked.status == 0, "\(said(relinked.stderr))")
        #expect(HookRecord(context: context(cli)).linkState(for: "spare") == had)
        guard try followNotCleared(said(stopped.stderr), cli) != nil else {
            Issue.record("the stop names no fix")
            return
        }
        let again = try cli.run(["remove", "spare"])
        #expect(again.status == 0)
        #expect(try ConfigStore(context: context(cli)).loadRequired().account("spare") == nil)
    }

    @Test func aFolderMissingUnderALockedFolderNamesTheUnlockFirstAndARerunPasses() throws {
        let cli = try setUp(token: Canary.realShapeToken())
        defer { cli.cleanup() }
        let root = launchRoot(cli)
        // The launch folder is there, made by another label's pick, and locked; `pool-a`'s is not.
        #expect(try cli.run(["run", "--print-command", "main"]).status == 0)
        try lockEntry(root)
        defer { _ = try? runNamedCapturing(["chflags", "nouchg,nouappnd", root.path]) }
        let place = "~/.agent-balancer/" + LaunchFiles.folder

        let stopped = try cli.run(["run", "--print-command", "pool-a"])
        #expect(stopped.status == 1)
        #expect(
            said(stopped.stderr).contains(
                "Error: Refused `" + place + "/pool-a`: it is missing and could not be made in `"
                    + place + "`. Run `chflags nouchg,nouappnd " + place
                    + "` first if it is locked, then `chmod -N " + place + "`, then `chmod 700 "
                    + place + "` in Terminal.\n"))
        try followRefusal(said(stopped.stderr), cli)
        let again = try cli.run(["run", "--print-command", "pool-a"])
        #expect(again.status == 0)
    }
}

/// A stop of a `folder` account's remove leaves the links sentence out when it had no links.
extension PersonCommandsCLITests {
    /// Makes a pick of the `login` account `main` in `cli`, with the caller settings `settings`
    /// when given, then renames it `primary`. Returns the launch file that pick wrote under
    /// `main` and its bytes.
    func renamedLoginPick(_ cli: CLIHome, settings: String? = nil) throws -> (
        file: URL, bytes: Data
    ) {
        try cli.fakeFixture("logged_in")
        try cli.fakeProbe("ok.jsonl")
        try cli.fake("default.exit", "0")
        var config = Config(accounts: [
            Account(
                label: "main", kind: Kind.login, role: Role.pool, email: "main@example.com",
                expectedPlanTier: "max_20x")
        ])
        config.fable.probe = false
        if settings != nil {
            config.launch = LaunchSettings(
                settingsKeys: ["env", "crossSessionInbound"],
                envNames: ["CLAUDE_ROLE", "PROJECT_CODE", "REGION", "TEAM_NAME"])
        }
        try ConfigStore(context: context(cli)).save(config)
        try HookRecord(context: context(cli)).record(.empty)
        let caller = settings.map { ["--settings", $0] } ?? []
        let picked = try cli.run(["pick", "--json"] + caller)
        #expect(picked.status == 0, "\(said(picked.stderr))")
        let file = try #require(launchFiles(cli).first)
        let bytes = try Data(contentsOf: file)
        #expect(try cli.run(["config", "set", "main", "label", "primary"]).status == 0)
        return (file, bytes)
    }

    @Test func aFolderAccountWithNoLinksStopsWithoutTheLinksSentence() throws {
        let cli = try CLIHome()
        defer { cli.cleanup() }
        defer { clearAccessLists(cli) }
        let (file, written) = try renamedLoginPick(cli)
        #expect(try cli.run(["add", "main", "--kind", Kind.folder]).status == 0)
        // A launch file of the label's own that the remove cannot delete.
        let own = file.deletingLastPathComponent().appendingPathComponent("l-0000beef.json")
        // Bytes that are not exactly a pick's may hold a token.
        try (written + Data([0x0A])).write(to: own)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: own.path)
        try denyOwnerOf(own, "delete")

        let stopped = try cli.run(["remove", "main"])
        #expect(stopped.status == 1)
        #expect(
            said(stopped.stderr).contains(
                "Error: " + Self.removeNotCleared(" The account was kept.", label: "main") + "\n"))
        #expect(try ConfigStore(context: context(cli)).loadRequired().account("main") != nil)
    }
}
