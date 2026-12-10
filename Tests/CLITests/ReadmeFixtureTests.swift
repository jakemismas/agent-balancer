import Foundation
import Testing

/// The made-up homes scripts/readme-fixture.sh makes for the README pictures give each Next launch
/// shape the pictures show, as the tool itself reads them through the fixture's fake claude.
/// ReadmeStatusExampleTests holds the README's status example to the hero fixture.
@Suite struct ReadmeFixtureTests {
    /// The status document of a fresh fixture after a refresh, and what `status --cached` prints.
    static func refreshed(_ fixture: String) throws -> (document: [String: Any], printed: String) {
        let fm = FileManager.default
        let cli = try #require(Support.builtBinary())
        let place = try Support.makeTempDir()
        defer { try? fm.removeItem(at: place) }
        let home = place.appendingPathComponent("home").path
        let made = try Support.run(
            Support.root.appendingPathComponent("scripts/readme-fixture.sh"), [home, fixture],
            env: ["PATH": "/usr/bin:/bin"])
        try #require(
            made.status == 0, "\(String(decoding: made.stderr, as: UTF8.self).suffix(300))")
        let env = ["HOME": home, "PATH": home + "/.local/bin:/usr/bin:/bin", "TMPDIR": place.path]
        _ = try Support.run(cli, ["refresh"], env: env)
        let printed = try Support.run(cli, ["status", "--cached"], env: env)
        let data = try #require(fm.contents(atPath: home + "/.agent-balancer/state/status.json"))
        let document = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        return (document, String(decoding: printed.stdout, as: UTF8.self))
    }

    /// The labels the status document names next for all models and for Fable.
    static func next(_ fixture: String) throws -> (all: String?, fable: String?) {
        let next = try #require(try refreshed(fixture).document["next"] as? [String: Any])
        func label(_ key: String) -> String? {
            (next[key] as? [String: Any])?["label"] as? String
        }
        return (label("all"), label("fable"))
    }

    @Test func eachFixtureGivesItsNextLaunchShape() throws {
        let split = try Self.next("hero")
        #expect(split.all == "personal" && split.fable == "lab")
        let both = try Self.next("next-both")
        #expect(both.all == "personal" && both.fable == "personal")
        let one = try Self.next("next-one")
        #expect(one.all == "personal" && one.fable == nil)
    }
}
