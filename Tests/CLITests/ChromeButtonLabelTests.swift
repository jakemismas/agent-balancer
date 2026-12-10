import Testing

@testable import AgentBalancerBar

/// Every look of the app's push button hands VoiceOver its spoken label, or its title when it
/// has none, so a Copy or Show steps button never reads as the bare word on it. A hosted test
/// cannot read SwiftUI's accessibility tree, so this pins the wiring in the source the way the
/// meter bar's label and the status marks' labels are pinned.
@Suite struct ChromeButtonLabelTests {
    /// The modifier lines chained onto each `Button(` in `text`, after the button's own
    /// parentheses and trailing closure close.
    static func buttonChains(_ text: String) -> [String] {
        let lines = text.components(separatedBy: "\n")
        var chains: [String] = []
        var index = 0
        while index < lines.count {
            guard lines[index].trimmingCharacters(in: .whitespaces).hasPrefix("Button(") else {
                index += 1
                continue
            }
            var depth = 0
            var end = index
            for (offset, line) in lines[index...].enumerated() {
                for character in line {
                    if character == "(" || character == "{" { depth += 1 }
                    if character == ")" || character == "}" { depth -= 1 }
                }
                end = index + offset
                if depth <= 0 { break }
            }
            var chain: [String] = []
            var next = end + 1
            while next < lines.count,
                lines[next].trimmingCharacters(in: .whitespaces).hasPrefix(".")
            {
                chain.append(lines[next])
                next += 1
            }
            chains.append(chain.joined(separator: "\n"))
            index = end + 1
        }
        return chains
    }

    @Test func eachLookOfTheButtonSpeaksItsLabelOrItsTitle() throws {
        let controls = try AppSurfaceTests.source("Manage/ManageControls.swift")
        let button = try #require(
            AppSurfaceTests.block(after: "struct ChromeButton: View", in: controls))
        let body = try #require(AppSurfaceTests.block(after: "var body: some View", in: button))
        let chains = Self.buttonChains(body)
        // The primary button, the outlined one and the system's bordered one.
        #expect(chains.count == 3)
        for (index, chain) in chains.enumerated() {
            #expect(
                chain.contains(".accessibilityLabel(accessibility ?? title)"),
                "button \(index + 1) does not speak its label: \(chain)")
        }
        // No look speaks anything else.
        #expect(button.components(separatedBy: ".accessibilityLabel(").count - 1 == 3)
        // The words on screen stay the title; only VoiceOver hears the longer label.
        #expect(button.contains("private var label: some View { Text(title)"))
        #expect(button.contains("    var accessibility: String?\n"))
    }
}
