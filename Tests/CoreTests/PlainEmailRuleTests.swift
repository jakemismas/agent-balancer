import Foundation
import Testing

@testable import Core

/// The plain-email rule `login --browser` applies before it passes an email to claude: the whole
/// text must be one address, so nothing after it rides along.
@Suite struct PlainEmailRuleTests {
    @Test func anAddressFollowedByASpaceOrANewlineAndMoreTextIsNotPlain() {
        #expect(ConfigValidator.isPlainEmail("lab@example.com"))
        for tail in [" more", " --x", "\nmore", "\n--x", "\r\nmore", "\tmore"] {
            #expect(
                !ConfigValidator.isPlainEmail("lab@example.com" + tail), "\(tail.debugDescription)")
        }
        // A newline alone at the end is no address either.
        #expect(!ConfigValidator.isPlainEmail("lab@example.com\n"))
    }

    @Test func anApostropheBeforeTheAtSignIsPlainAndAnyOtherQuoteIsNot() {
        #expect(ConfigValidator.isPlainEmail("pat.o'brien@example.com"))
        for odd in [
            "'pat@example.com", "pat@exa'mple.com", "pat\"x@example.com", "pat`x@example.com",
        ] {
            #expect(!ConfigValidator.isPlainEmail(odd), "\(odd)")
        }
    }

    @Test func theAddCommandQuotesAnAddressForAShellAndKeepsItWholeAsAnArgument() {
        let command = ManageCommand.add(
            label: "work", email: "pat.o'brien@example.com", kind: "token", end: .never)
        #expect(command.arguments() == ["add", "work", "--email", "pat.o'brien@example.com"])
        #expect(
            command.display()
                == "agent-balancer add work --email 'pat.o'\\''brien@example.com'")
        let plain = ManageCommand.add(
            label: "work", email: "pat@example.com", kind: "token", end: .never)
        #expect(plain.display() == "agent-balancer add work --email pat@example.com")
    }
}
