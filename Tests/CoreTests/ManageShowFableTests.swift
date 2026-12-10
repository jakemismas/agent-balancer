import Foundation
import Testing

@testable import Core

/// The Show Fable meter setting in the Manage accounts window: it reads the status file's value,
/// changes it by running `config set menu.showFable`, and follows the file after a failure.
extension ManageViewModelTests {
    static func fableStatus(_ value: String?) -> String {
        let settings = value.map { #""settings": { "showFable": \#($0) },"# } ?? ""
        return """
            { "schemaVersion": 1, "generatedAt": "2026-11-09T21:10:00Z", "banner": null,
              \(settings)
              "accounts": [ { "label": "main", "email": "main@example.com", "role": "main",
                "kind": "login", "fullLogin": true, "state": "ok", "weekly": null } ] }
            """
    }

    @Test(arguments: [("true", true), ("false", false), (nil, false), ("\"yes\"", false)])
    @MainActor func theSettingReadsTheStatusFilesValue(value: String?, expected: Bool) throws {
        let fake = try Fake(statusJson: Self.fableStatus(value))
        let model = Self.model(fake)
        #expect(model.showFable == expected)
    }

    @Test(arguments: [true, false])
    @MainActor func changingTheSettingRunsConfigSetAndThenFollowsTheFile(target: Bool) async throws
    {
        let fake = try Fake(statusJson: Self.fableStatus(target ? "false" : "true"))
        let model = Self.model(fake)
        #expect(model.showFable == !target)
        await model.setShowFable(target)
        #expect(fake.calls() == ["config set menu.showFable \(target)"])
        #expect(model.fableError == nil)
        #expect(model.bar?.ok == true)
        // The tool rewrites the status; the window reads it on its next beat, with no restart.
        try fake.status(Self.fableStatus(target ? "true" : "false"))
        model.statusMayHaveChanged()
        model.windowOpened()
        #expect(model.showFable == target)
    }

    @Test(arguments: [true, false])
    @MainActor func aFailureShowsItsFirstLineAndTheToggleStaysAtTheFilesValue(target: Bool)
        async throws
    {
        let fake = try Fake(statusJson: Self.fableStatus(target ? "false" : "true"))
        try fake.failOn("config set menu.showFable \(target)")
        let model = Self.model(fake)
        await model.setShowFable(target)
        #expect(model.fableError == "Could not save that.")
        #expect(model.showFable == !target)
        #expect(model.bar?.ok == false)
        // The next try clears the old error first.
        try FileManager.default.removeItem(at: fake.home.appendingPathComponent("fail-on"))
        await model.setShowFable(target)
        #expect(model.fableError == nil)
    }

    @Test(arguments: [true, false])
    @MainActor func theErrorClearsOnceALaterReadingHoldsTheValueTheFailedChangeAskedFor(
        target: Bool
    ) async throws {
        let fake = try Fake(statusJson: Self.fableStatus(target ? "false" : "true"))
        try fake.failOn("config set menu.showFable \(target)")
        let model = Self.model(fake)
        await model.setShowFable(target)
        #expect(model.fableError != nil)
        // A reading that still holds the old value keeps the message.
        model.reload()
        #expect(model.fableError != nil)
        // The setting changed elsewhere to what the change asked for.
        try fake.status(Self.fableStatus(target ? "true" : "false"))
        model.reload()
        #expect(model.showFable == target)
        #expect(model.fableError == nil)
    }

    @Test @MainActor func aReadingAtTheOtherValueDoesNotClearAnErrorForTheAskedValue() async throws
    {
        let fake = try Fake(statusJson: Self.fableStatus("false"))
        try fake.failOn("config set menu.showFable true")
        let model = Self.model(fake)
        await model.setShowFable(true)
        try fake.status(Self.fableStatus(nil))
        model.reload()
        #expect(model.showFable == false)
        #expect(model.fableError != nil)
    }

    @Test(arguments: [true, false])
    @MainActor func aFailureWhileTheFileAlreadyHoldsTheAskedValueShowsNoError(target: Bool)
        async throws
    {
        let fake = try Fake(statusJson: Self.fableStatus(target ? "true" : "false"))
        try fake.failOn("config set menu.showFable \(target)")
        let model = Self.model(fake)
        await model.setShowFable(target)
        #expect(model.showFable == target)
        #expect(model.fableError == nil)
    }

    @Test @MainActor func aLaterSuccessfulChangeClearsTheError() async throws {
        let fake = try Fake(statusJson: Self.fableStatus("false"))
        try fake.failOn("config set menu.showFable true")
        let model = Self.model(fake)
        await model.setShowFable(true)
        #expect(model.fableError != nil)
        await model.setShowFable(false)
        #expect(model.fableError == nil)
    }

    @Test @MainActor func aRunThatCannotStartStillShowsAnErrorLine() async throws {
        let fake = try Fake(statusJson: Self.fableStatus("false"))
        let model = Self.model(fake, settings: ManageSettings())
        // The same tool fails with a token-shaped line: the line shown is the scrubbed one.
        fake.failNext()
        await model.setShowFable(true)
        let error = try #require(model.fableError)
        #expect(!error.contains("sk-ant-oat01-abcdefghijklmnopqrstuvwxyz0123456789"))
        #expect(model.showFable == false)
    }

    @Test func theCommandIsExactlyTheConfigKeyAndABoolean() {
        #expect(
            ManageCommand.setShowFable(true).arguments() == [
                "config", "set", "menu.showFable", "true",
            ])
        #expect(
            ManageCommand.setShowFable(false).arguments() == [
                "config", "set", "menu.showFable", "false",
            ])
        #expect(
            ManageCommand.setShowFable(true).display()
                == "agent-balancer config set menu.showFable true")
    }

    @Test @MainActor func theSettingIsReadWithNoAccountsToo() throws {
        let text = """
            { "schemaVersion": 1, "generatedAt": "2026-11-09T21:10:00Z", "banner": null,
              "settings": { "showFable": true }, "accounts": [] }
            """
        let fake = try Fake(statusJson: text)
        #expect(Self.model(fake).showFable == true)
    }
}
