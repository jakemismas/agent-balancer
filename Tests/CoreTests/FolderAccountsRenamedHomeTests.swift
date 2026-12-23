import Foundation
import Testing

@testable import Core

/// A home folder that has another name after a move to a new Mac: the links that were made before
/// still belong to the tool, and each command that acts on a list reaches them.
extension FolderAccountsTests {
    /// Moves the home folder to another name and returns the context for the new place.
    func renamed(_ t: TestHome) throws -> (context: ToolContext, home: URL) {
        let place = t.home.deletingLastPathComponent()
            .appendingPathComponent("ab-moved-\(UUID().uuidString)")
        try FileManager.default.moveItem(at: t.home, to: place)
        return (ToolContext(home: place, ambient: [:]), place)
    }

    @Test func repairReplacesTheLinksOfAnOldHomeName() throws {
        let (t, context) = try setUp()
        _ = try link(context)
        let (moved, place) = try renamed(t)
        defer { try? FileManager.default.removeItem(at: place) }
        let hooks = HookRecord(context: moved)
        _ = try hooks.readSettings()
        let config = try ConfigStore(context: moved).loadRequired()
        let plain = try Linker.plan(context: moved, config: config, label: "spare", repair: false)
        #expect(plain.conflicts.allSatisfy { $0.contains("older target") }, "\(plain.conflicts)")
        let plan = try Linker.plan(context: moved, config: config, label: "spare", repair: true)
        #expect(plan.conflicts.isEmpty, "\(plan.conflicts)")
        let applied = try Linker.apply(context: moved, plan: plan)
        #expect(applied.replaced == 2)
        try hooks.record(try hooks.readSettings())
        #expect(Verifier.linkFacts(context: moved, label: "spare").verdict == .ok)
        let target = real(place.appendingPathComponent(".claude/CLAUDE.md"))
        #expect(try destination(moved, "CLAUDE.md") == target)
    }

    @Test func unlinkAndRemoveReachTheLinksOfAnOldHomeName() throws {
        let (t, context) = try setUp()
        _ = try link(context)
        let (moved, place) = try renamed(t)
        defer { try? FileManager.default.removeItem(at: place) }
        let state = HookRecord(context: moved).linkState(for: "spare")
        #expect(state.entries.count == 2)
        let result = try Linker.removeLinks(context: moved, label: "spare", expecting: state)
        #expect(result.removed == 2 && result.kept == 0)
        #expect(try destination(moved, "settings.json") == nil)
        #expect(!HookRecord(context: moved).isLinked("spare"))
    }

    @Test func uninstallsListReachesTheLinksOfAnOldHomeName() throws {
        let (t, context) = try setUp()
        _ = try link(context)
        let (moved, place) = try renamed(t)
        defer { try? FileManager.default.removeItem(at: place) }
        let result = HookRecord(context: moved).removeListedLinks()
        #expect(result.removed == 2 && result.kept == 0)
        #expect(try destination(moved, "CLAUDE.md") == nil)
    }

    @Test func shareSessionsOffReachesTheSessionsLinkOfAnOldHomeName() throws {
        let (t, context) = try setUp()
        _ = try link(context)
        try shareSessions(context)
        let (moved, place) = try renamed(t)
        defer { try? FileManager.default.removeItem(at: place) }
        let sessions = SessionsLink(context: moved)
        #expect(sessions.entry(for: "spare") != nil)
        let change = try sessions.turnOff("spare")
        #expect(change != .unlisted && change != .unchanged, "\(change)")
        #expect(try destination(moved, "sessions") == nil)
    }

    @Test func aPathOfAnotherShapeIsStillNeverNamed() throws {
        let (t, context) = try setUp()
        _ = try link(context)
        let hooks = HookRecord(context: context)
        let root = context.dataRoot.lastPathComponent
        for path in [
            "/elsewhere/\(root)/accounts/spare/claude/CLAUDE.md",
            "/elsewhere/other/accounts/spare/.claude/CLAUDE.md",
            "/elsewhere/\(root)/accounts/../spare/.claude/CLAUDE.md",
            "/elsewhere/\(root)/accounts/bad label/.claude/CLAUDE.md",
            "\(root)/accounts/spare/.claude/CLAUDE.md",
        ] {
            #expect(
                hooks.location(of: LinkEntry(path: path, target: "/x")) == nil, "\(path)")
        }
        withExtendedLifetime(t) {}
    }

    /// A link or file of the person's own in another folder with the same last five parts, and a
    /// link of the person's own in the account folder that points elsewhere, stay in place.
    @Test func linksAndFilesOfThePersonInAnotherFolderAreNeverTakenAway() throws {
        let (t, context) = try setUp()
        _ = try link(context)
        let root = context.dataRoot.lastPathComponent
        let other = t.home.deletingLastPathComponent()
            .appendingPathComponent("ab-other-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: other) }
        let theirs = other.appendingPathComponent("\(root)/accounts/spare/.claude")
        try FileManager.default.createDirectory(at: theirs, withIntermediateDirectories: true)
        let state = HookRecord(context: context).linkState(for: "spare")
        let target = try #require(state.entries.first { $0.path.hasSuffix("/CLAUDE.md") }).target
        let theirLink = theirs.appendingPathComponent("CLAUDE.md")
        try FileManager.default.createSymbolicLink(
            atPath: theirLink.path, withDestinationPath: target)
        let theirFile = theirs.appendingPathComponent("settings.json")
        try "mine".write(to: theirFile, atomically: true, encoding: .utf8)
        // The person's own link in the account folder points somewhere the record does not name.
        let account = try accountFolder(context)
        let own = account.appendingPathComponent("settings.json")
        try FileManager.default.removeItem(at: own)
        try FileManager.default.createSymbolicLink(
            atPath: own.path, withDestinationPath: theirFile.path)

        let result = HookRecord(context: context).removeListedLinks()
        #expect(result.removed == 1 && result.kept == 1, "\(result)")
        #expect(try destination(context, "settings.json") == theirFile.path)
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: theirLink.path) == target)
        #expect(try String(contentsOf: theirFile, encoding: .utf8) == "mine")
    }
}
