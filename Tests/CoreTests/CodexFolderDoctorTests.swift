import Foundation
import Testing

@testable import Core

/// What `doctor` says of `engines/`: each folder in `engines/codex` that no Codex folder account
/// uses, such as the one `remove` leaves when it cannot start Codex to sign the account out, by
/// its path and the steps that clear it, with nothing in it listed, opened or checked; and the
/// access-list scan of `engines/`, `engines/codex` and each Codex folder account's own folder.
@Suite struct CodexFolderDoctorTests {
    typealias World = CodexFolderTests.World

    func chmodRun(_ arguments: [String]) throws -> Int32 {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/chmod")
        task.arguments = arguments
        task.standardError = Pipe()
        try task.run()
        task.waitUntilExit()
        return task.terminationStatus
    }

    func folderLine(_ label: String) -> String {
        let place = "~/.agent-balancer/engines/codex/\(label)"
        return
            "`\(place)` belongs to no account and may still hold a Codex sign-in, which this tool never opens or deletes. To sign it out, run `CODEX_HOME=\(place) codex logout` in Terminal, but only while that folder's `config.toml` holds `cli_auth_credentials_store = \"file\"`: without it, Codex may sign out a sign-in kept elsewhere. Or delete the folder yourself."
    }

    func entryLine(_ label: String) -> String {
        "`~/.agent-balancer/engines/codex/\(label)` belongs to no account and is not a folder this tool can check, so it never opens or follows it. Delete it yourself once you no longer need it; deleting a link leaves what it points to as it is."
    }

    /// The folder the tool made for an account under `label` that the registry no longer holds,
    /// with a sign-in Codex left in it.
    func leaveBehind(_ w: World, _ label: String) throws -> URL {
        try CodexFolder.make(context: w.context, label: label)
        let folder = w.folder.deletingLastPathComponent().appendingPathComponent(label)
        let signIn = folder.appendingPathComponent(CredentialDenylist.codexSignIn)
        try Data("{\"planted\":\"sign-in\"}".utf8).write(to: signIn)
        return folder
    }

    @Test func doctorNamesEachEntryOfEnginesCodexThatNoCodexFolderAccountUses() throws {
        let w = try World()
        _ = try leaveBehind(w, "gone")
        let codex = w.folder.deletingLastPathComponent()
        // A link, a file, and a folder whose name no label can have, which is not named.
        try FileManager.default.createSymbolicLink(
            at: codex.appendingPathComponent("linked"), withDestinationURL: w.home.home)
        try Data().write(to: codex.appendingPathComponent("plain"))
        try FileManager.default.createDirectory(
            at: codex.appendingPathComponent("Not A Label"), withIntermediateDirectories: false)
        // Another engine's account under the label uses no folder here.
        var config = w.config
        config.accounts.append(Account(label: "gone", kind: Kind.token, role: Role.pool))
        #expect(
            DoctorChecks.foldersWithoutAccount(context: w.context, config: config) == [
                folderLine("gone"), entryLine("linked"), entryLine("plain"),
            ])
        // Once a Codex folder account uses it, nothing is said of it.
        var uses = w.config
        var account = Account(label: "gone", kind: Kind.folder, role: Role.pool)
        account.engine = Engine.codex
        uses.accounts.append(account)
        #expect(
            DoctorChecks.foldersWithoutAccount(context: w.context, config: uses) == [
                entryLine("linked"), entryLine("plain"),
            ])
        #expect(FileManager.default.fileExists(atPath: codex.appendingPathComponent("gone").path))
    }

    /// A folder no account uses is named as a folder while `engines/codex` is wider than 0700,
    /// which the scan names on its own line.
    @Test func aFolderLeftInAWiderEnginesCodexIsStillNamedAsAFolder() throws {
        let w = try World()
        _ = try leaveBehind(w, "gone")
        let codex = w.folder.deletingLastPathComponent()
        try FileManager.default.setAttributes([.posixPermissions: 0o750], ofItemAtPath: codex.path)
        #expect(
            DoctorChecks.foldersWithoutAccount(context: w.context, config: w.config) == [
                folderLine("gone")
            ])
        let place = "~/.agent-balancer/engines/codex"
        #expect(
            DoctorChecks.accessListProblems(context: w.context, config: w.config) == [
                "`\(place)` is wider than 0700, so the tool refuses it. Run `chmod 700 \(place)` in Terminal, then run `agent-balancer doctor` again."
            ])
    }

    /// Nothing in a folder no account uses is listed, opened or checked, even one whose access list
    /// would refuse it: no step of the scan or the names reaches a path at or below it, while the
    /// folder of the account in use is opened to check it.
    @Test func doctorNeverListsOpensOrChecksAnythingInAFolderNoAccountUses() throws {
        let w = try World()
        let gone = try leaveBehind(w, "gone")
        #expect(try chmodRun(["+a", "everyone allow read", gone.path]) == 0)
        defer { _ = try? chmodRun(["-N", gone.path]) }
        let before = CodexFolderTests.tree(gone, skipping: [])
        let root = w.context.dataRoot
        NoFollowWriter.trace.watch(root)
        defer { NoFollowWriter.trace.stop(root) }
        let shared = DoctorChecks.accessListProblems(context: w.context, config: w.config)
        let named = DoctorChecks.foldersWithoutAccount(context: w.context, config: w.config)
        #expect(shared.isEmpty, "\(shared)")
        #expect(named == [folderLine("gone")])
        let events = NoFollowWriter.trace.events(root).map { "\($0)" }
        #expect(events.contains("passed(\"engines/codex/cf\")"), "\(events)")
        #expect(!events.contains { $0.contains("engines/codex/gone") }, "\(events)")
        #expect(CodexFolderTests.tree(gone, skipping: []) == before)
    }

    /// The access-list scan judges `engines/`, `engines/codex` and the folder of each Codex folder
    /// account, each named with its command, and judges nothing in them: a shared `config.toml` in
    /// the account's folder is not named. Without the registry, no account's folder is opened.
    @Test(arguments: [["engines"], ["engines", "codex"], ["engines", "codex", "cf"]])
    func theAccessListScanNamesEachFolderOfEnginesWithItsCommand(path: [String]) throws {
        let w = try World()
        let url = path.reduce(w.context.dataRoot) { $0.appendingPathComponent($1) }
        let file = w.folder.appendingPathComponent(CodexFolder.configName)
        #expect(try chmodRun(["+a", "everyone allow read", file.path]) == 0)
        #expect(try chmodRun(["+a", "everyone allow read", url.path]) == 0)
        defer { _ = try? chmodRun(["-R", "-N", w.context.dataRoot.path]) }
        let place = (["~/.agent-balancer"] + path).joined(separator: "/")
        let line =
            "`\(place)` has an access list that lets another user or group in, or that cannot be read, so the tool refuses it. Run `chmod -N \(place)` in Terminal, then run `agent-balancer doctor` again."
        #expect(
            DoctorChecks.accessListProblems(context: w.context, config: w.config) == [line],
            "\(path)")
        #expect(
            DoctorChecks.accessListProblems(context: w.context, config: nil)
                == (path.count == 3 ? [] : [line]), "\(path)")
        #expect(try chmodRun(["-N", url.path]) == 0)
        #expect(DoctorChecks.accessListProblems(context: w.context, config: w.config).isEmpty)
    }

    @Test func theAccessListScanNamesACodexFolderAccountsFolderWiderThanPrivate() throws {
        let w = try World()
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o750], ofItemAtPath: w.folder.path)
        let place = "~/.agent-balancer/engines/codex/cf"
        #expect(
            DoctorChecks.accessListProblems(context: w.context, config: w.config) == [
                "`\(place)` is wider than 0700, so the tool refuses it. Run `chmod 700 \(place)` in Terminal, then run `agent-balancer doctor` again."
            ])
    }
}
