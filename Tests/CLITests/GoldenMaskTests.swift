import Foundation
import Testing

@Suite struct GoldenMaskTests {
    let home = URL(fileURLWithPath: "/tmp/golden-mask-home")

    func masked(_ text: String) -> String { Golden.mask(text, home: home) }

    @Test func readingsAgeMasksToTheSameTextWhateverTheNumber() {
        let zero = masked(#"      "readingsAge" : 0,"#)
        #expect(zero == masked(#"      "readingsAge" : 7,"#))
        #expect(zero == masked(#"      "readingsAge" : 240,"#))
        #expect(zero.contains("<age>"))
    }

    @Test func daysLeftMasksWholeAndFractionalCounts() {
        let whole = masked(#""daysLeft" : 2"#)
        #expect(whole == masked(#""daysLeft" : 5"#))
        #expect(whole == masked(#""daysLeft" : 2.75"#))
        #expect(whole.contains("<days>"))
    }

    @Test func aNullAgeStaysNullBecauseItMeansNoReading() {
        #expect(masked(#""readingsAge" : null"#) == #""readingsAge" : null"#)
        #expect(masked(#""readingsAge" : null"#) != masked(#""readingsAge" : 0"#))
    }

    @Test func aChangedKeyNextToAnAgeStillDiffers() {
        let before = masked(#""readingsAge" : 0,"#)
        #expect(before != masked(#""readingsAges" : 0,"#))
        #expect(before != masked(#""readingAge" : 0,"#))
        #expect(masked(#""daysLeft" : 2"#) != masked(#""daysleft" : 2"#))
    }

    @Test func aChangedWordNextToAnAgeStillDiffers() {
        let a = masked("main: ok \"readingsAge\" : 3 launch prefix: x")
        let b = masked("main: ok \"readingsAge\" : 9 launch prefixes: x")
        #expect(a != b)
    }
}
