import Core
import Foundation
import Testing

@testable import Core

private func text(_ data: Data) -> String { String(decoding: data, as: UTF8.self) }

/// What `doctor` says of the setups that stop every pick, against the fake `claude`.
@Suite struct DoctorSayingsCLITests {
    func setUp(
        tokens: [String] = ["tok1"], tokenEmail: String? = nil, mainRole: String = Role.pool
    ) throws -> CLIHome {
        let cli = try CLIHome()
        try cli.fakeFixture("logged_in")
        try cli.fake("default.exit", "0")
        let context = ToolContext(home: cli.home, ambient: [:])
        var accounts = [
            Account(
                label: "main", kind: Kind.login, role: mainRole, email: "main@example.com",
                expectedPlanTier: "max_20x")
        ]
        for label in tokens {
            accounts.append(
                Account(label: label, kind: Kind.token, role: Role.pool, email: tokenEmail))
        }
        var config = Config(accounts: accounts)
        config.fable.probe = false
        try ConfigStore(context: context).save(config)
        let hooks = HookRecord(context: context)
        try hooks.record(.empty)
        _ = try hooks.readSettings()
        for label in tokens {
            _ = try TokenAccounts.install(
                context: context, label: label, token: Canary.realShapeToken())
        }
        return cli
    }

    @Test func twoAccountsWithOneEmailAreNamedAndFailDoctor() throws {
        let cli = try setUp(tokenEmail: "main@example.com")
        defer { cli.cleanup() }
        let out = try cli.run(["doctor"])
        let shown = text(out.stdout)
        #expect(out.status == 1, "\(shown)")
        #expect(shown.contains(Messages.duplicateEmail("tok1", other: "main")), "\(shown)")
        #expect(shown.contains(Messages.duplicateEmail("main", other: "tok1")), "\(shown)")
    }

    @Test func aMainAccountIsNotNamedAndOnlyTheOtherAccountFailsDoctor() throws {
        let cli = try setUp(tokenEmail: "main@example.com", mainRole: Role.main)
        defer { cli.cleanup() }
        let out = try cli.run(["doctor"])
        let shown = text(out.stdout)
        #expect(out.status == 1, "\(shown)")
        #expect(shown.contains(Messages.duplicateEmailMainStays("tok1", main: "main")), "\(shown)")
        #expect(!shown.contains(Messages.duplicateEmail("main", other: "tok1")), "\(shown)")
        #expect(!shown.contains("both are left out"), "\(shown)")
    }

    @Test func anAccountOfAnotherEngineWithTheSameEmailIsNoDuplicate() {
        let claude = Account(
            label: "a", kind: Kind.login, role: Role.pool, email: "same@example.com")
        var codex = Account(
            label: "cx", kind: Kind.login, role: Role.pool, email: "SAME@example.com")
        codex.engine = Engine.codex
        let config = Config(accounts: [claude, codex])
        #expect(DoctorChecks.duplicateOf(claude, in: config) == nil)
        #expect(DoctorChecks.duplicateOf(codex, in: config) == nil)
    }

    @Test func accountsWithOwnEmailsGetNoDuplicateLine() throws {
        let cli = try setUp(tokenEmail: "tok@example.com")
        defer { cli.cleanup() }
        let out = try cli.run(["doctor"])
        #expect(out.status == 0, "\(text(out.stdout))")
        #expect(!text(out.stdout).contains("duplicate_login"))
    }

    @Test func aLockFileThatCannotBeOpenedIsNamedAndFailsDoctor() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let locks = cli.dataRoot.appendingPathComponent("locks")
        try FileManager.default.createDirectory(
            at: locks, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        let lock = locks.appendingPathComponent("pick.lock")
        #expect(
            FileManager.default.createFile(
                atPath: lock.path, contents: Data(), attributes: [.posixPermissions: 0o000]))
        let out = try cli.run(["doctor"])
        let shown = text(out.stdout)
        #expect(out.status == 1, "\(shown)")
        #expect(shown.contains("locks/pick.lock"), "\(shown)")
        #expect(shown.contains("the lock file cannot be opened"), "\(shown)")
        #expect(shown.contains("chmod 600"), "\(shown)")
    }

    @Test(arguments: ["folder", "link"]) func aLockFileThatIsNotAFileOfYoursIsNamedLikeAPick(
        kind: String
    ) throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let locks = cli.dataRoot.appendingPathComponent("locks")
        try FileManager.default.createDirectory(
            at: locks, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        let lock = locks.appendingPathComponent("pick.lock")
        try? FileManager.default.removeItem(at: lock)
        if kind == "folder" {
            try FileManager.default.createDirectory(
                at: lock, withIntermediateDirectories: false,
                attributes: [.posixPermissions: 0o700])
        } else {
            try FileManager.default.createSymbolicLink(
                atPath: lock.path, withDestinationPath: locks.appendingPathComponent("other").path)
        }
        let out = try cli.run(["doctor"])
        let shown = text(out.stdout)
        #expect(out.status == 1, "\(shown)")
        #expect(shown.contains("locks/pick.lock"), "\(shown)")
        #expect(shown.contains("not a regular file of yours"), "\(shown)")
        #expect(shown.contains("Move it out of the way."), "\(shown)")
    }

    @Test func aLockFileThatOpensIsNotNamed() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        let locks = cli.dataRoot.appendingPathComponent("locks")
        try FileManager.default.createDirectory(
            at: locks, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        #expect(
            FileManager.default.createFile(
                atPath: locks.appendingPathComponent("pick.lock").path, contents: Data(),
                attributes: [.posixPermissions: 0o600]))
        let out = try cli.run(["doctor"])
        #expect(out.status == 0, "\(text(out.stdout))")
        #expect(!text(out.stdout).contains("cannot be opened"))
    }

    @Test func doctorNamesTheKeyAndTheFileButNeverTheValue() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try cli.settings(
            #"{"apiKeyHelper":"helper-value-xyz","env":{"ANTHROPIC_BASE_URL":"https://proxy-value.example.com"}}"#
        )
        let out = try cli.run(["doctor"])
        let shown = text(out.stdout)
        #expect(shown.contains("key_in_settings"), "\(shown)")
        #expect(shown.contains("apiKeyHelper"), "\(shown)")
        #expect(shown.contains("ANTHROPIC_BASE_URL"), "\(shown)")
        #expect(shown.contains("settings.json"), "\(shown)")
        #expect(!shown.contains("helper-value-xyz"))
        #expect(!shown.contains("proxy-value"))
    }

    @Test func aBaseUrlAloneIsNotCalledAKeyOrAKeyHelper() throws {
        let cli = try setUp()
        defer { cli.cleanup() }
        try cli.settings(#"{"env":{"ANTHROPIC_BASE_URL":"https://proxy-value.example.com"}}"#)
        let shown = text(try cli.run(["doctor"]).stdout)
        let lines = shown.split(separator: "\n")
        let line = try #require(lines.first { $0.contains("key_in_settings") })
        #expect(line.contains("ANTHROPIC_BASE_URL"), "\(line)")
        #expect(!line.contains("key helper"), "\(line)")
        #expect(!line.contains("apiKeyHelper"), "\(line)")
    }

    @Test func theStatusWarningDoesNotCallAnAddressAKey() throws {
        #expect(!Messages.keyInSettings.contains("API key or key helper"))
        #expect(Messages.keyInSettings.contains("agent-balancer doctor"))
    }

    @Test func anUnreadableRejectionFileDoesNotSayAnyTokenWasRejected() throws {
        let cli = try setUp(tokens: ["t1", "t2"])
        defer { cli.cleanup() }
        let state = cli.dataRoot.appendingPathComponent("state")
        try FileManager.default.createDirectory(
            at: state, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try Data("garbage{".utf8).write(to: state.appendingPathComponent("token-rejections.json"))
        let out = try cli.run(["doctor"])
        let shown = text(out.stdout)
        #expect(out.status == 1, "\(shown)")
        #expect(shown.contains(Messages.tokenRejectionsUnreadable), "\(shown)")
        #expect(!shown.contains("login_rejected"), "\(shown)")
        #expect(!shown.contains("rejected the token"), "\(shown)")
    }

    @Test func aFolderOfNoAccountNamesBothCommandsThatLeaveOne() throws {
        let cli = try setUp(tokens: [])
        defer { cli.cleanup() }
        try FileManager.default.createDirectory(
            at: cli.dataRoot.appendingPathComponent("accounts/pa/.claude"),
            withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let shown = text(try cli.run(["doctor"]).stdout)
        #expect(shown.contains("accounts/pa` belongs to no account."), "\(shown)")
        #expect(
            shown.contains("`agent-balancer remove` and `agent-balancer uninstall` leave a folder"),
            "\(shown)")
    }

    @Test func anUnreadableRejectionFileWithNoTokenAccountDoesNotAdviseARefresh() throws {
        let cli = try setUp(tokens: [])
        defer { cli.cleanup() }
        let state = cli.dataRoot.appendingPathComponent("state")
        try FileManager.default.createDirectory(
            at: state, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try Data("notjson".utf8).write(to: state.appendingPathComponent("token-rejections.json"))
        let out = try cli.run(["doctor"])
        let shown = text(out.stdout)
        #expect(out.status == 1, "\(shown)")
        #expect(shown.contains("token-rejections.json"), "\(shown)")
        #expect(!shown.contains("refresh --force"), "\(shown)")
        // `status` and its banner say the same.
        for args in [["status"], ["status", "--json"]] {
            let said = text(try cli.run(args).stdout)
            #expect(said.contains("keeps nothing out of a pick"), "\(args)")
            #expect(!said.contains("refresh --force"), "\(args)")
        }
    }
}
