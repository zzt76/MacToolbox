import AppKit
import ApplicationServices
import ToolKit

/// Watches the windows of chosen apps, and reports when one of them closes
/// its last window. Needs the Accessibility permission.
@MainActor
final class WindowCloseWatcher {
    var bundleIDs: Set<String> = [] {
        didSet { if isRunning { sync() } }
    }
    var onLastWindowClosed: ((NSRunningApplication) -> Void)?
    private(set) var isRunning = false

    private var watches: [pid_t: AppWatch] = [:]
    private var workspaceObservers: [NSObjectProtocol] = []

    func start() {
        guard !isRunning else { return }
        isRunning = true
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            workspaceObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.sync() }
            })
        }
        sync()
    }

    func stop() {
        isRunning = false
        workspaceObservers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        workspaceObservers = []
        watches.values.forEach { $0.close() }
        watches = [:]
    }

    /// Starts watching apps that are running and listed, and stops watching the rest.
    private func sync() {
        let running = NSWorkspace.shared.runningApplications.filter {
            !$0.isTerminated && bundleIDs.contains($0.bundleIdentifier ?? "")
        }
        let pids = Set(running.map(\.processIdentifier))
        for (pid, watch) in watches where !pids.contains(pid) {
            watch.close()
            watches[pid] = nil
        }
        for app in running where watches[app.processIdentifier] == nil {
            guard let watch = AppWatch(app) else { continue }
            watch.onEmpty = { [weak self] app in self?.onLastWindowClosed?(app) }
            watches[app.processIdentifier] = watch
        }
    }
}

/// One app's windows.
@MainActor
private final class AppWatch {
    let app: NSRunningApplication
    var onEmpty: ((NSRunningApplication) -> Void)?

    private let element: AXUIElement
    private let observer: AXObserver
    private var tracker = WindowCountTracker()
    private var pendingCheck: DispatchWorkItem?

    init?(_ app: NSRunningApplication) {
        var created: AXObserver?
        guard AXObserverCreate(app.processIdentifier, windowCallback, &created) == .success, let observer = created
        else { return nil }
        self.app = app
        self.observer = observer
        element = AXUIElementCreateApplication(app.processIdentifier)

        AXObserverAddNotification(observer, element, kAXWindowCreatedNotification as CFString, refcon)
        for window in AX.elements(element, kAXWindowsAttribute) {
            watchClosing(window)
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        _ = tracker.update(windowCount())
    }

    private var refcon: UnsafeMutableRawPointer {
        Unmanaged.passUnretained(self).toOpaque()
    }

    func close() {
        pendingCheck?.cancel()
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
    }

    /// A window can only announce that it closed if asked to, one by one.
    private func watchClosing(_ window: AXUIElement) {
        AXObserverAddNotification(observer, window, kAXUIElementDestroyedNotification as CFString, refcon)
    }

    fileprivate func received(_ notification: String, _ element: AXUIElement) {
        if notification == kAXWindowCreatedNotification {
            watchClosing(element)
        }
        // Wait a moment: apps often close one window and open another, for
        // example when moving tabs around.
        pendingCheck?.cancel()
        let check = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.check() }
        }
        pendingCheck = check
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: check)
    }

    private func check() {
        guard !app.isTerminated else { return }
        if tracker.update(windowCount()) { onEmpty?(app) }
    }

    /// Minimized windows count. Windows on other desktops may not, as the
    /// Accessibility API only lists the current desktop's for some apps.
    private func windowCount() -> Int {
        AX.elements(element, kAXWindowsAttribute)
            .filter { AutoQuitLogic.counts(subrole: AX.string($0, kAXSubroleAttribute)) }
            .count
    }
}

private func windowCallback(_ observer: AXObserver, _ element: AXUIElement, _ notification: CFString,
                            _ refcon: UnsafeMutableRawPointer?) {
    guard let refcon else { return }
    let watch = Unmanaged<AppWatch>.fromOpaque(refcon).takeUnretainedValue()
    // The observer's run loop source is on the main run loop.
    MainActor.assumeIsolated { watch.received(notification as String, element) }
}
