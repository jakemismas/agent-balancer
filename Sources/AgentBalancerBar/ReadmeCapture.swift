#if README_CAPTURE
    import AppKit
    import Core
    import SwiftUI

    /// Pictures of the running app for the README, in a build that only
    /// scripts/capture-readme.sh makes. It opens the menu or Manage accounts by the app's own
    /// paths, over a made-up backdrop window, writes the window server's picture of the app's own
    /// windows into the fixture's build/capture folder, and quits.
    @MainActor
    enum ReadmeCapture {
        nonisolated static let markerPrefix = ".readme-capture-"

        /// Exits at once unless HOME is a fixture folder the capture script made for this run.
        nonisolated static func requireFixtureHome() {
            guard fixtureHome(Env.snapshot()) != nil else {
                print("readme capture: refused, HOME is not a fixture folder the script made")
                exit(2)
            }
        }

        /// HOME when it is its own real path, in a folder named fixtures, not the user's home or
        /// above it, holding the run's marker file and a plain fake claude; nil otherwise.
        nonisolated static func fixtureHome(_ env: [String: String]) -> String? {
            guard let home = env["HOME"], home.hasPrefix("/"),
                let mark = env["AB_CAPTURE_FIXTURE"],
                mark.range(of: #"\A[A-Za-z0-9]{16,64}\z"#, options: .regularExpression) != nil,
                realPath(home) == home,
                let entry = getpwuid(getuid()), let dir = entry.pointee.pw_dir,
                let user = realPath(String(cString: dir)),
                home != user, !user.hasPrefix(home + "/"),
                (home as NSString).deletingLastPathComponent.split(separator: "/").last
                    == "fixtures",
                isPlainFile(home + "/" + markerPrefix + mark),
                isPlainFile(home + "/.local/bin/claude")
            else { return nil }
            return home
        }

        nonisolated static func realPath(_ path: String) -> String? {
            guard let raw = realpath(path, nil) else { return nil }
            defer { free(raw) }
            return String(cString: raw)
        }

        /// A regular file, not a link, with one link to it, that the user owns: a hard link to a
        /// file outside the fixture has two.
        nonisolated static func isPlainFile(_ path: String) -> Bool {
            guard let found = try? FileManager.default.attributesOfItem(atPath: path) else {
                return false
            }
            return found[.type] as? FileAttributeType == .typeRegular
                && (found[.referenceCount] as? NSNumber)?.intValue == 1
                && (found[.ownerAccountID] as? NSNumber)?.uint32Value == getuid()
        }

        struct Settings {
            enum Target: String { case menu, hero, manage }
            var target: Target
            var dark: Bool
            var name: String
            /// The picture's width in points, centered on the window.
            var width: CGFloat
            var select: String?
            var evidence: Bool
        }

        static func settings(_ env: [String: String]) -> Settings? {
            guard let target = env["AB_CAPTURE_TARGET"].flatMap(Settings.Target.init(rawValue:)),
                let look = env["AB_CAPTURE_APPEARANCE"], look == "light" || look == "dark",
                let name = env["AB_CAPTURE_NAME"],
                name.range(of: #"\A[a-z0-9-]{1,40}\z"#, options: .regularExpression) != nil,
                let width = env["AB_CAPTURE_WIDTH"].flatMap(Double.init), width >= 100,
                width <= 2000
            else { return nil }
            let select = env["AB_CAPTURE_SELECT"].flatMap {
                $0.range(of: #"\A[a-z0-9-]{1,32}\z"#, options: .regularExpression) != nil
                    ? $0 : nil
            }
            return Settings(
                target: target, dark: look == "dark", name: name, width: CGFloat(width),
                select: select, evidence: env["AB_CAPTURE_EVIDENCE"] == "1")
        }

        /// Starts the capture once the menu is in the menu bar; the app quits when it ends.
        static func begin(menu: StatusMenu, model: AppModel) {
            let env = Env.snapshot()
            guard fixtureHome(env) != nil, let settings = settings(env) else {
                print("readme capture: refused, a capture setting is missing or bad")
                exit(2)
            }
            NSApp.appearance = NSAppearance(named: settings.dark ? .darkAqua : .aqua)
            Task {
                let code = await run(settings, menu: menu, model: model)
                exit(code)
            }
        }

        static func run(_ settings: Settings, menu: StatusMenu, model: AppModel) async -> Int32 {
            guard await wait(30, { hasAccounts(model.controller.screen) }) else {
                return fail("the status document gave no accounts")
            }
            // The item's window gets its place in the menu bar a moment after launch.
            guard await wait(10, { statusItemWindow().map(isInMenuBar) ?? false }) else {
                return fail("the menu bar item never took its place")
            }
            guard let panel = await show(menu) else { return fail("the menu did not open") }
            switch settings.target {
            case .menu:
                guard hiddenHeight(panel.contentView) < 1 else { return fail(menuCut) }
                return await shoot([panel], around: panel.frame, settings)
            case .hero:
                guard hiddenHeight(panel.contentView) < 1 else { return fail(menuCut) }
                guard let item = statusItemWindow() else { return fail("no menu bar item window") }
                return await shoot([panel], around: panel.frame, settings, item: item.frame)
            case .manage:
                // The steps of the menu's Manage accounts row.
                model.actions.manage(settings.select)
                menu.close()
                model.actions.openManage()
                guard await wait(15, { manageWindow() != nil }), let window = manageWindow()
                else { return fail("Manage accounts did not open") }
                guard await fit(window, settings) else {
                    return fail("Manage accounts does not fit the screen with every section whole")
                }
                // No control keeps the keyboard, so no field shows a part selected for editing.
                window.makeFirstResponder(nil)
                guard await steady(window), window.firstResponder === window else {
                    return fail("a control in Manage accounts kept the keyboard")
                }
                let content = window.contentLayoutRect.size
                print(
                    "readme capture: Manage accounts at \(Int(content.width)) by \(Int(content.height)) points"
                )
                return await shoot([window], around: window.frame, settings)
            }
        }

        /// A menu taller than its cap scrolls, and its picture would lose the rows at its bottom.
        static let menuCut = "the menu is taller than its cap on this screen, so it would be cut"

        /// Gives Manage accounts its opening size, centered on its screen, then makes it taller
        /// by what its panels still scroll, so every section shows whole. False when that, with
        /// the picture's margins, is taller than the screen's visible frame.
        static func fit(_ window: NSWindow, _ settings: Settings) async -> Bool {
            guard let visible = (window.screen ?? NSScreen.main)?.visibleFrame else { return false }
            var content = ManageWindowView.openingSize
            for _ in 1...3 {
                let size = window.frameRect(forContentRect: NSRect(origin: .zero, size: content))
                    .size
                let side = max(((settings.width - size.width) / 2).rounded(.down), 0)
                guard size.height + side + max(side, 20) <= visible.height else { return false }
                window.setFrame(
                    NSRect(
                        x: (visible.midX - size.width / 2).rounded(),
                        y: (visible.midY - size.height / 2).rounded(), width: size.width,
                        height: size.height), display: true)
                guard await steady(window) else { return false }
                let hidden = hiddenHeight(window.contentView)
                if hidden < 1 { return true }
                content.height += hidden.rounded(.up)
            }
            return false
        }

        /// The most that any scroll view in `view` hides of its content.
        static func hiddenHeight(_ view: NSView?) -> CGFloat {
            guard let view else { return 0 }
            var most: CGFloat = 0
            if let scroll = view as? NSScrollView, let document = scroll.documentView {
                most = document.frame.height - scroll.contentView.bounds.height
            }
            for sub in view.subviews { most = max(most, hiddenHeight(sub)) }
            return most
        }

        static func hasAccounts(_ screen: MenuScreen) -> Bool {
            if case .accounts(let accounts) = screen { return !accounts.rows.isEmpty }
            return false
        }

        /// Opens the menu by the menu bar item's own action, as a click does, and waits until
        /// the panel shows at its settled height. A click elsewhere closes it, so it retries.
        static func show(_ menu: StatusMenu) async -> NSWindow? {
            for _ in 1...3 {
                if !menu.isOpen { menu.toggle(nil) }
                if await wait(5, { menu.isOpen && menu.panel.alphaValue == 1 }),
                    await steady(menu.panel), menu.isOpen
                {
                    return menu.panel
                }
                menu.close()
            }
            return nil
        }

        static func statusItemWindow() -> NSWindow? {
            NSApp.windows.first {
                $0.isVisible && String(describing: type(of: $0)).contains("StatusBarWindow")
            }
        }

        /// True when the window sits at the top edge of a screen.
        static func isInMenuBar(_ window: NSWindow) -> Bool {
            NSScreen.screens.contains {
                $0.frame.contains(window.frame) && window.frame.maxY == $0.frame.maxY
            }
        }

        static func manageWindow() -> NSWindow? {
            NSApp.windows.first { $0.title == "Manage accounts" && $0.isVisible }
        }

        /// Pictures `front`, front first, over a backdrop window in a rect `settings.width` wide
        /// around `frame`, and writes the PNG. With the menu bar item's frame, the rect reaches up
        /// to the top of the screen and the backdrop draws a strip of menu bar with the app's
        /// icon there, since the menu bar is the system's and a picture of it needs permission.
        static func shoot(
            _ front: [NSWindow], around frame: NSRect, _ settings: Settings, item: NSRect? = nil
        ) async -> Int32 {
            let side = ((settings.width - frame.width) / 2).rounded(.down)
            guard side >= 0, let lowest = front.last else {
                return fail("the window is wider than the picture")
            }
            var rect = NSRect(
                x: frame.minX - side, y: frame.minY - max(side, 20), width: settings.width,
                height: frame.height + side + max(side, 20))
            if let item { rect.size.height = item.maxY - rect.minY }
            var cover = rect.insetBy(dx: -24, dy: -24)
            if let screen = lowest.screen ?? NSScreen.main {
                cover = cover.intersection(screen.frame)
            }
            let backdrop = Backdrop.window(dark: settings.dark, frame: cover, item: item)
            backdrop.level = lowest.level
            backdrop.order(.below, relativeTo: lowest.windowNumber)
            backdrop.display()
            defer { backdrop.orderOut(nil) }
            guard await wait(5, { picture([backdrop], in: rect).map(isOpaque) ?? false }) else {
                return fail("the window server drew nothing; is the screen locked or asleep?")
            }
            guard let image = picture(front + [backdrop], in: rect) else {
                return fail("the window server gave no picture")
            }
            var files = [(settings.name + ".png", image)]
            if settings.evidence {
                if let alone = picture(front, in: rect) {
                    files.append((settings.name + ".alone.png", alone))
                }
                if let field = picture([backdrop], in: rect) {
                    files.append((settings.name + ".backdrop.png", field))
                }
            }
            do {
                let writer = try RenderOutput.hold("build/capture")
                for (name, picture) in files {
                    guard let data = png(picture) else { return fail("no PNG for \(name)") }
                    try writer.put(data, name: name)
                }
            } catch {
                return fail("writing failed: \(error.localizedDescription)")
            }
            let scale = lowest.screen?.backingScaleFactor ?? 0
            print(
                "readme capture: wrote \(settings.name).png \(image.width)x\(image.height) scale \(scale)"
            )
            return 0
        }

        private typealias ListImage =
            @convention(c) (CGRect, CFArray, UInt32) -> Unmanaged<
                CGImage
            >?

        /// The window server's picture of this app's own windows, front first, in a rect of
        /// screen points, at the screen's full resolution.
        static func picture(_ windows: [NSWindow], in rect: NSRect) -> CGImage? {
            // The SDK hides this call from Swift; on the app's own windows it needs no permission.
            guard
                let symbol = dlsym(
                    UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImageFromArray")
            else { return nil }
            let call = unsafeBitCast(symbol, to: ListImage.self)
            var ids = windows.map { UnsafeRawPointer(bitPattern: UInt($0.windowNumber)) }
            guard let list = CFArrayCreate(nil, &ids, ids.count, nil) else { return nil }
            let primary = NSScreen.screens.first?.frame.height ?? 0
            let flipped =
                rect.isNull
                ? CGRect.null
                : CGRect(
                    x: rect.minX, y: primary - rect.maxY, width: rect.width, height: rect.height)
            let bestResolution: UInt32 = 1 << 3
            return call(flipped, list, bestResolution)?.takeRetainedValue()
        }

        /// True when the picture's middle pixel is fully opaque.
        static func isOpaque(_ image: CGImage) -> Bool {
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                let context = CGContext(
                    data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                    space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            let middle = CGRect(
                x: -CGFloat(image.width / 2), y: -CGFloat(image.height / 2),
                width: CGFloat(image.width), height: CGFloat(image.height))
            context.draw(image, in: middle)
            guard let data = context.data else { return false }
            return data.load(fromByteOffset: 3, as: UInt8.self) == 255
        }

        /// The picture in sRGB, without its alpha channel when every pixel is opaque.
        static func png(_ image: CGImage) -> Data? {
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                let context = CGContext(
                    data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                    bytesPerRow: 0, space: space,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return nil }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            guard let converted = context.makeImage() else { return nil }
            return NSBitmapImageRep(cgImage: RenderMode.opaque(converted) ?? converted)
                .representation(using: .png, properties: [:])
        }

        /// Waits up to `seconds` for `ready`, looking every tenth of a second.
        static func wait(_ seconds: Double, _ ready: () -> Bool) async -> Bool {
            let end = Date().addingTimeInterval(seconds)
            while Date() < end {
                if ready() { return true }
                try? await Task.sleep(for: .milliseconds(100))
            }
            return ready()
        }

        /// Waits until the window's frame holds still for half a second.
        static func steady(_ window: NSWindow) async -> Bool {
            var last = window.frame
            var still = 0
            return await wait(10) {
                still = window.frame == last ? still + 1 : 0
                last = window.frame
                return still >= 5
            }
        }

        static func fail(_ text: String) -> Int32 {
            print("readme capture: failed, \(text)")
            return 3
        }
    }

    /// The made-up desktop behind a picture: a plain field with a few large soft shapes, so the
    /// glass has something to show through it. No photo, no wallpaper.
    @MainActor
    enum Backdrop {
        final class Window: NSWindow {
            override var canBecomeKey: Bool { false }
            override var canBecomeMain: Bool { false }
            // It covers the menu bar and the Dock too, where a window would be moved off.
            override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
                frameRect
            }
        }

        static func window(dark: Bool, frame: NSRect, item: NSRect?) -> NSWindow {
            let window = Window(
                contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.setFrame(frame, display: false)
            window.isOpaque = true
            window.hasShadow = false
            window.ignoresMouseEvents = true
            window.isReleasedWhenClosed = false
            window.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle]
            let view = NSImageView(frame: NSRect(origin: .zero, size: frame.size))
            view.imageScaling = .scaleAxesIndependently
            // The item's frame in the backdrop's own points.
            let place = item.map { $0.offsetBy(dx: -frame.minX, dy: -frame.minY) }
            view.image = field(dark: dark, size: frame.size, item: place)
            window.contentView = view
            return window
        }

        /// Shapes as (x, y, radius, red, green, blue): centers in parts of the width and height,
        /// radius in parts of the longer side.
        static let lightShapes: [[CGFloat]] = [
            [0.12, 0.80, 0.55, 0.55, 0.78, 0.76], [0.90, 0.62, 0.50, 0.95, 0.76, 0.62],
            [0.30, 0.18, 0.50, 0.76, 0.74, 0.90], [0.80, 0.08, 0.45, 0.62, 0.74, 0.90],
        ]
        static let darkShapes: [[CGFloat]] = [
            [0.12, 0.80, 0.55, 0.16, 0.36, 0.38], [0.90, 0.62, 0.50, 0.38, 0.28, 0.17],
            [0.30, 0.18, 0.50, 0.30, 0.22, 0.36], [0.80, 0.08, 0.45, 0.15, 0.24, 0.40],
        ]

        static func field(dark: Bool, size: NSSize, item: NSRect?) -> NSImage {
            NSImage(size: size, flipped: false) { bounds in
                guard let context = NSGraphicsContext.current?.cgContext,
                    let space = CGColorSpace(name: CGColorSpace.sRGB)
                else { return false }
                let base: [CGFloat] = dark ? [0.11, 0.13, 0.16, 1] : [0.86, 0.89, 0.92, 1]
                context.setFillColor(CGColor(colorSpace: space, components: base) ?? .black)
                context.fill(bounds)
                let longer = max(bounds.width, bounds.height)
                for shape in dark ? darkShapes : lightShapes {
                    let center = CGPoint(x: shape[0] * bounds.width, y: shape[1] * bounds.height)
                    let colors = [0.85, 0].compactMap {
                        CGColor(colorSpace: space, components: [shape[3], shape[4], shape[5], $0])
                    }
                    guard
                        let gradient = CGGradient(
                            colorsSpace: space, colors: colors as CFArray, locations: [0, 1])
                    else { continue }
                    context.drawRadialGradient(
                        gradient, startCenter: center, startRadius: 0, endCenter: center,
                        endRadius: shape[2] * longer, options: [])
                }
                if let item { menuBar(item, in: bounds, dark: dark) }
                return true
            }
        }

        /// A strip of menu bar as tall as the item, with the app's icon in the pressed item's pill.
        static func menuBar(_ item: NSRect, in bounds: NSRect, dark: Bool) {
            let strip = NSRect(
                x: bounds.minX, y: item.minY, width: bounds.width, height: bounds.maxY - item.minY)
            NSColor(white: dark ? 0 : 1, alpha: dark ? 0.22 : 0.35).setFill()
            strip.fill()
            let pill = item.insetBy(dx: 1, dy: 4)
            NSColor(white: dark ? 1 : 0, alpha: dark ? 0.2 : 0.1).setFill()
            NSBezierPath(roundedRect: pill, xRadius: pill.height / 2, yRadius: pill.height / 2)
                .fill()
            let icon = MenuIcon.image()
            let size = icon.size
            let spot = NSRect(
                x: item.midX - size.width / 2, y: item.midY - size.height / 2, width: size.width,
                height: size.height)
            // The icon is a template: its shape in the menu bar's text color.
            let tinted = NSImage(size: size, flipped: false) { rect in
                icon.draw(in: rect)
                NSColor(white: dark ? 1 : 0, alpha: dark ? 0.95 : 0.85).set()
                rect.fill(using: .sourceAtop)
                return true
            }
            tinted.draw(in: spot)
        }
    }
#endif
