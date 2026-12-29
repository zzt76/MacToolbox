import AppKit
import Carbon.HIToolbox
import os
import ToolKit

/// The Windows-style switcher: Command-Tab steps through apps and
/// Command-` through the front app's windows and tabs, each with a picture.
/// Letting go of Command switches.
///
/// It's quick because nothing waits: the window list takes a few
/// milliseconds, so a quick press switches at once. Holding Command shows
/// the panel with the pictures taken last time, and new pictures, and the
/// tabs in Command-`, fill in as they arrive.
@MainActor
final class SwitcherController {
    var size = SwitcherSize.auto
    /// Command-Tab lists apps with no windows too.
    var showWindowless = false
    var theme = SwitcherTheme.system {
        didSet { applyTheme() }
    }
    var showTabs = true
    private(set) var isRunning = false

    private let keys = OSAllocatedUnfairLock(initialState: SwitcherKeys())
    private var tap: SwitcherTap?
    private let model = SwitcherModel()
    private lazy var panel = PreviewPanel(content: SwitcherContent(model: model))

    private var appsOn = false
    private var windowsOn = false
    private var mode: SwitcherMode?
    /// Counts openings, so late results for an older one are dropped.
    private var opening = 0
    private var groups: [PreviewGroup] = []
    private var tiles: [PreviewTile] = []
    private var layout = CardLayout.empty
    private var icons: [pid_t: NSImage] = [:]
    private var selection = 0
    /// The keys have moved the selection since it opened.
    private var moved = false
    /// Net left or right steps since it opened.
    private var steps = 0
    /// A switch waiting for the tabs, as switching now would change nothing.
    private var commitAfterTabs: DispatchWorkItem?
    private var bars: [CGWindowID: TabBar] = [:]
    private var tabsPending = false
    /// The panel is due and waits only for the tabs.
    private var waitingForTabs = false
    /// Windows whose new pictures are on their way for this opening.
    private var refreshing = Set<CGWindowID>()
    private var showing: DispatchWorkItem?
    private var isShown = false

    /// Apps you switched to, most recent first.
    private var recent: [pid_t] = []
    private var observers: [NSObjectProtocol] = []
    private var clickMonitor: Any?
    private var secureCheck: Timer?
    /// Whether macOS's own shortcuts are off now: (Command-Tab, Command-`).
    private var nativeOff = (false, false)

    /// Returns false if macOS refused the key tap, which means the
    /// Accessibility permission is missing.
    func start(apps: Bool, windows: Bool) -> Bool {
        appsOn = apps
        windowsOn = windows
        guard apps || windows else {
            stop()
            return true
        }
        keys.withLock {
            $0.appsOn = apps
            $0.windowsOn = windows
            $0.tabKey = NativeShortcuts.keyCode(1) ?? KeyCode.tab
            $0.aboveTabKey = NativeShortcuts.keyCode(27) ?? KeyCode.grave
        }
        if tap == nil {
            guard let tap = SwitcherTap(keys: keys, send: { [weak self] command in
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.handle(command) } }
            }) else { return false }
            self.tap = tap
        }
        if !isRunning {
            isRunning = true
            watchApps()
            clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                MainActor.assumeIsolated { self?.close() }
            }
            // While a password field has the keyboard, macOS hides keys from
            // the tap, so its own switcher takes over until then.
            secureCheck = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.applyNativeShortcuts() }
            }
            secureCheck?.tolerance = 0.3
            // Build the panel now, so the first Command-Tab doesn't wait for it.
            panel.contentView?.layoutSubtreeIfNeeded()
            applyTheme()
        }
        applyNativeShortcuts()
        return true
    }

    func stop() {
        close()
        tap?.stop()
        tap = nil
        isRunning = false
        appsOn = false
        windowsOn = false
        applyNativeShortcuts()
        secureCheck?.invalidate()
        secureCheck = nil
        observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        observers = []
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
    }

    private func applyNativeShortcuts() {
        let secure = IsSecureEventInputEnabled()
        let wanted = (isRunning && appsOn && !secure, isRunning && windowsOn && !secure)
        if wanted.0 != nativeOff.0 { NativeShortcuts.setEnabled(!wanted.0, NativeShortcuts.appSwitcher) }
        if wanted.1 != nativeOff.1 { NativeShortcuts.setEnabled(!wanted.1, NativeShortcuts.nextWindow) }
        nativeOff = wanted
    }

    private func watchApps() {
        if let front = NSWorkspace.shared.frontmostApplication { recent = [front.processIdentifier] }
        let center = NSWorkspace.shared.notificationCenter
        observers.append(center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            let pid = app.processIdentifier
            MainActor.assumeIsolated {
                guard let self else { return }
                self.recent.removeAll { $0 == pid }
                self.recent.insert(pid, at: 0)
            }
        })
        observers.append(center.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            let pid = app.processIdentifier
            MainActor.assumeIsolated { self?.recent.removeAll { $0 == pid } }
        })
    }

    // MARK: Pictures

    // Pictures are taken only while the panel is open: each one turns on
    // macOS's screen recording indicator for a few seconds. The panel opens
    // with the ones from last time (WindowPictures) and swaps in new ones.

    /// The size pictures are taken at: the widest card the switcher draws.
    private var pictureTile: CGSize {
        let height = mode != nil && layout.pictureHeight > 0 ? layout.pictureHeight
            : min(size.pictureHeight ?? SwitcherLogic.storedPictureHeight, SwitcherLogic.storedPictureHeight)
        return CGSize(width: CardLayout.cardWidth(aspect: CardLayout.aspects.upperBound, pictureHeight: height), height: height)
    }

    /// Starts new pictures of every tile not already on its way, and puts
    /// them in the panel as they arrive.
    private func refreshPictures() {
        let ids = Set(tiles.compactMap(\.picture)).subtracting(refreshing)
        guard !ids.isEmpty else { return }
        refreshing.formUnion(ids)
        let started = opening
        let tile = pictureTile
        Task {
            let images = await WindowPictures.shared.fresh(ids, tile: tile)
            guard started == opening, isShown else { return }
            model.thumbnails.merge(images) { _, new in new }
        }
    }

    // MARK: Commands

    private func handle(_ command: SwitcherCommand) {
        if case let .open(mode, backward) = command {
            open(mode, backward: backward)
            return
        }
        guard mode != nil else { return }
        switch command {
        case .open: break
        case let .step(by):
            moved = true
            steps += by
            select(SwitcherLogic.wrap(selection, by: by, count: tiles.count))
        case let .vertical(by):
            moved = true
            select(SwitcherLogic.vertical(from: selection, by: by, positions: layout.positions))
        case .commit: commit()
        case .cancel: close()
        case .quitApp: act(.quit, on: selection)
        case .closeWindow: act(.close, on: selection)
        case .minimize: act(.minimize, on: selection)
        }
    }

    private func open(_ mode: SwitcherMode, backward: Bool) {
        close(keepKeys: true)
        opening += 1
        self.mode = mode
        screen = activeScreen()
        moved = false
        steps = 0
        let current = mode == .apps ? loadApps() : loadWindows(backward: backward)
        arrange()
        // Nothing to switch to, such as Command-` in an app with no windows.
        guard !tiles.isEmpty else { return close() }
        select(SwitcherLogic.firstSelection(count: tiles.count, current: current, backward: backward))
        // No pictures yet: a quick press switches without the panel, and
        // shouldn't turn on the screen recording indicator.
        let show = DispatchWorkItem { MainActor.assumeIsolated { self.showWhenReady() } }
        showing = show
        DispatchQueue.main.asyncAfter(deadline: .now() + SwitcherLogic.showDelay, execute: show)
    }

    /// One tile per app. Returns the tile of the app in front.
    private func loadApps() -> Int? {
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && !$0.isTerminated }
        let pids = Set(apps.map(\.processIdentifier))
        let windows = DockPreviewLogic.windows(from: WindowFinder.windowList(), includes: pids.contains)
        var names: [pid_t: String] = [:]
        icons = [:]
        for app in apps {
            names[app.processIdentifier] = app.localizedName ?? ""
            icons[app.processIdentifier] = app.icon
        }
        let order = SwitcherLogic.appOrder(recent: recent, windowOwners: windows.map(\.pid), running: apps.map(\.processIdentifier))
        let appTiles = SwitcherLogic.appTiles(order: order, names: names, windows: windows, windowless: showWindowless)
        groups = appTiles.first.map { [PreviewGroup(window: $0.window, tiles: appTiles)] } ?? []
        bars = [:]
        tabsPending = false
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        return appTiles.first?.window.pid == front ? 0 : nil
    }

    /// The front app's windows, at once, then their tabs when the tab search
    /// is done. Returns the tile in front.
    private func loadWindows(backward: Bool) -> Int? {
        guard let app = NSWorkspace.shared.frontmostApplication else {
            groups = []
            return nil
        }
        let pid = app.processIdentifier
        let windows = WindowFinder.windows(of: pid)
        icons = app.icon.map { [pid: $0] } ?? [:]
        bars = [:]
        let hidden = SwitcherLogic.likelyHiddenTabs(windows)
        let shown = windows.filter { !hidden.contains($0.id) }.prefix(PreviewLayout.maxWindows)
        groups = TabLogic.arrange(TabLogic.groups(Array(shown), accessible: [], maxTiles: 1)).groups
        tabsPending = showTabs && !windows.isEmpty
        if tabsPending { loadTabs(pid: pid, windows: windows, backward: backward) }
        return SwitcherLogic.current(in: groups)
    }

    private func loadTabs(pid: pid_t, windows: [WindowInfo], backward: Bool) {
        let started = opening
        Task {
            let (bars, accessible) = await WindowFinder.tabBars(of: pid, windows: Set(windows.map(\.id)))
            guard started == opening, mode == .windows else { return }
            tabsPending = false
            if !bars.isEmpty { useTabs(bars, accessible: accessible, windows: windows, backward: backward) }
            if let waiting = commitAfterTabs {
                waiting.cancel()
                commitAfterTabs = nil
                commit()
            } else if isShown || waitingForTabs {
                present()
            }
        }
    }

    private func useTabs(_ bars: [CGWindowID: TabBar], accessible: Set<CGWindowID>, windows: [WindowInfo], backward: Bool) {
        var tabbed = windows
        for index in tabbed.indices { tabbed[index].tabs = bars[tabbed[index].id]?.tabs ?? [] }
        let previous = tiles.indices.contains(selection) ? tiles[selection] : nil
        let windowsBefore = tiles.count
        self.bars = bars
        groups = TabLogic.arrange(Array(TabLogic.groups(tabbed, accessible: accessible, maxTiles: 12)
            .prefix(PreviewLayout.maxWindows))).groups
        arrange()
        select(SwitcherLogic.selectionWithTabs(tiles: tiles, current: SwitcherLogic.current(in: groups), backward: backward,
                                               moved: moved, steps: steps, windowsBefore: windowsBefore, chosen: previous))
    }

    private func arrange() {
        tiles = groups.flatMap(\.tiles)
        let aspects = groups.map { $0.tiles.map(SwitcherLogic.aspect) }
        if let height = size.pictureHeight {
            layout = CardLayout.make(groups: aspects, pictureHeight: height,
                                     maxSize: SwitcherLogic.panelLimit(screen: screen.size))
        } else {
            layout = SwitcherLogic.autoLayout(groups: aspects, screen: screen.size)
        }
    }

    private func select(_ index: Int) {
        guard tiles.indices.contains(index) else { return }
        selection = index
        if isShown { model.selected = index }
    }

    /// Command-` waits a moment for the tabs, so the panel doesn't open with
    /// windows and then change to tabs.
    private func showWhenReady() {
        showing = nil
        guard mode != nil else { return }
        guard tabsPending else { return present() }
        waitingForTabs = true
        let fallback = DispatchWorkItem { MainActor.assumeIsolated { self.present() } }
        showing = fallback
        DispatchQueue.main.asyncAfter(deadline: .now() + SwitcherLogic.tabWait, execute: fallback)
    }

    /// Shows the panel, or updates it, with the pictures already taken, then
    /// takes new ones.
    private func present() {
        showing?.cancel()
        showing = nil
        waitingForTabs = false
        guard let mode, !tiles.isEmpty else { return }
        let ids = Set(tiles.compactMap(\.picture))
        model.mode = mode
        model.icons = icons
        model.tiles = tiles
        model.layout = layout
        model.thumbnails = WindowPictures.shared.cached(ids).merging(model.thumbnails.filter { ids.contains($0.key) }) { cached, _ in cached }
        model.selected = selection
        model.pick = { [weak self] index in
            self?.select(index)
            self?.commit()
        }
        model.act = { [weak self] action, index in self?.act(action, on: index) }
        let size = layout.size
        let origin = CGPoint(x: (screen.midX - size.width / 2).rounded(), y: (screen.midY - size.height / 2).rounded())
        panel.setFrame(CGRect(origin: origin, size: size), display: true)
        if !isShown {
            isShown = true
            panel.orderFrontRegardless()
        }

        // New pictures, here and not before, so a quick press takes none.
        // Tabs found since opening may also have brought new windows.
        refreshPictures()
    }

    private func commit() {
        guard let mode, tiles.indices.contains(selection) else { return close() }
        if mode == .windows, commitAfterTabs == nil,
           SwitcherLogic.shouldWaitForTabs(tabsPending: tabsPending, selection: selection, current: SwitcherLogic.current(in: groups)) {
            // Released before the tabs were found, on the window already in
            // front. Wait for them, without showing the panel, then switch.
            showing?.cancel()
            showing = nil
            waitingForTabs = false
            let fallback = DispatchWorkItem {
                MainActor.assumeIsolated {
                    self.commitAfterTabs = nil
                    self.tabsPending = false
                    self.commit()
                }
            }
            commitAfterTabs = fallback
            DispatchQueue.main.asyncAfter(deadline: .now() + SwitcherLogic.commitTabWait, execute: fallback)
            return
        }
        let tile = tiles[selection]
        close()
        switch mode {
        case .apps:
            // Brings back a minimized or hidden window, as Windows does,
            // when the app has none on screen.
            if tile.window.id != 0, !tile.window.isOnScreen {
                WindowFinder.focus(tile.window)
            } else {
                WindowFinder.activate(tile.window.pid)
            }
        case .windows:
            if let index = tile.tabIndex {
                WindowFinder.select(tab: index, of: tile.window, in: bars[tile.window.id])
            } else {
                WindowFinder.focus(tile.window)
            }
        }
    }

    /// A card's button, or Q, W or M on the chosen card.
    private func act(_ action: WindowAction, on index: Int) {
        guard let mode, tiles.indices.contains(index) else { return }
        let tile = tiles[index]
        guard SwitcherLogic.actions(for: tile).contains(action) else { return }
        select(index)
        switch action {
        case .quit:
            // The same as Command-Q, so unsaved work still asks first.
            NSRunningApplication(processIdentifier: tile.window.pid)?.terminate()
            if mode == .windows { return close() }
            remove(Set(tiles.filter { $0.window.pid == tile.window.pid }.map(\.id)))
        case .close:
            WindowFinder.close(tile.window)
            remove([tile.id])
            reloadSoon()
        case .minimize:
            WindowFinder.minimize(tile.window)
            reloadSoon()
        case .fullScreen:
            close()
            WindowFinder.fullScreen(tile.window)
        }
    }

    /// Reads the windows again once the app has acted, keeping the same
    /// card chosen.
    private func reloadSoon() {
        let started = opening
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            MainActor.assumeIsolated {
                guard started == self.opening, let mode = self.mode else { return }
                let chosen = self.tiles.indices.contains(self.selection) ? self.tiles[self.selection] : nil
                self.moved = true
                _ = mode == .apps ? self.loadApps() : self.loadWindows(backward: false)
                self.arrange()
                guard !self.tiles.isEmpty else { return self.close() }
                let same = chosen.flatMap { chosen in
                    self.tiles.firstIndex { $0.id == chosen.id }
                        ?? self.tiles.firstIndex { $0.window.pid == chosen.window.pid && (mode == .apps || $0.window.id == chosen.window.id) }
                }
                self.select(same ?? min(self.selection, self.tiles.count - 1))
                if self.isShown { self.present() }
            }
        }
    }

    private func remove(_ ids: Set<String>) {
        groups = SwitcherLogic.removing(ids, from: groups)
        guard !groups.isEmpty else { return close() }
        arrange()
        select(min(selection, tiles.count - 1))
        if isShown { present() }
    }

    /// Hides the panel. `keepKeys` leaves the key state alone when another
    /// switcher is opening.
    private func close(keepKeys: Bool = false) {
        showing?.cancel()
        showing = nil
        commitAfterTabs?.cancel()
        commitAfterTabs = nil
        mode = nil
        opening += 1
        tabsPending = false
        waitingForTabs = false
        refreshing = []
        if !keepKeys { keys.withLock { $0.close() } }
        if isShown {
            isShown = false
            panel.orderOut(nil)
        }
        model.selected = nil
    }

    /// Light, dark, or following the system, which changes the panel
    /// along with it.
    private func applyTheme() {
        switch theme {
        case .system: panel.appearance = nil
        case .light: panel.appearance = NSAppearance(named: .aqua)
        case .dark: panel.appearance = NSAppearance(named: .darkAqua)
        }
    }

    /// Where the panel opens, chosen when it opens so it stays put.
    private var screen = CGRect(x: 0, y: 0, width: 1440, height: 900)

    /// The screen you're working on: the one with the front window of the
    /// app in front, or else the one with the pointer.
    private func activeScreen() -> CGRect {
        let screens = NSScreen.screens
        let mainHeight = screens.first?.frame.height ?? 0
        var found: NSScreen?
        if let front = NSWorkspace.shared.frontmostApplication?.processIdentifier {
            let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
            // Front to back, so the first is the app's front window.
            if let window = DockPreviewLogic.windows(from: list, pid: front).first {
                let frame = AX.appKitFrame(window.frame, mainScreenHeight: mainHeight)
                found = SwitcherLogic.screenIndex(for: frame, screens: screens.map(\.frame)).map { screens[$0] }
            }
        }
        if found == nil {
            let mouse = NSEvent.mouseLocation
            found = screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        }
        return found?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
    }
}
