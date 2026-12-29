import AppKit
import ApplicationServices
import ToolKit

/// A report of how apps describe their windows and tabs to macOS, for
/// working out why an app's tabs don't show. Run it with
/// `open -n -a MacToolbox --args --dump-windows <file> <bundle id>...`
/// (quit MacToolbox first). It only reads, and only writes the given file.
public enum WindowDump {
    @MainActor
    public static func wanted(_ arguments: [String]) -> Bool {
        arguments.contains("--dump-windows") || arguments.contains("--capture-test") || arguments.contains("--tab-test") || arguments.contains("--focus-test")
    }

    /// `--capture-test <file>`: pictures every window with `PrivateCapture`
    /// only, to see whether macOS shows its screen recording indicator. It
    /// waits a few seconds first and after, so a watcher can tell the
    /// pictures apart from anything else.
    @MainActor
    private static func captureTest(file: URL) async {
        try? await Task.sleep(nanoseconds: 3_000_000_000)
        var out = "screen recording: \(CGPreflightScreenCaptureAccess()), available: \(PrivateCapture.isAvailable)\n"
        out += "started \(Date())\n"
        let regular = Set(NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.map(\.processIdentifier))
        let list = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let windows = DockPreviewLogic.windows(from: list, includes: regular.contains)
        let all = Date()
        for window in windows {
            let started = Date()
            let image = PrivateCapture.image(of: window.id)
            let took = Date().timeIntervalSince(started) * 1000
            let small = image.flatMap { PrivateCapture.scaled($0, toFit: CGSize(width: 900, height: 280)) }
            out += String(format: "%6d %-40@ on screen %@ %.1f ms ", window.id, String(window.title.prefix(40)) as NSString,
                          window.isOnScreen ? "yes" : "no ", took)
            if let image, let small {
                out += "\(image.width)x\(image.height) -> \(small.width)x\(small.height) blank \(PrivateCapture.isBlank(image))\n"
            } else {
                out += "no picture\n"
            }
        }
        out += String(format: "all %d windows in %.0f ms\nfinished %@\n", windows.count,
                      Date().timeIntervalSince(all) * 1000, "\(Date())")
        try? out.write(to: file, atomically: true, encoding: .utf8)
        try? await Task.sleep(nanoseconds: 3_000_000_000)
    }

    /// `--tab-test <file> <bundle id>...`: in each app's front window,
    /// presses the next tab as the switcher does, then reads back which tab
    /// the app says is in front, a few times, and goes back to the first tab.
    @MainActor
    private static func tabTest(file: URL, bundleIDs: [String]) async {
        var out = ""
        func state(_ pid: pid_t, _ id: CGWindowID) -> String {
            let bar = WindowFinder.searchTabBars(of: pid, windows: [id]).bars[id]
            let list = CGWindowListCopyWindowInfo([.optionIncludingWindow], id) as? [[String: Any]] ?? []
            let cgTitle = list.first?[kCGWindowName as String] as? String ?? "?"
            let marks = bar?.tabs.enumerated().map { "\($0.offset)\($0.element.isSelected ? "*" : "")" }.joined(separator: " ") ?? "no bar"
            return "selected [\(marks)] window title \"\(cgTitle.prefix(50))\""
        }
        for bundleID in bundleIDs {
            guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first,
                  let window = WindowFinder.windows(of: app.processIdentifier).first(where: \.isOnScreen) else {
                out += "\n=== \(bundleID): no window\n"
                continue
            }
            let pid = app.processIdentifier
            out += "\n=== \(bundleID) window \(window.id)\n"
            guard let bar = WindowFinder.searchTabBars(of: pid, windows: [window.id]).bars[window.id] else {
                out += "no tab bar\n"
                continue
            }
            let first = bar.tabs.firstIndex(where: \.isSelected) ?? 0
            let next = (first + 1) % bar.tabs.count
            out += "before: \(state(pid, window.id))\n"
            AXUIElementPerformAction(bar.buttons[next], kAXPressAction as CFString)
            out += "pressed \(next)\n"
            for wait in [0.05, 0.2, 0.5, 1.0] {
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                out += "after \(wait)s more: \(state(pid, window.id))\n"
            }
            // The same window object again, as the switcher would read it next time.
            if let again = WindowFinder.searchTabBars(of: pid, windows: [window.id]).bars[window.id] {
                AXUIElementPerformAction(again.buttons[first], kAXPressAction as CFString)
                out += "pressed \(first) to go back\n"
                try? await Task.sleep(nanoseconds: 500_000_000)
                out += "back: \(state(pid, window.id))\n"
            }
        }
        try? out.write(to: file, atomically: true, encoding: .utf8)
    }

    /// `--focus-test <file> <bundle id>`: brings the app's second window
    /// forward as the switcher does, reads which window ends up in front,
    /// then brings the first one back.
    @MainActor
    private static func focusTest(file: URL, bundleID: String) async {
        var out = ""
        func state(_ pid: pid_t) -> String {
            let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "?"
            let order = WindowFinder.windows(of: pid).filter(\.isOnScreen).map(\.id)
            let app = AXUIElementCreateApplication(pid)
            var focused: CFTypeRef?
            AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &focused)
            var main: CFTypeRef?
            AXUIElementCopyAttributeValue(app, kAXMainWindowAttribute as CFString, &main)
            let f = focused.flatMap { AX.windowID($0 as! AXUIElement) }.map(String.init) ?? "-"
            let m = main.flatMap { AX.windowID($0 as! AXUIElement) }.map(String.init) ?? "-"
            let visible = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? [])
                .filter { ($0[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid && ($0[kCGWindowLayer as String] as? NSNumber)?.intValue == 0 }
                .compactMap { ($0[kCGWindowNumber as String] as? NSNumber)?.uint32Value }
            return "front app \(front), switcher order \(order), on-screen-only order \(visible), focused \(f), main \(m)"
        }
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else { return }
        let pid = app.processIdentifier
        let windows = WindowFinder.windows(of: pid).filter(\.isOnScreen)
        out += "before: \(state(pid))\n"
        guard windows.count >= 2 else {
            try? (out + "fewer than 2 windows on screen\n").write(to: file, atomically: true, encoding: .utf8)
            return
        }
        WindowFinder.focus(windows[1])
        out += "focused \(windows[1].id)\n"
        for wait in [0.1, 0.3, 0.8] {
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            out += "after \(wait)s more: \(state(pid))\n"
        }
        WindowFinder.focus(windows[0])
        try? await Task.sleep(nanoseconds: 800_000_000)
        out += "back to \(windows[0].id): \(state(pid))\n"
        try? out.write(to: file, atomically: true, encoding: .utf8)
    }

    @MainActor
    public static func run(arguments: [String]) async {
        if let flag = arguments.firstIndex(of: "--focus-test"), arguments.count > flag + 2 {
            return await focusTest(file: URL(fileURLWithPath: arguments[flag + 1]), bundleID: arguments[flag + 2])
        }
        if let flag = arguments.firstIndex(of: "--tab-test"), arguments.count > flag + 1 {
            return await tabTest(file: URL(fileURLWithPath: arguments[flag + 1]), bundleIDs: Array(arguments[(flag + 2)...]))
        }
        if let flag = arguments.firstIndex(of: "--capture-test"), arguments.count > flag + 1 {
            return await captureTest(file: URL(fileURLWithPath: arguments[flag + 1]))
        }
        guard let flag = arguments.firstIndex(of: "--dump-windows"), arguments.count > flag + 1 else { return }
        let file = URL(fileURLWithPath: arguments[flag + 1])
        let bundleIDs = Array(arguments.dropFirst(flag + 2))
        var out = "accessibility: \(AXIsProcessTrusted()), screen recording: \(CGPreflightScreenCaptureAccess())\n"
        out += dockItems()
        for bundleID in bundleIDs {
            for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundleID) {
                out += report(pid: app.processIdentifier, name: bundleID)
                var windows = WindowFinder.windows(of: app.processIdentifier)
                let (bars, accessible) = await WindowFinder.tabBars(of: app.processIdentifier, windows: Set(windows.map(\.id)))
                for index in windows.indices { windows[index].tabs = bars[windows[index].id]?.tabs ?? [] }
                let (groups, grouped) = TabLogic.arrange(TabLogic.groups(windows, accessible: accessible, maxTiles: 10))
                out += "panel (grouped \(grouped)):\n" + groups.map { group in
                    "  " + group.tiles.map { "[\($0.title.prefix(30))\($0.isFrontTab ? "*" : "") pic=\($0.picture.map(String.init) ?? "-")]" }.joined(separator: " ")
                }.joined(separator: "\n") + "\n"
                let images = await WindowFinder.thumbnails(for: Set(windows.map(\.id)), tile: CGSize(width: 200, height: 124))
                for window in windows {
                    let image = images[window.id]
                    out += "picture of \(window.id) (on screen \(window.isOnScreen)): "
                        + (image.map { "\($0.width)x\($0.height), \(isBlank($0) ? "blank" : "has content")" } ?? "none") + "\n"
                }
            }
        }
        try? out.write(to: file, atomically: true, encoding: .utf8)
    }

    /// Whether every pixel is the same, as in a picture of nothing.
    private static func isBlank(_ image: CGImage) -> Bool {
        guard let data = image.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else { return true }
        let length = CFDataGetLength(data)
        guard length >= 4 else { return true }
        for index in stride(from: 4, to: length, by: 4) where memcmp(bytes, bytes + index, 4) != 0 { return false }
        return true
    }

    @MainActor
    private static func report(pid: pid_t, name: String) -> String {
        var out = "\n=== \(name) pid \(pid)\n"
        let list = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        for info in list where (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid {
            let bounds = (info[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0 as CFDictionary) } ?? .zero
            out += "cg id=\(info[kCGWindowNumber as String] ?? "?") layer=\(info[kCGWindowLayer as String] ?? "?") "
                + "onscreen=\(info[kCGWindowIsOnscreen as String] ?? 0) frame=\(bounds) "
                + "title=\"\(info[kCGWindowName as String] ?? "")\"\n"
        }
        out += "kept: \(WindowFinder.windows(of: pid).map(\.id))\n"

        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 1)
        let start = Date()
        let windows = AX.elements(app, kAXWindowsAttribute)
        out += "ax windows: \(windows.count) in \(ms(start))\n"
        for window in windows {
            let started = Date()
            out += "\nax window id=\(AX.windowID(window).map(String.init) ?? "?") "
                + "title=\"\(AX.string(window, kAXTitleAttribute) ?? "")\" frame=\(AX.frame(window).map { "\($0)" } ?? "?") "
                + "minimized=\(AX.bool(window, kAXMinimizedAttribute).map(String.init) ?? "?") "
                + "subrole=\(AX.string(window, kAXSubroleAttribute) ?? "?")\n"
            var budget = 700
            tree(window, depth: 0, out: &out, budget: &budget)
            out += "tree in \(ms(started))\n"
            let found = Date()
            if let frame = AX.frame(window), let id = AX.windowID(window) {
                let bars = WindowFinder.searchTabBars(of: pid, windows: [id]).bars
                out += "tab bar found: \(bars[id]?.tabs.map { "\($0.title)\($0.isSelected ? "*" : "")" } ?? []) in \(ms(found)) (window \(frame))\n"
                // What each tab button says about being in front.
                for button in bars[id]?.buttons ?? [] {
                    let info = AX.values(button, [kAXTitleAttribute, kAXValueAttribute, kAXSelectedAttribute, kAXSubroleAttribute, kAXRoleAttribute])
                    out += "  tab title=\"\(info[kAXTitleAttribute] as? String ?? "")\" role=\(info[kAXRoleAttribute] as? String ?? "-")/\(info[kAXSubroleAttribute] as? String ?? "-") "
                        + "value=\(info[kAXValueAttribute].map { "\($0)" } ?? "-") selected=\(info[kAXSelectedAttribute].map { "\($0)" } ?? "-")\n"
                }
            }
        }
        return out
    }

    @MainActor
    private static func dockItems() -> String {
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first
        else { return "no Dock\n" }
        var out = "\n=== Dock\n"
        let app = AXUIElementCreateApplication(dock.processIdentifier)
        for list in AX.elements(app, kAXChildrenAttribute) {
            for item in AX.elements(list, kAXChildrenAttribute) {
                let url = AX.url(item, kAXURLAttribute)
                let match = url.flatMap(WindowFinder.runningApp(at:))
                out += "\(AX.string(item, kAXSubroleAttribute) ?? "?") \"\(AX.string(item, kAXTitleAttribute) ?? "")\" "
                    + "url=\(url?.absoluteString ?? "-") running=\(match?.bundleIdentifier ?? "-") "
                    + "windows=\(match.map { WindowFinder.windows(of: $0.processIdentifier).count } ?? 0)\n"
            }
        }
        return out
    }

    private static let attributes = [kAXRoleAttribute, kAXSubroleAttribute, kAXTitleAttribute, kAXDescriptionAttribute,
                                     kAXValueAttribute, kAXPositionAttribute, kAXSizeAttribute, kAXChildrenAttribute]

    private static func tree(_ element: AXUIElement, depth: Int, out: inout String, budget: inout Int) {
        guard budget > 0, depth <= 12 else { return }
        budget -= 1
        let info = AX.values(element, attributes)
        let role = info[kAXRoleAttribute] as? String ?? "?"
        let children = AX.elements(in: info[kAXChildrenAttribute])
        var line = String(repeating: "  ", count: depth) + role
        if let subrole = info[kAXSubroleAttribute] as? String { line += " (\(subrole))" }
        for key in [kAXTitleAttribute, kAXDescriptionAttribute] {
            if let text = info[key] as? String, !text.isEmpty { line += " \(key.dropFirst(2))=\"\(text.prefix(60))\"" }
        }
        if let value = info[kAXValueAttribute] {
            if let number = value as? NSNumber { line += " value=\(number)" }
            else if let text = value as? String { line += " value=\"\(text.prefix(40))\"" }
        }
        if let frame = AX.frame(position: info[kAXPositionAttribute], size: info[kAXSizeAttribute]) {
            line += " @(\(Int(frame.minX)),\(Int(frame.minY)) \(Int(frame.width))x\(Int(frame.height)))"
        }
        if !children.isEmpty { line += " [\(children.count)]" }
        if role == kAXTabGroupRole {
            var names: CFArray?
            AXUIElementCopyAttributeNames(element, &names)
            line += " attributes=\((names as? [String]) ?? [])"
        }
        out += line + "\n"
        if role == "AXWebArea" { return }
        for child in children { tree(child, depth: depth + 1, out: &out, budget: &budget) }
    }

    private static func ms(_ since: Date) -> String {
        "\(Int(Date().timeIntervalSince(since) * 1000)) ms"
    }
}
