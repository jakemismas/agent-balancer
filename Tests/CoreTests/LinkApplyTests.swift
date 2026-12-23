import Foundation
import Testing

@testable import Core

/// What `Linker.apply` and `Linker.removeLinks` check after the typed approval, and what a link
/// that fails part way leaves in the record.
extension FolderAccountsTests {
    static let otherKeySettings =
        #"{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"echo one"}]}]},"model":"opus"}"#

    func writeDefaultSettings(_ t: TestHome, _ body: String) throws {
        try body.write(
            to: t.home.appendingPathComponent(".claude/settings.json"), atomically: true,
            encoding: .utf8)
    }

    func expectNothingLinked(_ context: ToolContext, record bytes: Data) throws {
        #expect(try recordBytes(context) == bytes)
        #expect(try destination(context, "settings.json") == nil)
        #expect(try destination(context, "CLAUDE.md") == nil)
        #expect(!HookRecord(context: context).isLinked("spare"))
    }

    // MARK: The settings verdict after the typed approval

    @Test func applyRefusesWhenTheSettingsChangedAfterThePlan() throws {
        let (t, context) = try setUp()
        defer { withExtendedLifetime(t) {} }
        let built = try plan(context)
        #expect(built.verdict.issue == nil && built.verdict.stamp != nil)
        let bytes = try recordBytes(context)
        try writeDefaultSettings(t, Self.otherKeySettings)
        do {
            _ = try Linker.apply(context: context, plan: built)
            Issue.record("apply went ahead")
        } catch let error as ToolError {
            #expect(error.message.hasPrefix(Messages.settingsMovedAfterApproval))
            #expect(error.message.contains(Messages.settingsNotChecked))
        }
        try expectNothingLinked(context, record: bytes)
    }

    @Test func applyRefusesAVerdictSavedAgainForSettingsEditedAfterThePlan() throws {
        let (t, context) = try setUp()
        defer { withExtendedLifetime(t) {} }
        let built = try plan(context)
        let bytes = try recordBytes(context)
        // The hooks still match the record, and a reader saved the new file's verdict.
        try writeDefaultSettings(t, Self.otherKeySettings)
        let hooks = HookRecord(context: context)
        _ = try hooks.readSettings()
        #expect(hooks.seenVerdict().issue == nil)
        #expect(throws: ToolError.self) { _ = try Linker.apply(context: context, plan: built) }
        try expectNothingLinked(context, record: bytes)
        // A plan built now goes ahead.
        _ = try Linker.apply(context: context, plan: try plan(context))
        #expect(hooks.isLinked("spare"))
    }

    @Test func applyRefusesAPlanBuiltWhileTheVerdictFailed() throws {
        let (t, context) = try setUp()
        defer { withExtendedLifetime(t) {} }
        try FileManager.default.removeItem(
            at: context.dataRoot.appendingPathComponent("state/settings-seen.json"))
        let built = try plan(context)
        #expect(built.verdict.issue == Messages.settingsNotChecked)
        _ = try HookRecord(context: context).readSettings()
        let bytes = try recordBytes(context)
        #expect(throws: ToolError.self) { _ = try Linker.apply(context: context, plan: built) }
        try expectNothingLinked(context, record: bytes)
    }

    @Test func applyRefusesAPlanBuiltWhileTheVerdictFailedThatStillFails() throws {
        let (t, context) = try setUp()
        defer { withExtendedLifetime(t) {} }
        try FileManager.default.removeItem(
            at: context.dataRoot.appendingPathComponent("state/settings-seen.json"))
        let built = try plan(context)
        #expect(built.verdict.issue == Messages.settingsNotChecked)
        // No reader runs before the apply, so the verdict is still the plan's, and still fails.
        #expect(HookRecord(context: context).seenVerdict() == built.verdict)
        let bytes = try recordBytes(context)
        #expect(throws: ToolError.self) { _ = try Linker.apply(context: context, plan: built) }
        try expectNothingLinked(context, record: bytes)
    }

    /// A verdict an earlier release saved judged env names by exact name, so a link plan built on
    /// it after the update stops until a reader saves the verdict again.
    @Test func aVerdictOfTheEarlierSchemaStopsALinkPlanAndItsApply() throws {
        let (t, context) = try setUp()
        defer { withExtendedLifetime(t) {} }
        let seen = context.dataRoot.appendingPathComponent("state/settings-seen.json")
        let saved = try String(contentsOf: seen, encoding: .utf8)
        #expect(saved.contains("\"schemaVersion\":2"))
        try saved.replacingOccurrences(of: "\"schemaVersion\":2", with: "\"schemaVersion\":1")
            .write(to: seen, atomically: true, encoding: .utf8)
        let bytes = try recordBytes(context)
        let built = try plan(context)
        #expect(built.verdict.issue == Messages.settingsNotChecked)
        #expect(throws: ToolError.self) { _ = try Linker.apply(context: context, plan: built) }
        try expectNothingLinked(context, record: bytes)
    }

    // MARK: The linked flag alone

    @Test func aChangeToTheLinkedFlagAloneBetweenPlanAndApplyIsRefused() throws {
        let (t, context) = try setUp()
        defer { withExtendedLifetime(t) {} }
        _ = try link(context)
        let hooks = HookRecord(context: context)
        try FileManager.default.createDirectory(
            at: t.home.appendingPathComponent(".claude/skills"), withIntermediateDirectories: true)
        let built = try plan(context)
        #expect(built.changesAnything)
        let state = hooks.linkState(for: "spare")
        try hooks.saveLinks(label: "spare", entries: state.entries, linked: false)
        #expect(hooks.linkState(for: "spare").entries == state.entries)
        let bytes = try recordBytes(context)
        #expect(throws: ToolError.self) { _ = try Linker.apply(context: context, plan: built) }
        #expect(try recordBytes(context) == bytes)
        #expect(try destination(context, "skills") == nil)

        // The same for removing: the list shown while not linked, the flag set before the removal.
        let shown = hooks.linkState(for: "spare")
        #expect(!shown.linked)
        try hooks.saveLinks(label: "spare", entries: shown.entries, linked: true)
        let again = try recordBytes(context)
        #expect(throws: ToolError.self) {
            _ = try Linker.removeLinks(context: context, label: "spare", expecting: shown)
        }
        #expect(try recordBytes(context) == again)
        #expect(try destination(context, "CLAUDE.md") != nil)
    }

    // MARK: A link that fails part way

    @Test func aLinkThatFailsPartWayKeepsTheLinksMadeListedAndTheFolderNotLinked() throws {
        let (t, context) = try setUp()
        defer { withExtendedLifetime(t) {} }
        let built = try plan(context)
        let actions = Array(built.items.map(\.action).prefix(2))
        #expect(actions == [LinkPlan.Action.create, LinkPlan.Action.create])
        // A file appears where the second link goes, after the plan.
        let blocker = try accountFolder(context).appendingPathComponent("CLAUDE.md")
        try "mine".write(to: blocker, atomically: true, encoding: .utf8)
        #expect(throws: ToolError.self) { _ = try Linker.apply(context: context, plan: built) }
        let hooks = HookRecord(context: context)
        #expect(!hooks.isLinked("spare"))
        let listed = hooks.entries(for: "spare")
        #expect(listed.map { URL(fileURLWithPath: $0.path).lastPathComponent } == ["settings.json"])
        #expect(try destination(context, "settings.json") == listed.first?.target)
        #expect(try String(contentsOf: blocker, encoding: .utf8) == "mine")
    }

    @Test func aLinkThatFailsPartWayKeepsThePriorEntryOfTheItemThatFailed() throws {
        let (t, context) = try setUp()
        defer { withExtendedLifetime(t) {} }
        // Two shared folders the failing item comes before, so the run never reaches them.
        for name in ["skills", "agents"] {
            try FileManager.default.createDirectory(
                at: t.home.appendingPathComponent(".claude").appendingPathComponent(name),
                withIntermediateDirectories: true)
        }
        _ = try link(context)
        let hooks = HookRecord(context: context)
        let old = try #require(
            hooks.entries(for: "spare").first { $0.path.hasSuffix("/CLAUDE.md") })
        // CLAUDE.md in the default folder now resolves to another file, so repair replaces it.
        let source = t.home.appendingPathComponent(".claude/CLAUDE.md")
        let moved = t.home.appendingPathComponent("notes/CLAUDE.md")
        try FileManager.default.createDirectory(
            at: moved.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: source, to: moved)
        try FileManager.default.createSymbolicLink(at: source, withDestinationURL: moved)
        let built = try plan(context, repair: true)
        #expect(built.items.first { $0.name == "CLAUDE.md" }?.action == LinkPlan.Action.replace)
        let names = built.items.map(\.name)
        let failing = try #require(names.firstIndex(of: "CLAUDE.md"))
        let skillsAt = try #require(names.firstIndex(of: "skills"))
        let agentsAt = try #require(names.firstIndex(of: "agents"))
        #expect(skillsAt > failing && agentsAt > failing)
        // After the plan, the agents link goes; its entry must not outlive it.
        let agents = try accountFolder(context).appendingPathComponent("agents")
        try FileManager.default.removeItem(at: agents)
        // The account folder takes no change, so the replace fails with the old link in place.
        let folder = try accountFolder(context)
        chmod(folder.path, 0o500)
        defer { chmod(folder.path, 0o700) }
        try #require(access(folder.path, W_OK) != 0)
        #expect(throws: ToolError.self) { _ = try Linker.apply(context: context, plan: built) }
        chmod(folder.path, 0o700)
        #expect(!hooks.isLinked("spare"))
        let listed = hooks.entries(for: "spare")
        #expect(listed.contains(old))
        #expect(listed.contains { $0.path.hasSuffix("/settings.json") })
        #expect(try destination(context, "CLAUDE.md") == old.target)
        // An item the run never reached keeps its entry while its link stands, and only then.
        #expect(listed.contains { $0.path.hasSuffix("/skills") })
        #expect(try destination(context, "skills") != nil)
        #expect(!listed.contains { $0.path.hasSuffix("/agents") })
    }
}

/// `SessionsLink`: turning the sharing of sessions on and off, what stops it, and what a stop part
/// way leaves.
extension FolderAccountsTests {
    static let aside = SessionsLink.asideName

    /// The default folder's `sessions`, made when missing, with one record in it.
    @discardableResult
    func defaultSessions(_ context: ToolContext) throws -> URL {
        let folder = context.defaultClaudeFolder.appendingPathComponent("sessions")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "main".write(
            to: folder.appendingPathComponent("1.key"), atomically: true, encoding: .utf8)
        return folder
    }

    /// The account's own `sessions` folder with a file whose text is `mark`.
    @discardableResult
    func ownSessions(_ context: ToolContext, _ mark: String = "own", name: String = "sessions")
        throws -> URL
    {
        let folder = try accountFolder(context).appendingPathComponent(name)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try mark.write(
            to: folder.appendingPathComponent("2.key"), atomically: true, encoding: .utf8)
        return folder
    }

    /// The text of the file `ownSessions` made in the account's folder `name`, or nil when that
    /// name is no real folder.
    func mark(_ context: ToolContext, in name: String = "sessions") throws -> String? {
        let folder = try accountFolder(context).appendingPathComponent(name)
        var st = stat()
        guard lstat(folder.path, &st) == 0, st.st_mode & S_IFMT == S_IFDIR else { return nil }
        return try? String(contentsOf: folder.appendingPathComponent("2.key"), encoding: .utf8)
    }

    /// The names in the account's folder, sorted.
    func names(_ context: ToolContext) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: accountFolder(context).path).sorted()
    }

    func on(_ context: ToolContext) throws -> SessionsLink.Change {
        try SessionsLink(context: context).turnOn("spare") { .empty }
    }

    func off(_ context: ToolContext) throws -> SessionsLink.Change {
        try SessionsLink(context: context).turnOff("spare") { .empty }
    }

    /// The text of the refusal `body` throws, which must leave the account's folder and the
    /// record as they were.
    func refusal(
        _ context: ToolContext, sourceLocation: SourceLocation = #_sourceLocation,
        _ body: () throws -> SessionsLink.Change
    ) throws -> String {
        let bytes = try recordBytes(context)
        let before = try names(context)
        let link = try destination(context, "sessions")
        var text = ""
        do {
            let change = try body()
            Issue.record("it went ahead: \(change)", sourceLocation: sourceLocation)
        } catch let error as ToolError {
            text = error.message
        }
        #expect(try recordBytes(context) == bytes, sourceLocation: sourceLocation)
        #expect(try names(context) == before, sourceLocation: sourceLocation)
        #expect(try destination(context, "sessions") == link, sourceLocation: sourceLocation)
        return text
    }

    // MARK: The rules link, an extra that never fails the link

    /// A default folder with a `rules` folder, for a home that is already linked.
    func addDefaultRules(_ t: TestHome) throws -> URL {
        let rules = t.home.appendingPathComponent(".claude/rules")
        try FileManager.default.createDirectory(at: rules, withIntermediateDirectories: true)
        return rules
    }

    private func chmodAccess(_ entry: String, _ path: String) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/chmod")
        process.arguments = entry.isEmpty ? ["-N", path] : ["+a", entry, path]
        try process.run()
        process.waitUntilExit()
    }

    @Test func aRulesLinkWhoseSourceCannotBeCheckedIsNeverDroppedByRepair() throws {
        let (t, context) = try setUp()
        defer { withExtendedLifetime(t) {} }
        let rules = try addDefaultRules(t)
        _ = try link(context)
        let hooks = HookRecord(context: context)
        let listed = try #require(hooks.linkState(for: "spare").rules)
        #expect(try destination(context, "rules") == listed.target)
        // An access list that denies readattr hides the folder from `lstat`.
        try chmodAccess(NSUserName() + " deny readattr", rules.path)
        defer { try? chmodAccess("", rules.path) }
        var status = stat()
        try #require(lstat(rules.path, &status) != 0)
        let built = try plan(context, repair: true)
        #expect(built.rules?.action != .drop)
        #expect(built.rules?.sourceUnchecked == true)
        _ = try Linker.apply(context: context, plan: built)
        #expect(hooks.linkState(for: "spare").rules == listed)
        #expect(try destination(context, "rules") == listed.target)
        // A source that is gone for good is still dropped.
        try chmodAccess("", rules.path)
        try FileManager.default.removeItem(at: rules)
        _ = try Linker.apply(context: context, plan: try plan(context, repair: true))
        #expect(hooks.linkState(for: "spare").rules == nil)
        #expect(try destination(context, "rules") == nil)
    }

    @Test func aRulesLinkWhoseSourceCannotBeUsedIsNeverDroppedByRepair() throws {
        let (t, context) = try setUp()
        defer { withExtendedLifetime(t) {} }
        let rules = try addDefaultRules(t)
        _ = try link(context)
        let hooks = HookRecord(context: context)
        let listed = try #require(hooks.linkState(for: "spare").rules)
        // A file in place of the folder, and a link that goes nowhere, are there but unusable.
        for make in [
            {
                try FileManager.default.removeItem(at: rules)
                try Data().write(to: rules)
            },
            {
                try FileManager.default.removeItem(at: rules)
                try FileManager.default.createSymbolicLink(
                    atPath: rules.path, withDestinationPath: rules.path + "-nowhere")
            },
        ] {
            try make()
            let built = try plan(context, repair: true)
            #expect(built.rules?.action == .skipMissing)
            #expect(built.rules?.sourceUnusable == true)
            _ = try Linker.apply(context: context, plan: built)
            #expect(hooks.linkState(for: "spare").rules == listed)
            #expect(try destination(context, "rules") == listed.target)
        }
    }

    @Test func theRulesLinkIsListedBeforeItIsMadeAndAFailureToListItFailsNothing() throws {
        let (t, context) = try setUp()
        defer { withExtendedLifetime(t) {} }
        _ = try link(context)
        _ = try addDefaultRules(t)
        let built = try plan(context)
        #expect(built.rules?.action == .create)
        // The second write of the list is the rules entry, since the first one saves the items.
        let real = try #require(realpath(context.dataRoot.path, nil))
        defer { free(real) }
        let root = String(cString: real)
        let writes = RulesWriteCount()
        NoFollowWriter.writeCall.seam.set("links.json") { fd, bytes, count in
            var path = [UInt8](repeating: 0, count: Int(MAXPATHLEN))
            let named = path.withUnsafeMutableBytes { fcntl(fd, F_GETPATH, $0.baseAddress!) == 0 }
            guard named, String(decoding: path.prefix { $0 != 0 }, as: UTF8.self).hasPrefix(root)
            else {
                return Darwin.write(fd, bytes, count)
            }
            if writes.next() >= 2 {
                errno = ENOSPC
                return -1
            }
            return Darwin.write(fd, bytes, count)
        }
        defer { NoFollowWriter.writeCall.seam.set("links.json", nil) }
        let applied = try Linker.apply(context: context, plan: built)
        #expect(applied.created == 0)
        // No link stands that no list names.
        #expect(try destination(context, "rules") == nil)
        #expect(HookRecord(context: context).linkState(for: "spare").rules == nil)
    }

    // MARK: On and off

    @Test func sharingSetsTheRealFolderAsideAndOffPutsItBack() throws {
        let (t, context) = try setUp(folders: ["spare", "other"])
        defer { withExtendedLifetime(t) {} }
        _ = try self.link(context)
        let link = SessionsLink(context: context)
        let source = try defaultSessions(context)
        let own = try ownSessions(context)
        let inode = FileIdentity.of(path: own.path)

        #expect(try on(context) == .on(kept: Self.aside))
        #expect(try destination(context, "sessions") == real(source))
        #expect(try mark(context, in: Self.aside) == "own")
        #expect(link.state("spare") == .shared && link.state("other") == .off)
        #expect(link.entry(for: "spare") == LinkEntry(path: own.path, target: real(source)))
        // The list of its own keeps the account linked, with every other link as it was.
        let facts = Verifier.linkFacts(context: context, label: "spare")
        #expect(facts.verdict == .ok && facts.sharesSettings)
        #expect(Verifier.sessionsWarning(context: context, label: "spare") == nil)
        #expect(try on(context) == .unchanged)

        #expect(try off(context) == .off)
        #expect(FileIdentity.of(path: own.path) == inode)
        #expect(try mark(context) == "own")
        #expect(try !names(context).contains(Self.aside))
        #expect(try manifest(context)["sessionsLinks"] == nil)
        #expect(Verifier.linkFacts(context: context, label: "spare").verdict == .ok)
        #expect(try off(context) == .unchanged)
        #expect(
            try FileManager.default.contentsOfDirectory(atPath: source.path) == ["1.key"])
    }

    @Test func anAccountWithNoSessionsFolderSharesAndGetsNoneBack() throws {
        let (t, context) = try setUp()
        defer { withExtendedLifetime(t) {} }
        try defaultSessions(context)
        #expect(try on(context) == .on(kept: nil))
        #expect(SessionsLink(context: context).isShared("spare"))
        #expect(try off(context) == .off)
        #expect(try names(context).isEmpty)
    }

    @Test func aFolderSetAsideTakesTheNextNumberAndTheNewestGoesBack() throws {
        let (t, context) = try setUp()
        defer { withExtendedLifetime(t) {} }
        try defaultSessions(context)
        try ownSessions(context, "first", name: Self.aside)
        // The second of the two names is taken by a file, which is no folder to put back.
        try "x".write(
            to: accountFolder(context).appendingPathComponent(Self.aside + "-4"),
            atomically: true, encoding: .utf8)
        try ownSessions(context, "newest")
        #expect(try on(context) == .on(kept: Self.aside + "-5"))
        #expect(try mark(context, in: Self.aside) == "first")
        #expect(try off(context) == .off)
        #expect(try mark(context) == "newest" && mark(context, in: Self.aside) == "first")
        for number in ["-10", "-2"] { try ownSessions(context, name: Self.aside + number) }
        #expect(
            try SessionsLink(context: context).foldersSetAside("spare")
                == ["", "-2", "-10"].map { Self.aside + $0 })
        let numbers = ["", "-2", "-10", "-1", "-0", "-02", "-x", "-9999999", "x"].map {
            SessionsLink.asideNumber(Self.aside + $0)
        }
        #expect(numbers == [1, 2, 10, nil, nil, nil, nil, nil, nil])
    }

    @Test func aBrokenLinkIsMadeAgainWhenTheDefaultFolderMoved() throws {
        let (t, context) = try setUp()
        defer { withExtendedLifetime(t) {} }
        let source = try defaultSessions(context)
        try ownSessions(context)
        _ = try on(context)
        // The default folder's sessions became a link to a folder elsewhere.
        let moved = t.home.appendingPathComponent("moved")
        try FileManager.default.moveItem(at: source, to: moved)
        try FileManager.default.createSymbolicLink(at: source, withDestinationURL: moved)
        let link = SessionsLink(context: context)
        #expect(link.state("spare") == .broken)
        #expect(
            Verifier.sessionsWarning(context: context, label: "spare")
                == Issue(.sessionsLinkBroken, .warning, Messages.sessionsLinkBroken("spare")))
        // The old link is out by the time the list is saved, so a stop there says how to finish.
        let list = context.dataRoot.appendingPathComponent("links.json").path
        #expect(chflags(list, UInt32(UF_IMMUTABLE)) == 0)
        defer { chflags(list, 0) }
        do {
            _ = try on(context)
            Issue.record("it went ahead")
        } catch let error as ToolError {
            #expect(
                error.message
                    == "Refused `~/.agent-balancer/links.json`: it has the `uchg` flag set, so the tool cannot replace or delete it. Run `chflags nouchg ~/.agent-balancer/links.json` in Terminal. Run `agent-balancer share-sessions spare on` again to finish."
            )
        }
        #expect(chflags(list, 0) == 0)
        #expect(try on(context) == .on(kept: nil))
        #expect(try destination(context, "sessions") == real(moved))
        #expect(link.state("spare") == .shared && link.entry(for: "spare")?.target == real(moved))
        #expect(try off(context) == .off)
        #expect(try mark(context) == "own")
    }

    /// Claude Code keeps its sign-in files in the account's folder too. No change to sharing runs
    /// even `lstat` on one.
    @Test func noChangeToSharingChecksASignInFile() throws {
        let (t, context) = try setUp()
        defer { withExtendedLifetime(t) {} }
        try defaultSessions(context)
        try ownSessions(context)
        for name in CredentialDenylist.names {
            try "planted".write(
                to: accountFolder(context).appendingPathComponent(name), atomically: true,
                encoding: .utf8)
        }
        let link = SessionsLink(context: context)
        let hooks = HookRecord(context: context)
        let root = context.dataRoot
        NoFollowWriter.trace.watch(root)
        defer { NoFollowWriter.trace.stop(root) }
        _ = try on(context)
        #expect(try off(context) == .off)
        _ = try on(context)
        _ = try Linker.removeLinks(
            context: context, label: "spare", expecting: hooks.linkState(for: "spare"),
            sharing: link.entry(for: "spare")
        ) { .empty }
        _ = try on(context)
        #expect(link.turnAllOff().removed == 1)
        #expect(try link.foldersSetAside("spare").isEmpty)
        var looked = Set<String>()
        for case .looked("accounts/spare/.claude", let name) in NoFollowWriter.trace.events(root) {
            looked.insert(name)
        }
        #expect(looked == ["sessions", Self.aside])
    }

    /// `uninstall` puts the folder set aside back where the link is gone too, and a session that
    /// may run on the account stops it there as well.
    @Test func aLiveSessionStopsUninstallWhereTheLinkIsGoneAndAFolderGoesBack() throws {
        let (t, context) = try setUp()
        defer { withExtendedLifetime(t) {} }
        try defaultSessions(context)
        try ownSessions(context)
        _ = try on(context)
        try FileManager.default.removeItem(
            at: accountFolder(context).appendingPathComponent("sessions"))
        let link = SessionsLink(context: context)
        let chat = LiveSession(id: "0f8fad5b-d9cb", folderLabel: "spare")
        #expect(throws: ToolError.self) {
            try link.requireNoneLive(SessionsSnapshot(clean: true, live: [chat]))
        }
        try link.requireNoneLive(SessionsSnapshot(clean: true, live: []))
        // With nothing to put back, a gone link needs no look.
        try FileManager.default.removeItem(
            at: accountFolder(context).appendingPathComponent(Self.aside))
        try link.requireNoneLive(SessionsSnapshot(clean: true, live: [chat]))
    }

    // MARK: What stops it

    /// Each is a `links.json` that names no sessions link because it cannot be read, while the
    /// link is still in place.
    @Test(arguments: [
        #"{"schemaVersion":1,"sessionsLinks":[{"path":7}]}"#, "not json", #"{"schemaVersion":2}"#,
        #"{"schemaVersion":1,"defaultFolder":{"disableAllHooks":false,"hooks":[{"event":"Stop","matcher":"","commandHash":"x","fingerprint":"x"}]}}"#,
    ])
    func aRecordThatCannotBeReadIsNoSignThatTheAccountDoesNotShare(damaged: String) throws {
        let (t, context) = try setUp()
        defer { withExtendedLifetime(t) {} }
        let source = try defaultSessions(context)
        try ownSessions(context)
        _ = try on(context)
        try Data(damaged.utf8).write(to: context.dataRoot.appendingPathComponent("links.json"))
        let link = SessionsLink(context: context)
        for change in [
            { try off(context) },
            { try link.turnOff("spare", leavingRefused: true) { .empty } },
            {
                try link.turnOn(
                    "spare", sessions: { .empty },
                    confirm: { Issue.record("a person was asked first") })
            },
        ] {
            let text = try refusal(context, change)
            #expect(text.contains("links.json cannot be read, so nothing was saved"), "\(text)")
            // Only the fix that moves the whole file aside makes the tool forget the link.
            #expect(text.contains("Move links.json aside") == text.hasSuffix(Self.linkStays))
            #expect(text.hasSuffix(Self.linkStays) != text.hasSuffix(" The links stay listed."))
        }
        #expect(try destination(context, "sessions") == real(source))
    }

    static let linkStays =
        " Also end the chats of each account that shares its sessions, then delete the `sessions` link in its folder, because the tool no longer knows that link. If earlier folders are kept beside it as `sessions-before-sharing`, `sessions-before-sharing-2` and so on, rename the one with the highest number, which is the newest, to `sessions`."

    @Test func sharingNeedsAFolderOfTheDefaultFoldersOwn() throws {
        let (t, context) = try setUp()
        defer { withExtendedLifetime(t) {} }
        let own = try ownSessions(context)
        let source = context.defaultClaudeFolder.appendingPathComponent("sessions")
        let fm = FileManager.default
        #expect(
            try refusal(context) { try on(context) }
                == "The default folder has no `sessions` folder yet. Start Claude Code once in it, then try again. Nothing was changed."
        )
        #expect(!fm.fileExists(atPath: source.path), "the tool never writes there")
        try "x".write(to: source, atomically: true, encoding: .utf8)
        #expect(try refusal(context) { try on(context) }.contains("the source is not a folder."))
        try fm.removeItem(at: source)
        try fm.createSymbolicLink(
            at: source, withDestinationURL: t.home.appendingPathComponent("nowhere"))
        #expect(try refusal(context) { try on(context) }.contains("a link that goes nowhere."))
        // A link into the account's own folder would lead to itself once that folder moves.
        try fm.removeItem(at: source)
        try fm.createSymbolicLink(at: source, withDestinationURL: own)
        #expect(
            try refusal(context) { try on(context) }.contains(
                "leads into the folder of 'spare', so that account cannot share it."))
        #expect(try mark(context) == "own")
    }

    @Test func whatTheToolDidNotMakeIsNeitherMovedNorReplaced() throws {
        let (t, context) = try setUp()
        defer { withExtendedLifetime(t) {} }
        let source = try defaultSessions(context)
        let path = try accountFolder(context).appendingPathComponent("sessions")
        let fm = FileManager.default
        let text =
            "The `sessions` of 'spare' is not a folder the tool can set aside. Move it away, then try again. Nothing was changed."
        try "mine".write(to: path, atomically: true, encoding: .utf8)
        #expect(try refusal(context) { try on(context) } == text)
        #expect(try off(context) == .unchanged)
        // A link that leads to the right place but that no list names is the user's own, and off
        // never says that such an account does not share.
        try fm.removeItem(at: path)
        try fm.createSymbolicLink(atPath: path.path, withDestinationPath: real(source))
        #expect(
            try refusal(context) { try on(context) }
                == "`~/.agent-balancer/accounts/spare/.claude/sessions` is a link that links.json does not list, so the tool left it. The chats of 'spare' share the sessions it leads to. Delete the link yourself, then try again. Nothing was changed."
        )
        #expect(try off(context) == .unlisted)
        #expect(try destination(context, "sessions") == real(source))

        // Listed and then replaced: off forgets it and leaves what is there.
        try fm.removeItem(at: path)
        _ = try on(context)
        try fm.removeItem(at: path)
        try "mine".write(to: path, atomically: true, encoding: .utf8)
        #expect(try refusal(context) { try on(context) } == text)
        #expect(try off(context) == .offLeavingEntry)
        #expect(try String(contentsOf: path, encoding: .utf8) == "mine")
        #expect(SessionsLink(context: context).state("spare") == .off)
    }

    /// A link that a person put in place of the listed one shares the sessions it leads to, so no
    /// answer says that sharing ended. Only `remove`, which drops the account, forgets the listed
    /// one.
    @Test(arguments: [false, true])
    func aLinkInPlaceOfTheListedOneStaysAndIsNamed(removing: Bool) throws {
        let (t, context) = try setUp()
        defer { withExtendedLifetime(t) {} }
        try defaultSessions(context)
        try ownSessions(context)
        _ = try on(context)
        let path = try accountFolder(context).appendingPathComponent("sessions")
        let other = t.home.appendingPathComponent("other").path
        try FileManager.default.removeItem(at: path)
        try FileManager.default.createSymbolicLink(atPath: path.path, withDestinationPath: other)
        let link = SessionsLink(context: context)
        #expect(try link.turnOff("spare", leavingRefused: removing) { .empty } == .unlisted)
        #expect(try destination(context, "sessions") == other)
        #expect(link.state("spare") == (removing ? .off : .broken))
        // Once the person deleted that link, off puts the account's own folder back.
        guard !removing else { return }
        try FileManager.default.removeItem(at: path)
        #expect(try off(context) == .off)
        #expect(try mark(context) == "own" && link.state("spare") == .off)
    }

    @Test func aLiveSessionStopsOnAndOffAndIsNamedByItsShortId() throws {
        let (t, context) = try setUp(folders: ["spare", "other"])
        defer { withExtendedLifetime(t) {} }
        try defaultSessions(context)
        try ownSessions(context)
        let link = SessionsLink(context: context)
        let chat = LiveSession(
            id: "0f8fad5b-d9cb", name: "Private name", folderLabel: "spare")
        let job = LiveSession(
            id: "7c9e6679-7425", name: "Private job", folderLabel: "spare", background: true)
        let elsewhere = [
            LiveSession(id: "11111111-1"), LiveSession(id: "22222222-2", folderLabel: "other"),
        ]
        let one = SessionsSnapshot(clean: true, live: elsewhere + [chat])
        let two = SessionsSnapshot(clean: true, live: [chat, job] + elsewhere)
        let single =
            "'spare' has a live session: chat 0f8fad5b. End it, then try again. If you know of no such chat, a usage check may be running. Try again in a moment. Nothing was changed."
        let both =
            "'spare' has 2 live sessions: chat 0f8fad5b, background session 7c9e6679. End them, then try again. If you know of no such chat, a usage check may be running. Try again in a moment. Nothing was changed."
        let unclean =
            "Some session records cannot be read, so the tool cannot tell which sessions are live. Run `agent-balancer doctor` in Terminal. Nothing was changed."
        #expect(try refusal(context) { try link.turnOn("spare") { one } } == single)
        #expect(try refusal(context) { try link.turnOn("spare") { two } } == both)
        #expect(try refusal(context) { try link.turnOn("spare") { .unreadable } } == unclean)
        #expect(
            try link.turnOn("spare") { SessionsSnapshot(clean: true, live: elsewhere) }
                == .on(kept: Self.aside))
        #expect(try refusal(context) { try link.turnOff("spare") { one } } == single)
        #expect(try refusal(context) { try link.turnOff("spare") { two } } == both)
        #expect(try refusal(context) { try link.turnOff("spare") { .unreadable } } == unclean)
        // Nothing to do needs no answer about sessions.
        #expect(try link.turnOn("spare") { two } == .unchanged)
        #expect(try link.turnOff("other") { two } == .unchanged)
    }

    /// A chat of the shared folder that counts for another account, or for none, is one to wait
    /// for, and no one is sent to look for it on this account.
    @Test func aSessionThatOnlyMayRunOnTheAccountIsNotSaidToRunThere() {
        let own = LiveSession(id: "0f8fad5b-d9cb", folderLabel: "spare")
        let none = LiveSession(id: "11111111-1", background: true)
        let other = LiveSession(id: "22222222-2", folderLabel: "other")
        func text(_ items: String, chat: Bool = true) -> String {
            "The tool cannot show that these sessions run on another account than 'spare': \(items). Accounts that share sessions are listed together. End them, then try again."
                + (chat
                    ? " If you know of no such chat, a usage check may be running. Try again in a moment."
                    : "") + " Nothing was changed."
        }
        #expect(
            Messages.sessionsLive("spare", [none])
                == text("background session 11111111", chat: false))
        #expect(Messages.sessionsLive("spare", [other]) == text("chat 22222222"))
        #expect(
            Messages.sessionsLive("spare", [own, none])
                == text("chat 0f8fad5b, background session 11111111"))
        #expect(Messages.sessionsLive("spare", [own]).hasPrefix("'spare' has a live session: "))
    }

    @Test func theLiveSessionsAreReadAgainUnderTheLockRightBeforeTheChange() throws {
        let (t, context) = try setUp()
        defer { withExtendedLifetime(t) {} }
        try defaultSessions(context)
        try ownSessions(context)
        let link = SessionsLink(context: context)
        let started = SessionsSnapshot(
            clean: true, live: [LiveSession(id: "0f8fad5b-d9cb", folderLabel: "spare")])
        var pickFree: [Bool] = []
        /// Whether another command could take the lock `name` now.
        func isFree(_ name: String) -> Bool {
            let lock = try? NoFollowWriter(root: context.dataRoot).acquireLock(
                folders: Layout.locksFolders, name: name, wait: 0)
            lock?.release()
            return lock != nil
        }
        func second(_ change: (@escaping () -> SessionsSnapshot) throws -> SessionsLink.Change)
            throws
        {
            var free: [Bool] = []
            pickFree = []
            let text = try refusal(context) {
                try change {
                    free.append(isFree(Layout.linksLockName))
                    pickFree.append(isFree(Layout.pickLockName))
                    return free.count == 1 ? .empty : started
                }
            }
            #expect(text.hasPrefix("'spare' has a live session: chat 0f8fad5b."))
            #expect(free == [true, false])
        }
        try second { try link.turnOn("spare", sessions: $0) }
        // `remove` and `uninstall` take the pick lock, so neither drops the account meanwhile.
        #expect(pickFree == [true, false])
        _ = try on(context)
        try second { try link.turnOff("spare", sessions: $0) }
    }

    /// The list is saved between the check under the lock and the move of the account's folder. The
    /// record of a chat that starts then would move with that folder.
    @Test func aChatThatStartsWhileTheListIsSavedKeepsTheFolderInPlace() throws {
        let (t, context) = try setUp()
        defer { withExtendedLifetime(t) {} }
        try defaultSessions(context)
        try ownSessions(context)
        let started = SessionsSnapshot(
            clean: true, live: [LiveSession(id: "0f8fad5b-d9cb", folderLabel: "spare")])
        let link = SessionsLink(context: context)
        var listed: [Bool] = []
        let text = try refusal(context) {
            try link.turnOn("spare") {
                listed.append(link.entry(for: "spare") != nil)
                return listed.last == true ? started : .empty
            }
        }
        #expect(listed == [false, false, true])
        #expect(
            text
                == "'spare' has a live session: chat 0f8fad5b. End it, then try again. If you know of no such chat, a usage check may be running. Try again in a moment. Nothing was changed."
        )
        #expect(try mark(context) == "own" && link.state("spare") == .off)
    }

    /// Another account leads into this one's folder by a link made by hand. The record of a session
    /// that only the other one may run would move with that folder all the same, whether it runs
    /// from the start or starts while the list is saved.
    @Test(arguments: [nil, "j1"], [false, true])
    func aSessionOfAnotherAccountKeepsTheFolderThatHasItsRecordInPlace(
        jobId: String?, late: Bool
    ) throws {
        let (t, context) = try setUp(folders: ["spare", "other"])
        defer { withExtendedLifetime(t) {} }
        try defaultSessions(context)
        let own = try ownSessions(context)
        let other = try accountFolder(context, "other")
        try FileManager.default.createSymbolicLink(
            at: other.appendingPathComponent("sessions"), withDestinationURL: own)
        if let jobId { try job(jobId, session: "work-1", state: "running", in: other) }
        let link = SessionsLink(context: context)
        var asked = false
        let text = try refusal(context) {
            try link.turnOn("spare") {
                if !late || link.entry(for: "spare") != nil {
                    try? session("work-1", in: other, heldBy: [other], jobId: jobId)
                }
                return SessionsReader.read(context: context)
            } confirm: {
                asked = true
            }
        }
        #expect(
            text
                == "'spare' has a live session: \(jobId == nil ? "chat" : "background session") work-1. End it, then try again.\(jobId == nil ? " If you know of no such chat, a usage check may be running. Try again in a moment." : "") Nothing was changed."
        )
        #expect(asked == late, "one that runs from the start stops it before a person is asked")
        #expect(waitsFor(context) == [] && waitsFor(context, "other") == ["work-1"])
        #expect(try mark(context) == "own" && link.state("spare") == .off)
        // Once it is gone, nothing holds the folder.
        try? FileManager.default.removeItem(at: own.appendingPathComponent("work-1.json"))
        #expect(try link.turnOn("spare") == .on(kept: Self.aside))
    }

    /// A record is written again in place. So the look at the folder that moves can meet one that is
    /// cut short, although it was whole when the records of every account were read.
    @Test(arguments: [false, true])
    func aRecordCutShortInTheFolderThatMovesKeepsItInPlace(late: Bool) throws {
        let (t, context) = try setUp(folders: ["spare", "other"])
        defer { withExtendedLifetime(t) {} }
        try defaultSessions(context)
        let own = try ownSessions(context)
        let other = try accountFolder(context, "other")
        try FileManager.default.createSymbolicLink(
            at: other.appendingPathComponent("sessions"), withDestinationURL: own)
        let link = SessionsLink(context: context)
        var whole: [Bool] = []
        let text = try refusal(context) {
            try link.turnOn("spare") {
                if late, link.entry(for: "spare") == nil { return .empty }
                try? session("work-1", in: other, heldBy: [other])
                let found = SessionsReader.read(context: context)
                whole.append(found.clean && found.live.map(\.id) == ["work-1"])
                try? "{".write(
                    to: own.appendingPathComponent("work-1.json"), atomically: false,
                    encoding: .utf8)
                return found
            }
        }
        #expect(text == Messages.sessionRecordsUnclean)
        #expect(whole == [true], "the first look that meets the cut record refuses")
        #expect(try mark(context) == "own" && link.state("spare") == .off)
    }

    @Test func anAccountRemovedWhileItWaitedIsNotShared() throws {
        let (t, context) = try setUp()
        defer { withExtendedLifetime(t) {} }
        try defaultSessions(context)
        try ownSessions(context)
        let link = SessionsLink(context: context)
        var reads = 0
        let text = try refusal(context) {
            try link.turnOn("spare") {
                reads += 1
                try? ConfigStore(context: context).save(Config())
                return .empty
            }
        }
        #expect(text == "No folder account is labelled 'spare'." && reads == 1)
    }

    // MARK: A stop part way

    /// Runs `change` and puts the data folder back to what a stop at `point` leaves on disk, for
    /// a move of the account's folder `name`.
    func stopped(
        _ t: TestHome, _ context: ToolContext, at point: NoFollowWriter.WriteHook,
        moving name: String, _ change: () throws -> SessionsLink.Change
    ) throws {
        let fm = FileManager.default
        let root = context.dataRoot
        let image = t.home.appendingPathComponent("image")
        let key = root.path + "/accounts/spare/.claude/" + name
        point.set(key) { try FileManager.default.copyItem(at: root, to: image) }
        defer { point.set(key, nil) }
        _ = try change()
        try fm.removeItem(at: root)
        try fm.moveItem(at: image, to: root)
    }

    @Test(arguments: [false, true], [false, true])
    func aStopWhileSharingStartsIsFinishedByOnAndUndoneByOff(moved: Bool, finish: Bool) throws {
        let (t, context) = try setUp()
        defer { withExtendedLifetime(t) {} }
        let source = try defaultSessions(context)
        try ownSessions(context)
        _ = try self.link(context)
        try stopped(
            t, context,
            at: moved ? NoFollowWriter.afterFolderMove : NoFollowWriter.beforeFolderMove,
            moving: "sessions"
        ) { try on(context) }
        // Listed, with no link: the account's folder still has its place, or is aside.
        let link = SessionsLink(context: context)
        #expect(try destination(context, "sessions") == nil)
        #expect(try mark(context, in: moved ? Self.aside : "sessions") == "own")
        #expect(link.state("spare") == .broken)
        #expect(Verifier.linkFacts(context: context, label: "spare").verdict == .ok)
        if finish {
            #expect(try on(context) == .on(kept: moved ? nil : Self.aside))
            #expect(try destination(context, "sessions") == real(source))
            #expect(link.state("spare") == .shared)
            #expect(try off(context) == .off)
        } else {
            #expect(try off(context) == (moved ? .off : .offLeavingEntry))
        }
        #expect(try mark(context) == "own" && mark(context, in: Self.aside) == nil)
        #expect(link.state("spare") == .off)
    }

    @Test(arguments: [false, true], [false, true])
    func aStopWhileSharingEndsIsFinishedByOffAndUndoneByOn(moved: Bool, finish: Bool) throws {
        let (t, context) = try setUp()
        defer { withExtendedLifetime(t) {} }
        try defaultSessions(context)
        try ownSessions(context)
        _ = try on(context)
        try stopped(
            t, context,
            at: moved ? NoFollowWriter.afterFolderMove : NoFollowWriter.beforeFolderMove,
            moving: Self.aside
        ) { try off(context) }
        // The link is out and still listed, so no stop leaves a link that no list names.
        let link = SessionsLink(context: context)
        #expect(try destination(context, "sessions") == nil)
        #expect(try mark(context, in: moved ? "sessions" : Self.aside) == "own")
        #expect(link.state("spare") == .broken)
        if finish {
            #expect(try off(context) == (moved ? .offLeavingEntry : .off))
        } else {
            #expect(try on(context) == .on(kept: moved ? Self.aside : nil))
            #expect(link.state("spare") == .shared)
            #expect(try off(context) == .off)
        }
        #expect(try mark(context) == "own" && mark(context, in: Self.aside) == nil)
        #expect(link.state("spare") == .off)
    }

    /// A chat that starts after such a stop makes a `sessions` of its own, so the first folder has
    /// no place to go back to, and it is named.
    @Test(arguments: [false, true])
    func aFolderMadeAfterAStopLeavesTheFirstOneAsideAndNamed(finish: Bool) throws {
        let (t, context) = try setUp()
        defer { withExtendedLifetime(t) {} }
        try defaultSessions(context)
        try ownSessions(context)
        try stopped(t, context, at: NoFollowWriter.afterFolderMove, moving: "sessions") {
            try on(context)
        }
        try ownSessions(context, "new")
        let link = SessionsLink(context: context)
        if finish {
            #expect(try on(context) == .on(kept: Self.aside + "-2"))
            #expect(try link.foldersSetAside("spare") == [Self.aside, Self.aside + "-2"])
        }
        #expect(try off(context) == (finish ? .off : .offLeavingEntry))
        #expect(try mark(context) == "new" && mark(context, in: Self.aside) == "own")
        #expect(try link.foldersSetAside("spare") == [Self.aside])
        #expect(
            Messages.sessionsFoldersKept([Self.aside])
                == "An earlier sessions folder is still kept as `sessions-before-sharing` in the account folder."
        )
        #expect(
            Messages.sessionsFoldersKept(["a", "b"])
                == "Earlier sessions folders are still kept in the account folder: `a`, `b`.")
        #expect(Messages.sessionsFoldersKept([]) == nil)
    }

    @Test func aLinkThatCannotBeMadeLeavesTheFolderWhereItWas() throws {
        let (t, context) = try setUp()
        defer { withExtendedLifetime(t) {} }
        try defaultSessions(context)
        try ownSessions(context)
        let folder = try accountFolder(context)
        let taken = folder.appendingPathComponent("sessions")
        // Something takes the name while the folder is aside, and is gone before it moves back.
        NoFollowWriter.afterFolderMove.set(taken.path) {
            try "x".write(to: taken, atomically: true, encoding: .utf8)
        }
        let back = folder.appendingPathComponent(Self.aside).path
        NoFollowWriter.beforeFolderMove.set(back) { try FileManager.default.removeItem(at: taken) }
        defer {
            NoFollowWriter.afterFolderMove.set(taken.path, nil)
            NoFollowWriter.beforeFolderMove.set(back, nil)
        }
        #expect(
            try refusal(context) { try on(context) }
                == "Could not create the link sessions. Nothing was changed.")
        #expect(try mark(context) == "own")
        #expect(SessionsLink(context: context).state("spare") == .off)
    }

    @Test func aFolderMadeWhileSharingStartsIsNeverMergedOrLost() throws {
        let (t, context) = try setUp()
        defer { withExtendedLifetime(t) {} }
        try defaultSessions(context)
        try ownSessions(context)
        let link = SessionsLink(context: context)
        let taken = try accountFolder(context).appendingPathComponent("sessions")
        NoFollowWriter.afterFolderMove.set(taken.path) {
            try FileManager.default.createDirectory(at: taken, withIntermediateDirectories: false)
            try "new".write(
                to: taken.appendingPathComponent("2.key"), atomically: true, encoding: .utf8)
        }
        do {
            _ = try on(context)
            Issue.record("it went ahead")
        } catch let error as ToolError {
            #expect(
                error.message
                    == "Could not create the link sessions. The earlier sessions folder of 'spare' is kept as `sessions-before-sharing` in the account folder. Run `agent-balancer share-sessions spare on` again to finish."
            )
        }
        NoFollowWriter.afterFolderMove.set(taken.path, nil)
        #expect(link.state("spare") == .broken)
        #expect(try mark(context) == "new" && mark(context, in: Self.aside) == "own")
        #expect(try on(context) == .on(kept: Self.aside + "-2"))
        #expect(try mark(context, in: Self.aside + "-2") == "new")
        #expect(try off(context) == .off)
        #expect(try mark(context) == "new" && mark(context, in: Self.aside) == "own")
    }

    @Test func aFolderThatCannotGoBackIsNamedAndOffFinishesLater() throws {
        let (t, context) = try setUp()
        defer { withExtendedLifetime(t) {} }
        try defaultSessions(context)
        try ownSessions(context)
        _ = try on(context)
        let taken = try accountFolder(context).appendingPathComponent("sessions")
        let key = try accountFolder(context).appendingPathComponent(Self.aside).path
        NoFollowWriter.beforeFolderMove.set(key) {
            try "x".write(to: taken, atomically: true, encoding: .utf8)
        }
        do {
            _ = try off(context)
            Issue.record("it went ahead")
        } catch let error as ToolError {
            #expect(error.message == Messages.sessionsNotPutBack("spare", Self.aside))
        }
        NoFollowWriter.beforeFolderMove.set(key, nil)
        #expect(SessionsLink(context: context).state("spare") == .broken)
        try FileManager.default.removeItem(at: taken)
        #expect(try off(context) == .off)
        #expect(try mark(context) == "own")
    }

    @Test func aFolderNobodyMayWriteInIsLeftAsItWas() throws {
        let (t, context) = try setUp()
        defer { withExtendedLifetime(t) {} }
        try defaultSessions(context)
        try ownSessions(context)
        let folder = try accountFolder(context).path
        chmod(folder, 0o500)
        defer { chmod(folder, 0o700) }
        #expect(
            try refusal(context) { try on(context) }
                == "The `sessions` folder of 'spare' could not be set aside. If the account folder is locked, unlock it, then try again. Nothing was changed."
        )
        chmod(folder, 0o700)
        _ = try on(context)
        chmod(folder, 0o500)
        #expect(
            try refusal(context) { try off(context) } == Messages.sessionsLinkStays("spare"))
        #expect(SessionsLink(context: context).state("spare") == .shared)
    }

    /// `uninstall` says how many folders go back before the person agrees, so the count holds for
    /// whatever is at `sessions` by then.
    @Test(arguments: ["the link", "nothing", "another link", "a folder"], [true, false])
    func uninstallCountsAFolderSetAsideExactlyWhenItGoesBack(place: String, aside: Bool) throws {
        let (t, context) = try setUp()
        defer { withExtendedLifetime(t) {} }
        try defaultSessions(context)
        if aside { try ownSessions(context) }
        #expect(try on(context) == .on(kept: aside ? Self.aside : nil))
        let path = try accountFolder(context).appendingPathComponent("sessions")
        if place != "the link" { try FileManager.default.removeItem(at: path) }
        if place == "another link" {
            try FileManager.default.createSymbolicLink(
                at: path, withDestinationURL: t.home.appendingPathComponent("other"))
        }
        if place == "a folder" { try ownSessions(context, "new") }
        let link = SessionsLink(context: context)
        let count = link.accountsWithAFolderToPutBack()
        #expect(count == (aside && ["the link", "nothing"].contains(place) ? 1 : 0))
        _ = link.turnAllOff()
        #expect(try mark(context) == (count == 1 ? "own" : place == "a folder" ? "new" : nil))
    }

    // MARK: unlink and remove

    @Test func unlinkTakesTheSessionsLinkOutToo() throws {
        let (t, context) = try setUp()
        defer { withExtendedLifetime(t) {} }
        try defaultSessions(context)
        try ownSessions(context)
        _ = try self.link(context)
        _ = try on(context)
        let hooks = HookRecord(context: context)
        let link = SessionsLink(context: context)
        let shown = hooks.linkState(for: "spare")
        let shared = try #require(link.entry(for: "spare"))
        let live = SessionsSnapshot(
            clean: true, live: [LiveSession(id: "0f8fad5b-d9cb", folderLabel: "spare")])
        func unlink(_ sharing: LinkEntry?, _ sessions: SessionsSnapshot = .empty) throws -> (
            removed: Int, kept: Int
        ) {
            try Linker.removeLinks(
                context: context, label: "spare", expecting: shown, sharing: sharing
            ) { sessions }
        }
        let bytes = try recordBytes(context)
        // A list that did not show the sessions link was not the list the person approved.
        #expect(throws: ToolError(HookRecord.changedMeanwhileText("spare"))) {
            _ = try unlink(nil)
        }
        #expect(throws: ToolError.self) { _ = try unlink(shared, live) }
        #expect(try recordBytes(context) == bytes)
        #expect(try destination(context, "CLAUDE.md") != nil && link.isShared("spare"))
        let done = try unlink(shared)
        #expect(done.removed == 3 && done.kept == 0)
        #expect(try mark(context) == "own" && names(context) == ["sessions"])
        #expect(!hooks.isLinked("spare") && link.state("spare") == .off)
    }

    @Test func aRefusedFolderKeepsItsLinkAndOnlyRemoveForgetsIt() throws {
        let (t, context) = try setUp()
        defer { withExtendedLifetime(t) {} }
        try defaultSessions(context)
        try ownSessions(context)
        _ = try on(context)
        let link = SessionsLink(context: context)
        let folder = try accountFolder(context).path
        chmod(folder, 0o755)
        defer { chmod(folder, 0o700) }
        #expect(throws: ToolError.self) { _ = try off(context) }
        #expect(link.entry(for: "spare") != nil)
        #expect(try link.turnOff("spare", leavingRefused: true) { .empty } == .forgotten)
        #expect(link.entry(for: "spare") == nil)
        #expect(try destination(context, "sessions") != nil)
    }

    // MARK: What doctor adds

    @Test func theLineAboutSessionsNoAccountHoldsNamesEachByItsShortId() {
        let live = [
            LiveSession(id: "cccccccc-3", name: "Private name", unplaced: true),
            LiveSession(id: "dddddddd-4", background: true, unplaced: true),
        ]
        #expect(
            Messages.sessionsUnplaced(live)
                == "sessions: the tool cannot tell which account these live sessions run on, so they count for the default folder: chat cccccccc, background session dddddddd"
        )
    }
}

private final class RulesWriteCount: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    func next() -> Int {
        lock.lock()
        defer { lock.unlock() }
        count += 1
        return count
    }
}
