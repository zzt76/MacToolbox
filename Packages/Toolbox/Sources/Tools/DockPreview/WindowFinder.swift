import AppKit
import ApplicationServices
import ScreenCaptureKit
import ToolKit

/// Finds an app's windows, takes pictures of them, and brings one to the front.
enum WindowFinder {
    static func windows(of pid: pid_t) -> [WindowInfo] {
        DockPreviewLogic.windows(from: windowList(), pid: pid)
    }

    /// Every window, front to back: those on screen in the order macOS
    /// stacks them, then the rest. The full list alone isn't in that order:
    /// after switching windows it can still list the old front one first.
    static func windowList() -> [[String: Any]] {
        let all = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let shown = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return DockPreviewLogic.frontToBack(all: all, onScreen: shown)
    }

    /// Pictures of the windows, sized for tiles of the given size. Windows
    /// that can't be captured are left out. Needs the Screen Recording
    /// permission.
    ///
    /// Takes them straight from the window server: about 9 ms a window.
    /// ScreenCaptureKit is only the fallback for a macOS where that stops
    /// working. Both turn on macOS's screen recording indicator (on macOS 27
    /// the window server's call goes through the same service), so callers
    /// take pictures only while a panel is open.
    static func thumbnails(for wanted: Set<CGWindowID>, tile: CGSize) async -> [CGWindowID: CGImage] {
        guard !wanted.isEmpty, CGPreflightScreenCaptureAccess() else { return [:] }
        if PrivateCapture.isAvailable {
            let images = await directPictures(of: wanted, tile: tile)
            // Some windows can't be pictured, but none at all means it's
            // been blocked.
            if !images.isEmpty { return images }
        }
        return await screenCaptureKitPictures(of: wanted, tile: tile)
    }

    private static func directPictures(of wanted: Set<CGWindowID>, tile: CGSize) async -> [CGWindowID: CGImage] {
        // Pixels: twice the points, for Retina screens.
        let size = CGSize(width: tile.width * 2, height: tile.height * 2)
        return await withTaskGroup(of: (CGWindowID, CGImage?).self) { group in
            for id in wanted {
                group.addTask {
                    // One pixel per point is plenty for a tile, and quicker
                    // to shrink.
                    let image = PrivateCapture.image(of: id, sharp: false)
                    return (id, image.flatMap { PrivateCapture.scaled($0, toFit: size) })
                }
            }
            var images: [CGWindowID: CGImage] = [:]
            for await (id, image) in group {
                if let image { images[id] = image }
            }
            return images
        }
    }

    private static func screenCaptureKitPictures(of wanted: Set<CGWindowID>, tile: CGSize) async -> [CGWindowID: CGImage] {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
        else { return [:] }
        let targets = content.windows.filter { wanted.contains($0.windowID) }

        return await withTaskGroup(of: (CGWindowID, CGImage?).self) { group in
            for window in targets {
                let size = DockPreviewLogic.captureSize(window: window.frame.size, tile: tile)
                guard size.width > 0 else { continue }
                let filter = SCContentFilter(desktopIndependentWindow: window)
                let configuration = SCStreamConfiguration()
                configuration.width = Int(size.width)
                configuration.height = Int(size.height)
                configuration.showsCursor = false
                configuration.ignoreShadowsSingleWindow = true
                let id = window.windowID
                group.addTask {
                    let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
                    return (id, image)
                }
            }
            var images: [CGWindowID: CGImage] = [:]
            for await (id, image) in group {
                if let image { images[id] = image }
            }
            return images
        }
    }

    /// The running app whose bundle is at a Dock item's URL. Compares
    /// paths, since the Dock and AppKit don't always encode URLs alike.
    @MainActor
    static func runningApp(at url: URL) -> NSRunningApplication? {
        let path = DockPreviewLogic.bundlePath(url)
        let apps = NSWorkspace.shared.runningApplications
        // Resolving a path reads the disk, so each app's is kept.
        var known: [pid_t: String] = [:]
        var found: NSRunningApplication?
        for app in apps {
            let pid = app.processIdentifier
            guard let appPath = bundlePaths[pid] ?? app.bundleURL.map(DockPreviewLogic.bundlePath) else { continue }
            known[pid] = appPath
            if found == nil, appPath == path { found = app }
        }
        bundlePaths = known
        return found
    }

    @MainActor private static var bundlePaths: [pid_t: String] = [:]

    // MARK: Tabs

    /// Most elements to look at in one window while searching for its tab
    /// bar, and how deep. Keeps a large window from stalling the preview.
    static let searchBudget = 300
    static let searchDepth = 8
    /// Longest time spent looking for tabs before the panel shows without
    /// them, so a busy app doesn't hold up the preview.
    static let searchTime: TimeInterval = 0.25

    /// The tab bars of an app's windows that have one, by window number,
    /// and every window the Accessibility API lists. Apps whose tabs the
    /// Accessibility API can't see have none.
    ///
    /// Runs off the main thread, so a slow app never holds up MacToolbox.
    static func tabBars(of pid: pid_t, windows ids: Set<CGWindowID>) async -> (bars: [CGWindowID: TabBar], accessible: Set<CGWindowID>) {
        await Task.detached(priority: .userInitiated) { searchTabBars(of: pid, windows: ids) }.value
    }

    /// The same, on the calling thread.
    static func searchTabBars(of pid: pid_t, windows ids: Set<CGWindowID>) -> (bars: [CGWindowID: TabBar], accessible: Set<CGWindowID>) {
        let app = AXUIElementCreateApplication(pid)
        // An app that's busy shouldn't hold up the preview.
        AXUIElementSetMessagingTimeout(app, 0.3)
        var bars: [CGWindowID: TabBar] = [:]
        var accessible = Set<CGWindowID>()
        let deadline = Date().addingTimeInterval(searchTime)
        for window in AX.elements(app, kAXWindowsAttribute) {
            AXUIElementSetMessagingTimeout(window, 0.3)
            guard let id = AX.windowID(window) else { continue }
            accessible.insert(id)
            guard ids.contains(id), Date() < deadline, let frame = AX.frame(window),
                  let bar = tabBar(in: window, frame: frame, deadline: deadline)
            else { continue }
            bars[id] = bar
        }
        return (bars, accessible)
    }

    private static let searchAttributes = [kAXRoleAttribute, kAXChildrenAttribute, kAXPositionAttribute, kAXSizeAttribute]
    private static let tabAttributes = [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute]

    /// Searches the top of the window, breadth first, for its tab bar.
    private static func tabBar(in window: AXUIElement, frame: CGRect, deadline: Date) -> TabBar? {
        var queue: [(element: AXUIElement, depth: Int)] = [(window, 0)]
        var next = 0
        while next < queue.count, next < searchBudget, Date() < deadline {
            let (element, depth) = queue[next]
            next += 1
            let info = AX.values(element, searchAttributes)
            let role = info[kAXRoleAttribute] as? String ?? ""
            let children = AX.elements(in: info[kAXChildrenAttribute])
            let box = AX.frame(position: info[kAXPositionAttribute], size: info[kAXSizeAttribute])
            if role == kAXTabGroupRole {
                if let bar = readTabs(group: element, children: children),
                   TabLogic.isTabBar(box, tabs: bar.tabs.count, window: frame) {
                    return bar
                }
                continue
            }
            guard depth < searchDepth, !TabLogic.skippedRoles.contains(role),
                  depth == 0 || TabLogic.mayHoldTabBar(box, window: frame)
            else { continue }
            queue += children.map { ($0, depth + 1) }
        }
        return nil
    }

    private static func readTabs(group: AXUIElement, children: [AXUIElement]) -> TabBar? {
        var buttons = AX.elements(group, kAXTabsAttribute)
        if buttons.isEmpty { buttons = radioButtons(in: children, depth: 2) }
        guard buttons.count >= 2 else { return nil }
        let tabs = buttons.map { button in
            let info = AX.values(button, tabAttributes)
            let title = [kAXTitleAttribute, kAXDescriptionAttribute]
                .compactMap { info[$0] as? String }
                .first { !$0.isEmpty } ?? ""
            return TabInfo(title: title, isSelected: TabLogic.isSelected(info[kAXValueAttribute]))
        }
        return TabBar(tabs: tabs, buttons: buttons)
    }

    /// Tabs are radio buttons. Some apps wrap them in a group or two.
    private static func radioButtons(in elements: [AXUIElement], depth: Int) -> [AXUIElement] {
        elements.flatMap { element -> [AXUIElement] in
            let info = AX.values(element, [kAXRoleAttribute, kAXChildrenAttribute])
            if info[kAXRoleAttribute] as? String == kAXRadioButtonRole { return [element] }
            guard depth > 1, info[kAXRoleAttribute] as? String == kAXGroupRole else { return [] }
            return radioButtons(in: AX.elements(in: info[kAXChildrenAttribute]), depth: depth - 1)
        }
    }

    /// Brings the window to the front and switches it to one of its tabs.
    @MainActor
    static func select(tab index: Int, of window: WindowInfo, in bar: TabBar?) {
        focus(window)
        guard let bar, bar.buttons.indices.contains(index) else { return }
        AXUIElementPerformAction(bar.buttons[index], kAXPressAction as CFString)
    }

    /// Brings the window to the front, restoring it first if it's minimized.
    @MainActor
    static func focus(_ window: WindowInfo) {
        let running = NSRunningApplication(processIdentifier: window.pid)
        if running?.isHidden == true { running?.unhide() }
        let app = AXUIElementCreateApplication(window.pid)
        AX.set(app, kAXFrontmostAttribute, true)
        if let target = AX.elements(app, kAXWindowsAttribute).first(where: { AX.windowID($0) == window.id }) {
            if AX.bool(target, kAXMinimizedAttribute) == true {
                AX.set(target, kAXMinimizedAttribute, false)
            }
            AXUIElementPerformAction(target, kAXRaiseAction as CFString)
            AX.set(target, kAXMainAttribute, true)
        }
        running?.activate()
    }
}

extension WindowFinder {
    /// Brings an app to the front, showing it first if it's hidden.
    @MainActor
    static func activate(_ pid: pid_t) {
        let running = NSRunningApplication(processIdentifier: pid)
        if running?.isHidden == true { running?.unhide() }
        AX.set(AXUIElementCreateApplication(pid), kAXFrontmostAttribute, true)
        running?.activate()
    }

    /// The Accessibility element of a window.
    @MainActor
    static func element(of window: WindowInfo) -> AXUIElement? {
        let app = AXUIElementCreateApplication(window.pid)
        return AX.elements(app, kAXWindowsAttribute).first { AX.windowID($0) == window.id }
    }

    @MainActor
    static func minimize(_ window: WindowInfo) {
        guard let target = element(of: window) else { return }
        AX.set(target, kAXMinimizedAttribute, true)
    }

    /// Brings the window forward and makes it full screen.
    @MainActor
    static func fullScreen(_ window: WindowInfo) {
        focus(window)
        guard let target = element(of: window) else { return }
        AX.set(target, "AXFullScreen", true)
    }

    /// Clicks a window's close button, so the app can still ask to save.
    @MainActor
    static func close(_ window: WindowInfo) {
        guard let target = element(of: window),
              let button = AX.value(target, kAXCloseButtonAttribute),
              CFGetTypeID(button) == AXUIElementGetTypeID()
        else { return }
        AXUIElementPerformAction(button as! AXUIElement, kAXPressAction as CFString)
    }
}

/// A window's tab bar: what each tab shows, and the button that selects it.
struct TabBar: @unchecked Sendable {
    let tabs: [TabInfo]
    let buttons: [AXUIElement]
}
