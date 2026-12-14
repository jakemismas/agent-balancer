import Foundation
import Testing

@testable import Core

/// The folder of a Codex folder account, the recipe and the starts of `codex` it allows, and the
/// writer's reach of `add`, `login`, `logout` and `remove`. Every lookup of `codex` is limited to
/// the temporary home, so no test reaches a real one.
@Suite struct CodexFolderTests {
    final class World {
        let home: TestHome
        let context: ToolContext
        let account: Account
        var config: Config

        init(make: Bool = true, ambient: [String: String]? = nil) throws {
            home = try TestHome()
            context = home.context(
                ambient: ambient ?? ["HOME": home.home.path, "PATH": "/usr/bin:/bin"])
            var account = Account(label: "cf", kind: Kind.folder, role: Role.pool)
            account.engine = Engine.codex
            self.account = account
            config = Config(accounts: [account])
            config.fable.probe = false
            try ConfigStore(context: context).save(config)
            if make { try CodexFolder.make(context: context, label: "cf") }
        }

        var folder: URL { home.home.appendingPathComponent(".agent-balancer/engines/codex/cf") }
        var codexHome: URL { home.home.appendingPathComponent(".codex") }
        var candidates: [URL] { [home.home.appendingPathComponent(".local/bin/codex")] }

        func runner() -> CodexRunner { CodexRunner(context: context, candidates: candidates) }

        func installFake() throws {
            _ = try FakeEngineTests.fake(.codex, in: home.home)
        }
    }

    static func mode(_ url: URL) -> Int {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes?[.posixPermissions] as? NSNumber)?.intValue ?? -1
    }

    /// Each folder from `root` down to `url` at 0700, as the tool's own are, so a check that
    /// refuses one refuses it for what the test planted and not for its mode.
    static func privateFolders(_ url: URL, under root: URL) throws {
        var at = root
        for part in url.path.dropFirst(root.path.count).split(separator: "/") {
            at.appendPathComponent(String(part))
            if !FileManager.default.fileExists(atPath: at.path) {
                try FileManager.default.createDirectory(at: at, withIntermediateDirectories: false)
            }
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: at.path)
        }
    }

    // MARK: the recipe

    @Test func aFolderAccountsRecipeSetsCodexHomeToItsOwnFolderAndNamesTheRestToUnset() throws {
        let w = try World()
        let provider = try #require(EngineRegistry.standard.provider(for: Engine.codex))
        let recipe = try provider.bound(to: w.context).recipe(for: w.account, caller: nil)
        #expect(recipe.program == .codex)
        #expect(recipe.arguments.isEmpty)
        #expect(recipe.environment == ["CODEX_HOME": w.folder.path])
        #expect(recipe.unsetNames == ["CLAUDE_CONFIG_DIR", "OPENAI_API_KEY", "CODEX_API_KEY"])
        try EnginePick.checkRecipe(recipe, spec: EngineTable.codex)
        // The login account keeps its recipe: no home variable at all.
        var login = w.account
        login.kind = Kind.login
        let plain = try provider.bound(to: w.context).recipe(for: login, caller: nil)
        #expect(plain.environment.isEmpty)
    }

    @Test func noRecipeEverNamesTheDefaultFolderOrLeavesTheVariableOut() throws {
        let w = try World()
        let provider = CodexProvider(context: w.context)
        // The default folder made a link to the account's folder: the two are one, so no child
        // may start there with the variable set or left out.
        try FileManager.default.createSymbolicLink(at: w.codexHome, withDestinationURL: w.folder)
        #expect(throws: ToolError(CodexRunner.defaultHomeRefusal, code: .checkFailed)) {
            try provider.recipe(for: w.account, caller: nil)
        }
        #expect(throws: ToolError.self) {
            try CodexRunner.requireOwnHome(w.folder, context: w.context)
        }
        #expect(throws: ToolError.self) {
            try CodexRunner.requireOwnHome(w.codexHome, context: w.context)
        }
    }

    @Test func aFolderThatIsMissingALinkOrWithoutItsConfigFileGivesNoRecipe() throws {
        let missing = try World(make: false)
        #expect(CodexFolder.problem(context: missing.context, label: "cf") == .missing)
        #expect(throws: ToolError.self) {
            try CodexProvider(context: missing.context).recipe(for: missing.account, caller: nil)
        }
        let linked = try World(make: false)
        let decoy = linked.home.home.appendingPathComponent("decoy")
        try Self.privateFolders(decoy, under: linked.home.home)
        try Self.privateFolders(
            linked.folder.deletingLastPathComponent(), under: linked.home.home)
        try FileManager.default.createSymbolicLink(at: linked.folder, withDestinationURL: decoy)
        #expect(CodexFolder.problem(context: linked.context, label: "cf") == .refused)
        #expect(throws: ToolError.self) {
            try CodexProvider(context: linked.context).recipe(for: linked.account, caller: nil)
        }
        let bare = try World()
        try FileManager.default.removeItem(at: bare.folder.appendingPathComponent("config.toml"))
        #expect(CodexFolder.problem(context: bare.context, label: "cf") == .noConfig)
        #expect(throws: ToolError.self) {
            try CodexProvider(context: bare.context).recipe(for: bare.account, caller: nil)
        }
        // The one usable folder passes.
        let good = try World()
        #expect(CodexFolder.problem(context: good.context, label: "cf") == nil)
        #expect(try CodexFolder.usableHome(context: good.context, label: "cf") == good.folder)
    }

    @Test func aTypedLineSetsTheHomeVariableAndRefusesAPathALineCannotHold() throws {
        let spec = EngineTable.codex
        let set = LaunchRecipe(
            program: .codex, arguments: [], environment: ["CODEX_HOME": "/tmp/a/engines/codex/cf"],
            unsetNames: [])
        #expect(
            try EnginePick.homeAssignment(recipe: set, spec: spec)
                == "CODEX_HOME='/tmp/a/engines/codex/cf' ")
        let none = LaunchRecipe(program: .codex, arguments: [], environment: [:], unsetNames: [])
        #expect(try EnginePick.homeAssignment(recipe: none, spec: spec) == "")
        for bad in ["/tmp/a b/cf", "/tmp/a'b/cf", "relative/cf", "/tmp/../cf"] {
            var odd = set
            odd.environment = ["CODEX_HOME": bad]
            #expect(throws: ToolError.self, "\(bad)") {
                try EnginePick.homeAssignment(recipe: odd, spec: spec)
            }
        }
    }

    // MARK: the folder

    @Test func makeWritesOnlyThePrivateConfigFileAndRefusesAFolderThatHoldsAnything() throws {
        let w = try World()
        #expect(
            try FileManager.default.contentsOfDirectory(atPath: w.folder.path) == ["config.toml"])
        let file = w.folder.appendingPathComponent("config.toml")
        #expect(try String(contentsOf: file, encoding: .utf8) == CodexFolder.configText)
        #expect(Self.mode(file) == 0o600)
        for url in [w.folder, w.folder.deletingLastPathComponent()] {
            #expect(Self.mode(url) == 0o700)
        }
        // The account's folder now holds a file, so it is no folder `add` may take.
        #expect(throws: ToolError.self) {
            try CodexFolder.requireMakeable(context: w.context, label: "cf")
        }
        let empty = try World(make: false)
        try Self.privateFolders(empty.folder, under: empty.home.home)
        #expect(throws: Never.self) {
            try CodexFolder.requireMakeable(context: empty.context, label: "cf")
        }
    }

    @Test func removeOwnFilesDeletesOnlyTheConfigFileItMadeAndFoldersLeftEmpty() throws {
        // Alone: the file and every folder up to `engines` go.
        let alone = try World()
        #expect(CodexFolder.removeOwnFiles(context: alone.context, label: "cf").folderGone)
        #expect(
            !FileManager.default.fileExists(
                atPath: alone.home.home.appendingPathComponent(".agent-balancer/engines").path))
        // Beside Codex's own file: the tool's file goes, the folder and Codex's file stay.
        let shared = try World()
        let theirs = shared.folder.appendingPathComponent("history.jsonl")
        try Data("x\n".utf8).write(to: theirs)
        #expect(!CodexFolder.removeOwnFiles(context: shared.context, label: "cf").folderGone)
        #expect(
            try FileManager.default.contentsOfDirectory(atPath: shared.folder.path) == [
                "history.jsonl"
            ])
        // A config file Codex or a person changed is no longer only the tool's, so it stays.
        let changed = try World()
        let file = changed.folder.appendingPathComponent("config.toml")
        try Data((CodexFolder.configText + "model = \"x\"\n").utf8).write(to: file)
        #expect(!CodexFolder.removeOwnFiles(context: changed.context, label: "cf").folderGone)
        #expect(FileManager.default.fileExists(atPath: file.path))
        // A link in its place is never followed and stays.
        let linked = try World()
        let decoy = linked.home.home.appendingPathComponent("decoy.toml")
        try Data(CodexFolder.configText.utf8).write(to: decoy)
        let link = linked.folder.appendingPathComponent("config.toml")
        try FileManager.default.removeItem(at: link)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: decoy)
        #expect(!CodexFolder.removeOwnFiles(context: linked.context, label: "cf").folderGone)
        #expect(
            (try? FileManager.default.destinationOfSymbolicLink(atPath: link.path)) == decoy.path)
        #expect(try String(contentsOf: decoy, encoding: .utf8) == CodexFolder.configText)
        // Another account's folder keeps the folders above both.
        let two = try World()
        try CodexFolder.make(context: two.context, label: "cg")
        #expect(CodexFolder.removeOwnFiles(context: two.context, label: "cf").folderGone)
        #expect(CodexFolder.problem(context: two.context, label: "cg") == nil)
    }

    /// Config files that are not the tool's, each saved as a new file: one of the same length
    /// with other text, one a byte shorter, one a byte longer, an empty one and one of 1 MiB.
    static let foreignConfigs: [String: String] = [
        "same length": "cli_auth_credentials_store = \"auto\"\n",
        "one byte shorter": "cli_auth_credentials_store = \"file\"",
        "one byte longer": "cli_auth_credentials_store = \"file\"\n\n",
        "empty": "",
        "1 MiB": String(repeating: "#", count: 1_048_576),
    ]

    @Test(arguments: ["same length", "one byte shorter", "one byte longer", "empty", "1 MiB"])
    func removeOwnFilesKeepsAConfigFileThatIsNotTheToolsByteForByte(shape: String) throws {
        let w = try World()
        let file = w.folder.appendingPathComponent("config.toml")
        let bytes = Data(try #require(Self.foreignConfigs[shape]).utf8)
        let own = Data(CodexFolder.configText.utf8)
        #expect(bytes != own)
        #expect(shape != "same length" || bytes.count == own.count)
        try FileManager.default.removeItem(at: file)
        try bytes.write(to: file)
        let removal = CodexFolder.removeOwnFiles(context: w.context, label: "cf")
        #expect(removal == CodexFolder.Removal(config: .kept, folderGone: false), "\(shape)")
        #expect(try Data(contentsOf: file) == bytes, "\(shape)")
    }

    /// The rule is the bytes: the tool's one line, saved again as a new file, holds nothing else.
    @Test func removeOwnFilesDeletesTheToolsLineSavedAgainAsANewFile() throws {
        let w = try World()
        let file = w.folder.appendingPathComponent("config.toml")
        try FileManager.default.removeItem(at: file)
        try Data(CodexFolder.configText.utf8).write(to: file)
        #expect(
            CodexFolder.removeOwnFiles(context: w.context, label: "cf")
                == CodexFolder.Removal(config: .deleted, folderGone: true))
    }

    @Test func removeOwnFilesSaysSoWhenTheToolsFileCannotBeDeleted() throws {
        let w = try World()
        let file = w.folder.appendingPathComponent("config.toml")
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: file.path)
        defer {
            try? FileManager.default.setAttributes(
                [.immutable: false],
                ofItemAtPath: w.folder.appendingPathComponent("config.toml").path)
        }
        #expect(
            CodexFolder.removeOwnFiles(context: w.context, label: "cf")
                == CodexFolder.Removal(config: .failed, folderGone: false))
        #expect(try Data(contentsOf: file) == Data(CodexFolder.configText.utf8))
    }

    /// Only a file of the size the tool wrote is opened to compare: one a byte shorter or longer
    /// stays unopened, and one of that size with other bytes is opened and stays.
    @Test func removeOwnFileOpensOnlyAFileOfTheSizeItWrote() throws {
        let home = try TestHome()
        let root = home.context.dataRoot
        let writer = NoFollowWriter(root: root)
        let expected = Data("only the tool's line\n".utf8)
        NoFollowWriter.trace.watch(root)
        defer { NoFollowWriter.trace.stop(root) }
        let files = [
            ("shorter", Data(expected.dropLast())), ("longer", expected + Data("x".utf8)),
            ("same", Data("ONLY THE TOOL'S LINE\n".utf8)),
        ]
        for (name, data) in files {
            try writer.put(data, folders: ["engines"], name: name)
            #expect(
                try writer.removeOwnFile(folders: ["engines"], name: name, holding: expected)
                    == .kept, "\(name)")
        }
        var opened: [String] = []
        for event in NoFollowWriter.trace.events(root) {
            if case .checked(let path, .readable) = event { opened.append(path) }
        }
        #expect(opened == ["engines/same"])
    }

    /// The name is checked again on the folder handle it was read through, right before the
    /// delete: a file renamed over it after the read, longer or of the same size, and the file
    /// written in place all stay.
    @Test(arguments: ["renamed over, longer", "renamed over, same size", "written in place"])
    func removeOwnFileKeepsAFileThatChangedAfterItWasRead(change: String) throws {
        let home = try TestHome()
        let writer = NoFollowWriter(root: home.context.dataRoot)
        let name = "own-\(UUID().uuidString).txt"
        let expected = Data("only the tool's line\n".utf8)
        try writer.put(expected, folders: ["engines"], name: name)
        let path = home.context.dataRoot.appendingPathComponent("engines/\(name)").path
        let other = Data(
            (change == "renamed over, longer"
                ? "only the tool's line\nand more\n"
                : "ONLY THE TOOL'S LINE\n").utf8)
        let inPlace = change == "written in place"
        NoFollowWriter.beforeOwnFileDelete.set(name) {
            if inPlace {
                let handle = try FileHandle(forWritingTo: URL(fileURLWithPath: path))
                try handle.write(contentsOf: other)
                try handle.close()
            } else {
                try other.write(to: URL(fileURLWithPath: path + ".new"))
                guard rename(path + ".new", path) == 0 else { throw ToolError("no swap") }
            }
        }
        defer { NoFollowWriter.beforeOwnFileDelete.set(name, nil) }
        #expect(
            try writer.removeOwnFile(folders: ["engines"], name: name, holding: expected) == .kept,
            "\(change)")
        #expect(try Data(contentsOf: URL(fileURLWithPath: path)) == other, "\(change)")
    }

    /// The names in the test data folder's `engines` that start the random name `removeOwnFile`
    /// moves `name` to.
    static func asideNames(_ root: URL, of name: String) -> [String] {
        let names =
            (try? FileManager.default.contentsOfDirectory(
                atPath: root.appendingPathComponent("engines").path)) ?? []
        return names.filter { $0.hasPrefix(NoFollowWriter.asidePrefix(name)) }
    }

    /// Darwin has no delete by descriptor, so the file moves to a new random name in its own
    /// folder and is deleted under that name: no entry is left under either.
    @Test func removeOwnFileDeletesTheFileUnderANewRandomNameInItsFolder() throws {
        let home = try TestHome()
        let root = home.context.dataRoot
        let writer = NoFollowWriter(root: root)
        let name = "own-\(UUID().uuidString).txt"
        let expected = Data("only the tool's line\n".utf8)
        try writer.put(expected, folders: ["engines"], name: name)
        NoFollowWriter.trace.watch(root)
        defer { NoFollowWriter.trace.stop(root) }
        #expect(
            try writer.removeOwnFile(folders: ["engines"], name: name, holding: expected)
                == .deleted)
        #expect(
            try FileManager.default.contentsOfDirectory(
                atPath: root.appendingPathComponent("engines").path
            ).isEmpty)
        var changes: [String] = []
        for event in NoFollowWriter.trace.events(root) {
            if case .file(let path, let change) = event { changes.append("\(change) \(path)") }
        }
        let aside = changes.last.map { String($0.dropFirst("delete engines/".count)) } ?? ""
        let random = aside.dropFirst(NoFollowWriter.asidePrefix(name).count)
        #expect(aside.hasPrefix(NoFollowWriter.asidePrefix(name)), "\(changes)")
        #expect(random.count == 16 && random.allSatisfy(\.isHexDigit), "\(aside)")
        #expect(
            changes == [
                "delete engines/\(name)", "create engines/\(aside)", "delete engines/\(aside)",
            ])
    }

    /// Right before the move, a file renamed over the name (of the same size or longer), a link
    /// renamed over it and the file written in place each fail the check under the random name and
    /// move back, where they stay; a name gone by then is missing. Nothing stays under a random
    /// name.
    @Test(arguments: [
        "renamed over, same size", "renamed over, longer", "a link renamed over",
        "written in place", "gone",
    ])
    func removeOwnFileKeepsWhatTookTheNameRightBeforeTheMove(change: String) throws {
        let home = try TestHome()
        let root = home.context.dataRoot
        let writer = NoFollowWriter(root: root)
        let name = "own-\(UUID().uuidString).txt"
        let expected = Data("only the tool's line\n".utf8)
        try writer.put(expected, folders: ["engines"], name: name)
        let path = root.appendingPathComponent("engines/\(name)").path
        let other = Data(
            (change == "renamed over, longer"
                ? "only the tool's line\nand more\n" : "ONLY THE TOOL'S LINE\n").utf8)
        // What the link points to holds the tool's bytes, so only a followed link would pass.
        let decoy = home.home.appendingPathComponent("decoy-\(UUID().uuidString).txt")
        try expected.write(to: decoy)
        NoFollowWriter.beforeOwnFileMove.set(name) {
            switch change {
            case "written in place":
                let handle = try FileHandle(forWritingTo: URL(fileURLWithPath: path))
                try handle.write(contentsOf: other)
                try handle.close()
            case "a link renamed over":
                guard symlink(decoy.path, path + ".new") == 0, rename(path + ".new", path) == 0
                else { throw ToolError("no swap") }
            case "gone":
                guard unlink(path) == 0 else { throw ToolError("no delete") }
            default:
                try other.write(to: URL(fileURLWithPath: path + ".new"))
                guard rename(path + ".new", path) == 0 else { throw ToolError("no swap") }
            }
        }
        defer { NoFollowWriter.beforeOwnFileMove.set(name, nil) }
        let result = try writer.removeOwnFile(folders: ["engines"], name: name, holding: expected)
        #expect(result == (change == "gone" ? .missing : .kept), "\(change)")
        #expect(Self.asideNames(root, of: name).isEmpty, "\(change)")
        switch change {
        case "gone":
            #expect(!FileManager.default.fileExists(atPath: path))
        case "a link renamed over":
            #expect(
                (try? FileManager.default.destinationOfSymbolicLink(atPath: path)) == decoy.path)
        default:
            #expect(FileManager.default.contents(atPath: path) == other, "\(change)")
        }
        #expect(FileManager.default.contents(atPath: decoy.path) == expected, "\(change)")
    }

    /// What a change after the move comes to. A file saved under the name stays, the tool's own
    /// bytes included, and the tool's file is deleted under the random name. A file renamed over
    /// the random name, of its mode or not, or the moved file written in place, fails the check
    /// there and moves back under the name. When it fails and another file took the name
    /// meanwhile, it stays under the random name, which the result names. A moved file gone before
    /// the move back is missing.
    @Test(arguments: [
        "saved under the name", "renamed over the random name",
        "renamed over the random name, at its mode", "written in place",
        "written in place, and saved under the name", "deleted",
    ])
    func removeOwnFileJudgesTheMovedFileUnderItsRandomName(change: String) throws {
        let home = try TestHome()
        let root = home.context.dataRoot
        let writer = NoFollowWriter(root: root)
        let name = "own-\(UUID().uuidString).txt"
        let expected = Data("only the tool's line\n".utf8)
        try writer.put(expected, folders: ["engines"], name: name)
        let path = root.appendingPathComponent("engines/\(name)").path
        let other = Data("ONLY THE TOOL'S LINE\n".utf8)
        NoFollowWriter.afterOwnFileMove.set(name) {
            guard let aside = Self.asideNames(root, of: name).first else {
                throw ToolError("nothing moved")
            }
            let moved = root.appendingPathComponent("engines/\(aside)").path
            if change.hasPrefix("written in place") {
                let handle = try FileHandle(forWritingTo: URL(fileURLWithPath: moved))
                try handle.write(contentsOf: other)
                try handle.close()
            }
            if change == "renamed over the random name" {
                try other.write(to: URL(fileURLWithPath: moved + ".new"))
                guard rename(moved + ".new", moved) == 0 else { throw ToolError("no swap") }
            }
            if change == "renamed over the random name, at its mode" {
                // Of the same size, owner and mode, so only its inode tells it apart.
                let made = FileManager.default.createFile(
                    atPath: moved + ".new", contents: other,
                    attributes: [.posixPermissions: 0o600])
                guard made, Self.mode(URL(fileURLWithPath: moved + ".new")) == 0o600,
                    rename(moved + ".new", moved) == 0
                else { throw ToolError("no swap") }
            }
            if change == "deleted" {
                guard unlink(moved) == 0 else { throw ToolError("no delete") }
            }
            if change.hasSuffix("saved under the name") {
                try expected.write(to: URL(fileURLWithPath: path))
            }
        }
        defer { NoFollowWriter.afterOwnFileMove.set(name, nil) }
        let result = try writer.removeOwnFile(folders: ["engines"], name: name, holding: expected)
        let left = Self.asideNames(root, of: name)
        let atName = FileManager.default.contents(atPath: path)
        switch change {
        case "saved under the name":
            #expect(result == .deleted)
            #expect(atName == expected)
            #expect(left.isEmpty)
        case "written in place, and saved under the name":
            #expect(left.count == 1)
            #expect(result == .keptAs(left.first ?? ""))
            #expect(atName == expected)
            let moved = root.appendingPathComponent("engines/\(left.first ?? "")").path
            #expect(FileManager.default.contents(atPath: moved) == other)
        case "deleted":
            #expect(result == .missing)
            #expect(atName == nil)
            #expect(left.isEmpty)
        default:
            #expect(result == .kept, "\(change)")
            #expect(atName == other, "\(change)")
            #expect(left.isEmpty, "\(change)")
        }
    }

    /// What a refused delete or move back comes to. The moved file locked before its delete stays
    /// under the random name, since the lock refuses the move back too, and no other file is said
    /// to have taken its name; unlocked before the move back, it moves back as a file that could
    /// not be deleted. Another file renamed over the random name and locked there stays there.
    @Test(arguments: [
        "locked", "locked, then unlocked before the move back",
        "another file renamed over the random name and locked",
    ])
    func removeOwnFileEndsEachRefusedDeleteOrMoveBackByWhatItLeaves(change: String) throws {
        let home = try TestHome()
        let root = home.context.dataRoot
        let writer = NoFollowWriter(root: root)
        let name = "own-\(UUID().uuidString).txt"
        let expected = Data("only the tool's line\n".utf8)
        try writer.put(expected, folders: ["engines"], name: name)
        let path = root.appendingPathComponent("engines/\(name)").path
        let other = Data("ONLY THE TOOL'S LINE\n".utf8)
        defer {
            for left in [name] + Self.asideNames(root, of: name) {
                try? FileManager.default.setAttributes(
                    [.immutable: false],
                    ofItemAtPath: root.appendingPathComponent("engines/\(left)").path)
            }
        }
        NoFollowWriter.afterOwnFileMove.set(name) {
            guard let aside = Self.asideNames(root, of: name).first else {
                throw ToolError("nothing moved")
            }
            let moved = root.appendingPathComponent("engines/\(aside)").path
            if change == "another file renamed over the random name and locked" {
                try other.write(to: URL(fileURLWithPath: moved + ".new"))
                guard rename(moved + ".new", moved) == 0 else { throw ToolError("no swap") }
            }
            if change.hasPrefix("locked") || change.hasSuffix("and locked") {
                try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: moved)
            }
        }
        defer { NoFollowWriter.afterOwnFileMove.set(name, nil) }
        NoFollowWriter.beforeOwnFileMoveBack.set(name) {
            guard change == "locked, then unlocked before the move back",
                let aside = Self.asideNames(root, of: name).first
            else { return }
            try FileManager.default.setAttributes(
                [.immutable: false],
                ofItemAtPath: root.appendingPathComponent("engines/\(aside)").path
            )
        }
        defer { NoFollowWriter.beforeOwnFileMoveBack.set(name, nil) }
        let result = try writer.removeOwnFile(folders: ["engines"], name: name, holding: expected)
        let left = Self.asideNames(root, of: name)
        let atName = FileManager.default.contents(atPath: path)
        let atAside = left.first.flatMap {
            FileManager.default.contents(atPath: root.appendingPathComponent("engines/\($0)").path)
        }
        if change == "locked, then unlocked before the move back" {
            #expect(result == .failed)
            #expect(atName == expected)
            #expect(left.isEmpty)
        } else {
            #expect(left.count == 1, "\(change)")
            #expect(result == .stuckAs(left.first ?? ""), "\(change)")
            #expect(atName == nil, "\(change)")
            #expect(atAside == (change == "locked" ? expected : other), "\(change)")
        }
    }

    /// What `remove` says of the folder that stays once Codex signed the account out, for each end
    /// of the config file. The kept, failed, deleted and missing lines are the ones it printed
    /// before the file moved to a random name to be deleted.
    @Test func removeNamesWhatStaysOfTheFolderForEachEndOfTheConfigFile() {
        let place = "~/.agent-balancer/engines/codex/cf"
        let deleteAll = "To delete them, delete that folder yourself."
        func said(_ end: NoFollowWriter.OwnFileRemoval) -> String {
            CodexFolder.signedOutFolderText(label: "cf", config: end)
        }
        #expect(
            said(.kept)
                == "Codex signed it out. `\(place)/config.toml` is not the file this tool wrote, so it stays, with its folder `\(place)`. \(deleteAll)"
        )
        #expect(
            said(.failed)
                == "Codex signed it out. `\(place)/config.toml` could not be deleted, so it stays, with its folder `\(place)`. \(deleteAll)"
        )
        for end in [NoFollowWriter.OwnFileRemoval.deleted, .missing] {
            #expect(
                said(end)
                    == "Codex signed it out. Its folder `\(place)` stays with files Codex made in it, which this tool never opens or deletes. \(deleteAll)",
                "\(end)")
        }
        let aside = NoFollowWriter.asidePrefix(CodexFolder.configName) + "0123456789abcdef"
        #expect(
            said(.keptAs(aside))
                == "Codex signed it out. The file this tool checked at `\(place)/config.toml` stays as `\(place)/.config.toml.removing-0123456789abcdef`, since another file took its name while it was checked. Both stay with the folder `\(place)`. \(deleteAll)"
        )
        #expect(
            said(.stuckAs(aside))
                == "Codex signed it out. The file this tool checked at `\(place)/config.toml` was not deleted and could not be moved back, so it stays as `\(place)/.config.toml.removing-0123456789abcdef`, with its folder `\(place)`. \(deleteAll)"
        )
    }

    @Test func theRegistryJudgesACodexFolderAccountByItsOwnFolder() throws {
        let w = try World(make: false)
        // A refused folder where a Claude Code folder account of this label would sit is not its.
        let claudePlace = w.home.home.appendingPathComponent(".agent-balancer/accounts/cf")
        try Self.privateFolders(claudePlace.deletingLastPathComponent(), under: w.home.home)
        try FileManager.default.createSymbolicLink(
            at: claudePlace, withDestinationURL: w.home.home)
        #expect(throws: Never.self) { try ConfigStore(context: w.context).save(w.config) }
        // A link where its own folder belongs refuses the save, and the text names that link.
        try Self.privateFolders(w.folder.deletingLastPathComponent(), under: w.home.home)
        try FileManager.default.createSymbolicLink(at: w.folder, withDestinationURL: w.home.home)
        let refusal = #expect(throws: ToolError.self) {
            try ConfigStore(context: w.context).save(w.config)
        }
        #expect(refusal?.message.contains("engines/codex/cf` is a link") == true)
        // The token save's plan opens the folders the registry's rules open.
        let plan = TokenAccounts.savePlan(context: w.context, label: "tok", config: w.config)
        #expect(plan.targets.contains(.folder(["engines", "codex", "cf"], [.open])))
        #expect(!plan.targets.contains(.folder(FolderPaths.folders(label: "cf"), [.open])))
    }

    // MARK: reads, runs and sign-ins start codex only in the folder

    @Test func aReadOfAFolderAccountRunsInItsFolderAndAnUnusableFolderStartsNothing() throws {
        let w = try World()
        try w.installFake()
        try w.home.fake("codex-version.txt", "codex-cli 0.177.4\n")
        let reader = CodexReader(
            context: w.context, config: w.config, store: nil, candidates: w.candidates)
        _ = reader.refresh(account: w.account, force: true)
        #expect(w.home.fakeLines("codex-args.log") == ["--version", "app-server"])
        #expect(w.home.fakeRecord("codex-home.txt") == w.folder.path + "\n")
        // With the config file gone the read fails before any start, and no reading stays.
        try FileManager.default.removeItem(at: w.folder.appendingPathComponent("config.toml"))
        let failed = reader.refresh(account: w.account, force: true)
        #expect(failed.failed)
        #expect(failed.line.contains("folder"), "\(failed.line)")
        #expect(w.home.fakeLines("codex-args.log").count == 2)
        #expect(try ReadingStore(context: w.context).load(label: "cf") == nil)
    }

    @Test func runGivesTheFolderAndALaunchWithoutOneNeverFallsBackToTheDefault() throws {
        let w = try World()
        try w.installFake()
        var service = PickService(context: w.context)
        service.codexCandidates = w.candidates
        let launch = try service.prepareRun(label: "cf", arguments: [], printOnly: true)
        #expect(launch.configDir?.path == w.folder.path)
        #expect(launch.line == "CODEX_HOME='\(w.folder.path)' codex")
        // A folder account's launch with no folder starts nothing at all.
        let bare = RunLaunch(
            label: "cf", program: .codex, kind: Kind.folder, leaseId: "l-00000000",
            arguments: [], line: "", configDir: nil)
        #expect(throws: ToolError.self) { try service.launchCodex(bare) }
        #expect(throws: ToolError.self) { try w.runner().launchAttached(home: w.codexHome) }
        #expect(w.home.fakeLines("codex-launches.log").isEmpty)
    }

    /// Once Codex signs the account out, `remove`'s sign-out drops the stored reading before it
    /// returns, so no step after it can leave a reading that `pick` would offer.
    @Test func removesSignOutDropsTheReadingTheMomentCodexSignsTheAccountOut() throws {
        let w = try World()
        try w.installFake()
        let now = Date()
        var reading = Reading(
            source: ReadingSource.appServer, readAt: now,
            windows: [
                WindowName.sevenDay: WindowReading(
                    usedPercent: 34, resetsAt: now.addingTimeInterval(86_400), readAt: now)
            ])
        reading.engine = Engine.codex
        let store = ReadingStore(context: w.context)
        try store.save(reading, label: "cf")
        #expect(try store.load(label: "cf") != nil)
        let done = CodexSignIn.signOutForRemove(
            context: w.context, account: w.account, runner: w.runner())
        #expect(done.signOut == .signedOut && done.readingLeft == nil)
        #expect(try store.load(label: "cf") == nil)
        #expect(w.home.fakeLines("codex-args.log") == ["logout"])
    }

    // MARK: signing in again

    /// A signed-out folder account is sent to this tool's `login` for its own folder, since
    /// `codex login` signs in Codex's default folder; the login account's text stays as it was.
    @Test func aSignedOutFolderAccountIsSentToItsOwnLoginAndTheLoginAccountToCodexs() throws {
        let out = CodexStatus.unavailable(.signedOut, note: nil)
        #expect(
            CodexRefresh(label: "cf", status: out, kind: Kind.folder).line
                == "unavailable (signed out: sign in with agent-balancer login cf)")
        #expect(
            CodexRefresh(label: "cx", status: out, kind: Kind.login).line
                == "unavailable (signed out: sign in with codex in your own terminal)")
        let w = try World()
        let now = Date()
        var reading = Reading(
            source: ReadingSource.appServer, readAt: now,
            windows: [
                WindowName.sevenDay: WindowReading(
                    usedPercent: 34, resetsAt: now.addingTimeInterval(86_400), readAt: now)
            ])
        reading.engine = Engine.codex
        let signedOut = MenuEnginesTests.FixedHealth(answer: .signedOut)
        let folder = EngineStatus.row(
            w.account, reading: reading, spec: EngineTable.codex, provider: signedOut)
        #expect(folder.unavailable?.code == "signed_out")
        #expect(folder.unavailable?.command == "agent-balancer login cf")
        var login = w.account
        login.kind = Kind.login
        let own = EngineStatus.row(
            login, reading: reading, spec: EngineTable.codex, provider: signedOut)
        #expect(own.unavailable?.command == "codex login")
    }

    // MARK: the writer's journal

    @Test func theJournalOfAddLoginLogoutAndRemoveHoldsOnlyTheDataFolder() throws {
        let w = try World(make: false)
        try w.installFake()
        // Codex's own folder, with a sign-in, beside the tool's.
        try FileManager.default.createDirectory(
            at: w.codexHome, withIntermediateDirectories: true)
        let signIn = w.codexHome.appendingPathComponent(CredentialDenylist.codexSignIn)
        try Data("{\"access_token\":\"planted\"}".utf8).write(to: signIn)
        let roots = [w.context.dataRoot, w.context.home, w.codexHome]
        let skipping: Set<String> = [".agent-balancer", ".ab-fake"]
        let before = Self.tree(w.home.home, skipping: skipping)
        for root in roots { NoFollowWriter.trace.watch(root) }
        defer { for root in roots { NoFollowWriter.trace.stop(root) } }

        try TokenAccounts.updateConfig(context: w.context) { _ in
            try CodexFolder.requireMakeable(context: w.context, label: "cf")
            try CodexFolder.make(context: w.context, label: "cf")
        }
        let login = try CodexSignIn.login(
            context: w.context, account: w.account, runner: w.runner())
        #expect(login.status == 0 && login.readingLeft == nil)
        let logout = CodexSignIn.logout(context: w.context, account: w.account, runner: w.runner())
        #expect(logout.signOut == .signedOut && logout.readingLeft == nil)
        _ = try TokenAccounts.removeAccount(context: w.context, label: "cf", config: w.config) {
            _ in
            #expect(CodexFolder.removeOwnFiles(context: w.context, label: "cf").folderGone)
        }
        #expect(w.home.fakeLines("codex-args.log") == ["login", "logout"])

        var written: [String] = []
        for event in NoFollowWriter.trace.events(w.context.dataRoot) {
            if case .file(let path, let change) = event, change != .lockOpen {
                written.append(path)
            }
        }
        #expect(written.contains("engines/codex/cf/config.toml"), "\(written)")
        #expect(written.contains("config.json"), "\(written)")
        for path in written {
            #expect(!path.isEmpty && !path.hasPrefix("/"), "\(path)")
            #expect(!path.split(separator: "/").contains(".."), "\(path)")
        }
        #expect(NoFollowWriter.trace.events(w.context.home).isEmpty)
        #expect(NoFollowWriter.trace.events(w.codexHome).isEmpty)
        #expect(Self.tree(w.home.home, skipping: skipping) == before)
        #expect(try String(contentsOf: signIn, encoding: .utf8) == "{\"access_token\":\"planted\"}")
    }

    /// Each path under `root` but the folders in `skipping`, with what a change would move.
    static func tree(_ root: URL, skipping: Set<String>) -> [String: String] {
        var out: [String: String] = [:]
        func walk(_ folder: URL, _ relative: String) {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            for name in names {
                let path = relative.isEmpty ? name : relative + "/" + name
                if skipping.contains(path) { continue }
                let url = folder.appendingPathComponent(name)
                let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
                let type = attributes?[.type] as? FileAttributeType
                let size = (attributes?[.size] as? NSNumber)?.intValue ?? -1
                let modified =
                    (attributes?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
                out[path] = "\(String(describing: type)) \(size) \(modified)"
                if type == .typeDirectory { walk(url, path) }
            }
        }
        walk(root, "")
        return out
    }
}
