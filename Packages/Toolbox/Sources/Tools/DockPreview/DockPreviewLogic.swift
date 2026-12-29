import CoreGraphics
import Foundation

enum DockEdge: Equatable {
    case bottom, left, right

    /// From the Dock's "orientation" setting.
    init(orientation: String?) {
        switch orientation {
        case "left": self = .left
        case "right": self = .right
        default: self = .bottom
        }
    }
}

/// One window of an app, as the window server reports it.
struct WindowInfo: Identifiable, Equatable {
    let id: CGWindowID
    let pid: pid_t
    let title: String
    /// Top-left origin, like the Accessibility API.
    let frame: CGRect
    let isOnScreen: Bool
    /// The window's tabs, if it has two or more. Filled in from the
    /// Accessibility API.
    var tabs: [TabInfo] = []
}

/// Sizes of the preview panel. The view draws with these numbers too, so the
/// panel and its content always agree.
///
/// Tiles come in groups, one per window. Without tabs, all windows share one
/// group and fill a grid. With tabs, each window has its own row of tabs,
/// wrapping onto more rows when it has many.
struct PreviewLayout: Equatable {
    static let padding: CGFloat = 12
    static let spacing: CGFloat = 10
    static let header: CGFloat = 20
    static let caption: CGFloat = 16
    /// Space around each window's tabs, inside its background.
    static let inset: CGFloat = 6
    static let maxWindows = 20

    /// Tiles in each group.
    let groups: [Int]
    let isGrouped: Bool
    let columns: Int
    let tileWidth: CGFloat

    init(groups: [Int], grouped: Bool, maxColumns: Int, tileWidth: CGFloat) {
        self.groups = groups.isEmpty ? [1] : groups.map { max(1, $0) }
        isGrouped = grouped
        let widest = grouped ? self.groups.max() ?? 1 : self.groups.reduce(0, +)
        columns = max(1, min(widest, maxColumns))
        self.tileWidth = tileWidth
    }

    /// A row along a bottom Dock, a narrow column next to a side Dock.
    init(groups: [Int], grouped: Bool, edge: DockEdge, tileWidth: CGFloat) {
        self.init(groups: groups, grouped: grouped, maxColumns: Self.maxColumns(edge), tileWidth: tileWidth)
    }

    /// All windows in one grid, without tabs.
    init(count: Int, edge: DockEdge, tileWidth: CGFloat) {
        self.init(groups: [count], grouped: false, edge: edge, tileWidth: tileWidth)
    }

    static func maxColumns(_ edge: DockEdge) -> Int { edge == .bottom ? 5 : 2 }
    /// Most tiles one window's tabs take up: two full rows.
    static func maxTiles(_ edge: DockEdge) -> Int { maxColumns(edge) * 2 }

    func rows(inGroup tiles: Int) -> Int { (max(1, tiles) + columns - 1) / columns }
    var rows: Int { groups.map(rows(inGroup:)).reduce(0, +) }
    var inset: CGFloat { isGrouped ? Self.inset : 0 }
    var imageHeight: CGFloat { (tileWidth * 0.62).rounded() }
    var tileHeight: CGFloat { imageHeight + 4 + PreviewLayout.caption }

    func groupHeight(_ tiles: Int) -> CGFloat {
        let rows = rows(inGroup: tiles)
        return 2 * inset + CGFloat(rows) * tileHeight + CGFloat(rows - 1) * Self.spacing
    }

    /// Height of all the groups, without the header.
    var contentHeight: CGFloat {
        groups.map(groupHeight).reduce(0, +) + CGFloat(groups.count - 1) * Self.spacing
    }

    var size: CGSize {
        let width = 2 * Self.padding + 2 * inset + CGFloat(columns) * tileWidth + CGFloat(columns - 1) * Self.spacing
        let height = 2 * Self.padding + Self.header + Self.spacing + contentHeight
        return CGSize(width: width, height: height)
    }
}

enum DockPreviewLogic {
    /// Smaller windows are usually palettes, tooltips or hidden helpers.
    static let minimumSide: CGFloat = 80

    /// Picks an app's real windows out of CGWindowListCopyWindowInfo's list,
    /// front to back. Windows on other Spaces and minimized windows are off
    /// screen, so those are kept only if they have a title, which hidden
    /// helper windows rarely have.
    static func windows(from list: [[String: Any]], pid: pid_t) -> [WindowInfo] {
        windows(from: list) { $0 == pid }
    }

    /// The windows on screen, in their own list's front-to-back order,
    /// then the others from the full list.
    static func frontToBack(all: [[String: Any]], onScreen: [[String: Any]]) -> [[String: Any]] {
        let shown = Set(onScreen.compactMap { number($0[kCGWindowNumber as String])?.uint32Value })
        return onScreen + all.filter { !shown.contains(number($0[kCGWindowNumber as String])?.uint32Value ?? 0) }
    }

    /// The same, for every app whose process `includes` accepts.
    static func windows(from list: [[String: Any]], includes: (pid_t) -> Bool) -> [WindowInfo] {
        list.compactMap { info -> WindowInfo? in
            guard let pid = number(info[kCGWindowOwnerPID as String])?.int32Value, includes(pid),
                  number(info[kCGWindowLayer as String])?.intValue == 0,
                  (number(info[kCGWindowAlpha as String])?.doubleValue ?? 1) > 0,
                  let id = number(info[kCGWindowNumber as String])?.uint32Value,
                  let boundsInfo = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsInfo as CFDictionary),
                  bounds.width >= minimumSide, bounds.height >= minimumSide
            else { return nil }
            let title = info[kCGWindowName as String] as? String ?? ""
            let onScreen = number(info[kCGWindowIsOnscreen as String])?.boolValue ?? false
            guard onScreen || !title.isEmpty else { return nil }
            return WindowInfo(id: id, pid: pid, title: title, frame: bounds, isOnScreen: onScreen)
        }
    }

    /// A bundle's path in a form that compares reliably: no trailing slash,
    /// symbolic links resolved, case kept.
    static func bundlePath(_ url: URL) -> String {
        var path = url.standardizedFileURL.resolvingSymlinksInPath().path
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        return path
    }

    private static func number(_ value: Any?) -> NSNumber? {
        value as? NSNumber
    }

    /// How far the panel sits from a Dock icon. The Dock shows the app's name
    /// in a label just past the icon; this close, the panel covers it.
    static let labelCoverGap: CGFloat = 2

    /// Where the panel goes: next to the icon, on the side away from the
    /// Dock, and kept on the icon's screen. All in AppKit coordinates.
    static func panelOrigin(icon: CGRect, panel: CGSize, edge: DockEdge, screen: CGRect,
                            gap: CGFloat = 8, margin: CGFloat = 6) -> CGPoint {
        var origin: CGPoint
        switch edge {
        case .bottom: origin = CGPoint(x: icon.midX - panel.width / 2, y: icon.maxY + gap)
        case .left: origin = CGPoint(x: icon.maxX + gap, y: icon.midY - panel.height / 2)
        case .right: origin = CGPoint(x: icon.minX - gap - panel.width, y: icon.midY - panel.height / 2)
        }
        origin.x = min(max(origin.x, screen.minX + margin), screen.maxX - panel.width - margin)
        origin.y = min(max(origin.y, screen.minY + margin), screen.maxY - panel.height - margin)
        return origin
    }

    /// The panel stays open while the pointer is on the icon, on the panel,
    /// or crossing the gap between them.
    static func shouldStay(mouse: CGPoint, panel: CGRect, icon: CGRect, edge: DockEdge) -> Bool {
        let bridge: CGRect
        switch edge {
        case .bottom:
            bridge = CGRect(x: icon.minX, y: icon.minY, width: icon.width, height: max(0, panel.minY - icon.minY))
        case .left:
            bridge = CGRect(x: icon.minX, y: icon.minY, width: max(0, panel.minX - icon.minX), height: icon.height)
        case .right:
            bridge = CGRect(x: panel.maxX, y: icon.minY, width: max(0, icon.maxX - panel.maxX), height: icon.height)
        }
        return panel.insetBy(dx: -6, dy: -6).contains(mouse) || icon.contains(mouse) || bridge.contains(mouse)
    }

    /// The size to capture a window at so it looks sharp in a tile, in pixels.
    static func captureSize(window: CGSize, tile: CGSize, scale: CGFloat = 2) -> CGSize {
        guard window.width > 0, window.height > 0 else { return .zero }
        let factor = min(tile.width * scale / window.width, tile.height * scale / window.height, scale)
        return CGSize(width: (window.width * factor).rounded(), height: (window.height * factor).rounded())
    }
}
