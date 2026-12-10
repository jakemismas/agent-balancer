import Foundation
import Testing

/// The tests never put anything on the display: no window is ordered in or made key, the app is
/// never activated or given another activation policy, and no status item, alert or menu is
/// shown. This reads every test source and fails on a call that would.
@Suite struct NoScreenTests {
    /// The calls no test may make, each as a regular expression over code with its comments and
    /// string text removed (the code inside a string's interpolation is kept). `Account.makeKey()`
    /// makes a key string, not a window key, and a `func orderFront(` declaration is not a call.
    static let banned: [(name: String, pattern: String)] = [
        ("orderFront", #"(?<!func )\borderFront\s*\("#),
        ("orderFrontRegardless", #"\borderFrontRegardless\b"#),
        ("makeKeyAndOrderFront", #"\bmakeKeyAndOrderFront\b"#),
        ("makeKey()", #"(?<!Account\.)\bmakeKey\s*\(\s*\)"#),
        ("makeKeyWindow", #"\bmakeKeyWindow\b"#),
        ("makeMain", #"\bmakeMain\s*\("#),
        ("orderWindow", #"\borderWindow\s*\("#),
        ("isVisible =", #"\bisVisible\s*=(?!=)"#),
        ("setIsVisible", #"\bsetIsVisible\b"#),
        ("toggleFullScreen", #"\btoggleFullScreen\b"#),
        ("activate", #"\bactivate\s*\("#),
        ("activateIgnoringOtherApps", #"\bactivateIgnoringOtherApps\b"#),
        ("setActivationPolicy", #"\bsetActivationPolicy\b"#),
        ("hide", #"\b(NSApp|NSApplication\.shared)\.hide\s*\("#),
        ("NSStatusBar", #"\bNSStatusBar\b"#),
        ("NSStatusItem", #"\bNSStatusItem\b"#),
        ("runModal", #"\brunModal\b"#),
        ("beginSheet", #"\bbeginSheet(Modal)?\b"#),
        ("NSOpenPanel", #"\bNSOpenPanel\b"#),
        ("NSSavePanel", #"\bNSSavePanel\b"#),
        ("popUp(positioning:", #"\bpopUp\s*\(\s*positioning"#),
        ("popUpContextMenu", #"\bpopUpContextMenu\b"#),
        ("NSWorkspace open", #"\bNSWorkspace\.shared\.open\w*\s*\("#),
        ("ordering selector", #""(orderFront|orderFrontRegardless|makeKeyAndOrderFront):""#),
        // The live app object, status item and panel presenter reach the real screen and Dock.
        ("AppDelegate()", #"\bAppDelegate\s*\("#),
        ("StatusMenu.inMenuBar", #"\bStatusMenu\s*\.\s*inMenuBar\b"#),
        ("WindowPanelPresenter()", #"\bWindowPanelPresenter\s*\("#),
    ]

    /// `text` with comments and string text (plain, multi-line and raw) blanked out and its line
    /// breaks kept, so a match still reports its own line. The code inside `\(` of a plain string
    /// is kept. A string that is exactly an ordering selector name is kept, since a selector
    /// string is how `perform` would reach one.
    static func code(_ text: String) -> String {
        var index = 0
        return scan(Array(text), &index, inInterpolation: false)
    }

    private static let selectorNames: Set<String> = Set(
        ["orderFront", "orderFrontRegardless", "makeKeyAndOrderFront"].map { $0 + ":" })

    private static func scan(_ chars: [Character], _ i: inout Int, inInterpolation: Bool)
        -> String
    {
        var out = ""
        var depth = 0
        func blank(_ c: Character) { out.append(c == "\n" ? "\n" : " ") }
        func at(_ k: Int) -> Character? { k < chars.count ? chars[k] : nil }
        while i < chars.count {
            let c = chars[i]
            if inInterpolation {
                if c == "(" { depth += 1 }
                if c == ")" {
                    if depth == 0 {
                        i += 1
                        return out
                    }
                    depth -= 1
                }
            }
            if c == "/", at(i + 1) == "/" {
                while i < chars.count, chars[i] != "\n" {
                    out.append(" ")
                    i += 1
                }
                continue
            }
            if c == "/", at(i + 1) == "*" {
                var nest = 0
                while i < chars.count {
                    if chars[i] == "/", at(i + 1) == "*" {
                        nest += 1
                        out.append("  ")
                        i += 2
                    } else if chars[i] == "*", at(i + 1) == "/" {
                        nest -= 1
                        out.append("  ")
                        i += 2
                        if nest == 0 { break }
                    } else {
                        blank(chars[i])
                        i += 1
                    }
                }
                continue
            }
            if c == "#" || c == "\"" {
                var hashes = 0
                var j = i
                while j < chars.count, chars[j] == "#" {
                    hashes += 1
                    j += 1
                }
                if at(j) == "\"" {
                    let multi = at(j + 1) == "\"" && at(j + 2) == "\""
                    let quote = multi ? 3 : 1
                    let close =
                        String(repeating: "\"", count: quote)
                        + String(repeating: "#", count: hashes)
                    let outStart = out.count
                    for _ in i..<(j + quote) { out.append(" ") }
                    i = j + quote
                    var content = ""
                    var interpolated = false
                    while i < chars.count {
                        let lead = "\\" + String(repeating: "#", count: hashes) + "("
                        if String(chars[i..<min(i + lead.count, chars.count)]) == lead {
                            out.append(String(repeating: " ", count: lead.count))
                            i += lead.count
                            interpolated = true
                            out += scan(chars, &i, inInterpolation: true)
                            content += " "
                            continue
                        }
                        if chars[i] == "\\", hashes == 0 {
                            blank(chars[i])
                            content += "\\"
                            if i + 1 < chars.count {
                                blank(chars[i + 1])
                                content.append(chars[i + 1])
                            }
                            i += 2
                            continue
                        }
                        if String(chars[i..<min(i + close.count, chars.count)]) == close {
                            i += close.count
                            break
                        }
                        blank(chars[i])
                        content.append(chars[i])
                        i += 1
                    }
                    out += String(repeating: " ", count: close.count)
                    if selectorNames.contains(content), !interpolated, quote == 1 {
                        // Keeps the quoted name visible to the "ordering selector" pattern.
                        out = String(out.prefix(outStart)) + "\"" + content + "\""
                    }
                    continue
                }
            }
            out.append(c)
            i += 1
        }
        return out
    }

    /// The banned calls in `text`, each as its name and line.
    static func violations(in text: String, patterns: [(name: String, pattern: String)] = banned)
        -> [String]
    {
        let stripped = code(text)
        let range = NSRange(stripped.startIndex..., in: stripped)
        var found: [String] = []
        for (name, pattern) in patterns {
            let regex = try? NSRegularExpression(pattern: pattern)
            for match in regex?.matches(in: stripped, range: range) ?? [] {
                let line =
                    (stripped as NSString).substring(to: match.range.location)
                    .filter { $0 == "\n" }.count + 1
                found.append("\(name) at line \(line)")
            }
        }
        return found
    }

    @Test func noTestSourceCallsAnythingThatShowsOnScreen() throws {
        let dir = Support.root.appendingPathComponent("Tests")
        let walker = try #require(FileManager.default.enumerator(atPath: dir.path))
        var files = 0
        for case let path as String in walker where path.hasSuffix(".swift") {
            let text = try String(contentsOf: dir.appendingPathComponent(path), encoding: .utf8)
            files += 1
            #expect(Self.violations(in: text).isEmpty, "\(path): \(Self.violations(in: text))")
        }
        #expect(files > 50)
    }

    /// One probe per call, with the pattern that must catch it.
    static let probes: [(line: String, name: String)] = [
        ("window.orderFront(nil)", "orderFront"),
        ("window.orderFrontRegardless()", "orderFrontRegardless"),
        ("window.makeKeyAndOrderFront(nil)", "makeKeyAndOrderFront"),
        ("panel.makeKey()", "makeKey()"),
        ("window.makeKeyWindow()", "makeKeyWindow"),
        ("window.makeMain()", "makeMain"),
        ("window.orderWindow(.above, relativeTo: 0)", "orderWindow"),
        ("window.isVisible = true", "isVisible ="),
        ("window.setIsVisible(true)", "setIsVisible"),
        ("window.toggleFullScreen(nil)", "toggleFullScreen"),
        ("NSApp.activate()", "activate"),
        ("NSApp.activate(ignoringOtherApps: true)", "activate"),
        ("NSApp.activateIgnoringOtherApps(true)", "activateIgnoringOtherApps"),
        ("NSApp.setActivationPolicy(.regular)", "setActivationPolicy"),
        ("NSApp.hide(nil)", "hide"),
        ("NSApplication.shared.hide(nil)", "hide"),
        ("let item = NSStatusBar.system", "NSStatusBar"),
        ("let item: NSStatusItem? = nil", "NSStatusItem"),
        ("NSAlert().runModal()", "runModal"),
        ("NSAlert().beginSheetModal(for: w)", "beginSheet"),
        ("NSOpenPanel().begin { _ in }", "NSOpenPanel"),
        ("NSSavePanel().begin { _ in }", "NSSavePanel"),
        ("menu.popUp(positioning: nil, at: .zero, in: nil)", "popUp(positioning:"),
        ("NSMenu.popUpContextMenu(m, with: e, for: v)", "popUpContextMenu"),
        ("NSWorkspace.shared.open(url)", "NSWorkspace open"),
        ("NSWorkspace.shared.openApplication(at: url, configuration: c)", "NSWorkspace open"),
        (#"perform(Selector(("orderFront:")), with: nil)"#, "ordering selector"),
        (
            #"perform(NSSelectorFromString("makeKeyAndOrderFront:"), with: nil)"#,
            "ordering selector"
        ),
        (#"let s = "\(window.orderFrontRegardless())""#, "orderFrontRegardless"),
        (#"let s = "a \(b("\(NSApp.activate())"))""#, "activate"),
        ("let s = #\"\\#(window.makeKeyWindow())\"#", "makeKeyWindow"),
        ("AppDelegate().model.actions.openManage()", "AppDelegate()"),
        ("let d = AppDelegate()", "AppDelegate()"),
        ("let m = StatusMenu.inMenuBar { _ in }", "StatusMenu.inMenuBar"),
        ("let p = WindowPanelPresenter()", "WindowPanelPresenter()"),
        (#"let s = "\(AppDelegate())""#, "AppDelegate()"),
        (#"let s = "\(StatusMenu.inMenuBar { _ in })""#, "StatusMenu.inMenuBar"),
        (#"let s = "\(WindowPanelPresenter())""#, "WindowPanelPresenter()"),
    ]

    @Test func theGuardSeesEachBannedCallEvenInsideAStringInterpolation() {
        for (line, name) in Self.probes {
            let found = Self.violations(in: line)
            #expect(found.contains { $0.hasPrefix("\(name) at") }, "\(line): \(found)")
        }
        // Every pattern has a probe, so dropping one from the list fails here.
        let named = Set(Self.probes.map(\.name))
        for (name, _) in Self.banned {
            #expect(named.contains(name), "no probe for \(name)")
        }
    }

    @Test func theGuardIgnoresStringTextCommentsAndAccountKeys() {
        let quiet = [
            #"let a = "window.orderFront(nil)""#, "// panel.makeKey()", "/* NSApp.activate() */",
            "let b = #\"runModal\"#", "let c = \"\"\"\nNSStatusBar\n\"\"\"",
            "let d = Account.makeKey()", #"let h = "AppDelegate() StatusMenu.inMenuBar""#,
            "// WindowPanelPresenter()", "let i = MyAppDelegate.self",
            "/* a /* nested */ panel.makeKey() */",
            #"let e = "text \(1 + 2) window.makeMain() more""#,
            #"let f = "perform(Selector((\"orderFront:\")))""#,
            "func orderFront(_ panel: NSPanel) {}", "#expect(window.isVisible == true)",
            #"let g = "isVisible = true""#, "NSWorkspace.shared.notificationCenter",
        ]
        for text in quiet {
            #expect(Self.violations(in: text).isEmpty, "\(text): \(Self.violations(in: text))")
        }
        #expect(
            Self.violations(in: "let a = 1\nwindow.orderFrontRegardless()") == [
                "orderFrontRegardless at line 2"
            ])
        #expect(
            Self.violations(in: "let a = \"\"\"\nx\n\\(window.makeMain())\n\"\"\"") == [
                "makeMain at line 3"
            ])
    }
}
