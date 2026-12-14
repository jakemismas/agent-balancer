import Foundation
import Testing

@testable import Core

private func runChmodTool(_ arguments: [String]) throws -> Int32 {
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/bin/chmod")
    task.arguments = arguments
    task.standardError = Pipe()
    try task.run()
    task.waitUntilExit()
    return task.terminationStatus
}

/// What `remove` says when it cannot start Codex to sign a folder account out, and how `doctor`
/// then names the folder it left, with the steps that clear it and nothing in it opened; and the
/// access-list scan of a Codex folder account's own folder.
extension CodexFolderCLITests {
    var leftPlace: String { "~/.agent-balancer/engines/codex/\(Self.label)" }

    /// Each line of `out` that names the folder of the label.
    func linesNaming(_ out: Support.Output) -> [String] {
        text(out.stdout).split(separator: "\n").map(String.init).filter {
            $0.contains("engines/codex/\(Self.label)")
        }
    }

    @Test func doctorNamesTheFolderARemoveLeftWithoutItsConfigFileAndOpensNothingInIt() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let dir = folder(cli)
        let canary = Canary(name: "left-sign-in", value: EngineHomes.token("eyJ"))
        try "{\"access_token\":\"\(canary.value)\"}".write(
            to: dir.appendingPathComponent(CredentialDenylist.codexSignIn), atomically: true,
            encoding: .utf8)
        try FileManager.default.removeItem(at: dir.appendingPathComponent("config.toml"))
        let out = try cli.run(["remove", Self.label])
        #expect(out.status == 0, "\(text(out.stderr))")
        #expect(
            text(out.stdout).contains(
                "Its folder `\(leftPlace)` was left as it is, since the config.toml this tool wrote is gone, so Codex was not started to sign it out: it could sign out an account kept elsewhere. To delete it, delete that folder yourself."
            ), "\(text(out.stdout))")
        let before = TreeSnapshot.take(dir)
        let doctor = try cli.run(["doctor"])
        #expect(doctor.status == 0, "\(text(doctor.stdout))")
        #expect(
            linesNaming(doctor) == [
                "Warning: `\(leftPlace)` belongs to no account and may still hold a Codex sign-in, which this tool never opens or deletes. To sign it out, run `CODEX_HOME=\(leftPlace) codex logout` in Terminal, but only while that folder's `config.toml` holds `cli_auth_credentials_store = \"file\"`: without it, Codex may sign out a sign-in kept elsewhere. Or delete the folder yourself."
            ])
        #expect(Gathered.found([canary], in: doctor.stdout + doctor.stderr).isEmpty)
        #expect(TreeSnapshot.take(dir) == before)
        #expect(cli.fakeRecord("codex-args.log").isEmpty, "codex was started")
    }

    @Test func doctorNamesALinkARemoveLeftWhereTheFolderBelongsAndNeverFollowsIt() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let dir = folder(cli)
        let moved = cli.home.appendingPathComponent("moved")
        try FileManager.default.moveItem(at: dir, to: moved)
        let canary = Canary(name: "moved-sign-in", value: EngineHomes.token("eyJ"))
        try "{\"access_token\":\"\(canary.value)\"}".write(
            to: moved.appendingPathComponent(CredentialDenylist.codexSignIn), atomically: true,
            encoding: .utf8)
        try FileManager.default.createSymbolicLink(at: dir, withDestinationURL: moved)
        let out = try cli.run(["remove", Self.label])
        #expect(out.status == 0, "\(text(out.stderr))")
        #expect(
            text(out.stdout).contains(
                "Its folder `\(leftPlace)` was left as it is, since it is not a folder this tool can check, so Codex was not started to sign it out. To delete it, delete that folder yourself."
            ), "\(text(out.stdout))")
        let before = TreeSnapshot.take(moved)
        let doctor = try cli.run(["doctor"])
        #expect(doctor.status == 0, "\(text(doctor.stdout))")
        #expect(
            linesNaming(doctor) == [
                "Warning: `\(leftPlace)` belongs to no account and is not a folder this tool can check, so it never opens or follows it. Delete it yourself once you no longer need it; deleting a link leaves what it points to as it is."
            ])
        #expect(Gathered.found([canary], in: doctor.stdout + doctor.stderr).isEmpty)
        #expect(TreeSnapshot.take(moved) == before)
        #expect(
            (try? FileManager.default.destinationOfSymbolicLink(atPath: dir.path)) == moved.path)
        #expect(cli.fakeRecord("codex-args.log").isEmpty, "codex was started")
    }

    @Test func doctorNamesAnAccessListOnACodexFolderAccountsFolderUntilItsCommandRuns() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let dir = folder(cli)
        #expect(try runChmodTool(["+a", "everyone allow read", dir.path]) == 0)
        defer { _ = try? runChmodTool(["-N", dir.path]) }
        let doctor = try cli.run(["doctor"])
        #expect(doctor.status == 1, "\(text(doctor.stdout))")
        #expect(
            linesNaming(doctor) == [
                "Error: `\(leftPlace)` has an access list that lets another user or group in, or that cannot be read, so the tool refuses it. Run `chmod -N \(leftPlace)` in Terminal, then run `agent-balancer doctor` again."
            ])
        #expect(try runChmodTool(["-N", dir.path]) == 0)
        let clean = try cli.run(["doctor"])
        #expect(clean.status == 0, "\(text(clean.stdout))")
        #expect(linesNaming(clean).isEmpty, "\(text(clean.stdout))")
    }

    /// The access time of `url`, read without following a link.
    func accessTime(_ url: URL) -> String {
        var st = stat()
        guard lstat(url.path, &st) == 0 else { return "none" }
        return "\(st.st_atimespec.tv_sec).\(st.st_atimespec.tv_nsec)"
    }

    /// Sets the access time of `url` an hour before its last write, which it keeps: this volume
    /// moves an access time on a read or a listing only while it is older than the last write.
    func setAccessTimeBack(_ url: URL) throws {
        var st = stat()
        try #require(lstat(url.path, &st) == 0)
        var times = [
            timespec(tv_sec: st.st_mtimespec.tv_sec - 3600, tv_nsec: 0), st.st_mtimespec,
        ]
        try #require(utimensat(AT_FDCWD, url.path, &times, AT_SYMLINK_NOFOLLOW) == 0)
    }

    /// `doctor` judges the folder of a Codex folder account in use and lists or reads nothing in
    /// it: the access times of the folder, the sign-in in it and its `config.toml`, set back before
    /// the run, stay as they were, while a listing and a read move them.
    @Test func doctorListsAndReadsNothingInTheFolderOfACodexFolderAccountInUse() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let dir = folder(cli)
        let canary = Canary(name: "used-sign-in", value: EngineHomes.token("eyJ"))
        let signIn = dir.appendingPathComponent(CredentialDenylist.codexSignIn)
        try "{\"access_token\":\"\(canary.value)\"}".write(
            to: signIn, atomically: true, encoding: .utf8)
        let watched = [dir, signIn, dir.appendingPathComponent(CodexFolder.configName)]
        for url in watched { try setAccessTimeBack(url) }
        let before = watched.map(accessTime)
        let doctor = try cli.run(["doctor"])
        #expect(doctor.status == 0, "\(text(doctor.stdout))")
        #expect(linesNaming(doctor).isEmpty, "\(text(doctor.stdout))")
        #expect(Gathered.found([canary], in: doctor.stdout + doctor.stderr).isEmpty)
        #expect(watched.map(accessTime) == before, "\(watched.map(\.lastPathComponent))")
        _ = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        _ = try Data(contentsOf: signIn)
        let moved = watched.map(accessTime)
        #expect(moved[0] != before[0], "a listing left the folder's access time as it was")
        #expect(moved[1] != before[1], "a read left the file's access time as it was")
    }
}
