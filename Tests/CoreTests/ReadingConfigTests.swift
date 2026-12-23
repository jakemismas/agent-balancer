import Foundation
import Testing

@testable import Core

@Suite struct ReadingConfigTests {
    @Test func missingSectionsDecodeToTheDefaults() throws {
        let config = try JSONDecoder().decode(Config.self, from: Data("{\"schemaVersion\":1}".utf8))
        #expect(config.fable == FableSettings())
        #expect(config.fable.capPercentOfWeekly == 50)
        #expect(config.fable.probe == true)
        #expect(config.fable.probeBudgetUsd == 0.50)
        #expect(config.fable.probeTimeoutSeconds == 20)
        #expect(config.fable.minRoomPercentOfCap == 10)
        #expect(config.fable.recheckAfterWeeklyRisePercent == 5)
        #expect(config.picker.maxReadingAgeMinutes == 15)
    }

    @Test func aPartialSectionKeepsTheOtherDefaults() throws {
        let text = "{\"schemaVersion\":1,\"fable\":{\"probe\":false},\"picker\":{}}"
        let config = try JSONDecoder().decode(Config.self, from: Data(text.utf8))
        #expect(config.fable.probe == false)
        #expect(config.fable.probeTimeoutSeconds == 20)
        #expect(config.picker.maxReadingAgeMinutes == 15)
    }

    @Test func aPartialProbeAndRefreshSectionKeepTheOtherDefaults() throws {
        let text = "{\"schemaVersion\":1,\"probe\":{\"timeoutSeconds\":90},\"refresh\":{}}"
        let config = try JSONDecoder().decode(Config.self, from: Data(text.utf8))
        #expect(config.probe == ProbeSettings(timeoutSeconds: 90))
        #expect(config.refresh == RefreshSettings())
    }

    @Test func aReserveWithoutAMarginTakesTheStandardMargin() throws {
        let text = "{\"points\":[{\"daysLeft\":5,\"maxUsedPercent\":50}]}"
        let reserve = try JSONDecoder().decode(Reserve.self, from: Data(text.utf8))
        #expect(reserve.marginPercent == Reserve.standard.marginPercent)
        #expect(reserve.points == [ReservePoint(daysLeft: 5, maxUsedPercent: 50)])
    }

    @Test func anAccountsFableBlockStaysStrict() throws {
        let t = try TestHome()
        let json =
            #"{"schemaVersion":1,"accounts":[{"label":"main","kind":"login","role":"main","accountKey":"k1","fable":{}}]}"#
        try NoFollowWriter(root: t.context.dataRoot).put(
            Data(json.utf8), folders: [], name: ConfigStore.fileName)
        #expect(throws: ToolError.self) { try ConfigStore(context: t.context).load() }
    }

    @Test func theConfigExampleOfTheArchitectureDocLoads() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let doc = try String(
            contentsOf: root.appendingPathComponent("docs/ARCHITECTURE.md"), encoding: .utf8)
        let heading = try #require(doc.range(of: "\n### 7.1 Config\n"))
        let rest = doc[heading.upperBound...]
        let open = try #require(rest.range(of: "```json\n"))
        let close = try #require(rest.range(of: "\n```", range: open.upperBound..<rest.endIndex))
        let example = String(rest[open.upperBound..<close.lowerBound])
        let t = try TestHome()
        try NoFollowWriter(root: t.context.dataRoot).put(
            Data(example.utf8), folders: [], name: ConfigStore.fileName)
        let config = try #require(try ConfigStore(context: t.context).load())
        #expect(config.accounts.map(\.label) == ["main", "pool-a", "pool-b"])
    }

    @Test func newKeysSurviveASaveAndUnknownOnesAreKept() throws {
        let t = try TestHome()
        let store = ConfigStore(context: t.context)
        var config = Config()
        config.fable.probeBudgetUsd = 0.75
        config.picker.maxReadingAgeMinutes = 30
        try store.save(config)
        let url = t.context.dataRoot.appendingPathComponent("config.json")
        var object = try #require(
            JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        var fable = try #require(object["fable"] as? [String: Any])
        #expect(fable["probeBudgetUsd"] as? Double == 0.75)
        let picker = try #require(object["picker"] as? [String: Any])
        #expect(picker["maxReadingAgeMinutes"] as? Int == 30)
        fable["futureKey"] = 1
        object["fable"] = fable
        try JSONSerialization.data(withJSONObject: object).write(to: url)
        let loaded = try #require(try store.load())
        try store.save(loaded)
        let again = try #require(
            JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        #expect((again["fable"] as? [String: Any])?["futureKey"] as? Int == 1)
        #expect(try store.load()?.fable.probeBudgetUsd == 0.75)
    }

    @Test func theValidatorRefusesOutOfRangeValues() {
        func message(_ edit: (inout Config) -> Void) -> String? {
            var c = Config()
            edit(&c)
            do {
                try ConfigValidator.validate(c)
                return nil
            } catch let e as ToolError { return e.message } catch { return "other" }
        }
        #expect(message { $0.fable.capPercentOfWeekly = 0 }?.contains("capPercentOfWeekly") == true)
        #expect(message { $0.fable.probeBudgetUsd = 0 }?.contains("probeBudgetUsd") == true)
        #expect(
            message { $0.fable.probeTimeoutSeconds = 0 }?.contains("probeTimeoutSeconds") == true)
        #expect(
            message { $0.fable.minRoomPercentOfCap = 101 }?.contains("minRoomPercentOfCap") == true)
        #expect(
            message { $0.fable.recheckAfterWeeklyRisePercent = -1 }?
                .contains("recheckAfterWeeklyRisePercent") == true)
        #expect(
            message { $0.picker.maxReadingAgeMinutes = 0 }?.contains("maxReadingAgeMinutes") == true
        )
        #expect(message { _ in } == nil)
    }
}
