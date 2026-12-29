import CoreGraphics
import Foundation

enum SwitcherMode: Equatable, Sendable {
    /// Command-Tab: one tile for each app.
    case apps
    /// Command-`: the front app's windows, with a tile for each tab.
    case windows
}

/// What a key press asks the switcher to do.
enum SwitcherCommand: Equatable, Sendable {
    case open(SwitcherMode, backward: Bool)
    /// To the next tile, or back with -1.
    case step(Int)
    /// To the row above, -1, or below, 1.
    case vertical(Int)
    case commit
    case cancel
    case quitApp
    case closeWindow
    case minimize
}

/// What the buttons on a card do, without switching to it first.
enum WindowAction: CaseIterable, Equatable, Sendable {
    case quit, close, minimize, fullScreen
}

/// How big the switcher's pictures are.
enum SwitcherSize: Int, CaseIterable, Identifiable {
    /// As big as fits: large for a few windows, smaller for many.
    case auto = 0
    case small = 150, medium = 200, large = 280

    var id: Int { rawValue }
    var label: String {
        switch self {
        case .auto: return "Auto"
        case .small: return "Small"
        case .medium: return "Medium"
        case .large: return "Large"
        }
    }

    /// Picture height in points, or nil for auto.
    var pictureHeight: CGFloat? {
        self == .auto ? nil : (CGFloat(rawValue) * 0.7).rounded()
    }
}

/// Light or dark panels.
enum SwitcherTheme: Int, CaseIterable, Identifiable {
    case system = 0, light, dark

    var id: Int { rawValue }
    var label: String {
        switch self {
        case .system: return "Match System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }
}

/// Virtual key codes, the same on every keyboard layout.
enum KeyCode {
    static let tab: Int64 = 48
    static let grave: Int64 = 50
    static let escape: Int64 = 53
    static let returnKey: Int64 = 36
    static let enter: Int64 = 76
    static let left: Int64 = 123
    static let right: Int64 = 124
    static let down: Int64 = 125
    static let up: Int64 = 126
    static let q: Int64 = 12
    static let w: Int64 = 13
    static let m: Int64 = 46
}

/// Turns key presses into switcher commands. It runs on the event tap's
/// thread for every key, so it only compares numbers.
struct SwitcherKeys: Equatable, Sendable {
    var appsOn = false
    var windowsOn = false
    var tabKey = KeyCode.tab
    /// The key above Tab, which differs between keyboards.
    var aboveTabKey = KeyCode.grave
    /// The switcher showing, if any.
    private(set) var open: SwitcherMode?

    struct Outcome: Equatable {
        var command: SwitcherCommand?
        /// Whether to keep the key from the app in front.
        var swallow: Bool

        static let pass = Outcome(command: nil, swallow: false)
        static func take(_ command: SwitcherCommand?) -> Outcome { Outcome(command: command, swallow: true) }
    }

    mutating func close() { open = nil }

    /// - Parameter other: Control or Option is down too, so it's some
    ///   other shortcut.
    mutating func keyDown(_ code: Int64, command: Bool, shift: Bool, other: Bool) -> Outcome {
        if command, !other {
            if code == tabKey, open != nil {
                // Tab moves on in either switcher, as in macOS's.
                return .take(.step(shift ? -1 : 1))
            }
            if code == tabKey, appsOn {
                open = .apps
                return .take(.open(.apps, backward: shift))
            }
            if code == aboveTabKey, let open {
                // In the app switcher, the key above Tab goes back, as in macOS's.
                let forward = open == .windows ? !shift : shift
                return .take(.step(forward ? 1 : -1))
            }
            if code == aboveTabKey, windowsOn {
                open = .windows
                return .take(.open(.windows, backward: shift))
            }
        }
        guard open != nil else { return .pass }
        switch code {
        case KeyCode.escape:
            open = nil
            return .take(.cancel)
        case KeyCode.left: return .take(.step(-1))
        case KeyCode.right: return .take(.step(1))
        case KeyCode.up: return .take(.vertical(-1))
        case KeyCode.down: return .take(.vertical(1))
        case KeyCode.returnKey, KeyCode.enter:
            open = nil
            return .take(.commit)
        case KeyCode.q: return .take(.quitApp)
        case KeyCode.w: return .take(.closeWindow)
        case KeyCode.m: return .take(.minimize)
        default:
            // Other keys would reach the app in front while you choose.
            return .take(nil)
        }
    }

    func keyUp() -> Outcome {
        open != nil ? .take(nil) : .pass
    }

    /// Letting go of Command switches to the chosen tile.
    mutating func flagsChanged(command: Bool) -> Outcome {
        guard open != nil, !command else { return .pass }
        open = nil
        return Outcome(command: .commit, swallow: false)
    }
}

enum SwitcherLogic {
    /// Seconds Command has to stay down before the panel shows. A quick
    /// press switches without showing it, as in Windows and macOS.
    static let showDelay = 0.12
    /// Longest the Command-` panel waits for the tab search, once it's due
    /// to show. After that it shows windows, and the tabs fill in.
    static let tabWait = 0.15

    /// Largest picture height with auto size: about a quarter of the screen.
    static func autoPictureHeight(screen: CGSize) -> CGFloat {
        min(320, (screen.height * 0.28).rounded())
    }

    /// The screen holding most of a window, if any. AppKit coordinates.
    static func screenIndex(for window: CGRect, screens: [CGRect]) -> Int? {
        let areas = screens.map { screen -> CGFloat in
            let overlap = screen.intersection(window)
            return overlap.isNull ? 0 : overlap.width * overlap.height
        }
        guard let best = areas.indices.max(by: { areas[$0] < areas[$1] }), areas[best] > 0 else { return nil }
        return best
    }

    /// The most room the panel takes.
    static func panelLimit(screen: CGSize) -> CGSize {
        CGSize(width: screen.width * 0.92, height: screen.height * 0.88)
    }

    /// Auto size: the biggest cards, up to a quarter of the screen tall,
    /// that let every window fit. More windows take more rows before the
    /// cards shrink, and adding a window never makes them bigger.
    static func autoLayout(groups: [[CGFloat]], screen: CGSize) -> CardLayout {
        CardLayout.make(groups: groups, pictureHeight: autoPictureHeight(screen: screen), maxSize: panelLimit(screen: screen))
    }

    /// The largest picture height to take for later, before the switcher
    /// opens and knows how big its cards will be. Keeps memory down.
    static let storedPictureHeight: CGFloat = 200

    /// The buttons a card shows. Apps with no window can only quit, and a
    /// tab can't be closed alone, so closing its window isn't offered.
    static func actions(for tile: PreviewTile) -> [WindowAction] {
        guard tile.window.id != 0, tile.more == 0 else { return tile.more == 0 ? [.quit] : [] }
        return tile.tabIndex == nil && tile.window.tabs.isEmpty ? [.quit, .close, .minimize, .fullScreen]
            : [.quit, .minimize, .fullScreen]
    }

    /// Moves through the tiles, going round at either end.
    static func wrap(_ index: Int, by step: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        return ((index + step) % count + count) % count
    }

    /// The tile picked when the switcher opens: the one after what's in
    /// front now, or before it when opened with Shift.
    static func firstSelection(count: Int, current: Int?, backward: Bool) -> Int {
        guard count > 0 else { return 0 }
        guard let current else { return backward ? count - 1 : 0 }
        return wrap(current, by: backward ? -1 : 1, count: count)
    }

    /// Where Command-` lands once the tabs are found. Until then it knew only
    /// windows, so with a single window the steps taken went nowhere: they
    /// count on the tabs instead. With more windows it stays on the window
    /// chosen, at its front tab.
    static func selectionWithTabs(tiles: [PreviewTile], current: Int?, backward: Bool,
                                  moved: Bool, steps: Int, windowsBefore: Int, chosen: PreviewTile?) -> Int {
        let first = firstSelection(count: tiles.count, current: current, backward: backward)
        guard moved, let chosen else { return first }
        if windowsBefore <= 1 { return wrap(first, by: steps, count: tiles.count) }
        let same = tiles.indices.filter { tiles[$0].window.id == chosen.window.id }
        return same.first { tiles[$0].isFrontTab || tiles[$0].tabIndex == nil } ?? same.first ?? first
    }

    /// Switching now would change nothing: the window chosen is the one in
    /// front, and its tabs may still give somewhere to go.
    static func shouldWaitForTabs(tabsPending: Bool, selection: Int, current: Int?) -> Bool {
        tabsPending && current == selection
    }

    /// Longest a quick Command-` waits for the tabs when switching now would
    /// change nothing.
    static let commitTabWait = 0.5

    struct Position: Equatable {
        let row: Int
        let column: Int
    }

    /// Where each tile sits, given the tile count of each group. Each group
    /// starts a new row.
    static func positions(groups: [Int], columns: Int) -> [Position] {
        let columns = max(1, columns)
        var result: [Position] = []
        var row = 0
        for count in groups {
            for index in 0..<count {
                result.append(Position(row: row + index / columns, column: index % columns))
            }
            row += (max(1, count) + columns - 1) / columns
        }
        return result
    }

    /// The tile in the row above or below, in the nearest column. Stays put
    /// at the top and bottom.
    static func vertical(from index: Int, by rows: Int, positions: [Position]) -> Int {
        guard positions.indices.contains(index) else { return index }
        let here = positions[index]
        let target = here.row + rows
        let candidates = positions.indices.filter { positions[$0].row == target }
        return candidates.min { abs(positions[$0].column - here.column) < abs(positions[$1].column - here.column) } ?? index
    }

    /// Windows that are probably hidden tabs, before the tab search says
    /// for sure: off screen, with the same frame as a window of the same app
    /// that's on screen. Apple's own tabs are separate windows like this.
    static func likelyHiddenTabs(_ windows: [WindowInfo]) -> Set<CGWindowID> {
        let shown = windows.filter(\.isOnScreen)
        return Set(windows.filter { window in
            !window.isOnScreen && shown.contains { $0.pid == window.pid && sameFrame($0.frame, window.frame) }
        }.map(\.id))
    }

    private static func sameFrame(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) <= 2 && abs(a.minY - b.minY) <= 2
            && abs(a.width - b.width) <= 2 && abs(a.height - b.height) <= 2
    }

    /// The shape of a tile's card: its window's, or a usual window's when
    /// there's no window to show.
    static func aspect(of tile: PreviewTile) -> CGFloat {
        if tile.more > 0 { return 1 }
        let frame = tile.window.frame
        guard frame.width > 0, frame.height > 0 else { return 1.6 }
        return frame.width / frame.height
    }

    /// Apps from the most recently used: those you switched to while the
    /// switcher was on, then the rest in the order of their windows on
    /// screen, then apps with no windows.
    static func appOrder(recent: [pid_t], windowOwners: [pid_t], running: [pid_t]) -> [pid_t] {
        let alive = Set(running)
        var seen = Set<pid_t>()
        return (recent + windowOwners + running).filter { alive.contains($0) && seen.insert($0).inserted }
    }

    /// One tile per app, showing its front window: one on screen if it has
    /// any, otherwise a minimized or hidden one. An app with no windows at
    /// all, such as Finder showing only the desktop, is left out unless
    /// `windowless` is on, and then shows its icon.
    static func appTiles(order: [pid_t], names: [pid_t: String], windows: [WindowInfo],
                         windowless: Bool = false) -> [PreviewTile] {
        order.compactMap { pid in
            let mine = windows.filter { $0.pid == pid }
            let name = names[pid] ?? ""
            guard let window = mine.first(where: \.isOnScreen) ?? mine.first else {
                guard windowless else { return nil }
                let none = WindowInfo(id: 0, pid: pid, title: name, frame: .zero, isOnScreen: false)
                return PreviewTile(window: none, tabIndex: nil, title: name, picture: nil, isFrontTab: false)
            }
            return PreviewTile(window: window, tabIndex: nil, title: name, picture: window.id, isFrontTab: false)
        }
    }

    /// The tile showing what's in front now: the front tab of the first
    /// window, if that window is on screen.
    static func current(in groups: [PreviewGroup]) -> Int? {
        guard let first = groups.first, first.window.isOnScreen else { return nil }
        return first.tiles.firstIndex(where: \.isFrontTab) ?? 0
    }

    /// Drops some tiles and the groups left empty.
    static func removing(_ ids: Set<String>, from groups: [PreviewGroup]) -> [PreviewGroup] {
        groups.compactMap { group in
            let tiles = group.tiles.filter { !ids.contains($0.id) }
            return tiles.isEmpty ? nil : PreviewGroup(window: group.window, tiles: tiles)
        }
    }
}
