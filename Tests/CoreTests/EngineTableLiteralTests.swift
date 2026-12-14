import Foundation
import Testing

@testable import Core

/// The typed literals and the launcher's names are constants of the engine table.
@Suite struct EngineTableLiteralTests {
    @Test func everyTableEntryHasEmptyOrConstantLiteralsAndNoneComesFromElsewhere() {
        for spec in EngineTable.specs {
            #expect(spec.launchPrefix.isEmpty, "\(spec.engine)")
            #expect(spec.launchArgs.isEmpty, "\(spec.engine)")
        }
    }

    @Test func theProtectedNamesAreTheSevenOfTheSacredConstraint() {
        #expect(
            Set(EnginePick.protectedNames) == [
                "CLAUDE_CONFIG_DIR", "CODEX_HOME", "OPENAI_API_KEY", "CODEX_API_KEY",
                "GEMINI_API_KEY", "GOOGLE_API_KEY", "XAI_API_KEY",
            ])
        #expect(EnginePick.protectedNames.count == 7)
    }

    @Test func aLauncherNeverRemovesTheHomeVariableItsRecipeSets() {
        let names = EnginePick.unsetNames(
            spec: EngineTable.codex, environment: ["CODEX_HOME": "/x"])
        #expect(!names.contains("CODEX_HOME"))
        #expect(names == ["CLAUDE_CONFIG_DIR", "OPENAI_API_KEY", "CODEX_API_KEY"])
        #expect(EnginePick.unsetNames(spec: EngineTable.codex, environment: [:]).count == 4)
    }
}
