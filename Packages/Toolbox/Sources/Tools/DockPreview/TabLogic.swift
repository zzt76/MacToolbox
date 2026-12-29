import CoreGraphics
import Foundation

/// One tab of a window, as its tab bar shows it.
struct TabInfo: Equatable {
    let title: String
    let isSelected: Bool
}

/// Which tabs a row shows. `indices` point into the window's tabs, and
/// `more` counts the tabs left out.
struct TabRows: Equatable {
    let indices: [Int]
    let more: Int
}

/// One tile in the preview panel: a window, or one tab of a window.
struct PreviewTile: Identifiable, Equatable {
    /// The window to bring forward.
    let window: WindowInfo
    /// The tab to switch to, or nil for the window as it is.
    let tabIndex: Int?
    let title: String
    /// The window whose picture shows this tile, if there is one.
    let picture: CGWindowID?
    /// The tab in front of its window.
    let isFrontTab: Bool
    /// More than zero for the tile that stands for tabs left out.
    var more = 0

    var id: String { "\(window.pid)-\(window.id)-\(tabIndex ?? -1)-\(more)" }
}

/// The tiles of one window: one for each tab, or a single one.
struct PreviewGroup: Identifiable, Equatable {
    let window: WindowInfo
    let tiles: [PreviewTile]
    var id: CGWindowID { window.id }
}

enum TabLogic {
    /// A tab bar sits within this distance of the window's top edge.
    static let topBand: CGFloat = 160
    /// Taller than this, a tab group holds its own content, like a settings
    /// view, and isn't a tab bar.
    static let maxBarHeight: CGFloat = 80

    /// Whether a tab group is the window's own tab bar, rather than tabs
    /// inside the window, such as a settings view. It needs two tabs or more,
    /// and is a short strip near the top. Frames are in screen points,
    /// top-left origin, like the Accessibility API.
    static func isTabBar(_ frame: CGRect?, tabs: Int, window: CGRect) -> Bool {
        guard tabs >= 2, let frame else { return false }
        return frame.minY >= window.minY - 2
            && frame.minY <= window.minY + topBand
            && frame.height <= maxBarHeight
    }

    /// Whether to look inside an element for the tab bar: only if it reaches
    /// into the top of the window. An element with no frame is searched.
    static func mayHoldTabBar(_ frame: CGRect?, window: CGRect) -> Bool {
        guard let frame, frame.width > 0 || frame.height > 0 else { return true }
        return frame.minY <= window.minY + topBand && frame.maxY >= window.minY
    }

    /// Accessibility roles that never hold a window's tab bar, so the search
    /// skips them. Web pages and long lists hold thousands of elements.
    static let skippedRoles: Set<String> = [
        "AXWebArea", "AXScrollArea", "AXTable", "AXOutline", "AXList", "AXBrowser",
        "AXTextArea", "AXTextField", "AXStaticText", "AXImage", "AXButton", "AXMenuButton",
        "AXPopUpButton", "AXCheckBox", "AXSlider", "AXMenuBar", "AXMenu",
    ]

    /// Puts an app's windows into groups, one per window, with a tile for
    /// each tab.
    ///
    /// Apple's own tabs (Finder, Preview, Terminal) are each a separate
    /// window, and only the front one is on screen or known to the
    /// Accessibility API. The others become tabs of the window in front, and
    /// their pictures show those tabs. A hidden tab is an off-screen window
    /// with the same frame that the Accessibility API doesn't list. It's
    /// matched to a tab by title, or else in order, if the counts agree.
    /// Browsers draw only the front tab, so their other tabs have no picture.
    ///
    /// `accessible` lists the windows the Accessibility API knows.
    static func groups(_ windows: [WindowInfo], accessible: Set<CGWindowID>, maxTiles: Int) -> [PreviewGroup] {
        var claimed = Set<CGWindowID>()
        var done = Set<CGWindowID>()
        var pictures: [CGWindowID: [Int: CGWindowID]] = [:]

        // Windows on screen first, so they hold their tabs rather than a copy.
        let tabbed = windows.filter { $0.tabs.count >= 2 }
        for window in tabbed.filter(\.isOnScreen) + tabbed.filter({ !$0.isOnScreen }) {
            guard !claimed.contains(window.id) else { continue }
            done.insert(window.id)
            let titles = window.tabs.map(\.title)
            let hidden = windows.filter { other in
                !done.contains(other.id) && !claimed.contains(other.id) && !other.isOnScreen
                    && sameFrame(other.frame, window.frame)
                    && ((other.tabs.isEmpty && !accessible.contains(other.id)) || other.tabs.map(\.title) == titles)
            }.prefix(window.tabs.count - 1)
            claimed.formUnion(hidden.map(\.id))
            pictures[window.id] = match(tabs: window.tabs, front: window.id, hidden: Array(hidden))
        }

        return windows.filter { !claimed.contains($0.id) }.map { window in
            guard window.tabs.count >= 2 else {
                let tile = PreviewTile(window: window, tabIndex: nil, title: window.title,
                                       picture: window.id, isFrontTab: false)
                return PreviewGroup(window: window, tiles: [tile])
            }
            let rows = rows(for: window.tabs, max: maxTiles)
            var tiles = rows.indices.map { index in
                PreviewTile(window: window, tabIndex: index, title: window.tabs[index].title,
                            picture: pictures[window.id]?[index], isFrontTab: window.tabs[index].isSelected)
            }
            if rows.more > 0 {
                tiles.append(PreviewTile(window: window, tabIndex: nil, title: "\(rows.more) more tabs",
                                         picture: nil, isFrontTab: false, more: rows.more))
            }
            return PreviewGroup(window: window, tiles: tiles)
        }
    }

    /// When no window has tabs, all windows share one grid, so they go in
    /// one group. Otherwise each window keeps its own rows.
    static func arrange(_ groups: [PreviewGroup]) -> (groups: [PreviewGroup], grouped: Bool) {
        guard !groups.contains(where: { $0.window.tabs.count >= 2 }), let first = groups.first
        else { return (groups, true) }
        return ([PreviewGroup(window: first.window, tiles: groups.flatMap(\.tiles))], false)
    }

    /// Which window shows each tab: the front tab is the window itself; the
    /// others are hidden windows matched by title, then in order.
    static func match(tabs: [TabInfo], front: CGWindowID, hidden: [WindowInfo]) -> [Int: CGWindowID] {
        var result: [Int: CGWindowID] = [:]
        if let selected = tabs.firstIndex(where: \.isSelected) { result[selected] = front }
        var left = hidden
        for index in tabs.indices where result[index] == nil {
            if let found = left.firstIndex(where: { $0.title == tabs[index].title }) {
                result[index] = left.remove(at: found).id
            }
        }
        // Tabs are usually in the order they were opened, and macOS numbers
        // windows in that order too.
        let open = tabs.indices.filter { result[$0] == nil }
        if open.count == left.count {
            for (index, window) in zip(open, left.sorted { $0.id < $1.id }) { result[index] = window.id }
        }
        return result
    }

    private static func sameFrame(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) <= 2 && abs(a.minY - b.minY) <= 2
            && abs(a.width - b.width) <= 2 && abs(a.height - b.height) <= 2
    }

    /// The tabs to show: all of them if they fit, otherwise a run that
    /// includes the selected tab, and one tile counting the rest.
    static func rows(for tabs: [TabInfo], max: Int) -> TabRows {
        guard tabs.count > max else { return TabRows(indices: Array(tabs.indices), more: 0) }
        let shown = Swift.max(1, max - 1)
        let selected = tabs.firstIndex(where: \.isSelected) ?? 0
        let start = min(Swift.max(0, selected - shown / 2), tabs.count - shown)
        return TabRows(indices: Array(start..<start + shown), more: tabs.count - shown)
    }

    /// Reads whether a tab is selected from its Accessibility value, which
    /// apps give as a number or a boolean.
    static func isSelected(_ value: Any?) -> Bool {
        switch value {
        case let number as NSNumber: return number.intValue != 0
        case let flag as Bool: return flag
        default: return false
        }
    }
}
