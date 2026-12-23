import Foundation
import Testing

@testable import Core

/// The words of the refusals of `run` that depend on its arguments alone.
extension PersonCommandsTests {
    func refusal(_ arguments: [String]) -> String? {
        do {
            try PickService.checkRunArguments(arguments)
            return nil
        } catch {
            return (error as? ToolError)?.message
        }
    }

    @Test func aChatNamedLikeACommandIsRefusedWithTheWayToWriteItAndNoLooserCheck() {
        for arguments in [
            ["--resume", "login"], ["-n", "import"], ["--verbose", "login"], ["login"],
        ] {
            let text = refusal(arguments)
            #expect(text?.contains("is a claude command") == true, "\(arguments)")
            #expect(text?.contains("`--resume=") == true, "\(arguments)")
        }
        #expect(refusal(["--resume", "login"])?.contains("`--resume=login`") == true)
        #expect(refusal(["--resume=login"]) == nil)
        #expect(refusal(["--name=import", "hello"]) == nil)
    }

    @Test func remoteControlIsStillRefusedAndTheReasonIsTheTrueOne() {
        for option in ["--remote-control", "--remote-control=phone", "--rc", "--rc=phone"] {
            let text = refusal([option])
            #expect(text != nil, "\(option)")
            #expect(text?.contains("Remote Control") == true, "\(option)")
            #expect(text?.contains("keeps the account's hooks on") == false, "\(option)")
            #expect(text?.contains("/remote-control") == false, "\(option)")
        }
        for option in ["--cloud", "--remote", "--teleport", "--bare", "--setting-sources=user"] {
            #expect(
                refusal([option])?.contains("keeps the account's hooks on") == true, "\(option)")
        }
        #expect(refusal(["--remote-control-session-name-prefix=x"]) == nil)
    }

    @Test func aCodexFolderAccountIsSentToThePrintedLineAndALoginAccountKeepsItsText() throws {
        var folder = Account(label: "cf", kind: Kind.folder, role: Role.pool)
        folder.engine = Engine.codex
        var login = Account(label: "cx", kind: Kind.login, role: Role.pool)
        login.engine = Engine.codex
        let (t, service) = try setUp([folder, login])
        defer { withExtendedLifetime(t) {} }
        func message(_ label: String) -> String {
            do {
                _ = try service.prepareRun(label: label, arguments: ["--model", "x"])
                return ""
            } catch { return (error as? ToolError)?.message ?? "" }
        }
        #expect(message("cf").contains("`agent-balancer run --print-command cf`"))
        #expect(!message("cf").contains("Start `codex` yourself"))
        #expect(
            message("cx")
                == "run starts Codex with no arguments. Start `codex` yourself to pass any.")
    }
}
