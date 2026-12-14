import Foundation
import Testing

/// llms.txt follows the llms.txt format: an H1 with the name, a blockquote summary, optional
/// plain blocks, then H2 sections of `- [name](link): notes` lists. It names only commands and
/// flags the tool's help lists, and every link is a file of this repository.
@Suite struct LlmsTxtTests {
    static func file() throws -> String { try ReadmeTests.read("llms.txt") }

    /// The H2 sections in order, each with its lines.
    static func sections(_ text: String) -> [(title: String, lines: [String])] {
        var found: [(title: String, lines: [String])] = []
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("## ") {
                found.append((String(line.dropFirst(3)), []))
            } else if !found.isEmpty {
                found[found.count - 1].lines.append(String(line))
            }
        }
        return found
    }

    @Test func theTopHasTheNameThenTheSummary() throws {
        let lines = try Self.file().split(separator: "\n", omittingEmptySubsequences: false)
        #expect(lines.first == "# agent-balancer")
        #expect(lines.filter { $0.hasPrefix("# ") }.count == 1)
        #expect(lines.dropFirst().first == "")
        let quote = try #require(lines.dropFirst(2).first)
        #expect(quote.hasPrefix("> ") && quote.count > 80)
        for needle in [
            "more than one Claude Code account", "five-hour and weekly", "menu bar app",
            "command line tool", "skill", "picks the account",
        ] {
            #expect(quote.contains(needle), "\(needle)")
        }
    }

    @Test func eachSectionIsAListOfLinksAndTheOptionalOneComesLast() throws {
        let sections = Self.sections(try Self.file())
        #expect(sections.map(\.title) == ["Docs", "Optional"])
        for section in sections {
            let items = section.lines.filter { !$0.isEmpty }
            #expect(items.count >= 4, "\(section.title)")
            for item in items {
                #expect(
                    item.wholeMatch(of: /- \[[^\]]+\]\([^)\s]+\)(: .+)?/) != nil,
                    "\(item)")
            }
        }
    }

    /// Every link is a relative path that names a file of the repository, and no link is a web
    /// address, so a copy at another address stays right.
    @Test func everyLinkNamesAFileOfTheRepository() throws {
        let text = try Self.file()
        let links = text.matches(of: /\]\(([^)\s]+)\)/).map { String($0.output.1) }
        #expect(links.count >= 9)
        for link in links {
            #expect(!link.contains("://") && !link.hasPrefix("/"), "\(link)")
            let path = link.split(separator: "#").first.map(String.init) ?? link
            #expect(
                FileManager.default.fileExists(
                    atPath: Support.root.appendingPathComponent(path).path),
                "\(link)")
        }
        let sections = Self.sections(text)
        let main = try #require(sections.first).lines.joined(separator: "\n")
        for link in ["README.md", "docs/GUIDE.md", "docs/CONTRACT.md", "docs/ORCHESTRATORS.md"] {
            #expect(main.contains("](\(link))"), "\(link)")
        }
        let optional = try #require(sections.last).lines.joined(separator: "\n")
        for link in [
            "docs/ARCHITECTURE.md", "CHANGELOG.md", "SECURITY.md", "CONTRIBUTING.md",
            "docs/RELEASING.md",
        ] {
            #expect(optional.contains("](\(link))"), "\(link)")
        }
    }

    /// Each `agent-balancer <subcommand> <flags>` span is a command the help lists.
    @Test func everyCommandAndFlagIsInTheToolsHelp() throws {
        let text = try Self.file()
        let subcommands = try OrchestratorsDocTests.subcommands()
        var spans = 0
        for match in text.matches(of: /`agent-balancer ([a-z-]+)([^`]*)`/) {
            let sub = String(match.output.1)
            #expect(subcommands.contains(sub), "\(sub)")
            let help = try OrchestratorsDocTests.help([sub])
            for flag in match.output.2.split(separator: " ") where flag.hasPrefix("--") {
                #expect(OrchestratorsDocTests.lists(help, String(flag)), "\(sub) \(flag)")
            }
            spans += 1
        }
        #expect(spans >= 8)
        for name in ["pick", "status", "run", "events"] {
            #expect(text.contains("`agent-balancer \(name)"), "\(name)")
        }
    }

    /// The exit codes it states are the contract's, and it says plainly that run does not pick.
    @Test func itStatesTheExitCodesAndWhatRunDoes() throws {
        let text = try Self.file()
        let contract = try ReadmeTests.read("docs/CONTRACT.md")
        for row in ["| 0 | A recipe", "| 2 | Nothing fits |", "| 1 | No pick:"] {
            #expect(contract.contains(row), "\(row)")
        }
        #expect(
            text.contains(
                "The exit code is 0 for a recipe, 2 when nothing fits and 1 for an error."))
        #expect(text.contains("One pick is for one launch."))
        #expect(text.contains("It does not pick."))
    }

    /// The module map link names a heading that exists, every path the map names exists, and the
    /// contributing guide has its section on working in the code.
    @Test func theModuleMapAndTheContributingSectionExist() throws {
        let text = try Self.file()
        #expect(text.contains("](docs/ARCHITECTURE.md#module-map)"))
        let doc = try ReadmeTests.read("docs/ARCHITECTURE.md")
        let start = try #require(doc.range(of: "\n## Module map\n"))
        let end = try #require(doc.range(of: "\n## ", range: start.upperBound..<doc.endIndex))
        let map = String(doc[start.upperBound..<end.lowerBound])
        let paths = map.matches(of: /`((?:Sources|scripts)\/[A-Za-z0-9._\/-]+)`/).map {
            String($0.output.1)
        }
        #expect(paths.count >= 20)
        let core = Support.root.appendingPathComponent("Sources/Core")
        let folders = try FileManager.default.contentsOfDirectory(
            at: core, includingPropertiesForKeys: [.isDirectoryKey]
        ).filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
        #expect(folders.count >= 18)
        for folder in folders {
            #expect(
                map.contains("`Sources/Core/\(folder.lastPathComponent)/`"),
                "\(folder.lastPathComponent)")
        }
        for path in paths {
            #expect(
                FileManager.default.fileExists(
                    atPath: Support.root.appendingPathComponent(path).path),
                "\(path)")
        }
        let contributing = try ReadmeTests.read("CONTRIBUTING.md")
        #expect(contributing.contains("\n## Working in the code\n"))
        #expect(
            contributing.contains(
                "swift build --build-tests\nswift test --skip-build --filter <SuiteName>"))
    }

    @Test func itIsPrintableAsciiWithMadeUpDataOnly() throws {
        let text = try Self.file()
        #expect(
            text.unicodeScalars.allSatisfy { $0.value == 0x0A || (0x20...0x7E).contains($0.value) })
        #expect(!text.contains("/Users/") && !text.contains("/home/") && !text.contains("@"))
        #expect(text.hasSuffix("\n") && !text.hasSuffix("\n\n"))
    }
}
