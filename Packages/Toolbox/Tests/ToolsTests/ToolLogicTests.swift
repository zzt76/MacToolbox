import CoreGraphics
import Foundation
import Testing
import ToolKit
@testable import Tools

// MARK: Mouse Scrolling

@Suite struct Scrolling {
    /// A scroll of 3 lines down and 1 to the side, the way a mouse wheel sends it.
    func wheel() throws -> CGEvent {
        try #require(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 2, wheel1: 3, wheel2: 1, wheel3: 0))
    }

    @Test func mouseIsReversed() throws {
        let event = try wheel()
        let before = event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1)
        #expect(ScrollLogic.reverse(event, lastTouch: 0, vertical: true, horizontal: true))
        #expect(event.getIntegerValueField(.scrollWheelEventDeltaAxis1) == -3)
        #expect(event.getIntegerValueField(.scrollWheelEventDeltaAxis2) == -1)
        #expect(event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1) == -before)
    }

    @Test func onlyTheChosenDirection() throws {
        let event = try wheel()
        ScrollLogic.reverse(event, lastTouch: 0, vertical: true, horizontal: false)
        #expect(event.getIntegerValueField(.scrollWheelEventDeltaAxis1) == -3)
        #expect(event.getIntegerValueField(.scrollWheelEventDeltaAxis2) == 1)
    }

    @Test(arguments: [CGEventField.scrollWheelEventScrollPhase, .scrollWheelEventMomentumPhase])
    func trackpadIsLeftAlone(_ phase: CGEventField) throws {
        let event = try wheel()
        event.setIntegerValueField(phase, value: 1)
        #expect(!ScrollLogic.reverse(event, lastTouch: 0, vertical: true, horizontal: true))
        #expect(event.getIntegerValueField(.scrollWheelEventDeltaAxis1) == 3)
    }

    @Test func fingersOnATrackpadJustBefore() throws {
        let event = try wheel()
        event.timestamp = 10_000_000_000
        #expect(ScrollLogic.source(of: event, lastTouch: event.timestamp - 100_000_000) == .trackpad)
        #expect(ScrollLogic.source(of: event, lastTouch: event.timestamp - 2_000_000_000) == .mouse)
    }
}

// MARK: Dock Previews

@Suite struct DockPreviews {
    func window(_ id: Int, pid: Int = 7, layer: Int = 0, alpha: Double = 1, size: CGFloat = 400,
                title: String? = "Doc", onScreen: Bool = true) -> [String: Any] {
        var info: [String: Any] = [
            kCGWindowNumber as String: NSNumber(value: id),
            kCGWindowOwnerPID as String: NSNumber(value: pid),
            kCGWindowLayer as String: NSNumber(value: layer),
            kCGWindowAlpha as String: NSNumber(value: alpha),
            kCGWindowBounds as String: ["X": 10, "Y": 20, "Width": size, "Height": size] as NSDictionary,
        ]
        if let title { info[kCGWindowName as String] = title }
        if onScreen { info[kCGWindowIsOnscreen as String] = NSNumber(value: true) }
        return info
    }

    @Test func picksTheAppsRealWindows() {
        let list = [
            window(1),
            window(2, pid: 8),                          // another app
            window(3, layer: 25),                       // a menu or status item
            window(4, alpha: 0),                        // invisible
            window(5, size: 20),                        // a tiny helper
            window(6, title: nil, onScreen: false),     // hidden and untitled
            window(7, title: "Other desktop", onScreen: false),
        ]
        let found = DockPreviewLogic.windows(from: list, pid: 7)
        #expect(found.map(\.id) == [1, 7])
        #expect(found[0].frame == CGRect(x: 10, y: 20, width: 400, height: 400))
    }

    @Test func dockEdge() {
        #expect(DockEdge(orientation: nil) == .bottom)
        #expect(DockEdge(orientation: "left") == .left)
        #expect(DockEdge(orientation: "right") == .right)
    }

    @Test func panelSitsAboveABottomDockIcon() {
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let icon = CGRect(x: 480, y: 0, width: 40, height: 40)
        let origin = DockPreviewLogic.panelOrigin(icon: icon, panel: CGSize(width: 200, height: 100), edge: .bottom, screen: screen)
        #expect(origin == CGPoint(x: 400, y: 48))
    }

    @Test func panelStaysOnScreen() {
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let nearEdge = CGRect(x: 0, y: 0, width: 40, height: 40)
        let bottom = DockPreviewLogic.panelOrigin(icon: nearEdge, panel: CGSize(width: 300, height: 100), edge: .bottom, screen: screen)
        #expect(bottom.x == 6)
        let right = CGRect(x: 960, y: 0, width: 40, height: 40)
        let side = DockPreviewLogic.panelOrigin(icon: right, panel: CGSize(width: 300, height: 100), edge: .right, screen: screen)
        #expect(side == CGPoint(x: 652, y: 6))
    }

    @Test func staysWhileCrossingTheGap() {
        let icon = CGRect(x: 480, y: 0, width: 40, height: 40)
        let panel = CGRect(x: 400, y: 48, width: 200, height: 100)
        #expect(DockPreviewLogic.shouldStay(mouse: CGPoint(x: 500, y: 20), panel: panel, icon: icon, edge: .bottom))
        #expect(DockPreviewLogic.shouldStay(mouse: CGPoint(x: 500, y: 44), panel: panel, icon: icon, edge: .bottom))
        #expect(DockPreviewLogic.shouldStay(mouse: CGPoint(x: 410, y: 140), panel: panel, icon: icon, edge: .bottom))
        #expect(!DockPreviewLogic.shouldStay(mouse: CGPoint(x: 410, y: 20), panel: panel, icon: icon, edge: .bottom))
        #expect(!DockPreviewLogic.shouldStay(mouse: CGPoint(x: 500, y: 300), panel: panel, icon: icon, edge: .bottom))
    }

    @Test func layout() {
        let row = PreviewLayout(count: 3, edge: .bottom, tileWidth: 200)
        #expect(row.columns == 3 && row.rows == 1)
        #expect(row.size.width == 644) // 2 × 12 padding + 3 × 200 tiles + 2 × 10 spacing
        let side = PreviewLayout(count: 3, edge: .left, tileWidth: 200)
        #expect(side.columns == 2 && side.rows == 2)
        #expect(PreviewLayout(count: 0, edge: .bottom, tileWidth: 200).columns == 1)
    }

    @Test func captureSizeKeepsTheShape() {
        let size = DockPreviewLogic.captureSize(window: CGSize(width: 1600, height: 900), tile: CGSize(width: 200, height: 124))
        #expect(size == CGSize(width: 400, height: 225))
        // Never larger than the window itself at 2x.
        #expect(DockPreviewLogic.captureSize(window: CGSize(width: 100, height: 100), tile: CGSize(width: 200, height: 124))
            == CGSize(width: 200, height: 200))
        #expect(DockPreviewLogic.captureSize(window: .zero, tile: CGSize(width: 200, height: 124)) == .zero)
    }

    @Test func accessibilityFramesFlipToAppKit() {
        let frame = AX.appKitFrame(CGRect(x: 100, y: 760, width: 40, height: 40), mainScreenHeight: 800)
        #expect(frame == CGRect(x: 100, y: 0, width: 40, height: 40))
    }
}

// MARK: Dock Preview tabs

@Suite struct DockTabs {
    let frame = CGRect(x: 100, y: 50, width: 1000, height: 700)

    func tabs(_ titles: [String], selected: Int = 0) -> [TabInfo] {
        titles.enumerated().map { TabInfo(title: $1, isSelected: $0 == selected) }
    }

    func window(_ id: CGWindowID, _ title: String, onScreen: Bool = true, tabs: [TabInfo] = [],
                frame: CGRect? = nil) -> WindowInfo {
        WindowInfo(id: id, pid: 1, title: title, frame: frame ?? self.frame, isOnScreen: onScreen, tabs: tabs)
    }

    /// Each group as its tiles' (tab index, picture) pairs.
    func shape(_ groups: [PreviewGroup]) -> [[String]] {
        groups.map { $0.tiles.map { "\($0.tabIndex.map(String.init) ?? "w"):\($0.picture.map(String.init) ?? "-")" } }
    }

    @Test func tabBarIsAShortStripAtTheTop() {
        // Chrome's tab strip is only as wide as its tabs.
        #expect(TabLogic.isTabBar(CGRect(x: 114, y: 50, width: 494, height: 41), tabs: 2, window: frame))
        #expect(!TabLogic.isTabBar(CGRect(x: 114, y: 50, width: 494, height: 41), tabs: 1, window: frame))
        // Tabs lower down, or a settings view that holds its content, aren't the window's.
        #expect(!TabLogic.isTabBar(CGRect(x: 100, y: 400, width: 1000, height: 28), tabs: 3, window: frame))
        #expect(!TabLogic.isTabBar(CGRect(x: 120, y: 90, width: 900, height: 500), tabs: 3, window: frame))
        #expect(!TabLogic.isTabBar(nil, tabs: 3, window: frame))
    }

    @Test func searchStaysNearTheTop() {
        #expect(TabLogic.mayHoldTabBar(CGRect(x: 100, y: 50, width: 1000, height: 700), window: frame))
        #expect(TabLogic.mayHoldTabBar(nil, window: frame))
        #expect(!TabLogic.mayHoldTabBar(CGRect(x: 100, y: 400, width: 1000, height: 300), window: frame))
    }

    @Test func windowsWithoutTabsAreOneTileEach() {
        let groups = TabLogic.groups([window(1, "A"), window(2, "B")], accessible: [1, 2], maxTiles: 10)
        #expect(shape(groups) == [["w:1"], ["w:2"]])
        // With no tabs anywhere, they share one grid.
        let arranged = TabLogic.arrange(groups)
        #expect(!arranged.grouped && shape(arranged.groups) == [["w:1", "w:2"]])
        // With tabs, every window keeps its own row.
        let mixed = TabLogic.groups([window(1, "A", tabs: tabs(["A", "B"])), window(2, "C")], accessible: [1, 2], maxTiles: 10)
        #expect(TabLogic.arrange(mixed).grouped && TabLogic.arrange(mixed).groups.count == 2)
    }

    @Test func appleTabsGetTheirHiddenWindowsPictures() {
        // Finder: hidden tabs have the tab's title.
        let windows = [
            window(10, "Documents", tabs: tabs(["Downloads", "Documents", "Desktop"], selected: 1)),
            window(11, "Downloads", onScreen: false),
            window(12, "Desktop", onScreen: false),
            window(13, "Pictures"),                                   // a separate window
            window(14, "Music", onScreen: false),                     // minimized: the API lists it
            window(15, "Desktop", onScreen: false,                    // same title, elsewhere
                   frame: CGRect(x: 0, y: 0, width: 500, height: 500)),
        ]
        let groups = TabLogic.groups(windows, accessible: [10, 13, 14], maxTiles: 10)
        #expect(shape(groups) == [["0:11", "1:10", "2:12"], ["w:13"], ["w:14"], ["w:15"]])
    }

    @Test func hiddenTabsWithOtherTitlesGoInOrder() {
        // Terminal: windows and tabs have different titles.
        let windows = [
            window(20, "user — zsh", tabs: tabs(["~ zsh", "~ zsh", "~ zsh"], selected: 1)),
            window(23, "user — zsh", onScreen: false),
            window(21, "user — zsh", onScreen: false),
        ]
        let groups = TabLogic.groups(windows, accessible: [20], maxTiles: 10)
        #expect(shape(groups) == [["0:21", "1:20", "2:23"]])
    }

    @Test func browserTabsHaveOnlyTheFrontPicture() {
        let windows = [window(1, "Mail", tabs: tabs(["Mail", "News", "Maps"], selected: 2)),
                       window(2, "Docs", tabs: tabs(["Docs", "Notes"]))]
        let groups = TabLogic.groups(windows, accessible: [1, 2], maxTiles: 10)
        #expect(shape(groups) == [["0:-", "1:-", "2:1"], ["0:2", "1:-"]])
        #expect(groups[0].tiles[2].isFrontTab)
    }

    @Test func sameTabBarTwiceKeepsTheOneOnScreen() {
        let list = tabs(["A", "B"])
        let windows = [window(1, "B", onScreen: false, tabs: list), window(2, "A", tabs: list)]
        #expect(TabLogic.groups(windows, accessible: [1, 2], maxTiles: 10).map(\.window.id) == [2])
    }

    @Test func manyTabsEndWithAMoreTile() {
        let window = window(1, "A", tabs: tabs((0..<14).map(String.init), selected: 12))
        let tiles = TabLogic.groups([window], accessible: [1], maxTiles: 10)[0].tiles
        #expect(tiles.count == 10)
        #expect(tiles.compactMap(\.tabIndex) == Array(5...13))
        #expect(tiles.last?.more == 5)
    }

    @Test func longTabListsKeepTheSelectedTab() {
        #expect(TabLogic.rows(for: tabs(["A", "B", "C"]), max: 6) == TabRows(indices: [0, 1, 2], more: 0))
        let many = tabs((0..<10).map(String.init), selected: 8)
        #expect(TabLogic.rows(for: many, max: 6) == TabRows(indices: [5, 6, 7, 8, 9], more: 5))
        #expect(TabLogic.rows(for: tabs((0..<10).map(String.init)), max: 6).indices == [0, 1, 2, 3, 4])
    }

    @Test func selectedValues() {
        #expect(TabLogic.isSelected(NSNumber(value: 1)))
        #expect(TabLogic.isSelected(true))
        #expect(!TabLogic.isSelected(NSNumber(value: 0)))
        #expect(!TabLogic.isSelected("1"))
        #expect(!TabLogic.isSelected(nil))
    }

    @Test func eachWindowGetsItsOwnRows() {
        // Two windows: three tabs, and one tab. Bottom Dock.
        let layout = PreviewLayout(groups: [3, 1], grouped: true, edge: .bottom, tileWidth: 200)
        #expect(layout.columns == 3)
        #expect(layout.rows == 2)
        #expect(layout.size.width == 656) // 2 × 12 + 2 × 6 + 3 × 200 + 2 × 10
        // Seven tabs wrap onto a second row.
        let wide = PreviewLayout(groups: [7], grouped: true, edge: .bottom, tileWidth: 200)
        #expect(wide.columns == 5 && wide.rows == 2)
        // Without tabs, windows share one grid.
        let grid = PreviewLayout(groups: [1, 1, 1], grouped: false, edge: .bottom, tileWidth: 200)
        #expect(grid.columns == 3 && grid.size.width == 644)
    }
}

// MARK: Auto Quit

@Suite struct AutoQuit {
    @Test func firesOnlyWhenTheLastWindowCloses() {
        var tracker = WindowCountTracker()
        // Launched with no window, opens two, closes them, then nothing more.
        let fired = [0, 2, 1, 0, 0].map { tracker.update($0) }
        #expect(fired == [false, false, false, true, false])
    }

    @Test func finderOnlyHides() {
        #expect(AutoQuitLogic.actions(for: "com.apple.finder") == [.hide])
        #expect(AutoQuitLogic.actions(for: "com.apple.Preview") == [.quit, .hide])
        let added = AutoQuitLogic.adding(QuitRule(bundleID: "com.apple.finder", name: "Finder", action: .quit), to: [])
        #expect(added.first?.action == .hide)
    }

    @Test func addingTwiceKeepsOne() {
        let rule = QuitRule(bundleID: "com.apple.Preview", name: "Preview", action: .quit)
        #expect(AutoQuitLogic.adding(rule, to: [rule]).count == 1)
    }

    @Test func whichWindowsCount() {
        #expect(AutoQuitLogic.counts(subrole: "AXStandardWindow"))
        #expect(AutoQuitLogic.counts(subrole: "AXDialog"))
        #expect(!AutoQuitLogic.counts(subrole: "AXFloatingWindow"))
        #expect(!AutoQuitLogic.counts(subrole: nil))
    }

    @Test func rulesSaveAndLoad() throws {
        let suite = "mactoolbox-tests-\(UUID().uuidString)"
        let store = try #require(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }
        let defaults = ToolDefaults("auto-quit", defaults: store)
        defaults.encode(AutoQuitLogic.suggested, "apps")
        #expect(defaults.decode([QuitRule].self, "apps") == AutoQuitLogic.suggested)
        #expect(defaults.bool("on", default: true))
    }
}

// MARK: Keep Awake

@Suite struct KeepAwake {
    @Test func endDate() {
        let start = Date(timeIntervalSince1970: 0)
        #expect(KeepAwakeLogic.endDate(from: start, minutes: 30) == Date(timeIntervalSince1970: 1800))
        #expect(KeepAwakeLogic.endDate(from: start, minutes: 0) == nil)
    }

    @Test func labels() {
        #expect(KeepAwakeLogic.durations.map(KeepAwakeLogic.label)
            == ["15 minutes", "30 minutes", "1 hour", "2 hours", "4 hours", "Until turned off"])
    }
}

// MARK: Search

@Test func sidebarSearch() {
    #expect(ToolSearch.matches("", ["Dock Previews"]))
    #expect(ToolSearch.matches("dock", ["Dock Previews"]))
    #expect(ToolSearch.matches("mouse scroll", ["Mouse Scrolling", "Reverse"]))
    #expect(!ToolSearch.matches("finder zip", ["Finder Menu", "Add your own actions"]))
}

// MARK: Smooth scrolling

@Suite struct Smoothing {
    /// Runs the glide to the end at a frame rate, and returns what it scrolled.
    func glide(_ smoother: inout ScrollSmoother, hz: Double) -> (total: Int, frames: Int) {
        var total = 0, frames = 0
        while !smoother.isIdle && frames < 1000 {
            total += smoother.step(seconds: 1 / hz).dy
            frames += 1
        }
        return (total, frames)
    }

    @Test func scrollsTheWholeDistanceThenStops() {
        var smoother = ScrollSmoother()
        smoother.add(dx: 0, dy: 30)
        let result = glide(&smoother, hz: 120)
        #expect(result.total == 30)
        #expect(result.frames < 40) // about a third of a second at most
    }

    @Test func startsFastAndEasesOut() {
        var smoother = ScrollSmoother(glide: 0.12)
        smoother.add(dx: 0, dy: 100)
        let first = smoother.step(seconds: 1.0 / 120).dy
        for _ in 0..<5 { _ = smoother.step(seconds: 1.0 / 120) }
        let later = smoother.step(seconds: 1.0 / 120).dy
        #expect((26...28).contains(first)) // over a quarter of the way in the first frame
        #expect(later < first && later > 0)
    }

    @Test func glideSetsHowLongItTakes() {
        var quick = ScrollSmoother(glide: 0.06), slow = ScrollSmoother(glide: 0.3)
        quick.add(dx: 0, dy: 60)
        slow.add(dx: 0, dy: 60)
        let quickFrames = glide(&quick, hz: 120).frames
        let slowFrames = glide(&slow, hz: 120).frames
        #expect(quickFrames <= 8)
        #expect(slowFrames > 2 * quickFrames)
    }

    @Test func distanceLabels() {
        #expect(ScrollReverseTool.lines(1) == "1 line")
        #expect(ScrollReverseTool.lines(3) == "3 lines")
        #expect(ScrollReverseTool.lines(2.5) == "2.5 lines")
    }

    @Test func sameDistanceAtAnyFrameRate() {
        var fast = ScrollSmoother(), slow = ScrollSmoother()
        fast.add(dx: 0, dy: -90)
        slow.add(dx: 0, dy: -90)
        #expect(glide(&fast, hz: 120).total == -90)
        #expect(glide(&slow, hz: 60).total == -90)
    }

    @Test func notchesAddUp() {
        var smoother = ScrollSmoother()
        smoother.add(dx: 0, dy: 30)
        _ = smoother.step(seconds: 1.0 / 120)
        smoother.add(dx: 0, dy: 30)
        #expect(smoother.pendingY > 30)
    }

    @Test func turningBackStopsTheGlide() {
        var smoother = ScrollSmoother()
        smoother.add(dx: 0, dy: 100)
        _ = smoother.step(seconds: 1.0 / 120)
        smoother.add(dx: 0, dy: -10)
        #expect(smoother.pendingY == -10)
    }

    @Test func bothDirectionsAtOnce() {
        var smoother = ScrollSmoother()
        smoother.add(dx: 12, dy: -7)
        var x = 0, y = 0
        while !smoother.isIdle {
            let step = smoother.step(seconds: 1.0 / 120)
            x += step.dx
            y += step.dy
        }
        #expect(x == 12 && y == -7)
    }
}

@Suite struct NotchDistance {
    @Test func everyClickTheSameWithoutSpeedUp() {
        // A slow click and a fast one that macOS sped up to 4 lines.
        #expect(ScrollLogic.smoothDistance(lines: 1, points: 10, linesPerNotch: 3, accelerate: false) == 30)
        #expect(ScrollLogic.smoothDistance(lines: 4, points: 40, linesPerNotch: 3, accelerate: false) == 30)
        #expect(ScrollLogic.smoothDistance(lines: -2, points: -20, linesPerNotch: 3, accelerate: false) == -30)
    }

    @Test func speedUpFollowsMacOS() {
        #expect(ScrollLogic.smoothDistance(lines: 4, points: 40, linesPerNotch: 3, accelerate: true) == 120)
    }

    @Test func noMovementStaysStill() {
        #expect(ScrollLogic.smoothDistance(lines: 0, points: 0, linesPerNotch: 3, accelerate: false) == 0)
        // Some wheels report less than a line.
        #expect(ScrollLogic.smoothDistance(lines: 0, points: 4, linesPerNotch: 3, accelerate: false) == 30)
    }
}
