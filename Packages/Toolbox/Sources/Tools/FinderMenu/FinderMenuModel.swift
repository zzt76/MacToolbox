import AppKit
import FinderMenuCore
import FinderSync
import Observation
import UniformTypeIdentifiers

/// Holds what the Finder Menu page shows. Every change is saved at once, and
/// the menu picks it up the next time it opens.
@MainActor
@Observable
final class FinderMenuModel {
    private(set) var settings: MenuSettings
    private(set) var extensionOn = false
    private(set) var pathBar = false
    private(set) var pathInTitle = false
    var problem: String?

    init() {
        settings = MenuSettings.load() ?? FinderMenuModel.installedDefaults()
        refresh()
    }

    /// Re-reads things that can change outside the app.
    func refresh() {
        extensionOn = FIFinderSyncController.isExtensionEnabled
        pathBar = FinderMenuModel.finderFlag("ShowPathbar")
        pathInTitle = FinderMenuModel.finderFlag("_FXShowPosixPathInTitle")
    }

    func change(_ edit: (inout MenuSettings) -> Void) {
        var updated = settings
        edit(&updated)
        guard updated != settings else { return }
        settings = updated
        do {
            try updated.save()
            problem = nil
        } catch {
            problem = "Couldn’t save: \(error.localizedDescription)"
        }
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name(MenuSettings.changedNotification), object: nil, userInfo: nil, deliverImmediately: true)
    }

    // MARK: Menu items

    func edit(_ id: String, _ edit: (inout MenuEntry) -> Void) {
        change { settings in
            guard let index = settings.entries.firstIndex(where: { $0.id == id }) else { return }
            edit(&settings.entries[index])
        }
    }

    func setEnabled(_ entry: MenuEntry, _ on: Bool) {
        change { settings in
            // Cut is no use without Move, and the other way round.
            let pair: [MenuEntry.Kind] = [.cut, .move]
            for index in settings.entries.indices {
                let other = settings.entries[index]
                if other.id == entry.id || (pair.contains(entry.kind) && pair.contains(other.kind)) {
                    settings.entries[index].enabled = on
                }
            }
        }
    }

    func move(from source: IndexSet, to destination: Int) {
        change { $0.entries.move(fromOffsets: source, toOffset: destination) }
    }

    func nudge(_ id: String, by offset: Int) {
        change { settings in
            guard let index = settings.entries.firstIndex(where: { $0.id == id }),
                  settings.entries.indices.contains(index + offset) else { return }
            settings.entries.swapAt(index, index + offset)
        }
    }

    func remove(_ id: String) {
        change { $0.entries.removeAll { $0.id == id && $0.kind == .app } }
    }

    func restoreDefaults() {
        change { $0 = FinderMenuModel.installedDefaults() }
    }

    func addApps() {
        let panel = NSOpenPanel()
        panel.title = "Add App"
        panel.message = "Choose an app to open files and folders with."
        panel.prompt = "Add"
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        guard panel.runModal() == .OK else { return }

        for url in panel.urls {
            guard let id = Bundle(url: url)?.bundleIdentifier else {
                problem = "“\(url.lastPathComponent)” can’t be added because it has no app ID."
                continue
            }
            let name = url.deletingPathExtension().lastPathComponent
            var entry = MenuEntry(app: "Open in \(name)", bundleID: id,
                                  opensFiles: !MenuSettings.terminals.contains(id))
            change { settings in
                if let index = settings.entries.firstIndex(where: { $0.id == entry.id }) {
                    settings.entries[index].enabled = true
                } else {
                    // Keep apps together, above the other actions.
                    entry.enabled = true
                    let last = settings.entries.lastIndex { $0.kind == .app }
                    settings.entries.insert(entry, at: last.map { $0 + 1 } ?? 0)
                }
            }
        }
    }

    /// The defaults, without apps this Mac doesn't have.
    private static func installedDefaults() -> MenuSettings {
        var settings = MenuSettings.defaults
        settings.entries.removeAll { $0.kind == .app && appURL($0) == nil }
        return settings
    }

    static func appURL(_ entry: MenuEntry) -> URL? {
        entry.bundleID.flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
    }

    // MARK: Finder's own path display

    func setPathBar(_ on: Bool) { setFinderFlag("ShowPathbar", on) }
    func setPathInTitle(_ on: Bool) { setFinderFlag("_FXShowPosixPathInTitle", on) }

    private static func finderFlag(_ key: String) -> Bool {
        let finder = "com.apple.finder" as CFString
        CFPreferencesAppSynchronize(finder)
        return CFPreferencesCopyAppValue(key as CFString, finder) as? Bool ?? false
    }

    private func setFinderFlag(_ key: String, _ on: Bool) {
        let finder = "com.apple.finder" as CFString
        CFPreferencesSetAppValue(key as CFString, on ? kCFBooleanTrue : kCFBooleanFalse, finder)
        CFPreferencesAppSynchronize(finder)
        refresh()
        // Finder only reads these when it starts. macOS reopens it by itself.
        let restart = Process()
        restart.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        restart.arguments = ["Finder"]
        try? restart.run()
    }
}
