import AppKit
import ToolKit

/// Shows the preview panel while the pointer is on a Dock icon, and hides it
/// when the pointer leaves both the icon and the panel.
@MainActor
final class DockPreviewController {
    var delay: Double = 0.25
    var tileWidth: CGFloat = 200
    var showTabs = true

    private let watcher = DockWatcher()
    private let model = PreviewModel()
    private lazy var panel = PreviewPanel(model: model)

    private var shown: DockItem?
    private var iconFrame = CGRect.zero
    private var edge = DockEdge.bottom
    private var pending: Task<Void, Never>?
    /// Counts hovers. A preview still being made for an older one gives up
    /// quietly, so it can't hide the panel the newer one is making.
    private var request = 0
    private var tracker: Timer?
    private var clickMonitor: Any?
    private(set) var isRunning = false

    func start() {
        guard !isRunning else { return }
        isRunning = true
        watcher.onChange = { [weak self] item in self?.hovered(item) }
        watcher.start()
        // A click anywhere else, including on the Dock icon itself, closes it.
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.hide() }
        }
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        watcher.stop()
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
        hide()
    }

    private func hovered(_ item: DockItem?) {
        pending?.cancel()
        request += 1
        // Leaving the icon is handled by the pointer check, so the pointer
        // can still move up into the panel.
        guard let item else { return }
        if panel.isVisible, item == shown { return }
        // Moving from icon to icon while a panel is open switches at once.
        let wait = panel.isVisible ? 0.05 : delay
        let current = request
        pending = Task { [weak self] in
            if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }
            guard !Task.isCancelled else { return }
            await self?.show(item, request: current)
        }
    }

    private func show(_ item: DockItem, request current: Int) async {
        guard current == request else { return }
        guard watcher.hoveredItem() == item,
              let app = WindowFinder.runningApp(at: item.appURL)
        else { return hide() }
        var windows = WindowFinder.windows(of: app.processIdentifier)
        guard !windows.isEmpty else { return hide() }
        var bars: [CGWindowID: TabBar] = [:]
        var accessible = Set<CGWindowID>()
        if showTabs {
            (bars, accessible) = await WindowFinder.tabBars(of: app.processIdentifier, windows: Set(windows.map(\.id)))
            for index in windows.indices { windows[index].tabs = bars[windows[index].id]?.tabs ?? [] }
            // The pointer moved on to another icon while the tabs were read.
            guard current == request else { return }
        }
        guard watcher.hoveredItem() == item else { return hide() }

        let mainHeight = NSScreen.screens.first?.frame.height ?? 0
        let icon = AX.appKitFrame(item.frame, mainScreenHeight: mainHeight)
        let center = CGPoint(x: icon.midX, y: icon.midY)
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(center) }) ?? NSScreen.main
        else { return hide() }
        let edge = DockEdge(orientation: UserDefaults(suiteName: "com.apple.dock")?.string(forKey: "orientation"))

        let (groups, grouped) = TabLogic.arrange(Array(
            TabLogic.groups(windows, accessible: accessible, maxTiles: PreviewLayout.maxTiles(edge))
                .prefix(PreviewLayout.maxWindows)))
        let layout = PreviewLayout(groups: groups.map(\.tiles.count), grouped: grouped, edge: edge, tileWidth: tileWidth)

        model.appName = app.localizedName ?? item.appURL.deletingPathExtension().lastPathComponent
        model.appIcon = app.icon
        model.groups = groups
        let pictures = Set(groups.flatMap { $0.tiles.compactMap(\.picture) })
        model.thumbnails = WindowPictures.shared.cached(pictures)
        model.layout = layout
        model.selected = nil
        model.badges = [:]
        model.pick = { [weak self] tile in
            self?.hide()
            if let index = tile.tabIndex {
                WindowFinder.select(tab: index, of: tile.window, in: bars[tile.window.id])
            } else {
                WindowFinder.focus(tile.window)
            }
        }

        // Too many windows for the screen: the panel scrolls.
        let visible = screen.visibleFrame
        let size = CGSize(width: min(layout.size.width, visible.width - 12),
                          height: min(layout.size.height, visible.height - 12))
        // Close to the icon, over the Dock's own name label: the panel's
        // header names the app already.
        let origin = DockPreviewLogic.panelOrigin(icon: icon, panel: size, edge: edge, screen: screen.frame,
                                                  gap: DockPreviewLogic.labelCoverGap)
        panel.setFrame(CGRect(origin: origin, size: size), display: true)
        panel.orderFrontRegardless()
        shown = item
        iconFrame = icon
        self.edge = edge
        startTracking()

        let tile = CGSize(width: layout.tileWidth, height: layout.imageHeight)
        let images = await WindowPictures.shared.fresh(pictures, tile: tile)
        guard shown == item else { return }
        model.thumbnails.merge(images) { _, new in new }
    }

    /// Hides the panel and drops any preview on its way.
    func hide() {
        pending?.cancel()
        pending = nil
        request += 1
        close()
    }

    /// Hides the panel only. A preview on its way for another icon still
    /// shows.
    private func close() {
        tracker?.invalidate()
        tracker = nil
        shown = nil
        panel.orderOut(nil)
    }

    private func startTracking() {
        tracker?.invalidate()
        tracker = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkPointer() }
        }
        tracker?.tolerance = 0.03
    }

    private func checkPointer() {
        guard panel.isVisible else { return }
        let stay = DockPreviewLogic.shouldStay(mouse: NSEvent.mouseLocation, panel: panel.frame,
                                               icon: iconFrame, edge: edge)
        // The pointer may be on its way to another icon: let its preview come.
        if !stay { close() }
    }
}
