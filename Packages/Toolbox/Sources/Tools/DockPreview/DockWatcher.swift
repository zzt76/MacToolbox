import AppKit
import ApplicationServices
import ToolKit

/// An app icon in the Dock.
struct DockItem: Equatable {
    let appURL: URL
    /// Top-left origin, like the Accessibility API.
    let frame: CGRect
}

/// Tells which Dock icon the pointer is on. The Dock marks that icon as
/// selected, and announces it through the Accessibility API.
@MainActor
final class DockWatcher {
    var onChange: ((DockItem?) -> Void)?

    private var observer: AXObserver?
    private var list: AXUIElement?
    private var launchWatch: NSObjectProtocol?

    func start() {
        attach()
        // The Dock restarts now and then, for example when its settings change.
        launchWatch = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard app?.bundleIdentifier == "com.apple.dock" else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                MainActor.assumeIsolated { self?.attach() }
            }
        }
    }

    func stop() {
        detach()
        if let launchWatch { NSWorkspace.shared.notificationCenter.removeObserver(launchWatch) }
        launchWatch = nil
    }

    /// The app icon the pointer is on now, if any.
    func hoveredItem() -> DockItem? {
        guard let list, let selected = AX.elements(list, kAXSelectedChildrenAttribute).first else { return nil }
        // One request instead of four: this runs on every hover.
        let info = AX.values(selected, [kAXSubroleAttribute, kAXURLAttribute, kAXPositionAttribute, kAXSizeAttribute])
        guard info[kAXSubroleAttribute] as? String == "AXApplicationDockItem",
              let value = info[kAXURLAttribute], CFGetTypeID(value) == CFURLGetTypeID(),
              let frame = AX.frame(position: info[kAXPositionAttribute], size: info[kAXSizeAttribute])
        else { return nil }
        return DockItem(appURL: (value as! CFURL) as URL, frame: frame)
    }

    private func attach() {
        detach()
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first
        else { return }
        let pid = dock.processIdentifier
        var created: AXObserver?
        guard AXObserverCreate(pid, dockCallback, &created) == .success, let observer = created else { return }

        let app = AXUIElementCreateApplication(pid)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        let notification = kAXSelectedChildrenChangedNotification as CFString
        AXObserverAddNotification(observer, app, notification, refcon)
        if let list = AX.elements(app, kAXChildrenAttribute).first(where: { AX.string($0, kAXRoleAttribute) == kAXListRole }) {
            AXObserverAddNotification(observer, list, notification, refcon)
            self.list = list
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        self.observer = observer
    }

    private func detach() {
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
        observer = nil
        list = nil
    }

    fileprivate func selectionChanged() {
        onChange?(hoveredItem())
    }
}

private func dockCallback(_ observer: AXObserver, _ element: AXUIElement, _ notification: CFString,
                          _ refcon: UnsafeMutableRawPointer?) {
    guard let refcon else { return }
    let watcher = Unmanaged<DockWatcher>.fromOpaque(refcon).takeUnretainedValue()
    // The observer's run loop source is on the main run loop.
    MainActor.assumeIsolated { watcher.selectionChanged() }
}
