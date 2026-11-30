import Foundation
import Testing

@testable import Core

/// `Kind` names the families of kinds the sites test, and the token and login kinds hold their
/// own time limits.
@Suite struct KindFamiliesTests {
    @Test func eachFamilyHasItsMembers() {
        #expect(Kind.all == [Kind.login, Kind.token, Kind.folder])
        #expect(Kind.signInChecked == [Kind.login, Kind.folder])
        #expect(Kind.addable == [Kind.token, Kind.folder])
        #expect(Kind.noFullLogin == [Kind.token])
    }

    @Test func aHandlerExistsExactlyForTheSignInCheckedKinds() {
        #expect(Kind.all.filter { AccountKinds.handler(for: $0) != nil } == Kind.signInChecked)
        for kind in Kind.signInChecked {
            #expect(AccountKinds.handler(for: kind)?.kind == kind)
        }
        #expect(AccountKinds.handler(for: "later") == nil)
    }

    @Test func onlyATokenHasNoFullLogin() {
        #expect(Kind.all.filter { !Kind.hasFullLogin($0) } == [Kind.token])
    }

    @Test func theTokenAndLoginKindsHoldTheirTimeLimits() {
        #expect(TokenKind.lifeDays == 365)
        #expect(TokenKind.expiryWarningDays == 14)
        #expect(LoginKind.expiryWarningDays == 7)
        #expect(Transitions.tokenLifeDays == TokenKind.lifeDays)
    }
}
