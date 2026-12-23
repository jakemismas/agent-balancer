import Foundation
import Testing

@testable import Core

/// The Manage accounts window's view model against a fake agent-balancer.
@Suite(.serialized, .localZone("America/Los_Angeles")) struct ManageViewModelTests {
    static let now = ISO8601DateFormatter().date(from: "2026-11-09T21:13:00Z")!

    static let accountsJson = """
        { "schemaVersion": 1, "generatedAt": "2026-11-09T21:10:00Z", "banner": null,
          "accounts": [
            { "label": "main", "email": "main@example.com", "role": "main", "kind": "login",
              "fullLogin": true, "planTier": "max_20x", "state": "ok", "weekly": null },
            { "label": "tok-ok", "email": "tok-ok@example.com", "role": "pool", "kind": "token",
              "state": "ok", "loginExpiresAt": "2027-10-27T10:00:00Z", "loginExpiresSource": "estimate" },
            { "label": "tok-out", "email": "tok-out@example.com", "role": "pool", "kind": "token",
              "state": "error", "endingSoon": true,
              "error": { "code": "token_missing", "text": "No token." } },
            { "label": "tok-date", "role": "pool", "kind": "token", "state": "ok",
              "endsAt": "2026-11-16" },
            { "label": "fol-ok", "email": "fol-ok@example.com", "role": "pool", "kind": "folder",
              "fullLogin": true, "configDir": "~/.agent-balancer/accounts/fol-ok/.claude",
              "linked": true, "state": "ok", "planTier": "max_20x" },
            { "label": "fol-out", "email": "fol-out@example.com", "role": "pool", "kind": "folder",
              "fullLogin": true, "configDir": "~/.agent-balancer/accounts/fol-out/.claude",
              "linked": true, "state": "error",
              "error": { "code": "login_rejected", "text": "Logged out." } },
            { "label": "fol-unlinked", "email": "fol-unlinked@example.com", "role": "pool",
              "kind": "folder", "fullLogin": true, "configDir": "~/x/.claude", "linked": false,
              "state": "error", "error": { "code": "login_rejected", "text": "Logged out." } },
            { "label": "fol-wrong", "email": "fol-wrong@example.com", "role": "pool",
              "kind": "folder", "fullLogin": true, "configDir": "~/y/.claude", "linked": true,
              "state": "error", "error": { "code": "wrong_account", "text": "Folder is logged in as another account." } }
          ] }
        """

    /// A temporary home with a fake tool that logs each call, set up as `init` leaves one unless
    /// `config` is false, and with the status file unless `statusJson` is nil.
    final class Fake {
        let home: URL
        let tool: URL
        let log: URL
        /// A token-shaped line the fake tool prints when it fails, built at runtime.
        let leak = Canaries.oauth()

        init(
            ambient: [String: String] = [:],
            statusJson: String? = ManageViewModelTests.accountsJson, config: Bool = true
        )
            throws
        {
            home = FileManager.default.temporaryDirectory
                .appendingPathComponent("ab-manage-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
            tool = home.appendingPathComponent("bin/agent-balancer")
            log = home.appendingPathComponent("calls.log")
            self.ambient = ambient
            try FileManager.default.createDirectory(
                at: tool.deletingLastPathComponent(), withIntermediateDirectories: true)
            let script = """
                #!/bin/sh
                echo "$*" >> "\(log.path)"
                echo "$PPID" >> "\(home.path)/parents.log"
                while [ -f "\(home.path)/hold" ] && [ "$1" != "--version" ]; do sleep 0.02; done
                if [ -f "\(home.path)/refusal" ] && [ "$1" != "--version" ]; then
                  cat "\(home.path)/refusal" >&2
                  exit 1
                fi
                if [ -f "\(home.path)/fail-on" ] && [ "$*" = "$(cat "\(home.path)/fail-on")" ]; then
                  if [ -f "\(home.path)/fail-out" ]; then cat "\(home.path)/fail-out"; fi
                  if [ -f "\(home.path)/fail-say" ]; then cat "\(home.path)/fail-say" >&2
                  else echo "Could not save that." >&2; fi
                  exit 1
                fi
                if [ -f "\(home.path)/fail" ]; then
                  echo "Something went wrong with \(leak)" >&2
                  exit 1
                fi
                if [ -f "\(home.path)/listing" ] && [ "$1" = "link" ]; then
                  case "$*" in *--dry-run*) cat "\(home.path)/listing"; exit 0;; esac
                fi
                if [ -f "\(home.path)/answer" ] && [ "$1" != "--version" ]; then
                  cat "\(home.path)/answer"
                  exit 0
                fi
                echo "Fine: $1"
                exit 0
                """
            try script.write(to: tool, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o755], ofItemAtPath: tool.path)
            let writer = NoFollowWriter(root: ToolContext(home: home, ambient: [:]).dataRoot)
            if let statusJson {
                try writer.put(Data(statusJson.utf8), folders: ["state"], name: "status.json")
            }
            if config { try writeConfig() }
        }

        /// Saves `config.json` as `init` does.
        func writeConfig() throws {
            try ConfigStore(context: context).save(
                Config(accounts: [
                    Account(
                        label: "main", kind: Kind.login, role: Role.pool, email: "main@example.com")
                ]))
        }

        let ambient: [String: String]

        deinit { try? FileManager.default.removeItem(at: home) }

        var context: ToolContext { ToolContext(home: home, ambient: ambient) }
        var runner: CLIRunner { CLIRunner(context: context, candidates: [tool]) }

        /// The calls made, without the version check the runner makes before each one.
        func calls() -> [String] {
            ((try? String(contentsOf: log, encoding: .utf8)) ?? "")
                .split(separator: "\n").map(String.init).filter { $0 != "--version" }
        }

        func failNext() {
            FileManager.default.createFile(
                atPath: home.appendingPathComponent("fail").path, contents: Data())
        }

        /// Makes the one call with exactly these arguments fail.
        func failOn(_ arguments: String) throws {
            try arguments.write(
                to: home.appendingPathComponent("fail-on"), atomically: true, encoding: .utf8)
        }

        /// Makes every call fail with this line, as the tool refuses one.
        func refuse(_ line: String) throws {
            try (line + "\n").write(
                to: home.appendingPathComponent("refusal"), atomically: true, encoding: .utf8)
        }

        /// Makes the one call with exactly these arguments fail with this line.
        func failOn(_ arguments: String, saying line: String) throws {
            try failOn(arguments)
            try (line + "\n").write(
                to: home.appendingPathComponent("fail-say"), atomically: true, encoding: .utf8)
        }

        /// Makes the one call with exactly these arguments print these lines and then fail with
        /// the error line, as `link` prints its refused items before it stops.
        func failOn(_ arguments: String, printing lines: String, saying line: String) throws {
            try failOn(arguments, saying: line)
            try lines.write(
                to: home.appendingPathComponent("fail-out"), atomically: true, encoding: .utf8)
        }

        /// Makes every call but the version check wait until `release()`, so a test can look at the
        /// window while a command runs.
        func hold() {
            FileManager.default.createFile(
                atPath: home.appendingPathComponent("hold").path, contents: Data())
        }

        func release() {
            try? FileManager.default.removeItem(at: home.appendingPathComponent("hold"))
        }

        /// Makes every `link` dry run print these lines, as the tool lists what it would do.
        func listing(_ lines: String) throws {
            try lines.write(
                to: home.appendingPathComponent("listing"), atomically: true, encoding: .utf8)
        }

        /// Makes every call work and print these lines.
        func answer(_ lines: String) throws {
            try lines.write(
                to: home.appendingPathComponent("answer"), atomically: true, encoding: .utf8)
        }

        /// The process that started the tool, for each run, the version checks included.
        func parents() -> [String] {
            let kept = home.appendingPathComponent("parents.log")
            return ((try? String(contentsOf: kept, encoding: .utf8)) ?? "")
                .split(separator: "\n").map(String.init)
        }

        /// Rewrites the status file, as `config set-main` in Terminal or another writer would.
        func status(_ json: String) throws {
            let writer = NoFollowWriter(root: context.dataRoot)
            try writer.put(Data(json.utf8), folders: ["state"], name: "status.json")
        }

        /// The status file with one account's fields replaced, or that account left out.
        func status(changing label: String, _ fields: [String: Any]?) throws {
            let data = Data(ManageViewModelTests.accountsJson.utf8)
            var object = try #require(
                try JSONSerialization.jsonObject(with: data) as? [String: Any])
            var accounts = try #require(object["accounts"] as? [[String: Any]])
            let index = try #require(accounts.firstIndex { $0["label"] as? String == label })
            if let fields {
                accounts[index].merge(fields) { _, new in new }
            } else {
                accounts.remove(at: index)
            }
            object["accounts"] = accounts
            let out = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
            try status(String(decoding: out, as: UTF8.self))
        }
    }

    /// A test that holds a command passes the ceiling as `timeout`, so the model's own 60 seconds
    /// never ends a command that other suites keep waiting for the main actor.
    @MainActor static func model(
        _ fake: Fake, settings: ManageSettings = ManageSettings(), timeout: Double = 60
    ) -> ManageViewModel {
        return ManageViewModel(
            context: fake.context, runner: fake.runner, settings: settings, clock: { Self.now },
            timeoutSeconds: timeout)
    }

    // MARK: The thirteen command shapes

    /// Every argument array the window builds, and the boundary of its consent rule: it may run
    /// `config set-main`, which only gives an account the main role and its reserve,
    /// `no-limit five_hour`, which it offers for pool accounts only, where no guard is lifted,
    /// `share-sessions`, which it asks about in a sheet first, and the three forms of `link`, which
    /// list first and apply only with the digest of the list a sheet showed. It may run nothing
    /// else that shares hooks or moves protection, `config clear-main` and `unlink` included.
    @Test func everyArgumentArrayTheWindowCanBuild() {
        let day = "2026-11-16"
        let built: [[String]?] = [
            ManageCommand.add(label: "spare", email: nil, kind: Kind.token, end: .never)
                .arguments(now: Self.now),
            ManageCommand.add(
                label: "spare", email: "spare@example.com", kind: Kind.token, end: .soon
            )
            .arguments(now: Self.now),
            ManageCommand.add(label: "spare", email: nil, kind: Kind.token, end: .on(day))
                .arguments(now: Self.now),
            ManageCommand.add(label: "spare", email: nil, kind: Kind.folder, end: .never)
                .arguments(now: Self.now),
            ManageCommand.removeAccount(label: "spare").arguments(now: Self.now),
            ManageCommand.setEnds(label: "spare", date: day).arguments(now: Self.now),
            ManageCommand.setEnds(label: "spare", date: nil).arguments(now: Self.now),
            ManageCommand.setEndingSoon(label: "spare", on: true).arguments(now: Self.now),
            ManageCommand.setEndingSoon(label: "spare", on: false).arguments(now: Self.now),
            ManageCommand.login(label: "spare").arguments(now: Self.now),
            ManageCommand.loginBrowser(label: "spare").arguments(now: Self.now),
            ManageCommand.setMain(label: "spare").arguments(now: Self.now),
            ManageCommand.shareSessions(label: "spare", on: true).arguments(now: Self.now),
            ManageCommand.shareSessions(label: "spare", on: false).arguments(now: Self.now),
            ManageCommand.setShowFable(true).arguments(now: Self.now),
            ManageCommand.checkSettings.arguments(now: Self.now),
            ManageCommand.shareSettings(label: "spare", digest: nil).arguments(now: Self.now),
            ManageCommand.shareSettings(label: "spare", digest: Self.planDigest).arguments(
                now: Self.now),
            ManageCommand.acceptHooks(digest: nil).arguments(now: Self.now),
            ManageCommand.acceptHooks(digest: Self.planDigest).arguments(now: Self.now),
            ManageCommand.acceptPlan(label: "spare", plan: "max_5x").arguments(now: Self.now),
        ]
        let expected: [[String]] = [
            ["add", "spare"],
            ["add", "spare", "--email", "spare@example.com", "--ending-soon"],
            ["add", "spare", "--ends", day],
            ["add", "spare", "--kind", "folder"],
            ["remove", "spare"],
            ["config", "set", "spare", "ends", day],
            ["config", "set", "spare", "ends", "none"],
            ["config", "set", "spare", "ending-soon", "true"],
            ["config", "set", "spare", "ending-soon", "false"],
            ["login", "spare"],
            ["login", "spare", "--browser"],
            ["config", "set-main", "spare"],
            ["share-sessions", "spare", "on"], ["share-sessions", "spare", "off"],
            ["config", "set", "menu.showFable", "true"],
            ["link", "--accept-source-change"],
            ["link", "spare", "--repair", "--dry-run"],
            ["link", "spare", "--repair", "--plan-digest", Self.planDigest],
            ["link", "--accept-source-change", "--all", "--dry-run"],
            ["link", "--accept-source-change", "--all", "--plan-digest", Self.planDigest],
            ["config", "set", "spare", "plan", "max_5x"],
        ]
        #expect(built.compactMap { $0 } == expected)
        let forbidden: Set<String> = [
            "unlink", "clear-main", "--paste", "email", "label", "init", "uninstall", "run",
            "refresh", "--yes",
        ]
        for args in built.compactMap({ $0 }) {
            #expect(forbidden.isDisjoint(with: Set(args)))
            #expect(
                ["add", "remove", "config", "login", "share-sessions", "link"].contains(args[0]))
        }
        // A `link` that applies something carries the digest of a list, and nothing else is a yes.
        for args in built.compactMap({ $0 }) where args[0] == "link" {
            let applies = !args.contains("--dry-run") && args != ["link", "--accept-source-change"]
            #expect(applies == args.contains("--plan-digest"), "\(args)")
        }
        // set-main is the one role change, as the window's whole call: nothing rides along.
        let roles = built.compactMap { $0 }.filter { $0.contains("set-main") }
        #expect(roles == [["config", "set-main", "spare"]])
        // The window never sets no-limit: the tool decides it, and a person's word is typed.
        #expect(built.compactMap { $0 }.filter { $0.contains("no-limit") }.isEmpty)
    }

    /// Over every shape and labels that could act as options or name other commands: every
    /// argument array the window can build runs `add`, `remove`, `login`, `config set` of an end
    /// marker, `no-limit five_hour` or the Fable setting, `config set-main <one plain label>` or
    /// `share-sessions <one plain label> on|off` or one of three forms of `link`, and never
    /// `config clear-main`, `unlink`, a change of email or label, or `--paste`. A label that spells
    /// a command stays an argument.
    @Test func theWindowsConsentBoundaryHoldsForEveryInput() {
        let labels = [
            "spare", "lab-2", "--paste", "-x", "Spare", "a b", "clear-main", "link", "unlink",
            "email", "a;b", "", "main\nclear-main", "x/../y", "on", "off",
        ]
        let allowed: Set<[String]> = [
            ["add"], ["remove"], ["login"], ["config", "set"], ["config", "set-main"],
            ["share-sessions"], ["link"],
        ]
        var verbs: Set<[String]> = []
        var built = 0
        for label in labels {
            let commands: [ManageCommand] = [
                .add(label: label, email: nil, kind: Kind.token, end: .never),
                .add(label: label, email: nil, kind: Kind.folder, end: .soon),
                .removeAccount(label: label), .setEnds(label: label, date: nil),
                .setEndingSoon(label: label, on: true), .login(label: label),
                .loginBrowser(label: label), .setMain(label: label),
                .setShowFable(false),
                .shareSessions(label: label, on: true), .shareSessions(label: label, on: false),
                .checkSettings, .shareSettings(label: label, digest: nil),
                .shareSettings(label: label, digest: Self.planDigest), .acceptHooks(digest: nil),
                .acceptHooks(digest: Self.planDigest),
                .acceptPlan(label: label, plan: "max_5x"),
            ]
            for command in commands {
                guard let args = command.arguments(now: Self.now) else { continue }
                built += 1
                let verb = args[0] == "config" ? Array(args.prefix(2)) : [args[0]]
                verbs.insert(verb)
                #expect(allowed.contains(verb), "\(args)")
                #expect(!args.contains("--paste"), "\(args)")
                if verb == ["config", "set"] {
                    let key = args.count > 3 ? args[3] : ""
                    #expect(
                        args[2] == MenuSettings.showFableKey
                            || ["ends", "ending-soon", "no-limit", "plan"].contains(key), "\(args)")
                    if key == "no-limit" {
                        #expect(args.count == 5 && args[4] == "five_hour", "\(args)")
                    }
                    if key == "plan" {
                        #expect(args.count == 5 && args[4] == "max_5x", "\(args)")
                    }
                }
                if verb == ["config", "set-main"] {
                    #expect(args.count == 3 && ConfigValidator.isValidLabel(args[2]), "\(args)")
                }
                if verb == ["share-sessions"] {
                    #expect(args.count == 3 && ["on", "off"].contains(args[2]), "\(args)")
                }
                if verb == ["link"] {
                    #expect(
                        args.contains("--dry-run") || args.contains("--plan-digest")
                            || args == ["link", "--accept-source-change"], "\(args)")
                }
                // The account a command acts on is the label it was given, never a command.
                if verb == ["link"] && args[1] == "--accept-source-change" {
                    continue
                }
                if verb != ["config", "set"] || args[2] != MenuSettings.showFableKey {
                    let at = verb.count
                    #expect(args[at] == label && ConfigValidator.isValidLabel(label), "\(args)")
                }
            }
        }
        #expect(built > 0 && verbs == allowed)
        #expect(
            ManageCommand.setMain(label: "lab").display() == "agent-balancer config set-main lab")
    }

    @Test func inputsThatCouldActAsOptionsOrOtherCommandsBuildNothing() {
        let bad = ["--paste", "-x", "Spare", "a b", "link", "a;b", "", "x/../y", "UPPER", "a\nb"]
        for label in bad where !ConfigValidator.isValidLabel(label) {
            #expect(ManageCommand.login(label: label).arguments() == nil)
            #expect(ManageCommand.loginBrowser(label: label).arguments() == nil)
            #expect(ManageCommand.removeAccount(label: label).arguments() == nil)
            #expect(ManageCommand.setEnds(label: label, date: nil).arguments() == nil)
            #expect(ManageCommand.setMain(label: label).arguments() == nil)
            #expect(ManageCommand.shareSessions(label: label, on: true).arguments() == nil)
            #expect(ManageCommand.shareSessions(label: label, on: false).arguments() == nil)
            #expect(
                ManageCommand.add(label: label, email: nil, kind: Kind.token, end: .never)
                    .arguments() == nil)
        }
        #expect(
            ManageCommand.add(label: "ok", email: "--x@example.com", kind: Kind.token, end: .never)
                .arguments() == nil)
        #expect(
            ManageCommand.add(label: "ok", email: "a b@example.com", kind: Kind.token, end: .never)
                .arguments() == nil)
        #expect(
            ManageCommand.add(label: "ok", email: nil, kind: Kind.login, end: .never).arguments()
                == nil)
        #expect(
            ManageCommand.add(label: "ok", email: nil, kind: "folder --paste", end: .never)
                .arguments() == nil)
        #expect(
            ManageCommand.setEnds(label: "ok", date: "2020-01-01").arguments(now: Self.now) == nil)
        #expect(ManageCommand.setEnds(label: "ok", date: "soon").arguments(now: Self.now) == nil)
    }

    @Test func noArgumentArrayHoldsAToken() {
        let token = Canaries.oauth()
        let commands: [ManageCommand] = [
            .add(label: token, email: nil, kind: Kind.token, end: .never),
            .login(label: token), .loginBrowser(label: token), .removeAccount(label: token),
            .setMain(label: token),
            .shareSessions(label: token, on: true),
        ]
        for command in commands { #expect(command.arguments() == nil) }
    }

    // MARK: No 5-hour limit

    /// The status's advice for a label, as the status file holds it.
    static func advice(_ label: String, command: String? = nil) -> [String: Any] {
        [
            "weekly": [
                "usedPercent": 12.0, "resetsAt": "2026-11-13T17:00:00Z", "source": "probe",
            ],
            "fiveHourSuggestion": [
                "since": "2026-11-01T20:00:00Z",
                "command": command ?? FiveHourSuggestion.command(label: label),
            ],
        ]
    }

    /// A pool account in both files whose status carries the advice.
    static func advisedFake(_ label: String = "tok-ok", ambient: [String: String] = [:]) throws
        -> Fake
    {
        let fake = try Fake(ambient: ambient)
        try fake.status(
            changing: label, advice(label).merging(["role": Role.pool]) { _, new in new })
        try fake.writeConfig(accounts: [saved(label)])
        return fake
    }

    /// The account as `config.json` holds it.
    static func saved(_ label: String, role: String = Role.pool) -> Account {
        Account(label: label, kind: Kind.token, role: role, email: "\(label)@example.com")
    }

    /// Over every role, kind and form of the advice: only a main account whose status carries
    /// exactly its own command gets it, with the command to copy and no button. The tool decides
    /// the setting for a pool account, so a stale advice on a pool row shows nothing. An account
    /// whose week was never read shows neither: its history can be an earlier sign-in's.
    @Test(arguments: [true, false])
    func onlyAMainAccountWithTheAdviceGetsIt(weekWasRead: Bool) throws {
        let good = FiveHourSuggestion.command(label: "lab")
        let commands: [String?] = [
            nil, good, good + " --force", FiveHourSuggestion.command(label: "other"),
            "agent-balancer config set lab no-limit none",
        ]
        let week =
            weekWasRead
            ? #", "weekly": { "usedPercent": 12.0, "resetsAt": "2026-11-13T17:00:00Z", "source": "probe" }"#
            : ""
        for role in [Role.pool, Role.main, "", "reserve"] {
            for kind in [Kind.login, Kind.token, Kind.folder] {
                for command in commands {
                    let advice =
                        command.map {
                            #", "fiveHourSuggestion": { "since": "2026-11-01T20:00:00Z", "command": "\#($0)" }"#
                        } ?? ""
                    let account = try ManageDetailTests.account(
                        #""label": "lab", "role": "\#(role)", "kind": "\#(kind)", "state": "ok""#
                            + week + advice)
                    let panel = ManageBuilder.panel(
                        account, settings: ManageSettings(), now: Self.now, checked: nil,
                        canAct: true)
                    let place = "\(role) \(kind) \(command ?? "none")"
                    let advised = weekWasRead && command == good && role == Role.main
                    #expect(panel.fiveHour?.command == (advised ? good : nil), "\(place)")
                }
            }
        }
    }

    // MARK: Shared sessions

    /// What a folder account's row says of its sessions, as the status file holds it.
    static func sessions(shared: Bool, live: [(id: String, name: String?)] = []) -> [String: Any] {
        let list = live.map { session -> [String: Any] in
            ["id": session.id, "name": session.name.map { $0 as Any } ?? NSNull()]
        }
        return [
            "sessionsShared": shared, "inUse": ["count": live.count, "sessions": list],
        ]
    }

    /// The folder account's own warning while its link is broken, as the status writes it.
    static var brokenLink: [String: Any] {
        [
            "warnings": [
                [
                    "code": StateCode.sessionsLinkBroken.rawValue,
                    "text": Messages.sessionsLinkBroken("fol-ok"),
                ]
            ]
        ]
    }

    /// Time enough for a command that a click had started to show, so a check that nothing runs can
    /// fail.
    @MainActor static func settle() async { for _ in 0..<100 { await Task.yield() } }

    /// Sharing starts and stops from the same row. A click only asks, one answer runs one command
    /// with nothing typed, and the row then follows the status.
    @Test @MainActor func sharingStartsAndStopsOnOneRowWithOneAnswerEach() async throws {
        let fake = try Fake()
        try fake.status(changing: "fol-ok", Self.sessions(shared: false))
        let vm = Self.model(fake)
        vm.selection = "fol-ok"
        var calls: [String] = []
        for on in [true, false] {
            let row = try #require(vm.panel?.sharedSessions, "\(on)")
            #expect(row.row.spoken == "Shared sessions, " + (on ? "Off" : "On"))
            #expect(row.offersShare == on && row.offersStop == !on && row.enabled, "\(on)")
            let before = vm.bar
            vm.openSharing(on)
            await Self.settle()
            #expect(
                vm.sharing == SharingDraft(label: "fol-ok", on: on, email: "fol-ok@example.com"))
            #expect(!vm.busy && vm.bar == before && fake.calls() == calls, "\(on): a click ran it")
            await vm.confirmSharing()
            calls.append("share-sessions fol-ok " + (on ? "on" : "off"))
            #expect(fake.calls() == calls, "\(on)")
            #expect(vm.sharing == nil && vm.bar?.ok == true, "\(on)")
            #expect(vm.bar?.command == "agent-balancer " + calls[calls.count - 1], "\(on)")
            try fake.status(changing: "fol-ok", Self.sessions(shared: on))
            vm.reload()
        }
        #expect(vm.panel?.sharedSessions?.row.value == "Off")
    }

    /// Cancel or Esc answers no, and an answer with no question open runs nothing.
    @Test @MainActor func aSharingSheetClosedWithNoAnswerRunsNothing() async throws {
        let fake = try Fake()
        let vm = Self.model(fake)
        vm.selection = "fol-ok"
        for on in [true, false] {
            vm.openSharing(on)
            #expect(vm.sharing != nil, "\(on)")
            await Self.settle()
            #expect(!vm.busy && vm.bar == nil && fake.calls().isEmpty, "\(on): a click ran it")
            let asked = vm.sharingSheet
            vm.closeSharing()
            // A sheet on its way out keeps its own words.
            #expect(vm.sharing == nil && vm.sharingSheet == asked, "\(on)")
            await vm.confirmSharing()
            #expect(fake.calls().isEmpty && vm.bar == nil, "\(on)")
        }
    }

    /// Over every kind, role and form of the field, with the link broken or not: only a folder
    /// account has the row. Off offers Share sessions, On offers Stop sharing, and a broken link
    /// both, since Share sessions is its repair. A status from before the field leaves the state
    /// not known and offers to share.
    @Test @MainActor func onlyAFolderAccountOffersToShareItsSessions() throws {
        let fields: [(json: String, value: String, share: Bool, stop: Bool)] = [
            ("", "Not known", true, false),
            (#", "sessionsShared": null"#, "Not known", true, false),
            (#", "sessionsShared": "yes""#, "Not known", true, false),
            (#", "sessionsShared": false"#, "Off", true, false),
            (#", "sessionsShared": true"#, "On", false, true),
        ]
        let warning =
            #", "warnings": [ { "code": "stale", "text": "Old." }, { "code": "sessions_link_broken", "text": "Broken." } ]"#
        for kind in [Kind.login, Kind.token, Kind.folder] {
            for role in [Role.pool, Role.main] {
                for field in fields {
                    for broken in [false, true] {
                        for canAct in [true, false] {
                            let account = try ManageDetailTests.account(
                                #""label": "lab", "role": "\#(role)", "kind": "\#(kind)", "state": "ok""#
                                    + field.json + (broken ? warning : ""))
                            let control = ManageBuilder.panel(
                                account, settings: ManageSettings(), now: Self.now, checked: nil,
                                canAct: canAct
                            ).sharedSessions
                            let place = "\(kind) \(role) \(field.json) \(broken) \(canAct)"
                            guard kind == Kind.folder else {
                                #expect(control == nil, "\(place)")
                                continue
                            }
                            let value = broken ? "Broken" : field.value
                            #expect(
                                control
                                    == SharedSessionsControl(
                                        row: DetailRow(name: "Shared sessions", value: value),
                                        offersShare: broken || field.share,
                                        offersStop: broken || field.stop, enabled: canAct),
                                "\(place)")
                        }
                    }
                }
            }
        }
    }

    /// What sharing `label`'s sessions brings into reach, word for word. The login account and the
    /// token accounts are named because they use the default folder's sessions without a switch.
    static func allows(_ label: String) -> String {
        "Any chat on \(label), on your login account, on a token account and on any other account that shares can then send instructions to any of the others. This includes a chat that skips permission prompts."
    }

    /// The sheet says what sharing lets chats do before it starts, the repair of a broken link
    /// included, and not before it stops.
    @Test @MainActor func theSheetSaysWhatSharingAllowsBeforeItStartsAndOnlyThen() throws {
        let fake = try Fake()
        let vm = Self.model(fake)
        vm.selection = "fol-ok"
        for fields in [
            Self.sessions(shared: false),
            Self.sessions(shared: false).merging(Self.brokenLink) { _, new in new },
        ] {
            try fake.status(changing: "fol-ok", fields)
            vm.reload()
            vm.openSharing(true)
            #expect(
                vm.sharingSheet
                    == ConfirmSheet(
                        title: #"Share sessions of "fol-ok"?"#, text: Self.allows("fol-ok"),
                        listTitle: nil, list: [], button: "Share sessions"))
            vm.closeSharing()
        }
        try fake.status(changing: "fol-ok", Self.sessions(shared: true))
        vm.reload()
        vm.openSharing(false)
        #expect(
            vm.sharingSheet
                == ConfirmSheet(
                    title: #"Stop sharing sessions of "fol-ok"?"#,
                    text:
                        "This account's chats then list and message only each other. Chats on your other accounts no longer see them.",
                    listTitle: nil, list: [], button: "Stop sharing"))
    }

    /// While another account still shares, the sheet for stopping also says which chats still reach
    /// each other, and with no such account it does not. The account's own state, a broken link and
    /// a token account count for nothing, and the sheet for starting never says it.
    @Test @MainActor func stoppingSaysWhoStillReachesEachOtherWhileAnotherAccountShares() throws {
        let stays =
            "Chats on your login account, your token accounts and any other account that shares still reach each other."
        let folder = #"{ "label": "other", "role": "pool", "kind": "folder", "state": "ok""#
        let others: [(row: String, stays: Bool)] = [
            (folder + #", "sessionsShared": true }"#, true),
            (folder + #", "sessionsShared": false }"#, false),
            (
                folder
                    + #", "sessionsShared": false, "warnings": [ { "code": "sessions_link_broken", "text": "Broken." } ] }"#,
                false
            ),
            (folder + " }", false),
            (#"{ "label": "other", "role": "pool", "kind": "token", "state": "ok" }"#, false),
        ]
        for other in others {
            let fake = try Fake(
                statusJson: """
                    { "schemaVersion": 1, "generatedAt": "2026-11-09T21:10:00Z", "accounts": [
                      { "label": "main", "role": "main", "kind": "login", "state": "ok" },
                      { "label": "lab", "role": "pool", "kind": "folder", "state": "ok",
                        "sessionsShared": true }, \(other.row) ] }
                    """)
            let vm = Self.model(fake)
            vm.selection = "lab"
            vm.openSharing(false)
            let alone = ManageTips.stopSharing
            #expect(
                vm.sharingSheet.text == (other.stays ? alone + " " + stays : alone), "\(other.row)")
            vm.closeSharing()
            vm.openSharing(true)
            #expect(vm.sharingSheet.text == Self.allows("lab"), "\(other.row)")
        }
    }

    /// The sheet names each live session the status holds, by its name and the start of its id, and
    /// asks for them to be closed. It follows the file while it is open, and it leaves the answer
    /// to the tool: with sessions listed the command still runs.
    @Test @MainActor func theSheetNamesTheLiveSessionsToCloseFirst() async throws {
        let one = "Close this session first, because the tool changes nothing while it runs."
        let two = "Close these 2 sessions first, because the tool changes nothing while one runs."
        for shared in [false, true] {
            let fake = try Fake()
            let vm = Self.model(fake)
            vm.selection = "fol-ok"
            try fake.status(
                changing: "fol-ok",
                Self.sessions(
                    shared: shared,
                    live: [("1a2b3c4d", "build-worker-1"), ("5e6f7a8b", nil)]))
            vm.reload()
            vm.openSharing(!shared)
            #expect(vm.sharingSheet.listTitle == two, "\(shared)")
            #expect(
                vm.sharingSheet.list == ["build-worker-1 (1a2b3c4d)", "5e6f7a8b"], "\(shared)")
            // The person closed one, and the next status says so.
            try fake.status(
                changing: "fol-ok", Self.sessions(shared: shared, live: [("5e6f7a8b", "docs")]))
            vm.reload()
            #expect(vm.sharingSheet.listTitle == one, "\(shared)")
            #expect(vm.sharingSheet.list == ["docs (5e6f7a8b)"], "\(shared)")
            await vm.confirmSharing()
            #expect(
                fake.calls() == ["share-sessions fol-ok " + (shared ? "off" : "on")], "\(shared)")
        }
    }

    /// The tool decides. Its refusal shows in the bar as it is, every session it names included,
    /// though it is longer than the 240 characters another error is cut at, and the sheet is gone.
    @Test @MainActor func aRefusalToShareShowsWholeInTheBar() async throws {
        let live = (0..<12).map { String(format: "background session 0a1b2c%02d", $0) }
        let refusal =
            "Error: 'fol-ok' has 12 live sessions: \(live.joined(separator: ", ")). End them, then try again. Nothing was changed."
        #expect(refusal.count > 240)
        for on in [true, false] {
            let fake = try Fake()
            try fake.status(changing: "fol-ok", Self.sessions(shared: !on))
            try fake.refuse(refusal)
            let vm = Self.model(fake)
            vm.selection = "fol-ok"
            vm.openSharing(on)
            await vm.confirmSharing()
            #expect(vm.bar?.ok == false && vm.bar?.text == refusal, "\(on)")
            #expect(vm.sharing == nil && vm.canAct, "\(on)")
            #expect(vm.panel?.sharedSessions?.offersShare == on, "\(on): nothing changed")
        }
    }

    /// The lines after the first say what stays: whose chats still reach each other, an earlier
    /// folder, a link in a folder of a removed account. So the bar keeps and draws every line of a
    /// change of sharing and of a remove that worked, and the first line of any other command.
    @Test @MainActor func theBarKeepsEveryLineOfAChangeOfSharingAndOfARemove() async throws {
        let fake = try Fake()
        let second = String(repeating: "word ", count: 60) + "end."
        try fake.answer("First line.\n\n  \(second) \nThird.\n")
        let vm = Self.model(fake)
        for command in [
            ManageCommand.shareSessions(label: "fol-ok", on: true),
            .shareSessions(label: "fol-ok", on: false), .removeAccount(label: "fol-ok"),
        ] {
            #expect(await vm.run(command), "\(command)")
            #expect(vm.bar?.text == "First line. \(second) Third.", "\(command)")
            #expect(vm.bar?.showsAnswer == true, "\(command)")
        }
        #expect(await vm.run(.setEndingSoon(label: "fol-ok", on: true)))
        #expect(vm.bar?.text == "First line." && vm.bar?.showsAnswer == false)
        try fake.answer("\n")
        #expect(await vm.run(.shareSessions(label: "fol-ok", on: true)))
        #expect(vm.bar?.text == "Done.")
    }

    /// The tool can have made the change, or a part of it, before its time ran out, since its last
    /// wait comes after it. So the bar never reads as no change, and the command gets the time of
    /// all its waits.
    @Test @MainActor func aChangeOfSharingOrARemoveThatTimesOutSaysWhatMayHaveChanged()
        async throws
    {
        let fake = try Fake()
        let slow = try Self.tool("[ \"$1\" = \"--version\" ] && exit 0\nexec sleep 30")
        defer { try? FileManager.default.removeItem(at: slow.home) }
        let vm = ManageViewModel(
            context: fake.context, runner: CLIRunner(context: fake.context, candidates: [slow.exe]),
            clock: { Self.now }, waitingTimeoutSeconds: 0.5)
        #expect(await vm.run(.shareSessions(label: "fol-ok", on: true)) == false)
        #expect(
            vm.bar?.text
                == "The command timed out, so sharing may have changed. Wait for the next check, then look at the Shared sessions row."
        )
        // A stop part way can leave a folder account that has lost its links. No other kind has any
        // to record again.
        let remove =
            "The command timed out, so a part of the account may be gone already. Wait for the next check. If the account is still there, remove it again"
        for (label, rest) in [
            ("fol-ok", ", or run `agent-balancer link fol-ok` in Terminal to keep it."),
            ("tok-ok", "."),
        ] {
            #expect(await vm.run(.removeAccount(label: label)) == false)
            #expect(vm.bar?.text == remove + rest, "\(label)")
        }
        #expect(Self.model(fake).waitingTimeoutSeconds == 120)
    }

    /// The answer changes only the account it was asked about: one removed since, one that is no
    /// folder account any more, or another account that took its label runs nothing, and the bar
    /// says so.
    @Test @MainActor func sharingRunsNothingOnceTheLabelNamesAnotherAccount() async throws {
        let changes: [(String, [String: Any]?)] = [
            ("gone", nil), ("another kind", ["kind": "token"]),
            ("another email", ["email": "other@example.com"]), ("no email", ["email": NSNull()]),
        ]
        for (place, fields) in changes {
            let fake = try Fake()
            let vm = Self.model(fake)
            vm.selection = "fol-ok"
            vm.openSharing(true)
            try fake.status(changing: "fol-ok", fields)
            await vm.confirmSharing()
            #expect(fake.calls().isEmpty && vm.sharing == nil, "\(place)")
            #expect(vm.bar?.ok == false, "\(place)")
            #expect(
                vm.bar?.text
                    == "Nothing was changed: fol-ok is no longer listed as the same folder account.",
                "\(place): \(vm.bar?.text ?? "no text")")
        }
        // A login or token account never gets the question.
        let fake = try Fake()
        let vm = Self.model(fake)
        for label in ["main", "tok-ok"] {
            vm.selection = label
            vm.openSharing(true)
            #expect(vm.sharing == nil, "\(label)")
        }
        #expect(fake.calls().isEmpty)
    }

    /// While the command runs the buttons are off, the sheet stays up, and neither another answer
    /// nor another sheet starts anything.
    @Test @MainActor func theSharingSheetStaysUpWhileItsCommandRuns() async throws {
        let fake = try Fake()
        let vm = Self.model(fake, timeout: MainActorWait.ceiling)
        vm.selection = "fol-ok"
        vm.openSharing(true)
        // The menu's Add account opens no second sheet over this one.
        vm.openAdd()
        #expect(vm.add == nil && vm.sharing != nil)
        fake.hold()
        let answer = Task { await vm.confirmSharing() }
        await Self.waitUntilBusy(vm)
        #expect(vm.busy && vm.panel?.sharedSessions?.enabled == false)
        vm.closeSharing()
        #expect(vm.sharing != nil)
        await vm.confirmSharing()
        fake.release()
        await answer.value
        #expect(fake.calls() == ["share-sessions fol-ok on"])
        #expect(vm.sharing == nil && vm.panel?.sharedSessions?.enabled == true)
        vm.openAdd()
        #expect(vm.add != nil)
    }

    /// An app that a chat opened asks nothing and runs nothing.
    @Test @MainActor func inAChatShellSharingIsOffAndRunsNothing() async throws {
        let fake = try Fake(ambient: ["CLAUDE_CODE_CHILD_SESSION": "1"])
        let vm = Self.model(fake)
        vm.selection = "fol-ok"
        #expect(vm.panel?.sharedSessions?.enabled == false)
        for on in [true, false] {
            vm.openSharing(on)
            #expect(vm.sharing == nil, "\(on)")
            await vm.confirmSharing()
            #expect(await vm.run(.shareSessions(label: "fol-ok", on: on)) == false, "\(on)")
        }
        #expect(fake.calls().isEmpty)
    }

    /// `share-sessions` lets the menu app through because the app itself started the tool. So the
    /// window starts it with no shell or helper between them, for on and for off: the process
    /// above the tool is this one.
    @Test @MainActor func theAppItselfStartsTheToolThatSharesSessions() async throws {
        for on in [true, false] {
            let fake = try Fake()
            try fake.status(changing: "fol-ok", Self.sessions(shared: !on))
            let vm = Self.model(fake)
            vm.selection = "fol-ok"
            vm.openSharing(on)
            await vm.confirmSharing()
            #expect(fake.calls().count == 1, "\(on)")
            #expect(
                !fake.parents().isEmpty && fake.parents().allSatisfy { $0 == "\(getpid())" },
                "\(on): \(fake.parents())")
        }
    }

    /// A tool from before the command is not asked to run it, and the bar shows the one notice an
    /// out-of-date tool gets.
    @Test(arguments: ["1.3.0", "1.4.0\ninterface 3"])
    @MainActor func anOlderToolIsNotAskedToShareAndTheBarSaysToUpdateIt(version: String)
        async throws
    {
        let tool = try ToolInterfaceTests.FakeTool(version: version)
        try tool.status()
        let vm = ManageViewModel(context: tool.context, runner: tool.runner, clock: { Self.now })
        vm.selection = "fol-ok"
        #expect(vm.panel?.sharedSessions?.row.value == "Not known")
        vm.openSharing(true)
        await vm.confirmSharing()
        #expect(tool.calls() == ["--version"])
        #expect(vm.bar?.ok == false && vm.bar?.text == ToolInterfaceTests.mismatchText)
        #expect(vm.sharing == nil)
    }

    // MARK: Sign in, both modes

    @Test @MainActor func tokenSignInInCommandModeShowsTheCommandAndStartsNothing() async throws {
        let fake = try Fake()
        let vm = Self.model(fake, settings: ManageSettings(tokenSignIn: .showCommand))
        vm.selection = "tok-out"
        let control = try #require(vm.panel?.signIn)
        #expect(control.mode == .showCommand)
        #expect(control.command == "agent-balancer login tok-out")
        await vm.signIn("tok-out")
        #expect(fake.calls().isEmpty)
    }

    @Test @MainActor func tokenSignInInRunModeRunsLogin() async throws {
        let fake = try Fake()
        let vm = Self.model(fake, settings: ManageSettings(tokenSignIn: .run))
        vm.selection = "tok-out"
        #expect(vm.panel?.signIn?.mode == .run)
        await vm.signIn("tok-out")
        #expect(fake.calls() == ["login tok-out"])
        #expect(vm.bar?.command == "agent-balancer login tok-out")
    }

    @Test @MainActor func folderSignInInRunModeRunsLoginBrowser() async throws {
        let fake = try Fake()
        let vm = Self.model(fake, settings: ManageSettings(folderSignIn: .run))
        vm.selection = "fol-out"
        let control = try #require(vm.panel?.signIn)
        #expect(control.mode == .run)
        #expect(control.enabled)
        await vm.signIn("fol-out")
        #expect(fake.calls() == ["login fol-out --browser"])
    }

    @Test @MainActor func folderSignInInCommandModeStartsNothing() async throws {
        let fake = try Fake()
        let vm = Self.model(fake, settings: ManageSettings(folderSignIn: .showCommand))
        vm.selection = "fol-out"
        let control = try #require(vm.panel?.signIn)
        #expect(control.mode == .showCommand)
        #expect(control.command == "agent-balancer login fol-out --browser")
        await vm.signIn("fol-out")
        #expect(fake.calls().isEmpty)
    }

    @Test @MainActor func folderSignInWaitsForSharedSettings() async throws {
        let fake = try Fake()
        let vm = Self.model(fake)
        vm.selection = "fol-unlinked"
        let panel = try #require(vm.panel)
        #expect(panel.signIn?.enabled == false)
        #expect(panel.linkButton == "Share settings")
        await vm.signIn("fol-unlinked")
        #expect(fake.calls().isEmpty)
    }

    @Test @MainActor func signInAgainShowsOnlyOnALoggedOutFolder() throws {
        let fake = try Fake()
        let vm = Self.model(fake)
        vm.selection = "fol-ok"
        #expect(vm.panel?.signIn == nil)
        vm.selection = "fol-wrong"
        #expect(vm.panel?.signIn == nil)
        #expect(vm.panel?.problem?.title == "Wrong account")
        vm.selection = "fol-out"
        #expect(vm.panel?.signIn != nil)
        #expect(vm.panel?.signInTip?.contains("fol-out@example.com") == true)
    }

    // MARK: Panels

    @Test @MainActor func tokenPanelShowsNothingAboutFoldersOrLinks() throws {
        let fake = try Fake()
        let vm = Self.model(fake)
        vm.selection = "tok-ok"
        let panel = try #require(vm.panel)
        #expect(panel.kind == .token)
        #expect(panel.folderPath == nil)
        #expect(panel.sharedText == nil)
        #expect(panel.linkButton == nil)
        #expect(panel.expires.value == "Oct 27, 2027, estimated")
        #expect(panel.signIn != nil)
    }

    @Test @MainActor func folderPanelShowsPathSharedSettingsAndEnds() throws {
        let fake = try Fake()
        let vm = Self.model(fake)
        vm.selection = "fol-ok"
        let panel = try #require(vm.panel)
        #expect(panel.kind == .folder)
        #expect(panel.folderPath == "~/.agent-balancer/accounts/fol-ok/.claude")
        #expect(panel.sharedText == "Linked \u{00B7} checked 3 min ago")
        #expect(panel.sharedOK)
        #expect(panel.expires.value == ManageBuilder.notKnown)
        #expect(panel.remove?.enabled == true)
    }

    @Test @MainActor func loginAccountHasNothingToChange() throws {
        let fake = try Fake()
        let vm = Self.model(fake)
        vm.selection = "main"
        let panel = try #require(vm.panel)
        #expect(panel.kind == .login)
        #expect(panel.isMain)
        #expect(panel.signIn == nil)
        #expect(panel.remove == nil)
        #expect(panel.canChangeEnds == false)
        vm.openRemove()
        #expect(vm.removeSheet == nil)
    }

    @Test @MainActor func listShowsLabelKindAndSignInState() throws {
        let fake = try Fake()
        let vm = Self.model(fake)
        let rows = Dictionary(uniqueKeysWithValues: vm.rows.map { ($0.label, $0) })
        #expect(rows["main"]?.subtitle == "Your login")
        #expect(rows["tok-ok"]?.subtitle == "351 days left")
        #expect(rows["tok-out"]?.subtitle == "Signed out \u{00B7} ending soon")
        #expect(rows["tok-date"]?.subtitle == "Ends Nov 16")
        #expect(rows["fol-ok"]?.subtitle == "Signed in")
        #expect(rows["fol-out"]?.signedIn == false)
        #expect(rows["tok-out"]?.accessibilityLabel == "tok-out, token account, signed out")
        #expect(rows["fol-ok"]?.accessibilityLabel == "fol-ok, folder account, signed in")
    }

    @Test @MainActor func removeIsOffForAMainAccountWithTheTerminalCommand() throws {
        let json = """
            { "schemaVersion": 1, "generatedAt": "2026-11-09T21:10:00Z",
              "accounts": [ { "label": "boss", "role": "main", "kind": "token", "state": "ok" } ] }
            """
        let fake = try Fake(statusJson: json)
        let vm = Self.model(fake)
        let panel = try #require(vm.panel)
        #expect(panel.remove?.enabled == false)
        #expect(panel.remove?.terminalCommand == "agent-balancer remove boss")
        vm.openRemove()
        #expect(vm.removeSheet == nil)
    }

    // MARK: Ends

    @Test func changingTheEndChoiceRunsOneCommand() {
        #expect(
            ManageViewModel.endCommand(label: "fol-ok", to: .never)
                == .setEnds(label: "fol-ok", date: nil))
        #expect(
            ManageViewModel.endCommand(label: "fol-ok", to: .soon)
                == .setEndingSoon(label: "fol-ok", on: true))
        #expect(
            ManageViewModel.endCommand(label: "fol-ok", to: .on("2026-12-01"))
                == .setEnds(label: "fol-ok", date: "2026-12-01"))
    }

    @Test @MainActor func endChoiceRunsTheCommandAndShowsItInTheBar() async throws {
        let fake = try Fake()
        let vm = Self.model(fake)
        await vm.changeEnds(label: "tok-ok", to: .on("2026-11-20"))
        #expect(fake.calls() == ["config set tok-ok ends 2026-11-20"])
        #expect(vm.bar?.command == "agent-balancer config set tok-ok ends 2026-11-20")
        #expect(vm.bar?.ok == true)
        await vm.changeEnds(label: "tok-ok", to: .on("2020-01-01"))
        #expect(fake.calls().count == 1)
        #expect(vm.bar?.ok == false)
    }

    // MARK: Add and Remove sheets

    @Test @MainActor func addingATokenAccountRunsAddThenLoginInRunMode() async throws {
        let fake = try Fake()
        let vm = Self.model(fake, settings: ManageSettings(tokenSignIn: .run))
        vm.openAdd()
        vm.add?.kind = Kind.token
        vm.add?.label = "spare"
        vm.add?.email = "spare@example.com"
        await vm.submitAdd()
        #expect(fake.calls() == ["add spare --email spare@example.com", "login spare"])
        #expect(vm.add?.stage == .added)
    }

    @Test @MainActor func addingATokenAccountInCommandModeRunsAddAndShowsLogin() async throws {
        let fake = try Fake()
        let vm = Self.model(fake, settings: ManageSettings(tokenSignIn: .showCommand))
        vm.openAdd()
        vm.add?.kind = Kind.token
        vm.add?.label = "spare"
        await vm.submitAdd()
        #expect(fake.calls() == ["add spare"])
        let steps = vm.addSteps(try #require(vm.add))
        #expect(steps.last?.command == "agent-balancer login spare")
        #expect(steps.last?.action == nil)
        // The status does not list the new account yet, so its sign-in is still to do.
        #expect(!vm.accounts.contains { $0.label == "spare" })
        #expect(steps.map(\.id) == [1, 2] && steps.last?.state == .todo)
    }

    @Test @MainActor func addingAFolderAccountListsTheRemainingSteps() async throws {
        let fake = try Fake()
        let vm = Self.model(fake)
        vm.openAdd()
        vm.add?.label = "spare"
        vm.add?.email = "spare@example.com"
        vm.add?.end = .on("2026-12-01")
        vm.add?.endDate = "2026-12-01"
        await vm.submitAdd()
        #expect(
            fake.calls() == [
                "add spare --kind folder --email spare@example.com --ends 2026-12-01"
            ])
        let steps = vm.addSteps(try #require(vm.add))
        #expect(steps.map(\.title) == ["Create the folder", "Share settings", "Sign in"])
        #expect(steps.map(\.id) == [1, 2, 3])
        #expect(steps[0].state == .done)
        // The window shares the settings by its own button, which lists first, and names no command.
        #expect(steps[1].command == nil && steps[1].actionTitle == "Share settings")
        #expect(steps[2].actionEnabled == false)
    }

    /// Every step of a folder account reads done, so its setup is complete, once it is linked and
    /// signed in, whichever way the window signs in. One that lacks either keeps that step to do.
    @Test @MainActor func aFoldersSetupIsCompleteOnceItIsLinkedAndSignedIn() throws {
        for mode in [SignInMode.run, .showCommand] {
            let fake = try Fake()
            let vm = Self.model(fake, settings: ManageSettings(folderSignIn: mode))
            func states(_ label: String) -> [AddStep.State] {
                var draft = AddDraft()
                draft.label = label
                draft.kind = Kind.folder
                draft.stage = .added
                return vm.addSteps(draft).map(\.state)
            }
            #expect(states("fol-ok") == [.done, .done, .done], "\(mode)")
            #expect(states("fol-out") == [.done, .done, .todo], "\(mode)")
            #expect(states("fol-wrong") == [.done, .done, .todo], "\(mode)")
            #expect(states("fol-unlinked") == [.done, .todo, .todo], "\(mode)")
            // The status does not list the account yet.
            #expect(states("spare") == [.done, .todo, .todo], "\(mode)")
            // A sign-in does not make up for a link that is gone.
            try fake.status(changing: "fol-ok", ["linked": false])
            vm.reload()
            #expect(states("fol-ok") == [.done, .todo, .todo], "\(mode)")
        }
    }

    @Test @MainActor func folderSignInStepStaysOffUntilLinked() throws {
        let fake = try Fake()
        let vm = Self.model(fake)
        var draft = AddDraft()
        draft.label = "fol-out"
        draft.kind = Kind.folder
        draft.stage = .added
        #expect(vm.addSteps(draft)[2].actionEnabled == true)
        draft.label = "fol-unlinked"
        #expect(vm.addSteps(draft)[2].actionEnabled == false)
        #expect(vm.addSteps(draft)[1].state == .todo)
    }

    @Test @MainActor func addFailureShowsTheToolsErrorText() async throws {
        let fake = try Fake()
        fake.failNext()
        let vm = Self.model(fake)
        vm.openAdd()
        vm.add?.kind = Kind.token
        vm.add?.label = "spare"
        await vm.submitAdd()
        #expect(vm.add?.stage == .form)
        let text = try #require(vm.add?.error)
        #expect(text.contains("Something went wrong"))
        #expect(!text.contains("sk-ant"))
        #expect(vm.bar?.ok == false)
    }

    @Test @MainActor func addFormRejectsBadInput() throws {
        let fake = try Fake()
        let vm = Self.model(fake)
        var draft = AddDraft(endDate: "2026-11-09")
        draft.kind = Kind.token
        #expect(vm.addProblem(draft) != nil)
        draft.label = "Bad Label"
        #expect(vm.addProblem(draft) != nil)
        draft.label = "tok-ok"
        #expect(vm.addProblem(draft) == "That label is already used.")
        draft.label = "fresh"
        #expect(vm.addProblem(draft) == nil)
        draft.email = "not an email"
        #expect(vm.addProblem(draft) != nil)
    }

    /// A day before today, or text that is not a day, gives the reason the sheet shows under the
    /// form, which also keeps its Add button off; Add then runs nothing.
    @Test @MainActor func aRefusedEndDateShowsItsReasonAndLeavesAddOff() async throws {
        // The rule takes today in the zone the app shows times in, which the suite binds.
        let today = ManageFormat.localDay(Self.now)
        let utc = DateFormatter()
        utc.locale = Locale(identifier: "en_US_POSIX")
        utc.timeZone = TimeZone(identifier: "UTC")
        utc.dateFormat = "yyyy-MM-dd"
        let dayBefore = utc.string(from: try #require(utc.date(from: today)) - 86_400)
        let fake = try Fake()
        let vm = Self.model(fake)
        vm.openAdd()
        vm.add?.kind = Kind.token
        vm.add?.label = "spare"
        for day in [dayBefore, "2020-01-01", "2026-13-45", "soon", ""] {
            vm.add?.end = .on(day)
            vm.add?.endDate = day
            #expect(vm.addProblem(try #require(vm.add)) == "Pick today or a later day.", "\(day)")
            await vm.submitAdd()
            #expect(fake.calls().isEmpty, "\(day)")
            #expect(vm.add?.stage == .form && vm.add?.error == nil, "\(day)")
        }
        // The day counts only while "On a date" is chosen.
        for end in [EndChoice.never, .soon] {
            vm.add?.end = end
            #expect(vm.addProblem(try #require(vm.add)) == nil, "\(end)")
        }
        // Today is accepted, and Add runs.
        vm.add?.end = .on(today)
        vm.add?.endDate = today
        #expect(vm.addProblem(try #require(vm.add)) == nil)
        await vm.submitAdd()
        #expect(fake.calls() == ["add spare --ends \(today)"])
    }

    @Test @MainActor func submitAddWithALabelAlreadyInUseRunsNoCommand() async throws {
        let fake = try Fake()
        let vm = Self.model(fake, settings: ManageSettings(tokenSignIn: .run))
        for (label, kind) in [
            ("tok-ok", Kind.token), ("fol-ok", Kind.folder), ("main", Kind.token),
        ] {
            vm.openAdd()
            vm.add?.label = label
            vm.add?.kind = kind
            #expect(
                vm.addProblem(try #require(vm.add)) == "That label is already used.", "\(label)")
            await vm.submitAdd()
            #expect(fake.calls().isEmpty, "\(label)")
            #expect(vm.bar == nil, "\(label)")
            #expect(vm.add?.stage == .form && vm.add?.error == nil, "\(label)")
            vm.closeAdd()
        }
    }

    @Test @MainActor func theAddSheetShowsNoStepsBeforeTheAccountIsAdded() async throws {
        let fake = try Fake()
        let modes = [
            ManageSettings(tokenSignIn: .run, folderSignIn: .run),
            ManageSettings(tokenSignIn: .showCommand, folderSignIn: .showCommand),
        ]
        for settings in modes {
            let vm = Self.model(fake, settings: settings)
            vm.openAdd()
            for kind in [Kind.token, Kind.folder] {
                // No label, a new one, and labels the status already lists.
                for label in ["", "spare", "tok-out", "fol-out"] {
                    vm.add?.label = label
                    vm.add?.kind = kind
                    let draft = try #require(vm.add)
                    #expect(draft.stage == .form)
                    #expect(vm.addSteps(draft).isEmpty, "\(kind) \(label)")
                }
            }
        }
        #expect(fake.calls().isEmpty)
        // Once the account is added, the steps show.
        let vm = Self.model(fake)
        vm.openAdd()
        vm.add?.kind = Kind.token
        vm.add?.label = "spare"
        await vm.submitAdd()
        let added = try #require(vm.add)
        #expect(added.stage == .added)
        #expect(!vm.addSteps(added).isEmpty)
    }

    @Test @MainActor func removeNeedsTheLabelTypedBack() async throws {
        let fake = try Fake()
        let vm = Self.model(fake)
        vm.selection = "tok-ok"
        vm.openRemove()
        var draft = try #require(vm.removeSheet)
        #expect(draft.text.contains("chats stay"))
        #expect(!vm.canConfirmRemove(draft))
        await vm.confirmRemove()
        #expect(fake.calls().isEmpty)
        draft.typed = "tok-o"
        vm.removeSheet = draft
        await vm.confirmRemove()
        #expect(fake.calls().isEmpty)
        draft.typed = "tok-ok"
        vm.removeSheet = draft
        await vm.confirmRemove()
        #expect(fake.calls() == ["remove tok-ok"])
        #expect(vm.removeSheet == nil)
    }

    @Test @MainActor func removeSheetNamesWhatStaysOnDiskForAFolder() throws {
        let fake = try Fake()
        let vm = Self.model(fake)
        vm.selection = "fol-ok"
        vm.openRemove()
        #expect(vm.removeSheet?.text.contains("folder") == true)
    }

    /// The sheet says what the owner loses in the guide's words, and uses no word of the tool's
    /// inside.
    @Test @MainActor func removeSheetSaysWhatIsLostWithoutTheWordWorkers() throws {
        let fake = try Fake()
        for label in ["fol-ok", "tok-ok"] {
            let vm = Self.model(fake)
            vm.selection = label
            vm.openRemove()
            let text = try #require(vm.removeSheet?.text)
            #expect(!text.lowercased().contains("worker"), "\(label): \(text)")
            #expect(text.hasPrefix("No new chat starts on it"), "\(label): \(text)")
        }
    }

    /// `remove` also takes the sessions link out of a folder account, so while the account shares,
    /// the sheet says that this ends too.
    @Test @MainActor func removeSheetSaysThatSharingEndsForAFolderThatShares() throws {
        let fake = try Fake()
        for (shared, first) in [
            (true, "No new chat starts on it, and it stops sharing its sessions."),
            (false, "No new chat starts on it."),
        ] {
            try fake.status(changing: "fol-ok", Self.sessions(shared: shared))
            let vm = Self.model(fake)
            vm.selection = "fol-ok"
            vm.openRemove()
            #expect(
                vm.removeSheet?.text == first + " Its folder, login and chats stay.", "\(shared)")
        }
    }

    // MARK: Remove re-reads the status before it runs

    /// Opens the Remove sheet on a pool account and types its label back.
    @MainActor static func typedRemoveSheet(_ vm: ManageViewModel, _ label: String) throws {
        vm.selection = label
        vm.openRemove()
        var draft = try #require(vm.removeSheet)
        draft.typed = label
        vm.removeSheet = draft
        #expect(vm.canConfirmRemove(draft))
    }

    @Test @MainActor func removeRunsNothingForAnAccountThatBecameMainWhileTheSheetWasOpen()
        async throws
    {
        let fake = try Fake()
        let vm = Self.model(fake)
        try Self.typedRemoveSheet(vm, "tok-ok")
        try fake.status(changing: "tok-ok", ["role": "main"])
        await vm.confirmRemove()
        #expect(fake.calls().isEmpty)
        #expect(vm.removeSheet == nil)
        #expect(vm.selection == "tok-ok")
        #expect(vm.panel?.remove?.enabled == false)
        #expect(vm.panel?.remove?.terminalCommand == "agent-balancer remove tok-ok")
        #expect(vm.bar?.ok == false)
        #expect(vm.bar?.text.contains("main account") == true)
    }

    @Test @MainActor func removeRunsNothingForAnAccountThatIsGoneWhenConfirmed() async throws {
        let fake = try Fake()
        let vm = Self.model(fake)
        try Self.typedRemoveSheet(vm, "tok-ok")
        try fake.status(changing: "tok-ok", nil)
        await vm.confirmRemove()
        #expect(fake.calls().isEmpty)
        #expect(vm.removeSheet == nil)
        #expect(vm.bar?.text.contains("no longer listed") == true)
    }

    @Test @MainActor func removeRunsNothingWhenTheStatusCannotBeReadOrTheKindChanged()
        async throws
    {
        let fake = try Fake()
        let vm = Self.model(fake)
        try Self.typedRemoveSheet(vm, "tok-ok")
        try fake.status("not a status document")
        await vm.confirmRemove()
        #expect(fake.calls().isEmpty)
        #expect(vm.removeSheet == nil)

        let other = try Fake()
        let vm2 = Self.model(other)
        try Self.typedRemoveSheet(vm2, "fol-ok")
        try other.status(changing: "fol-ok", ["kind": "login"])
        await vm2.confirmRemove()
        #expect(other.calls().isEmpty)
        #expect(vm2.removeSheet == nil)
    }

    @Test @MainActor func removeRunsOnceForAnAccountThatIsStillAPoolAccount() async throws {
        let fake = try Fake()
        let vm = Self.model(fake)
        try Self.typedRemoveSheet(vm, "tok-ok")
        // A rewrite that keeps the role changes nothing.
        try fake.status(changing: "tok-ok", ["role": "pool"])
        await vm.confirmRemove()
        #expect(fake.calls() == ["remove tok-ok"])
        #expect(vm.removeSheet == nil)
    }

    @Test @MainActor func runItselfRefusesRemoveForAnAccountTheStatusNowNamesMain() async throws {
        let fake = try Fake()
        let vm = Self.model(fake)
        #expect(vm.panel != nil)
        try fake.status(changing: "fol-ok", ["role": "main"])
        let ok = await vm.run(.removeAccount(label: "fol-ok"))
        #expect(ok == false)
        #expect(fake.calls().isEmpty)
        #expect(vm.bar?.text.contains("main account") == true)
        let main = await vm.run(.removeAccount(label: "main"))
        #expect(main == false)
        #expect(fake.calls().isEmpty)
    }

    // MARK: Every other action reads the status again before it runs

    @Test @MainActor func signInReadsTheStatusAgainBeforeItRuns() async throws {
        let fake = try Fake()
        let vm = Self.model(fake, settings: ManageSettings(folderSignIn: .run))
        vm.selection = "fol-out"
        #expect(vm.panel?.signIn?.enabled == true)
        // The folder lost its link after the panel was drawn.
        try fake.status(changing: "fol-out", ["linked": false])
        await vm.signIn("fol-out")
        // Or it was signed in from Terminal: the check that saw it writes the plan tier.
        try fake.status(
            changing: "fol-out", ["state": "ok", "error": NSNull(), "planTier": "max_20x"])
        await vm.signIn("fol-out")
        #expect(fake.calls().isEmpty)
        try fake.status(changing: "fol-out", [:])
        await vm.signIn("fol-out")
        #expect(fake.calls() == ["login fol-out --browser"])
    }

    @Test @MainActor func aStepButtonRunsOnlyWhileAFreshReadStillOffersIt() async throws {
        let fake = try Fake()
        let vm = Self.model(fake)
        vm.openAdd()
        vm.add?.label = "fol-out"
        vm.add?.kind = Kind.folder
        vm.add?.stage = .added
        let draft = try #require(vm.add)
        let step = try #require(vm.addSteps(draft).first { $0.id == 3 })
        #expect(step.actionEnabled)
        try fake.status(changing: "fol-out", ["linked": false])
        await vm.runStep(step)
        #expect(fake.calls().isEmpty)
        try fake.status(changing: "fol-out", [:])
        await vm.runStep(step)
        #expect(fake.calls() == ["login fol-out --browser"])
    }

    // MARK: End choice, one command from any marker state

    /// The four marker states: none, soon, a date, and both, which only a config saved before
    /// the markers became exclusive can hold.
    static var markerStates: [(name: String, fields: [String: Any])] {
        [
            ("none", ["endsAt": NSNull(), "endingSoon": false]),
            ("soon", ["endsAt": NSNull(), "endingSoon": true]),
            ("date", ["endsAt": "2026-11-20", "endingSoon": false]),
            ("both", ["endsAt": "2026-11-20", "endingSoon": true]),
        ]
    }

    @Test @MainActor func eachEndChoiceFromEachMarkerStateRunsOneCommand() async throws {
        let day = "2026-12-01"
        let choices: [(EndChoice, String)] = [
            (.never, "config set tok-ok ends none"),
            (.soon, "config set tok-ok ending-soon true"),
            (.on(day), "config set tok-ok ends \(day)"),
        ]
        for state in Self.markerStates {
            for (choice, call) in choices {
                let fake = try Fake()
                try fake.status(changing: "tok-ok", state.fields)
                let vm = Self.model(fake)
                await vm.changeEnds(label: "tok-ok", to: choice)
                #expect(fake.calls() == [call], "\(state.name) to \(choice)")
                #expect(vm.bar?.command == "agent-balancer " + call, "\(state.name) to \(choice)")
                #expect(vm.bar?.ok == true, "\(state.name) to \(choice)")
            }
        }
    }

    @Test @MainActor func aFailedEndChoiceRunsNothingMoreAndTheBarNamesIt() async throws {
        let fake = try Fake()
        try fake.status(changing: "tok-ok", ["endsAt": "2026-11-20", "endingSoon": true])
        let vm = Self.model(fake)
        try fake.failOn("config set tok-ok ending-soon true")
        await vm.changeEnds(label: "tok-ok", to: .soon)
        #expect(fake.calls() == ["config set tok-ok ending-soon true"])
        #expect(vm.bar?.ok == false)
        #expect(vm.bar?.command == "agent-balancer config set tok-ok ending-soon true")
        #expect(vm.bar?.text == "Could not save that.")
    }

    @Test @MainActor func endChoiceReadsTheStatusAgainAndRunsNothingForAGoneOrLoginAccount()
        async throws
    {
        let fake = try Fake()
        let vm = Self.model(fake)
        vm.selection = "fol-ok"
        #expect(vm.panel?.canChangeEnds == true)
        // The account was removed in Terminal after the panel was drawn.
        try fake.status(changing: "fol-ok", nil)
        await vm.changeEnds(label: "fol-ok", to: .soon)
        // Or its row now names a login account.
        try fake.status(changing: "tok-ok", ["kind": "login"])
        await vm.changeEnds(label: "tok-ok", to: .soon)
        // The login account itself, which the panel never offers an end choice for.
        await vm.changeEnds(label: "main", to: .soon)
        #expect(fake.calls().isEmpty)
    }

    // MARK: Add sheet closed while its command runs

    /// Waits until a command runs. Records an issue at the caller's line when none does.
    @MainActor static func waitUntilBusy(
        _ vm: ManageViewModel, seconds: Double = MainActorWait.ceiling,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async {
        await waitUntil(seconds: seconds) { vm.busy }
        if !vm.busy {
            Issue.record(
                "No command ran within \(seconds) seconds.", sourceLocation: sourceLocation)
        }
    }

    @Test @MainActor func aFolderDraftNeedsTheEmailAndATokenDraftDoesNot() throws {
        let fake = try Fake()
        let vm = Self.model(fake)
        var draft = AddDraft()
        draft.label = "spare"
        // The sheet opens on a folder account.
        #expect(draft.kind == Kind.folder)
        #expect(vm.addProblem(draft) == "Type the email this account signs in with.")
        draft.kind = Kind.token
        #expect(vm.addProblem(draft) == nil)
        draft.kind = Kind.folder
        draft.email = "spare@example.com"
        #expect(vm.addProblem(draft) == nil)
        draft.email = "not an address"
        #expect(vm.addProblem(draft) == "That is not an email address.")
    }

    @Test @MainActor func aWaitThatSeesNoCommandFailsTheTest() async throws {
        let fake = try Fake()
        let vm = Self.model(fake)
        await withKnownIssue { await Self.waitUntilBusy(vm, seconds: 0.2) }
    }

    @Test @MainActor func neitherSheetClosesWhileItsCommandRuns() async throws {
        let fake = try Fake()
        let vm = Self.model(fake, timeout: MainActorWait.ceiling)
        vm.openAdd()
        vm.add?.kind = Kind.token
        vm.add?.label = "spare"
        fake.hold()
        let submit = Task { await vm.submitAdd() }
        await Self.waitUntilBusy(vm)
        #expect(vm.busy)
        // What Cancel or Esc would do, refused while `add` runs.
        vm.closeAdd()
        #expect(vm.add != nil)
        fake.release()
        await submit.value
        #expect(vm.add?.stage == .added)
        vm.closeAdd()
        #expect(vm.add == nil)
        // The Remove sheet the same way.
        vm.selection = "tok-ok"
        vm.openRemove()
        vm.removeSheet?.typed = "tok-ok"
        fake.hold()
        let confirm = Task { await vm.confirmRemove() }
        await Self.waitUntilBusy(vm)
        #expect(vm.busy)
        vm.closeRemove()
        #expect(vm.removeSheet != nil)
        fake.release()
        await confirm.value
        #expect(fake.calls() == ["add spare", "remove tok-ok"])
        #expect(vm.removeSheet == nil)
    }

    @Test @MainActor func aSheetReopenedWhileAddRunsKeepsTheNewEmptyForm() async throws {
        let fake = try Fake()
        let vm = Self.model(
            fake, settings: ManageSettings(tokenSignIn: .run), timeout: MainActorWait.ceiling)
        vm.openAdd()
        vm.add?.kind = Kind.token
        vm.add?.label = "spare"
        fake.hold()
        let submit = Task { await vm.submitAdd() }
        await Self.waitUntilBusy(vm)
        vm.closeAdd()
        vm.openAdd()
        fake.release()
        await submit.value
        #expect(vm.add?.stage == .form)
        #expect(vm.add?.label == "")
        #expect(fake.calls() == ["add spare"])
    }

    // MARK: Sign-in time

    @Test @MainActor func signedOutShowsTheTimeTheStatusCarries() throws {
        let fake = try Fake()
        try fake.status(changing: "tok-out", ["stateSince": "2026-11-09T20:40:00Z"])
        let vm = Self.model(fake)
        vm.selection = "tok-out"
        #expect(vm.panel?.signInText == "Signed out at 12:40 PM")
        try fake.status(changing: "fol-out", ["stateSince": "2026-11-09T20:40:00Z"])
        vm.reload()
        vm.selection = "fol-out"
        #expect(vm.panel?.signInText == "Signed out since today, 12:40 PM")
        try fake.status(changing: "fol-out", ["stateSince": "2026-11-07T20:40:00Z"])
        vm.reload()
        #expect(vm.panel?.signInText == "Signed out since Nov 7, 12:40 PM")
        try fake.status(changing: "tok-out", ["stateSince": "2026-11-07T20:40:00Z"])
        vm.reload()
        vm.selection = "tok-out"
        #expect(vm.panel?.signInText == "Signed out on Nov 7 at 12:40 PM")
        // No time in the status, or one that is not a date: the plain text.
        try fake.status(changing: "tok-out", ["stateSince": "soon"])
        vm.reload()
        #expect(vm.panel?.signInText == "Signed out")
        vm.selection = "tok-ok"
        #expect(vm.panel?.signInText == "Signed in")
    }

    // MARK: Chat shell and the bar

    @Test @MainActor func inAChatShellEveryActionIsOff() async throws {
        let fake = try Fake(ambient: ["CLAUDE_CODE_CHILD_SESSION": ""])
        let vm = Self.model(fake, settings: ManageSettings(tokenSignIn: .run))
        #expect(
            vm.offReason
                == "Management is off: this app was started from a chat. Quit it and open it again from Applications."
        )
        #expect(vm.canAct == false)
        vm.selection = "tok-out"
        let panel = try #require(vm.panel)
        #expect(panel.signIn?.enabled == false)
        #expect(panel.remove?.enabled == false)
        #expect(panel.canChangeEnds == false)
        vm.openAdd()
        #expect(vm.add == nil)
        vm.openRemove()
        #expect(vm.removeSheet == nil)
        await vm.signIn("tok-out")
        await vm.changeEnds(label: "tok-out", to: .soon)
        let ok = await vm.run(.removeAccount(label: "tok-out"))
        #expect(ok == false)
        #expect(fake.calls().isEmpty)
    }

    @Test @MainActor func withoutTheChatVariableManagementIsOn() throws {
        let fake = try Fake(ambient: ["CLAUDECODE": "1"])
        let vm = Self.model(fake)
        #expect(vm.offReason == nil)
        #expect(vm.canAct)
    }

    @Test @MainActor func missingToolTurnsManagementOff() throws {
        let fake = try Fake()
        let context = fake.context
        let runner = CLIRunner(
            context: context, candidates: [fake.home.appendingPathComponent("nope")])
        let vm = ManageViewModel(context: context, runner: runner, clock: { Self.now })
        #expect(vm.offReason?.contains("not found") == true)
    }

    @Test @MainActor func barShowsTheLastCommandAndScrubbedErrorText() async throws {
        let fake = try Fake()
        let vm = Self.model(fake)
        await vm.run(.setEndingSoon(label: "tok-ok", on: true))
        #expect(vm.bar?.command == "agent-balancer config set tok-ok ending-soon true")
        #expect(vm.bar?.ok == true)
        #expect(vm.bar?.text == "Fine: config")
        fake.failNext()
        await vm.run(.setEndingSoon(label: "tok-ok", on: false))
        #expect(vm.bar?.ok == false)
        #expect(vm.bar?.text.contains("Something went wrong") == true)
        #expect(vm.bar?.text.contains("sk-ant") == false)
    }

    @Test @MainActor func noLaunchArgumentChangesTheViewModel() throws {
        // The view model is built from the tool context only; nothing reads the process arguments.
        let fake = try Fake()
        let a = Self.model(fake)
        let b = Self.model(fake)
        #expect(a.rows == b.rows)
        #expect(a.offReason == b.offReason)
        #expect(a.settings == b.settings)
    }

    // MARK: Tips and decoding

    /// Sentences end at a period, bang or question mark followed by a space or the end, so an
    /// address like a@example.com does not split.
    static func sentenceCount(_ text: String) -> Int {
        let ends = text.ranges(of: /[.!?](\s|$)/).count
        let last = text.trimmingCharacters(in: .whitespaces).last.map { ".!?".contains($0) } ?? true
        return last ? ends : ends + 1
    }

    @Test func everyTipIsAtMostTwoSentences() {
        for tip in ManageTips.all() + ManageTips.all(email: "a@example.com", label: "x") {
            #expect(Self.sentenceCount(tip) <= 2, "\(tip)")
            #expect(tip.count <= 160, "\(tip)")
        }
        for tip in MenuTips.all { #expect(Self.sentenceCount(tip) <= 2) }
    }

    @Test func statusSnapshotDecodesTheManageFieldsAndOlderFilesStillDecode() throws {
        guard case .loaded(let snapshot) = StatusSnapshot.parse(Data(Self.accountsJson.utf8)) else {
            Issue.record("did not decode")
            return
        }
        let folder = try #require(snapshot.accounts.first { $0.label == "fol-ok" })
        #expect(folder.kind == "folder")
        #expect(folder.fullLogin == true)
        #expect(folder.linked == true)
        #expect(folder.configDir == "~/.agent-balancer/accounts/fol-ok/.claude")
        let token = try #require(snapshot.accounts.first { $0.label == "tok-ok" })
        #expect(token.loginExpiresAt != nil)
        #expect(token.loginExpiresSource == "estimate")

        let old = """
            { "schemaVersion": 1, "accounts": [ { "label": "a", "role": "pool", "state": "ok" } ] }
            """
        guard case .loaded(let s) = StatusSnapshot.parse(Data(old.utf8)) else {
            Issue.record("old file did not decode")
            return
        }
        #expect(s.accounts[0].kind == nil)
        #expect(s.accounts[0].linked == nil)
    }

    @Test @MainActor func selectOpensOnThatAccount() throws {
        let fake = try Fake()
        let vm = Self.model(fake)
        vm.select("fol-out")
        #expect(vm.selection == "fol-out")
        vm.select("nobody")
        #expect(vm.selection == "fol-out")
    }
}
