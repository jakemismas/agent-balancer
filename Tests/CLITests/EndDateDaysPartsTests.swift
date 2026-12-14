import Testing

@testable import AgentBalancerBar
@testable import Core

/// The end date field reads a day through the same parser as the rest of the app.
@Suite struct EndDateDaysPartsTests {
    @Test func theFieldAndTheSharedParserAgree() {
        for text in CalendarDayTexts.good + CalendarDayTexts.bad {
            let field = EndDateDays.parts(text)
            let shared = CalendarDay.parts(text)
            #expect(
                field?.year == shared?.year && field?.month == shared?.month
                    && field?.day == shared?.day, "\(text)")
        }
        #expect(EndDateDays.parts("2026-02-30") == nil)
    }
}

enum CalendarDayTexts {
    static let good = ["2026-11-16", "2028-02-29", "2026-12-31"]
    static let bad = ["2026-02-30", "2026-13-45", "2026-1-5", "+026-11-16", "2026-11-16 ", ""]
}
