import Foundation
import Testing

@testable import Core

@Suite struct MenuShowFableTests {
    func put(_ t: TestHome, _ json: String) throws {
        try NoFollowWriter(root: t.context.dataRoot).put(
            Data(json.utf8), folders: [], name: "config.json")
    }

    func saved(_ t: TestHome) throws -> [String: Any] {
        let data = try Data(contentsOf: t.context.dataRoot.appendingPathComponent("config.json"))
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test func defaultsToFalse() {
        #expect(Config().menu.showFable == false)
        #expect(Config().showFable == false)
        #expect(MenuSettings().showFable == false)
    }

    @Test func aConfigWithoutTheKeyReadsAsFalse() throws {
        let t = try TestHome()
        try put(t, "{\"schemaVersion\":1,\"accounts\":[]}")
        #expect(try ConfigStore(context: t.context).loadRequired().showFable == false)
        try put(t, "{\"schemaVersion\":1,\"accounts\":[],\"menu\":{}}")
        #expect(try ConfigStore(context: t.context).loadRequired().showFable == false)
    }

    @Test(arguments: [true, false])
    func theValueRoundTripsThroughASave(value: Bool) throws {
        let t = try TestHome()
        let store = ConfigStore(context: t.context)
        var c = Config()
        c.menu.showFable = value
        try store.save(c)
        #expect(try store.loadRequired().showFable == value)
        let menu = try #require(try saved(t)["menu"] as? [String: Any])
        #expect(menu["showFable"] as? Bool == value)
    }

    @Test func theValueSurvivesRepeatedSavesInEitherOrder() throws {
        let t = try TestHome()
        let store = ConfigStore(context: t.context)
        for value in [true, true, false, true, false, false] {
            var c = try store.load() ?? Config()
            c.menu.showFable = value
            try store.save(c, backup: true)
            #expect(try store.loadRequired().showFable == value)
        }
    }

    @Test(arguments: [
        "\"true\"", "\"false\"", "\"yes\"", "1", "0", "2", "1.5", "null_", "[]", "{}", "[true]",
        "\"\"",
    ])
    func aFileWithAnythingButABooleanIsRefused(raw: String) throws {
        let t = try TestHome()
        try put(
            t, "{\"schemaVersion\":1,\"accounts\":[],\"menu\":{\"showFable\":\(raw)}}")
        #expect(throws: ToolError.self) { try ConfigStore(context: t.context).load() }
    }

    @Test func aMenuThatIsNotAnObjectIsRefused() throws {
        let t = try TestHome()
        for raw in ["true", "\"x\"", "3", "[]"] {
            try put(t, "{\"schemaVersion\":1,\"accounts\":[],\"menu\":\(raw)}")
            #expect(throws: ToolError.self, "\(raw)") {
                try ConfigStore(context: t.context).load()
            }
        }
    }

    @Test func aSaveKeepsEveryOtherKeyAndUnknownKeys() throws {
        let t = try TestHome()
        try put(
            t,
            """
            {"schemaVersion":1,"sharedSource":"~/.claude","accounts":[],"futureTop":{"a":1},
            "refresh":{"backgroundMinutes":15},"menu":{"showFable":false,"futureMenu":"x"}}
            """)
        let store = ConfigStore(context: t.context)
        var c = try store.loadRequired()
        c.menu.showFable = true
        try store.save(c)
        let out = try saved(t)
        #expect((out["futureTop"] as? [String: Any])?["a"] as? Int == 1)
        #expect((out["refresh"] as? [String: Any])?["backgroundMinutes"] as? Int == 15)
        #expect(out["sharedSource"] as? String == "~/.claude")
        let menu = try #require(out["menu"] as? [String: Any])
        #expect(menu["showFable"] as? Bool == true)
        #expect(menu["futureMenu"] as? String == "x")
    }

    @Test func changingAnotherKeyLeavesTheSettingAlone() throws {
        let t = try TestHome()
        let store = ConfigStore(context: t.context)
        var c = Config()
        c.menu.showFable = true
        try store.save(c)
        var again = try store.loadRequired()
        again.refresh.backgroundMinutes = 30
        try store.save(again)
        #expect(try store.loadRequired().showFable == true)
    }

    @Test func theOtherKeysAreByteForByteTheSameWithTheSettingOnOrOff() throws {
        let t = try TestHome()
        let store = ConfigStore(context: t.context)
        try store.save(Config())
        func withoutMenu() throws -> Data {
            var o = try saved(t)
            o.removeValue(forKey: "menu")
            return try JSONSerialization.data(
                withJSONObject: o, options: [.prettyPrinted, .sortedKeys])
        }
        let before = try withoutMenu()
        var c = try store.loadRequired()
        c.menu.showFable = true
        try store.save(c)
        #expect(try withoutMenu() == before)
    }
}
