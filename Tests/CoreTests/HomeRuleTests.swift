import Foundation
import Testing

@testable import Core

/// One HOME rule roots the data folder for every command and the menu app, and the render flags
/// share it: an absolute path with no `..` segment.
@Suite struct HomeRuleTests {
    static let homes: [(home: String, usable: Bool)] = [
        ("x", false), ("./x", false), ("../x", false), ("x/..", false), ("..", false),
        ("/a/../b", false), ("/a/..", false), ("/..", false), ("~/x", false),
        ("/a/b", true), ("/a//b/", true), ("/a/.b", true), ("/a/..b", true), ("/a/b..", true),
        ("/a/./b", true), ("/", true),
    ]

    /// The home folder the user database names.
    static var userDatabaseHome: String? {
        guard let entry = getpwuid(getuid()), let dir = entry.pointee.pw_dir else { return nil }
        return String(cString: dir)
    }

    /// Every Swift file under Sources, by its path there.
    static func sources() throws -> [(path: String, text: String)] {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources")
        return try FileManager.default.subpathsOfDirectory(atPath: root.path).sorted()
            .filter { $0.hasSuffix(".swift") }
            .map { ($0, try String(contentsOf: root.appendingPathComponent($0), encoding: .utf8)) }
    }

    @Test(arguments: homes.map(\.home))
    func theContextAndTheRenderFlagsHoldOneRule(home: String) throws {
        let usable = try #require(Self.homes.first { $0.home == home }).usable
        #expect(ToolContext.isUsableHome(home) == usable)
        let context = try? ToolContext.current(environment: ["HOME": home])
        #expect((context != nil) == usable)
        #expect(context?.home.path == (usable ? URL(fileURLWithPath: home).path : nil))
        #expect(((try? RenderOutput.homes(environment: ["HOME": home])) != nil) == usable)
    }

    @Test func aRefusedHomeStopsWithAMessageThatNamesHome() {
        #expect(throws: ToolContext.homeRefusal) {
            try ToolContext.current(environment: ["HOME": "x", "PATH": "/usr/bin"])
        }
        #expect(ToolContext.homeRefusal.message.hasPrefix("HOME must be an absolute path"))
    }

    @Test(arguments: [[:], ["HOME": ""]] as [[String: String]])
    func anUnsetOrEmptyHomeFallsBackToTheUserDatabase(environment: [String: String]) throws {
        let database = try #require(Self.userDatabaseHome)
        let context = try ToolContext.current(environment: environment)
        #expect(context.home.path == database)
        #expect(context.ambient == environment)
    }

    @Test func anEmptyHomeStillStopsTheRenderFlags() {
        #expect(throws: RenderOutput.toolFolderRefusal) {
            try RenderOutput.homes(environment: ["HOME": ""])
        }
    }

    /// The fallback is the home folder the user database names, checked by the same rule, and a
    /// database that names no usable home stops the context.
    @Test func theFallbackIsTheUserDatabaseHomeUnderTheSameRule() throws {
        for environment in [[:], ["HOME": ""]] as [[String: String]] {
            let context = try ToolContext.current(
                environment: environment, userDatabaseHome: { "/Users/pat" })
            #expect(context.home.path == "/Users/pat")
        }
        for database in [nil, "", "x", "./x", "/a/../b"] as [String?] {
            #expect(throws: ToolContext.homeRefusal, "\(database ?? "none")") {
                try ToolContext.current(environment: [:], userDatabaseHome: { database })
            }
        }
        let given = try ToolContext.current(
            environment: ["HOME": "/a/b"], userDatabaseHome: { nil })
        #expect(given.home.path == "/a/b")
        #expect(Env.userDatabaseHome() == Self.userDatabaseHome)
    }

    /// The render flags take the same fallback for a HOME that is not set, and with no home to
    /// protect they stop. A HOME that is set needs no user database.
    @Test func theRenderFlagsFallBackToTheUserDatabaseHomeToo() throws {
        let fallback = try RenderOutput.homes(
            environment: [:], userDatabaseHome: { "/Users/pat" })
        #expect(Set(fallback.map(\.path)) == ["/Users/pat"])
        for database in [nil, "", "x", "/a/../b"] as [String?] {
            #expect(throws: RenderOutput.toolFolderRefusal, "\(database ?? "none")") {
                try RenderOutput.homes(environment: [:], userDatabaseHome: { database })
            }
        }
        let given = try RenderOutput.homes(
            environment: ["HOME": "/a/b"], userDatabaseHome: { nil })
        #expect(given.map(\.path) == ["/a/b"])
    }

    /// The user's name and home come from one lookup, which the context, the scrubber, the render
    /// flags, the capture build and every child environment share.
    @Test func onePlaceReadsTheUserDatabase() throws {
        let record = try #require(Env.userRecord())
        #expect(record.name == NSUserName())
        #expect(record.home == Self.userDatabaseHome)
        let homes = try RenderOutput.homes(environment: ["HOME": "/a/b"])
        #expect(homes.map(\.path) == ["/a/b", record.home])
        let lookups = [
            "getpw", "getlogin", "NSUserName", "NSFullUserName", "NSHomeDirectory", "homeDirectory",
        ]
        let sources = try Self.sources()
        #expect(sources.count > 100)
        for (path, text) in sources {
            let found = lookups.reduce(0) { $0 + text.components(separatedBy: $1).count - 1 }
            #expect(found == (path == "Core/Env/Env.swift" ? 1 : 0), "\(path)")
        }
    }

    /// Foundation's home follows `CFFIXED_USER_HOME`, which can name a folder under the current
    /// one, so neither the context nor the scrubber's own home name asks it.
    @Test func neitherTheContextNorTheScrubberTakesFoundationsHome() throws {
        let sources = try Self.sources()
        for file in ["Core/Env/Env.swift", "Core/Scrub/Scrubber.swift"] {
            let text = try #require(sources.first { $0.path == file }).text
            #expect(!text.contains("NSHomeDirectory"), "\(file)")
            #expect(!text.contains("homeDirectory"), "\(file)")
            // The context's default seam is the user database's own lookup, not another source.
            let reads =
                file == "Core/Env/Env.swift" ? "= Env.userDatabaseHome" : "Env.userDatabaseHome()"
            #expect(text.contains(reads), "\(file)")
        }
    }
}
