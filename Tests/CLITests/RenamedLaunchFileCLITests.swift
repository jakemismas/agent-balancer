import Core
import Foundation
import Testing

@testable import Core

private func said(_ data: Data) -> String { String(decoding: data, as: UTF8.self) }

/// The UTF-16LE bytes of `text`, with no byte-order mark.
private func utf16LE(_ text: String) -> Data {
    Data(text.utf16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] })
}

/// Whether `data` holds `secret` as UTF-8 or as UTF-16LE bytes.
private func holds(_ data: Data?, _ secret: String) -> Bool {
    guard let data else { return false }
    return data.range(of: Data(secret.utf8)) != nil || data.range(of: utf16LE(secret)) != nil
}

/// `remove <old label>` after a rename leaves the launch file that the renamed `login` account's
/// pick left under its old label as the pick wrote it, byte for byte, whatever kind of account
/// was added under that label, and stops before it changes anything while a launch file of
/// another account's open pick may hold a token. Only the bytes the tool writes pass: a repeated
/// key, another text encoding, a zero byte or other spacing stops it, and so does a credential
/// name or the removed token. A tombstone passes only with the bytes the tool writes for one.
extension PersonCommandsCLITests {
    /// Caller settings with a value in every place a pick writes one.
    static let renamedSettings =
        #"{"crossSessionInbound":"accept","env":{"CLAUDE_ROLE":"reviewer","PROJECT_CODE":"p-7","REGION":"west","TEAM_NAME":"blue"}}"#

    /// Adds an account of `kind` under `main`, the label the renamed `login` account left: a
    /// `token` account with the token `secret`, or a `folder` account whose links count as
    /// recorded when `linked`.
    func addUnderTheOldLabel(_ cli: CLIHome, kind: String, secret: String, linked: Bool = true)
        throws
    {
        let added = try cli.run(["add", "main", "--kind", kind])
        #expect(added.status == 0, "\(kind): \(said(added.stderr))")
        if kind == Kind.token {
            _ = try TokenAccounts.install(context: context(cli), label: "main", token: secret)
        } else if linked {
            try HookRecord(context: context(cli)).saveLinks(
                label: "main", entries: [], linked: true)
        }
    }

    /// Writes the launch file of a recent pick of the account of `kind` under `main`, with its
    /// lease, as such a pick writes it: a `token` account's holds `secret`. Returns the file.
    func ownRecentPick(_ cli: CLIHome, kind: String, secret: String) throws -> URL {
        var env = [LaunchFiles.accountVariable: "main"]
        if kind == Kind.token { env[ProtectedEnv.tokenVariable] = secret }
        let file = try LaunchFiles.fileURL(
            context: context(cli), label: "main", leaseId: "l-0000beef")
        try CallerSettings.launchText([CallerSettings.hooksKey: false, "env": env]).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        let store = LeaseStore(context: context(cli))
        let leases = try store.current(now: Date(), leaseMinutes: 525_600)
        try store.save(leases + [Lease(id: "l-0000beef", label: "main", model: "opus", at: Date())])
        return file
    }

    @Test func removeUnderARenamedAccountsOldLabelLeavesItsLaunchFileAsItsPickWroteIt() throws {
        for kind in [Kind.folder, Kind.token] {
            for shape in ["pick", "tombstone"] {
                for denied in [false, true] {
                    let name = kind + ", " + shape + (denied ? ", delete denied" : "")
                    let cli = try CLIHome()
                    defer { cli.cleanup() }
                    defer { clearAccessLists(cli) }
                    let picked = try renamedLoginPick(cli, settings: Self.renamedSettings)
                    let file = picked.file
                    var written = picked.bytes
                    if shape == "tombstone" {
                        // A tombstone byte for byte, as an earlier remove under the label made it.
                        written = try LaunchFiles.tombstone(label: "main")
                        try written.write(to: file)
                        try FileManager.default.setAttributes(
                            [.posixPermissions: 0o600], ofItemAtPath: file.path)
                    }
                    let secret = Canary.realShapeToken()
                    try addUnderTheOldLabel(cli, kind: kind, secret: secret)
                    let own = try ownRecentPick(cli, kind: kind, secret: secret)
                    let ownBytes = try Data(contentsOf: own)
                    if denied { try denyOwnerOf(file, "delete") }

                    let removed = try cli.run(["remove", "main"])
                    #expect(removed.status == 0, "\(name): \(said(removed.stderr))")
                    #expect((try? Data(contentsOf: file)) == written, "\(name)")
                    // The label's own recent pick is kept, as a tombstone when it held a token and
                    // as it is written when it holds none.
                    let left = try? Data(contentsOf: own)
                    let shown = said(removed.stdout)
                    if kind == Kind.token {
                        #expect(
                            left.map { LaunchFiles.isTombstone($0, label: "main") } == true,
                            "\(name)")
                    } else {
                        #expect(left == ownBytes, "\(name)")
                    }
                    #expect(
                        shown.contains(
                            "Kept 1 launch file that a session still names or a recent pick returned."
                        ), "\(name)")
                    #expect(
                        shown.contains(
                            "Left 1 launch files of other accounts' open picks as they are. They go once nothing needs them.\n"
                        ), "\(name)")
                    let open = try LeaseStore(context: context(cli)).current(
                        now: Date(), leaseMinutes: 10)
                    #expect(open.map(\.label) == ["primary"], "\(name)")
                    #expect(
                        try ConfigStore(context: context(cli)).loadRequired().account("main")
                            == nil, "\(name)")
                    let token = try TokenPaths.fileURL(context: context(cli), label: "main")
                    #expect(!FileManager.default.fileExists(atPath: token.path), "\(name)")
                    let holding = launchFiles(cli).filter {
                        holds(try? Data(contentsOf: $0), secret)
                    }
                    #expect(holding.isEmpty, "\(name)")
                }
            }
        }
    }

    /// The bytes of `input` for the renamed account's launch file, whose pick wrote `written`
    /// (a pick of `main` with no caller settings), with `secret` where `input` puts it, as a hand
    /// edit or another program could write them.
    func plantedBytes(_ input: String, written: Data, secret: String) throws -> Data {
        let tokenName = ProtectedEnv.tokenVariable
        let account = LaunchFiles.accountVariable
        var object = try #require(JSONSerialization.jsonObject(with: written) as? [String: Any])
        var env = try #require(object["env"] as? [String: Any])
        func with(_ name: String, _ value: Any) throws -> Data {
            env[name] = value
            object["env"] = env
            return try CallerSettings.launchText(object)
        }
        switch input {
        case "repeated token variable":
            return Data(
                #"{"disableAllHooks":false,"env":{"\#(account)":"main","\#(tokenName)":"invalid","\#(tokenName)":"\#(secret)"}}"#
                    .utf8)
        case "repeated env":
            return Data(
                #"{"disableAllHooks":false,"env":{"\#(account)":"main"},"env":{"\#(account)":"main","ANTHROPIC_AUTH_TOKEN":"\#(secret)"}}"#
                    .utf8)
        case "repeated env with another token":
            let other = Canary.realShapeToken()
            return Data(
                #"{"disableAllHooks":false,"env":{"\#(account)":"main"},"env":{"\#(account)":"main","ANTHROPIC_AUTH_TOKEN":"\#(other)"}}"#
                    .utf8)
        case "repeated env spaced as a pick writes":
            // The pick's own text with a second `env` after its first.
            var second = env
            second["ANTHROPIC_AUTH_TOKEN"] = secret
            let first = String(decoding: written, as: UTF8.self).components(separatedBy: "\n")
            let next = String(
                decoding: try CallerSettings.launchText(["env": second]), as: UTF8.self
            ).components(separatedBy: "\n")
            let start = try #require(next.firstIndex { $0.contains("\"env\"") })
            let lines =
                first[..<(first.count - 3)] + [first[first.count - 3] + ","]
                + next[start..<(next.count - 2)] + ["}", ""]
            return Data(lines.joined(separator: "\n").utf8)
        case "another credential name": return try with("ANTHROPIC_AUTH_TOKEN", secret)
        case "UTF-16LE":
            let text = try with("CLAUDE_ROLE", "reviewer-" + secret + "-b")
            return utf16LE(String(decoding: text, as: UTF8.self))
        case "zero byte": return try with("CLAUDE_ROLE", "reviewer-" + secret) + Data([0])
        case "other spacing":
            env["CLAUDE_ROLE"] = "reviewer-" + secret
            object["env"] = env
            return try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
                + Data([0x0A])
        case "tombstone shape with a token":
            return try LaunchFiles.encoded([
                "env": [
                    account: "main", tokenName: LaunchFiles.tombstoneValue,
                    "ANTHROPIC_AUTH_TOKEN": secret,
                ]
            ])
        case "apiKeyHelper":
            object["apiKeyHelper"] = "echo " + secret
            return try CallerSettings.launchText(object)
        case "env value not a string": return try with("CLAUDE_ROLE", ["value": secret])
        case "hooks key 0":
            object[CallerSettings.hooksKey] = 0
            return try CallerSettings.launchText(object)
        case "account variable of another label": return try with(account, "primary")
        case "inbound string":
            object["crossSessionInbound"] = "accept " + secret + " only"
            return try CallerSettings.launchText(object)
        case "inbound not a string":
            object["crossSessionInbound"] = ["note": secret]
            return try CallerSettings.launchText(object)
        default: return try with("CLAUDE_ROLE", "reviewer-" + secret + "-b")
        }
    }

    /// The lease length the stop tests set, other than the default, so a text that gives it
    /// shows it comes from `picker.leaseMinutes`.
    static let renamedLeaseMinutes = 25

    /// What `remove main` stops with when `file`, the renamed account's launch file, may hold a
    /// token, for an account of `kind` whose picks lease for `minutes`: a `token` account's text
    /// also says the file may hold its token.
    static func removeOthersNotAsWritten(
        _ file: URL, _ kept: String, kind: String, minutes: Int
    ) -> String {
        let place = "~/.agent-balancer/" + LaunchFiles.folder + "/main"
        let holds = kind == Kind.token ? "holds the token of 'main', " : ""
        return
            "A launch file of another account's open pick may hold a token: `" + place + "/"
            + file.lastPathComponent
            + "` is not byte for byte what the tool writes for a pick or a tombstone, " + holds
            + "or cannot be read. `remove` left it as it is.\(kept) Once that pick's lease ends, \(minutes) minutes after the pick, run `agent-balancer remove main` again."
    }

    /// Moves the renamed account's lease, which names `primary`, `minutes` and one more into the
    /// past, so it has ended.
    func endRenamedLease(_ cli: CLIHome, minutes: Int) throws {
        let store = LeaseStore(context: context(cli))
        let ended = Date().addingTimeInterval(-Double(minutes + 1) * 60)
        try store.save(
            try store.current(now: Date(), leaseMinutes: 525_600).map {
                var lease = $0
                if lease.label == "primary" { lease.at = ended }
                return lease
            })
    }

    /// Plants `input` in the renamed account's launch file with `mark` on it (`delete denied`,
    /// `mode 000`, `read denied` or none), and expects `remove main` of an account of `kind` to
    /// stop before any change: exit 1, the stop's text, and the file, the token file, the config,
    /// the links and the leases as they were. Then it does what the text says: once that pick's
    /// lease has ended, a rerun deletes the file as one of the label's own, after the commands
    /// that the stop on a file it cannot delete names.
    func expectStopBeforeAnyChange(kind: String, input: String, mark: String) throws {
        let name = kind + ", " + input + ", " + mark
        let cli = try CLIHome()
        defer { cli.cleanup() }
        defer { clearAccessLists(cli) }
        let (file, written) = try renamedLoginPick(cli)
        var config = try ConfigStore(context: context(cli)).loadRequired()
        config.picker.leaseMinutes = Self.renamedLeaseMinutes
        try ConfigStore(context: context(cli)).save(config)
        let secret = Canary.realShapeToken()
        try addUnderTheOldLabel(cli, kind: kind, secret: secret)
        let planted = try plantedBytes(input, written: written, secret: secret)
        try planted.write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        let state = cli.dataRoot.appendingPathComponent("state")
        let watched = [
            file, try TokenPaths.fileURL(context: context(cli), label: "main"),
            cli.dataRoot.appendingPathComponent(ConfigStore.fileName),
            cli.dataRoot.appendingPathComponent(HookRecord.fileName),
            state.appendingPathComponent("leases.json"),
        ]
        let before = watched.map { try? Data(contentsOf: $0) }
        switch mark {
        case "delete denied": try denyOwnerOf(file, "delete")
        case "mode 000":
            try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        case "read denied": try denyOwnerOf(file, "read")
        default: break
        }

        let removed = try cli.run(["remove", "main"])
        #expect(removed.status == 1, "\(name)")
        let stop = Self.removeOthersNotAsWritten(
            file, Self.nothingDeleted, kind: kind, minutes: Self.renamedLeaseMinutes)
        #expect(said(removed.stderr).contains("Error: " + stop + "\n"), "\(name)")
        #expect(!said(removed.stdout + removed.stderr).contains("hold no token"), "\(name)")
        if mark == "mode 000" {
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o600], ofItemAtPath: file.path)
        } else if mark == "read denied" {
            #expect(try runChmod(["-N", file.path]) == 0, "\(name)")
        }
        #expect(watched.map { try? Data(contentsOf: $0) } == before, "\(name)")
        #expect(
            try ConfigStore(context: context(cli)).loadRequired().account("main") != nil,
            "\(name)")

        // What the text says: a rerun once that pick's lease has ended.
        try endRenamedLease(cli, minutes: Self.renamedLeaseMinutes)
        var again = try cli.run(["remove", "main"])
        if mark == "delete denied" {
            let kept =
                kind == Kind.token
                ? " The token file and the account were kept." : " The account was kept."
            #expect(again.status == 1, "\(name)")
            #expect(
                said(again.stderr).contains(
                    "Error: " + Self.removeNotCleared(kept, label: "main")), "\(name)")
            #expect(try followNotCleared(said(again.stderr), cli) != nil, "\(name)")
            again = try cli.run(["remove", "main"])
        }
        #expect(again.status == 0, "\(name): \(said(again.stderr))")
        #expect(!FileManager.default.fileExists(atPath: file.path), "\(name)")
        #expect(!FileManager.default.fileExists(atPath: watched[1].path), "\(name)")
        #expect(
            try ConfigStore(context: context(cli)).loadRequired().account("main") == nil,
            "\(name)")
    }

    func expectStops(
        _ inputs: [String], kinds: [String] = [Kind.folder, Kind.token],
        marks: [String] = ["plain", "delete denied"]
    ) throws {
        for kind in kinds {
            for input in inputs {
                for mark in marks {
                    try expectStopBeforeAnyChange(kind: kind, input: input, mark: mark)
                }
            }
        }
    }

    @Test func aRepeatedKeyInARenamedAccountsLaunchFileStopsTheRemoveFirst() throws {
        try expectStops([
            "repeated token variable", "repeated env", "repeated env with another token",
            "repeated env spaced as a pick writes",
        ])
    }

    @Test func aCredentialNameInARenamedAccountsLaunchFileStopsTheRemoveFirst() throws {
        try expectStops([
            "another credential name", "apiKeyHelper", "env value not a string",
            "tombstone shape with a token",
        ])
    }

    @Test func anotherEncodingOrAZeroByteInARenamedAccountsLaunchFileStopsTheRemoveFirst() throws {
        try expectStops(["UTF-16LE", "zero byte", "other spacing"])
    }

    @Test func aValueNoPickWritesInARenamedAccountsLaunchFileStopsTheRemoveFirst() throws {
        try expectStops([
            "hooks key 0", "account variable of another label", "inbound not a string",
        ])
    }

    @Test func anUnreadableRenamedAccountsLaunchFileStopsTheRemoveFirst() throws {
        // Only its read fails, so `lstat` checks it and the folder opens.
        try expectStops(["another credential name"], marks: ["mode 000", "read denied"])
    }

    @Test func theRemovedTokenInARenamedAccountsLaunchFileStopsTheRemoveFirst() throws {
        // A pick's bytes, so only the token in them stops it; a folder account has none.
        try expectStops(["allowed env value", "inbound string"], kinds: [Kind.token])
    }

    @Test func aTokenPastedIntoAValueAPickMayWriteStopsTheRemoveFirstWhoseTokenItIs() throws {
        // A folder account holds no token, so any token in the file counts.
        try expectStops(["allowed env value", "inbound string"], kinds: [Kind.folder])
    }

    @Test func anotherAccountsTokenInAValueAPickMayWriteStopsTheRemoveFirst() throws {
        let cli = try CLIHome()
        defer { cli.cleanup() }
        let (file, written) = try renamedLoginPick(cli)
        var config = try ConfigStore(context: context(cli)).loadRequired()
        config.picker.leaseMinutes = Self.renamedLeaseMinutes
        try ConfigStore(context: context(cli)).save(config)
        try addUnderTheOldLabel(cli, kind: Kind.token, secret: Canary.realShapeToken())
        // The other account's token has no real token's shape, so only the comparison with the
        // tokens the tool holds finds it.
        let other = "held-token-" + String(repeating: "ab", count: 30)
        #expect(try cli.run(["add", "other", "--kind", Kind.token]).status == 0)
        _ = try TokenAccounts.install(context: context(cli), label: "other", token: other)
        #expect(Scrubber.tokenPass(other) == other)
        let planted = try plantedBytes("allowed env value", written: written, secret: other)
        try planted.write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)

        let removed = try cli.run(["remove", "main"])
        #expect(removed.status == 1, "\(said(removed.stderr))")
        let stop = Self.removeOthersNotAsWritten(
            file, Self.nothingDeleted, kind: Kind.token, minutes: Self.renamedLeaseMinutes)
        #expect(said(removed.stderr).contains("Error: " + stop + "\n"))
        #expect(!said(removed.stdout + removed.stderr).contains("hold no token"))
        #expect((try? Data(contentsOf: file)) == planted)
        #expect(try ConfigStore(context: context(cli)).loadRequired().account("main") != nil)
    }

    @Test func twoRenamedPicksThatMayHoldATokenGetThePluralStopAndItsRerunClearsThem() throws {
        let cli = try CLIHome()
        defer { cli.cleanup() }
        let (file, written) = try renamedLoginPick(cli)
        var config = try ConfigStore(context: context(cli)).loadRequired()
        config.picker.leaseMinutes = Self.renamedLeaseMinutes
        try ConfigStore(context: context(cli)).save(config)
        let secret = Canary.realShapeToken()
        try addUnderTheOldLabel(cli, kind: Kind.folder, secret: secret)
        // A second pick of the renamed account, whose file is not what a pick writes.
        let second = file.deletingLastPathComponent().appendingPathComponent("l-0000cafe.json")
        let planted = try plantedBytes("another credential name", written: written, secret: secret)
        try planted.write(to: file)
        try planted.write(to: second)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: second.path)
        let store = LeaseStore(context: context(cli))
        try store.save(
            try store.current(now: Date(), leaseMinutes: 525_600) + [
                Lease(id: "l-0000cafe", label: "primary", model: "opus", at: Date())
            ])

        let removed = try cli.run(["remove", "main"])
        #expect(removed.status == 1, "\(said(removed.stderr))")
        let place = "~/.agent-balancer/" + LaunchFiles.folder + "/main"
        let paths = Messages.listed(
            [file, second].map { $0.lastPathComponent }.sorted().map {
                "`" + place + "/" + $0 + "`"
            })
        let stop =
            "2 launch files of other accounts' open picks may hold a token: \(paths) are not byte for byte what the tool writes for a pick or a tombstone, or cannot be read. `remove` left them as they are.\(Self.nothingDeleted) Once those picks' leases end, \(Self.renamedLeaseMinutes) minutes after each pick, run `agent-balancer remove main` again."
        #expect(said(removed.stderr).contains("Error: " + stop + "\n"), "\(said(removed.stderr))")
        // What the text says: once both leases have ended, a rerun clears both files.
        let ended = Date().addingTimeInterval(-Double(Self.renamedLeaseMinutes + 1) * 60)
        try store.save(
            try store.current(now: Date(), leaseMinutes: 525_600).map {
                var lease = $0
                if lease.label == "primary" { lease.at = ended }
                return lease
            })
        let again = try cli.run(["remove", "main"])
        #expect(again.status == 0, "\(said(again.stderr))")
        #expect(!FileManager.default.fileExists(atPath: file.path))
        #expect(!FileManager.default.fileExists(atPath: second.path))
    }

    @Test func aRenamedAccountsLaunchFileChangedAfterTheCheckStopsTheReadBack() throws {
        for kind in [Kind.folder, Kind.token] {
            let cli = try CLIHome()
            defer { cli.cleanup() }
            let (file, written) = try renamedLoginPick(cli)
            let secret = Canary.realShapeToken()
            try addUnderTheOldLabel(cli, kind: kind, secret: secret, linked: false)
            let token = try TokenPaths.fileURL(context: context(cli), label: "main")
            var config = try ConfigStore(context: context(cli)).loadRequired()
            // Not the default, so a stop that hard-codes the default length shows.
            config.picker.leaseMinutes = Self.renamedLeaseMinutes
            let planted = try plantedBytes(
                "another credential name", written: written, secret: secret)

            do {
                _ = try TokenAccounts.removeAccount(
                    context: context(cli), label: "main", config: config
                ) { _ in
                    // A change after the first check, which only the read-back meets.
                    try planted.write(to: file)
                }
                Issue.record("the remove did not stop: \(kind)")
            } catch let error as ToolError {
                let kept =
                    kind == Kind.token
                    ? " The token file and the account were kept." : " The account was kept."
                #expect(
                    error.message
                        == Self.removeOthersNotAsWritten(
                            file, kept, kind: kind, minutes: config.picker.leaseMinutes),
                    "\(kind)")
            }
            #expect(
                FileManager.default.fileExists(atPath: token.path) == (kind == Kind.token),
                "\(kind)")
            #expect(
                try ConfigStore(context: context(cli)).loadRequired().account("main") != nil,
                "\(kind)")
            #expect((try? Data(contentsOf: file)) == planted, "\(kind)")
        }
    }

    /// What `remove main` stops with when the token file of `main` gives no token to compare
    /// with `file`, the renamed account's launch file, whose pick leases for `minutes`.
    static func removeTokenUnread(_ file: URL, _ kept: String, minutes: Int) -> String {
        let place = "~/.agent-balancer/" + LaunchFiles.folder + "/main"
        return
            "`remove` cannot read the token of 'main' from its token file, so it cannot check whether a launch file of another account's open pick holds it: `"
            + place + "/" + file.lastPathComponent
            + "`. `remove` left it as it is.\(kept) Once that pick's lease ends, \(minutes) minutes after the pick, run `agent-balancer remove main` again."
    }

    @Test func anUnreadableTokenFileStopsTheRemoveWhileARenamedAccountsLaunchFileIsThere() throws {
        for how in ["mode 000", "read denied"] {
            let cli = try CLIHome()
            defer { cli.cleanup() }
            defer { clearAccessLists(cli) }
            let (file, written) = try renamedLoginPick(cli)
            try addUnderTheOldLabel(cli, kind: Kind.token, secret: Canary.realShapeToken())
            let token = try TokenPaths.fileURL(context: context(cli), label: "main")
            let before = try Data(contentsOf: token)
            if how == "mode 000" {
                try FileManager.default.setAttributes(
                    [.posixPermissions: 0], ofItemAtPath: token.path)
            } else {
                try denyOwnerOf(token, "read")
            }
            defer {
                try? FileManager.default.setAttributes(
                    [.posixPermissions: 0o600], ofItemAtPath: token.path)
            }

            let stopped = try cli.run(["remove", "main"])
            #expect(stopped.status == 1, "\(how)")
            let minutes = PickerSettings().leaseMinutes
            #expect(
                said(stopped.stderr).contains(
                    "Error: " + Self.removeTokenUnread(file, Self.nothingDeleted, minutes: minutes)
                        + "\n"), "\(how)")
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o600], ofItemAtPath: token.path)
            clearAccessLists(cli)
            #expect((try? Data(contentsOf: token)) == before, "\(how)")
            #expect((try? Data(contentsOf: file)) == written, "\(how)")
            #expect(
                try ConfigStore(context: context(cli)).loadRequired().account("main") != nil,
                "\(how)")

            // What the text says: a rerun once that pick's lease has ended.
            try endRenamedLease(cli, minutes: minutes)
            let again = try cli.run(["remove", "main"])
            #expect(again.status == 0, "\(how): \(said(again.stderr))")
            #expect(!FileManager.default.fileExists(atPath: file.path), "\(how)")
            #expect(!FileManager.default.fileExists(atPath: token.path), "\(how)")
        }
    }

    @Test func aRerunOfRemoveWithOnlyARenamedAccountsPickLeftSaysNothingIsLeft() throws {
        let cli = try CLIHome()
        defer { cli.cleanup() }
        let (file, written) = try renamedLoginPick(cli)
        try addUnderTheOldLabel(cli, kind: Kind.token, secret: Canary.realShapeToken())
        // The entry is gone and its token file stays, as after a remove that stopped.
        var config = try ConfigStore(context: context(cli)).loadRequired()
        config.accounts.removeAll { $0.label == "main" }
        try ConfigStore(context: context(cli)).save(config)

        let first = try cli.run(["remove", "main"])
        #expect(first.status == 0, "\(said(first.stderr))")
        #expect(said(first.stdout).contains("Removed what was left of 'main'."))
        #expect(said(first.stdout).contains("Deleted the token file."))
        #expect((try? Data(contentsOf: file)) == written)
        // Only the open pick's file is left, which `remove` never changes, so each rerun says so.
        for _ in 0..<2 {
            let again = try cli.run(["remove", "main"])
            #expect(again.status == 0, "\(said(again.stderr))")
            #expect(said(again.stdout).contains("Nothing of 'main' was left to remove."))
            #expect(!said(again.stdout).contains("Removed what was left"))
            #expect((try? Data(contentsOf: file)) == written)
        }
    }

    @Test func removeUnderTheOldLabelClearsTheRenamedAccountsFileOnceItsLeaseHasEnded() throws {
        for kind in [Kind.folder, Kind.token] {
            for named in [false, true] {
                let name = kind + (named ? ", a session names it" : "")
                let cli = try CLIHome()
                defer { cli.cleanup() }
                let (file, written) = try renamedLoginPick(cli)
                try addUnderTheOldLabel(cli, kind: kind, secret: Canary.realShapeToken())
                try endRenamedLease(cli, minutes: PickerSettings().leaseMinutes)
                if named {
                    let sessions = cli.home.appendingPathComponent(".claude/sessions")
                    try FileManager.default.createDirectory(
                        at: sessions, withIntermediateDirectories: true)
                    try "{\"sessionId\":\"s1\",\"pid\":1,\"args\":[\"\(file.path)\"]}".write(
                        to: sessions.appendingPathComponent("1.json"), atomically: true,
                        encoding: .utf8)
                }

                // Its lease has ended, so it is one of the label's own files.
                let removed = try cli.run(["remove", "main"])
                #expect(removed.status == 0, "\(name): \(said(removed.stderr))")
                let left = try? Data(contentsOf: file)
                let shown = said(removed.stdout)
                if named, kind == Kind.folder {
                    // No token file: a tombstone would stop the renamed account's session.
                    #expect(left == written, "\(name)")
                    #expect(shown.contains("Kept 1 launch file"), "\(name)")
                } else if named {
                    #expect(
                        left.map { LaunchFiles.isTombstone($0, label: "main") } == true,
                        "\(name)")
                    #expect(shown.contains("Kept 1 launch file"), "\(name)")
                } else {
                    #expect(left == nil, "\(name)")
                    #expect(shown.contains("Deleted 1 launch file."), "\(name)")
                }
                #expect(!shown.contains("open picks"), "\(name)")
                #expect(
                    try ConfigStore(context: context(cli)).loadRequired().account("main") == nil,
                    "\(name)")
            }
        }
    }

    /// A launch file of the label's own that no lease holds, `l-0000beef.json` under `main`:
    /// byte for byte the tombstone the tool writes, or that shape with `secret` under another
    /// credential name beside the token variable. Returns the file and its bytes.
    func ownTombstone(_ cli: CLIHome, holding secret: String?) throws -> (file: URL, bytes: Data) {
        var env = [
            ProtectedEnv.tokenVariable: LaunchFiles.tombstoneValue,
            LaunchFiles.accountVariable: "main",
        ]
        if let secret { env["ANTHROPIC_AUTH_TOKEN"] = secret }
        let bytes = try LaunchFiles.encoded(["env": env])
        let file = try LaunchFiles.fileURL(
            context: context(cli), label: "main", leaseId: "l-0000beef")
        try bytes.write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        return (file, bytes)
    }

    @Test func aLaunchFileThatOnlyReadsAsATombstoneStopsTheReadBackAndATombstoneIsKept() throws {
        for kind in [Kind.folder, Kind.token] {
            for shape in ["tombstone", "tombstone shape with a token"] {
                for hold in ["plain", "locked", "delete denied"] {
                    let name = kind + ", " + shape + ", " + hold
                    let cli = try CLIHome()
                    defer { cli.cleanup() }
                    defer { clearAccessLists(cli) }
                    let (renamed, written) = try renamedLoginPick(cli)
                    let secret = Canary.realShapeToken()
                    try addUnderTheOldLabel(cli, kind: kind, secret: secret, linked: false)
                    let own = try ownTombstone(cli, holding: shape == "tombstone" ? nil : secret)
                    if hold == "locked" { try lockEntry(own.file) }
                    if hold == "delete denied" { try denyOwnerOf(own.file, "delete") }
                    let token = try TokenPaths.fileURL(context: context(cli), label: "main")

                    let removed = try cli.run(["remove", "main"])
                    #expect((try? Data(contentsOf: renamed)) == written, "\(name)")
                    let account = try ConfigStore(context: context(cli)).loadRequired()
                        .account("main")
                    if hold == "plain" {
                        // Not leased, so it is deleted, whatever it holds.
                        #expect(removed.status == 0, "\(name): \(said(removed.stderr))")
                        #expect(!FileManager.default.fileExists(atPath: own.file.path), "\(name)")
                        #expect(account == nil, "\(name)")
                    } else if shape == "tombstone" {
                        #expect(removed.status == 0, "\(name): \(said(removed.stderr))")
                        #expect((try? Data(contentsOf: own.file)) == own.bytes, "\(name)")
                        #expect(!FileManager.default.fileExists(atPath: token.path), "\(name)")
                        #expect(account == nil, "\(name)")
                    } else {
                        let kept =
                            kind == Kind.token
                            ? " The token file and the account were kept."
                            : " The account was kept."
                        #expect(removed.status == 1, "\(name)")
                        #expect(
                            said(removed.stderr).contains(
                                "Error: " + Self.removeNotCleared(kept, label: "main") + "\n"),
                            "\(name)")
                        #expect(!said(removed.stdout).contains("hold no token"), "\(name)")
                        #expect((try? Data(contentsOf: own.file)) == own.bytes, "\(name)")
                        #expect(
                            FileManager.default.fileExists(atPath: token.path)
                                == (kind == Kind.token), "\(name)")
                        #expect(account != nil, "\(name)")
                    }
                }
            }
        }
    }

    @Test func aTokenSaveClearsALaunchFileThatOnlyReadsAsTheToolWroteIt() throws {
        let inputs = [
            "repeated token variable", "repeated env", "UTF-16LE", "tombstone", "as written",
        ]
        for input in inputs {
            let old = Canary.realShapeToken()
            let cli = try setUp(token: old)
            defer { cli.cleanup() }
            #expect(try cli.run(["run", "--print-command", "pool-a"]).status == 0, "\(input)")
            let file = try #require(launchFiles(cli).first)
            let account = LaunchFiles.accountVariable
            let tokenName = ProtectedEnv.tokenVariable
            var planted = try Data(contentsOf: file)
            switch input {
            case "repeated token variable":
                planted = Data(
                    #"{"env":{"\#(account)":"pool-a","\#(tokenName)":"invalid","\#(tokenName)":"\#(old)"}}"#
                        .utf8)
            case "repeated env":
                planted = Data(
                    #"{"disableAllHooks":false,"env":{"\#(account)":"pool-a"},"env":{"\#(account)":"pool-a","\#(tokenName)":"\#(old)"}}"#
                        .utf8)
            case "UTF-16LE": planted = utf16LE(String(decoding: planted, as: UTF8.self))
            case "tombstone": planted = try LaunchFiles.tombstone(label: "pool-a")
            default: break
            }
            try planted.write(to: file)
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o600], ofItemAtPath: file.path)
            let new = Canary.realShapeToken()

            _ = try TokenAccounts.install(context: context(cli), label: "pool-a", token: new)
            let now = try? Data(contentsOf: file)
            #expect(!holds(now, old), "\(input)")
            switch input {
            case "tombstone": #expect(now == planted, "\(input)")
            case "as written": #expect(holds(now, new), "\(input)")
            default:
                // Not as the tool wrote it, so it is cleared and never gains the new token.
                #expect(
                    now == nil || now.map { LaunchFiles.isTombstone($0, label: "pool-a") } == true,
                    "\(input)")
            }
        }
    }
}
