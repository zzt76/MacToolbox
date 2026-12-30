import Cocoa
import FinderMenuCore
import FinderSync

/// Runs inside Finder's extension host. Builds the menu, and passes clicks on
/// to the MacToolbox app.
@objc(FinderMenu)
final class FinderMenu: FIFinderSync {
    /// The lines of the menu that was opened last. Finder hands back a copy of
    /// the clicked item that keeps little more than its tag, so the tag is a
    /// position in this list.
    private var shown: [MenuEntry] = []

    override init() {
        super.init()
        updateFolders()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            center.addObserver(self, selector: #selector(updateFolders), name: name, object: nil)
        }
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(updateFolders),
            name: Notification.Name(MenuSettings.changedNotification), object: nil)
        // The first lookup of an app and its icon is slow, so do it before the first menu.
        DispatchQueue.main.async { [weak self] in self?.warmUp() }
    }

    private func warmUp() {
        let settings = self.settings
        guard settings.showIcons else { return }
        for entry in settings.entries where entry.enabled { _ = icon(for: entry) }
        _ = NSPasteboard.general.types
    }

    private var settings: MenuSettings { MenuSettings.load() ?? .defaults }

    /// Finder only shows the menu inside the folders listed here.
    @objc private func updateFolders() {
        var folders: Set<URL> = [URL(fileURLWithPath: "/")]
        if settings.includeExternalDrives {
            let drives = FileManager.default.mountedVolumeURLs(
                includingResourceValuesForKeys: nil, options: [.skipHiddenVolumes]) ?? []
            folders.formUnion(drives)
        }
        FIFinderSyncController.default().directoryURLs = folders
    }

    // MARK: Menu

    override func menu(for menuKind: FIMenuKind) -> NSMenu? {
        let selection: [URL]
        switch menuKind {
        case .contextualMenuForItems:
            selection = FIFinderSyncController.default().selectedItemURLs() ?? []
        case .contextualMenuForContainer, .contextualMenuForSidebar:
            selection = []
        default:
            return nil
        }
        guard !selection.isEmpty || FIFinderSyncController.default().targetedURL() != nil else { return nil }

        let settings = self.settings
        let onItems = !selection.isEmpty
        let context = MenuPlan.Context(
            onItems: onItems,
            onSingleFolder: selection.count == 1 && isFolder(selection[0]),
            clipboard: clipboardState())
        shown = MenuPlan.entries(settings, context) {
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil
        }
        guard !shown.isEmpty else { return nil }

        // Finder can still report a selection when empty space is clicked, so the
        // two kinds of menu use different actions.
        let action = onItems ? #selector(clickedOnItems(_:)) : #selector(clickedOnFolder(_:))
        let lines = NSMenu(title: "")
        for (index, entry) in shown.enumerated() {
            let item = NSMenuItem(title: entry.title, action: action, keyEquivalent: "")
            item.tag = index
            if settings.showIcons { item.image = icon(for: entry) }
            lines.addItem(item)
        }
        guard settings.groupInSubmenu else { return lines }

        let menu = NSMenu(title: "")
        let group = NSMenuItem(title: "MacToolbox", action: nil, keyEquivalent: "")
        group.submenu = lines
        menu.addItem(group)
        return menu
    }

    private func icon(for entry: MenuEntry) -> NSImage? {
        guard entry.kind == .app else {
            return NSImage(systemSymbolName: entry.symbol, accessibilityDescription: nil)
        }
        guard let id = entry.bundleID,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        return MenuIcon.app(at: url)
    }

    private func clipboardState() -> MenuPlan.Clipboard {
        guard let types = NSPasteboard.general.types, types.contains(.fileURL) else { return .noFiles }
        return types.contains(NSPasteboard.PasteboardType(cutMarkerType)) ? .cutFiles : .copiedFiles
    }

    // MARK: Clicks

    @objc func clickedOnItems(_ sender: NSMenuItem) {
        perform(sender.tag, on: FIFinderSyncController.default().selectedItemURLs() ?? [], folder: nil)
    }

    @objc func clickedOnFolder(_ sender: NSMenuItem) {
        guard let folder = FIFinderSyncController.default().targetedURL() else { return }
        perform(sender.tag, on: [], folder: folder)
    }

    private func perform(_ tag: Int, on items: [URL], folder: URL?) {
        guard shown.indices.contains(tag) else { return }
        let entry = shown[tag]
        let paths = items.map(\.path)

        switch entry.kind {
        case .app:
            var targets = paths
            if !entry.opensFiles {
                // Terminals: use the folder itself, or the one holding the file. No duplicates.
                targets = []
                for item in items {
                    let path = isFolder(item) ? item.path : item.deletingLastPathComponent().path
                    if !targets.contains(path) { targets.append(path) }
                }
            }
            send(Request(action: .open, items: targets, folder: folder?.path, appID: entry.bundleID))
        case .cut: send(Request(action: .cut, items: paths))
        case .copy: send(Request(action: .copy, items: paths))
        case .compress: send(Request(action: .compress, items: paths))
        case .move, .paste:
            if let destination = folder?.path ?? paths.first {
                send(Request(action: .paste, folder: destination))
            }
        case .copyPath:
            let text = (folder.map { [$0.path] } ?? paths).joined(separator: "\n")
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }
    }

    private func isFolder(_ url: URL) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey]) else {
            return url.hasDirectoryPath
        }
        return values.isDirectory == true && values.isPackage != true
    }

    private func send(_ request: Request) {
        guard let url = request.url() else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        NSWorkspace.shared.open(url, configuration: configuration) { _, error in
            if let error { NSLog("MacToolbox: couldn't reach the app: \(error)") }
        }
    }
}
