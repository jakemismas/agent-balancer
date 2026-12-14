import Foundation
import Testing

@testable import Core

/// The Antigravity setting and account in `config.json`: off by default and absent from the file
/// while off, one confirmed login account at most, and a model group of its own shape.
@Suite struct AntigravityConfigTests {
    static func agy(
        _ label: String = "ag", freePersonal: Bool? = true, kind: String = Kind.login,
        group: String? = nil
    ) -> Account {
        var account = Account(label: label, kind: kind, role: Role.pool)
        account.engine = Engine.antigravity
        account.freePersonal = freePersonal
        account.modelGroup = group
        return account
    }

    static func refusal(_ accounts: [Account]) -> String? {
        do {
            try ConfigValidator.validate(Config(accounts: accounts))
            return nil
        } catch {
            return ToolError.text(of: error)
        }
    }

    @Test func theValidatorHoldsAntigravityToOneConfirmedLoginAccount() {
        #expect(Self.refusal([Self.agy()]) == nil)
        #expect(Self.refusal([Self.agy(group: "Gemini models")]) == nil)
        #expect(
            Self.refusal([Self.agy(), Self.agy("ag2")])
                == "Only one Antigravity account is allowed: it is the vendor's own profile.")
        let unconfirmed =
            "Account 'ag': an Antigravity account needs freePersonal true, which `add` records once you confirm it."
        #expect(Self.refusal([Self.agy(freePersonal: nil)]) == unconfirmed)
        #expect(Self.refusal([Self.agy(freePersonal: false)]) == unconfirmed)
        #expect(
            Self.refusal([Self.agy(kind: Kind.token)])
                == "Account 'ag': an Antigravity account is a login account.")
        #expect(
            Self.refusal([Self.agy(group: "pat@example.com")])
                == "Account 'ag': modelGroup is not a model group name.")
        var claude = Account(label: "main", kind: Kind.login, role: Role.pool)
        claude.freePersonal = true
        let other = "Account 'main': freePersonal and modelGroup are for an Antigravity account."
        #expect(Self.refusal([claude]) == other)
        claude.freePersonal = nil
        claude.modelGroup = "Gemini models"
        #expect(Self.refusal([claude]) == other)
    }

    @Test func whileOffTheActiveRegistryLeavesAntigravityOutOfAccountsAndTasks() {
        let claude = Account(label: "main", kind: Kind.login, role: Role.pool)
        var config = Config(
            accounts: [claude, Self.agy()],
            tasks: ["both": [Engine.claude, Engine.antigravity], "agy": [Engine.antigravity]])
        #expect(config.active.accounts.map(\.label) == ["main"])
        #expect(config.active.tasks == ["both": [Engine.claude], "agy": []])
        #expect(!config.active.hasOtherEngine)
        config.antigravity.enabled = true
        #expect(config.active == config)
    }

    @Test func theFileHoldsTheSettingOnlyWhileOnAndAGroupOnlyWhileNamed() throws {
        let home = try TestHome()
        let store = ConfigStore(context: home.context)
        var config = Config(accounts: [Self.agy(group: "Gemini models")])
        config.antigravity.enabled = true
        try store.save(config)
        func file() throws -> [String: Any] {
            let data = try Data(
                contentsOf: home.context.dataRoot.appendingPathComponent(ConfigStore.fileName))
            return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        }
        #expect((try file()["antigravity"] as? [String: Any])?["enabled"] as? Bool == true)
        let account = try #require((try file()["accounts"] as? [[String: Any]])?.first)
        #expect(account["modelGroup"] as? String == "Gemini models")
        #expect(account["freePersonal"] as? Bool == true)
        #expect(try store.loadRequired() == config)
        // Turned off and the group taken back: both keys leave the file.
        config.antigravity.enabled = false
        config.accounts[0].modelGroup = nil
        try store.save(config)
        #expect(try file()["antigravity"] == nil)
        #expect((try file()["accounts"] as? [[String: Any]])?.first?["modelGroup"] == nil)
        #expect(try store.loadRequired() == config)
    }
}
