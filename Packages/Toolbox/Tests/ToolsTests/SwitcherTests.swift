import CoreGraphics
import Foundation
import Testing
@testable import Tools

// MARK: Window Switcher

@Suite struct SwitcherKeyPresses {
    func keys(apps: Bool = true, windows: Bool = true) -> SwitcherKeys {
        var keys = SwitcherKeys()
        keys.appsOn = apps
        keys.windowsOn = windows
        return keys
    }

    @Test func commandTabOpensTheAppSwitcher() {
        var keys = keys()
        let outcome = keys.keyDown(KeyCode.tab, command: true, shift: false, other: false)
        #expect(outcome == .take(.open(.apps, backward: false)))
        #expect(keys.open == .apps)
        // Tab again moves on; Shift goes back.
        #expect(keys.keyDown(KeyCode.tab, command: true, shift: false, other: false) == .take(.step(1)))
        #expect(keys.keyDown(KeyCode.tab, command: true, shift: true, other: false) == .take(.step(-1)))
    }

    @Test func commandShiftTabOpensBackward() {
        var keys = keys()
        #expect(keys.keyDown(KeyCode.tab, command: true, shift: true, other: false) == .take(.open(.apps, backward: true)))
    }

    @Test func letGoOfCommandSwitches() {
        var keys = keys()
        _ = keys.keyDown(KeyCode.tab, command: true, shift: false, other: false)
        // Shift going up while Command stays down changes nothing.
        #expect(keys.flagsChanged(command: true) == .pass)
        #expect(keys.flagsChanged(command: false) == SwitcherKeys.Outcome(command: .commit, swallow: false))
        #expect(keys.open == nil)
        #expect(keys.flagsChanged(command: false) == .pass)
    }

    @Test func keyAboveTabOpensTheWindowSwitcher() {
        var keys = keys()
        #expect(keys.keyDown(KeyCode.grave, command: true, shift: false, other: false) == .take(.open(.windows, backward: false)))
        #expect(keys.keyDown(KeyCode.grave, command: true, shift: false, other: false) == .take(.step(1)))
        #expect(keys.keyDown(KeyCode.grave, command: true, shift: true, other: false) == .take(.step(-1)))
    }

    @Test func keyAboveTabGoesBackInTheAppSwitcher() {
        var keys = keys()
        _ = keys.keyDown(KeyCode.tab, command: true, shift: false, other: false)
        #expect(keys.keyDown(KeyCode.grave, command: true, shift: false, other: false) == .take(.step(-1)))
    }

    @Test func switchedOffShortcutsPassThrough() {
        var keys = keys(apps: false, windows: false)
        #expect(keys.keyDown(KeyCode.tab, command: true, shift: false, other: false) == .pass)
        #expect(keys.keyDown(KeyCode.grave, command: true, shift: false, other: false) == .pass)
        var appsOnly = self.keys(windows: false)
        #expect(appsOnly.keyDown(KeyCode.grave, command: true, shift: false, other: false) == .pass)
    }

    @Test func otherShortcutsPassThrough() {
        var keys = keys()
        // Command-Option-Tab, plain Tab, and Command-C.
        #expect(keys.keyDown(KeyCode.tab, command: true, shift: false, other: true) == .pass)
        #expect(keys.keyDown(KeyCode.tab, command: false, shift: false, other: false) == .pass)
        #expect(keys.keyDown(8, command: true, shift: false, other: false) == .pass)
        #expect(keys.keyUp() == .pass)
    }

    @Test func keysWhileChoosing() {
        var keys = keys()
        _ = keys.keyDown(KeyCode.tab, command: true, shift: false, other: false)
        #expect(keys.keyDown(KeyCode.left, command: true, shift: false, other: false) == .take(.step(-1)))
        #expect(keys.keyDown(KeyCode.down, command: true, shift: false, other: false) == .take(.vertical(1)))
        #expect(keys.keyDown(KeyCode.q, command: true, shift: false, other: false) == .take(.quitApp))
        #expect(keys.keyDown(KeyCode.w, command: true, shift: false, other: false) == .take(.closeWindow))
        // Anything else is kept from the app in front.
        #expect(keys.keyDown(8, command: true, shift: false, other: false) == .take(nil))
        #expect(keys.keyUp() == .take(nil))
        #expect(keys.keyDown(KeyCode.escape, command: true, shift: false, other: false) == .take(.cancel))
        #expect(keys.open == nil)
    }

    @Test func returnSwitchesAtOnce() {
        var keys = keys()
        _ = keys.keyDown(KeyCode.grave, command: true, shift: false, other: false)
        #expect(keys.keyDown(KeyCode.returnKey, command: true, shift: false, other: false) == .take(.commit))
        #expect(keys.open == nil)
    }

    @Test func otherKeyboards() {
        // On some keyboards the key above Tab has another code.
        var keys = keys()
        keys.aboveTabKey = 10
        #expect(keys.keyDown(10, command: true, shift: false, other: false) == .take(.open(.windows, backward: false)))
    }
}

@Suite struct SwitcherSelection {
    @Test func wrapsAround() {
        #expect(SwitcherLogic.wrap(2, by: 1, count: 3) == 0)
        #expect(SwitcherLogic.wrap(0, by: -1, count: 3) == 2)
        #expect(SwitcherLogic.wrap(0, by: 1, count: 0) == 0)
    }

    @Test func opensOnTheNextOne() {
        #expect(SwitcherLogic.firstSelection(count: 4, current: 0, backward: false) == 1)
        #expect(SwitcherLogic.firstSelection(count: 4, current: 0, backward: true) == 3)
        #expect(SwitcherLogic.firstSelection(count: 1, current: 0, backward: false) == 0)
        // Nothing in front, such as the desktop: the first app.
        #expect(SwitcherLogic.firstSelection(count: 4, current: nil, backward: false) == 0)
        #expect(SwitcherLogic.firstSelection(count: 4, current: nil, backward: true) == 3)
    }

    @Test func positionsInAGrid() {
        let flat = SwitcherLogic.positions(groups: [5], columns: 3)
        #expect(flat.map(\.row) == [0, 0, 0, 1, 1])
        #expect(flat.map(\.column) == [0, 1, 2, 0, 1])
        // Each window's tabs start a new row.
        let grouped = SwitcherLogic.positions(groups: [2, 4], columns: 3)
        #expect(grouped.map(\.row) == [0, 0, 1, 1, 1, 2])
    }

    @Test func upAndDown() {
        let positions = SwitcherLogic.positions(groups: [5], columns: 3)
        #expect(SwitcherLogic.vertical(from: 1, by: 1, positions: positions) == 4)
        // No tile below the third column: the nearest one.
        #expect(SwitcherLogic.vertical(from: 2, by: 1, positions: positions) == 4)
        #expect(SwitcherLogic.vertical(from: 4, by: -1, positions: positions) == 1)
        // Stays at the top.
        #expect(SwitcherLogic.vertical(from: 0, by: -1, positions: positions) == 0)
    }
}

@Suite struct SwitcherCards {
    let screen = CGSize(width: 1400, height: 800)

    @Test func eightCardsGoFourAndFour() {
        let layout = CardLayout.make(groups: [Array(repeating: 1.6, count: 8)], pictureHeight: 140, maxSize: screen)
        #expect(layout.rows == [0, 0, 0, 0, 1, 1, 1, 1])
        #expect(layout.pictureHeight == 140)
    }

    @Test func fewCardsStayInOneRow() {
        let layout = CardLayout.make(groups: [[1.6, 1.6, 1.6]], pictureHeight: 140, maxSize: screen)
        #expect(layout.rows == [0, 0, 0])
        #expect(layout.size.height == 2 * CardLayout.padding + layout.cardHeight)
    }

    @Test func cardsFollowTheirWindowsShape() {
        let layout = CardLayout.make(groups: [[2, 0.75]], pictureHeight: 140, maxSize: screen)
        #expect(layout.frames[0].width == 280 + 2 * CardLayout.inset)
        // Narrow windows still leave room for a title.
        #expect(layout.frames[1].width == CardLayout.minCardWidth)
        #expect(layout.frames[0].height == layout.frames[1].height)
    }

    @Test func rowsAreCentered() {
        let layout = CardLayout.make(groups: [Array(repeating: 1.6, count: 7)], pictureHeight: 140, maxSize: screen)
        #expect(layout.rows == [0, 0, 0, 0, 1, 1, 1])
        let top = layout.frames[0...3].map(\.midX).reduce(0, +) / 4
        let bottom = layout.frames[4...6].map(\.midX).reduce(0, +) / 3
        #expect(abs(top - bottom) <= 1)
    }

    @Test func cardsNeverOverlapAndStayInside() {
        let layout = CardLayout.make(groups: [[1.6, 0.6, 2.4, 1.3, 1.0, 1.8, 1.6, 1.2, 0.9]], pictureHeight: 200, maxSize: screen)
        let inside = CGRect(origin: .zero, size: layout.size).insetBy(dx: CardLayout.padding - 1, dy: CardLayout.padding - 1)
        for (index, frame) in layout.frames.enumerated() {
            #expect(inside.contains(frame))
            for other in layout.frames[(index + 1)...] {
                #expect(!frame.insetBy(dx: -CardLayout.spacing / 2 + 1, dy: -CardLayout.spacing / 2 + 1).intersects(other))
            }
        }
    }

    @Test func manyCardsShrinkToFit() {
        let layout = CardLayout.make(groups: [Array(repeating: 1.6, count: 40)], pictureHeight: 200, maxSize: screen)
        #expect(layout.pictureHeight < 200)
        #expect(layout.size.height <= screen.height)
        #expect(layout.size.width <= screen.width)
    }

    @Test func eachWindowsTabsStartARow() {
        let layout = CardLayout.make(groups: [[1.6, 1.6], [1.6]], pictureHeight: 140, maxSize: screen)
        #expect(layout.rows == [0, 0, 1])
    }

    @Test func evenSplits() {
        #expect(CardLayout.split(8, rows: 2) == [4, 4])
        #expect(CardLayout.split(7, rows: 2) == [4, 3])
        #expect(CardLayout.split(10, rows: 3) == [4, 3, 3])
    }

    @Test func upAndDownFollowTheCards() {
        let layout = CardLayout.make(groups: [Array(repeating: 1.6, count: 8)], pictureHeight: 140, maxSize: screen)
        #expect(SwitcherLogic.vertical(from: 1, by: 1, positions: layout.positions) == 5)
    }
}

@Suite struct SwitcherApps {
    func window(_ id: CGWindowID, pid: pid_t, onScreen: Bool = true) -> WindowInfo {
        WindowInfo(id: id, pid: pid, title: "w\(id)", frame: CGRect(x: 0, y: 0, width: 500, height: 400), isOnScreen: onScreen)
    }

    @Test func mostRecentFirst() {
        let order = SwitcherLogic.appOrder(recent: [3, 9], windowOwners: [1, 1, 3, 2], running: [1, 2, 3, 4])
        // 9 has quit.
        #expect(order == [3, 1, 2, 4])
    }

    @Test func oneTilePerAppShowingItsFrontWindow() {
        let windows = [window(10, pid: 1, onScreen: false), window(11, pid: 1), window(20, pid: 2, onScreen: false)]
        let tiles = SwitcherLogic.appTiles(order: [1, 2, 3], names: [1: "One", 2: "Two", 3: "Three"], windows: windows, windowless: true)
        #expect(tiles.map(\.title) == ["One", "Two", "Three"])
        // On screen first, then a minimized one, then none.
        #expect(tiles.map(\.picture) == [11, 20, nil])
        #expect(Set(tiles.map(\.id)).count == 3)
    }

    @Test func appsWithNoWindowsAreLeftOut() {
        let windows = [window(10, pid: 1), window(20, pid: 2, onScreen: false)]
        // 3 has no windows at all, like Finder showing only the desktop.
        let tiles = SwitcherLogic.appTiles(order: [3, 1, 2], names: [:], windows: windows)
        #expect(tiles.map(\.window.pid) == [1, 2])
    }

    @Test func frontTileIsTheFrontTab() {
        let tabs = [TabInfo(title: "a", isSelected: false), TabInfo(title: "b", isSelected: true)]
        var front = window(1, pid: 1)
        front.tabs = tabs
        let groups = TabLogic.groups([front, window(2, pid: 1)], accessible: [1, 2], maxTiles: 10)
        #expect(SwitcherLogic.current(in: groups) == 1)
        let hidden = TabLogic.groups([window(3, pid: 1, onScreen: false)], accessible: [], maxTiles: 10)
        #expect(SwitcherLogic.current(in: hidden) == nil)
    }

    @Test func hiddenTabsBeforeTheSearch() {
        let front = window(1, pid: 1)
        let tab = window(2, pid: 1, onScreen: false)
        let minimized = WindowInfo(id: 3, pid: 1, title: "m", frame: CGRect(x: 50, y: 50, width: 300, height: 200), isOnScreen: false)
        let otherApp = window(4, pid: 2, onScreen: false)
        #expect(SwitcherLogic.likelyHiddenTabs([front, tab, minimized, otherApp]) == [2])
    }

    @Test func cardShapes() {
        #expect(SwitcherLogic.aspect(of: SwitcherLogic.appTiles(order: [1], names: [:], windows: [window(1, pid: 1)])[0]) == 1.25)
        // No window: a usual window's shape.
        #expect(SwitcherLogic.aspect(of: SwitcherLogic.appTiles(order: [9], names: [:], windows: [], windowless: true)[0]) == 1.6)
    }

    @Test func removingTiles() {
        let groups = TabLogic.groups([window(1, pid: 1), window(2, pid: 1)], accessible: [], maxTiles: 10)
        let left = SwitcherLogic.removing([groups[0].tiles[0].id], from: groups)
        #expect(left.map(\.window.id) == [2])
    }
}

@Suite struct PictureCache {
    @Test func dropsTheLeastRecentlyUsed() {
        let used: [CGWindowID: UInt64] = [1: 5, 2: 1, 3: 9, 4: 2]
        #expect(Set(WindowPicturesLogic.evict(used: used, limit: 2)) == [2, 4])
        #expect(WindowPicturesLogic.evict(used: used, limit: 4).isEmpty)
    }
}

@Suite struct SharedLayout {
    @Test func columnsCanBeChosen() {
        let layout = PreviewLayout(groups: [9], grouped: false, maxColumns: 4, tileWidth: 150)
        #expect(layout.columns == 4)
        #expect(layout.rows == 3)
        #expect(PreviewLayout(groups: [2], grouped: false, maxColumns: 0, tileWidth: 150).columns == 1)
    }

    @Test func touchesAreReadAgainBeforeTheyExpire() {
        let memory = ScrollLogic.touchMemory
        #expect(ScrollLogic.touchIsFresh(now: 1_000 + memory / 4, lastTouch: 1_000))
        #expect(!ScrollLogic.touchIsFresh(now: 1_000 + memory / 2, lastTouch: 1_000))
        #expect(!ScrollLogic.touchIsFresh(now: 5, lastTouch: 0))
    }
}

@Suite struct DirectPictures {
    func picture(width: Int, height: Int, striped: Bool) throws -> CGImage {
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        if striped {
            context.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: width, height: height / 2))
        }
        return try #require(context.makeImage())
    }

    @Test func shrinksToFitKeepingTheShape() throws {
        let big = try picture(width: 2000, height: 1000, striped: true)
        let small = try #require(PrivateCapture.scaled(big, toFit: CGSize(width: 400, height: 400)))
        #expect(small.width == 400 && small.height == 200)
        // Never enlarged.
        let tiny = try picture(width: 100, height: 50, striped: true)
        #expect(PrivateCapture.scaled(tiny, toFit: CGSize(width: 400, height: 400))?.width == 100)
    }

    @Test func spotsBlankPictures() throws {
        #expect(PrivateCapture.isBlank(try picture(width: 200, height: 100, striped: false)))
        #expect(!PrivateCapture.isBlank(try picture(width: 200, height: 100, striped: true)))
    }
}

@Suite struct SwitcherExtras {
    func tile(window id: CGWindowID, tabIndex: Int? = nil, tabs: [TabInfo] = [], more: Int = 0) -> PreviewTile {
        let window = WindowInfo(id: id, pid: 1, title: "w", frame: CGRect(x: 0, y: 0, width: 800, height: 500),
                                isOnScreen: true, tabs: tabs)
        return PreviewTile(window: window, tabIndex: tabIndex, title: "t", picture: id, isFrontTab: false, more: more)
    }

    @Test func cardButtons() {
        #expect(SwitcherLogic.actions(for: tile(window: 5)) == [.quit, .close, .minimize, .fullScreen])
        // Closing a tab's window would close its other tabs.
        let tabs = [TabInfo(title: "a", isSelected: true), TabInfo(title: "b", isSelected: false)]
        #expect(SwitcherLogic.actions(for: tile(window: 5, tabIndex: 1, tabs: tabs)) == [.quit, .minimize, .fullScreen])
        // An app with no window can only quit; the "more tabs" card has none.
        #expect(SwitcherLogic.actions(for: tile(window: 0)) == [.quit])
        #expect(SwitcherLogic.actions(for: tile(window: 5, more: 3)).isEmpty)
    }

    func tabTiles(window id: CGWindowID, count: Int, front: Int) -> [PreviewTile] {
        let tabs = (0..<count).map { TabInfo(title: "\($0)", isSelected: $0 == front) }
        let window = WindowInfo(id: id, pid: 1, title: "w", frame: CGRect(x: 0, y: 0, width: 800, height: 500),
                                isOnScreen: true, tabs: tabs)
        return (0..<count).map { PreviewTile(window: window, tabIndex: $0, title: "\($0)", picture: id, isFrontTab: $0 == front) }
    }

    @Test func oneWindowWithTabsGoesToTheNextTab() {
        // One window, tabs 0 1 2 with 0 in front. Before the tabs were
        // found, a quick press or extra steps all stayed on that window.
        let tiles = tabTiles(window: 7, count: 3, front: 0)
        let only = tile(window: 7)
        #expect(SwitcherLogic.selectionWithTabs(tiles: tiles, current: 0, backward: false,
                                                moved: false, steps: 0, windowsBefore: 1, chosen: only) == 1)
        // Two presses of ` go two tabs along, Shift goes back.
        #expect(SwitcherLogic.selectionWithTabs(tiles: tiles, current: 0, backward: false,
                                                moved: true, steps: 1, windowsBefore: 1, chosen: only) == 2)
        #expect(SwitcherLogic.selectionWithTabs(tiles: tiles, current: 0, backward: true,
                                                moved: false, steps: 0, windowsBefore: 1, chosen: only) == 2)
    }

    @Test func severalWindowsKeepTheChosenWindow() {
        let tiles = tabTiles(window: 7, count: 3, front: 1) + [tile(window: 8)]
        #expect(SwitcherLogic.selectionWithTabs(tiles: tiles, current: 1, backward: false,
                                                moved: true, steps: 1, windowsBefore: 2, chosen: tile(window: 8)) == 3)
        // Stepped back to the front window: its front tab.
        #expect(SwitcherLogic.selectionWithTabs(tiles: tiles, current: 1, backward: false,
                                                moved: true, steps: 2, windowsBefore: 2, chosen: tile(window: 7)) == 1)
    }

    func entry(_ id: CGWindowID, onScreen: Bool, frame: CGRect) -> [String: Any] {
        [kCGWindowNumber as String: NSNumber(value: id), kCGWindowOwnerPID as String: NSNumber(value: 1),
         kCGWindowLayer as String: NSNumber(value: 0), kCGWindowName as String: "zsh",
         kCGWindowIsOnscreen as String: NSNumber(value: onScreen),
         kCGWindowBounds as String: frame.dictionaryRepresentation as NSDictionary]
    }

    @Test func windowsInFrontComeFirst() {
        // As macOS listed VS Code after switching to its second window: the
        // full list still had the old front window first.
        let frame = CGRect(x: 0, y: 33, width: 1445, height: 949)
        let all = [entry(3087, onScreen: true, frame: frame), entry(3086, onScreen: true, frame: frame),
                   entry(3090, onScreen: false, frame: frame)]
        let shown = [entry(3086, onScreen: true, frame: frame), entry(3087, onScreen: true, frame: frame)]
        let list = DockPreviewLogic.frontToBack(all: all, onScreen: shown)
        #expect(DockPreviewLogic.windows(from: list, pid: 1).map(\.id) == [3086, 3087, 3090])
    }

    @Test func terminalTabsDontHideTheFrontWindow() {
        // As Terminal listed them after switching to its first tab: two
        // hidden tabs first, then the tab in front, then another window.
        let frame = CGRect(x: 326, y: 265, width: 860, height: 535)
        let other = CGRect(x: 297, y: 236, width: 860, height: 499)
        let all = [entry(5622, onScreen: false, frame: frame), entry(5620, onScreen: false, frame: frame),
                   entry(5618, onScreen: true, frame: frame), entry(5615, onScreen: true, frame: other)]
        let shown = [entry(5618, onScreen: true, frame: frame), entry(5615, onScreen: true, frame: other)]
        var windows = DockPreviewLogic.windows(from: DockPreviewLogic.frontToBack(all: all, onScreen: shown), pid: 1)
        #expect(windows.map(\.id) == [5618, 5615, 5622, 5620])
        windows[0].tabs = (0..<3).map { TabInfo(title: "~ — -zsh", isSelected: $0 == 0) }
        let groups = TabLogic.arrange(TabLogic.groups(windows, accessible: [5618, 5615], maxTiles: 12)).groups
        #expect(groups.map(\.window.id) == [5618, 5615])
        let current = SwitcherLogic.current(in: groups)
        #expect(current == 0)
        // Next is the second tab, not where you are.
        #expect(SwitcherLogic.firstSelection(count: 4, current: current, backward: false) == 1)
    }

    @Test func quickPressWaitsOnlyWhenItWouldChangeNothing() {
        #expect(SwitcherLogic.shouldWaitForTabs(tabsPending: true, selection: 0, current: 0))
        #expect(!SwitcherLogic.shouldWaitForTabs(tabsPending: true, selection: 1, current: 0))
        #expect(!SwitcherLogic.shouldWaitForTabs(tabsPending: false, selection: 0, current: 0))
        // No window in front, such as when all are minimized: switch at once.
        #expect(!SwitcherLogic.shouldWaitForTabs(tabsPending: true, selection: 0, current: nil))
    }

    @Test func minimizeKey() {
        var keys = SwitcherKeys()
        keys.appsOn = true
        _ = keys.keyDown(KeyCode.tab, command: true, shift: false, other: false)
        #expect(keys.keyDown(KeyCode.m, command: true, shift: false, other: false) == .take(.minimize))
    }

    @Test func sizes() {
        #expect(SwitcherSize.auto.pictureHeight == nil)
        #expect(SwitcherSize.medium.pictureHeight == 140)
        #expect(SwitcherLogic.autoPictureHeight(screen: CGSize(width: 1512, height: 982)) == 275)
        #expect(SwitcherLogic.autoPictureHeight(screen: CGSize(width: 3000, height: 2000)) == 320)
    }

    @Test func autoSizeGrowsForFewAndShrinksForMany() {
        let screen = CGSize(width: 1512, height: 900)
        let layouts = (1...40).map { SwitcherLogic.autoLayout(groups: [Array(repeating: 1.6, count: $0)], screen: screen) }
        #expect(layouts[2].rows == [0, 0, 0])
        // More windows take more rows; cards never grow when one is added.
        #expect(Set(layouts[29].rows).count > Set(layouts[11].rows).count)
        for (fewer, more) in zip(layouts, layouts.dropFirst()) {
            #expect(more.pictureHeight <= fewer.pictureHeight)
        }
        let limit = SwitcherLogic.panelLimit(screen: screen)
        for layout in layouts {
            #expect(layout.size.width <= limit.width && layout.size.height <= limit.height)
        }
    }
}

@Suite struct SwitcherScreens {
    let left = CGRect(x: 0, y: 0, width: 1512, height: 982)
    let right = CGRect(x: 1512, y: 0, width: 2560, height: 1440)

    @Test func screenWithMostOfTheWindow() {
        #expect(SwitcherLogic.screenIndex(for: CGRect(x: 200, y: 100, width: 800, height: 600), screens: [left, right]) == 0)
        #expect(SwitcherLogic.screenIndex(for: CGRect(x: 2000, y: 100, width: 800, height: 600), screens: [left, right]) == 1)
        // Across both: the one with more of it.
        #expect(SwitcherLogic.screenIndex(for: CGRect(x: 1400, y: 100, width: 800, height: 600), screens: [left, right]) == 1)
        // Off every screen.
        #expect(SwitcherLogic.screenIndex(for: CGRect(x: -3000, y: 0, width: 100, height: 100), screens: [left, right]) == nil)
    }
}
