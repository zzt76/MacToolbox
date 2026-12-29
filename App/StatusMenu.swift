import AppKit
import ToolKit

/// The menu bar icon: switch tools on and off without opening the window.
@MainActor
final class StatusMenu: NSObject, NSMenuDelegate {
    private let tools: [any Tool]
    private let openWindow: () -> Void
    private let openSettings: () -> Void
    private var item: NSStatusItem?

    init(tools: [any Tool], settings: AppSettings, openWindow: @escaping () -> Void, openSettings: @escaping () -> Void) {
        self.tools = tools
        self.openWindow = openWindow
        self.openSettings = openSettings
    }

    var isVisible = false {
        didSet {
            if isVisible, item == nil {
                let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
                item.button?.image = NSImage(systemSymbolName: "wrench.and.screwdriver",
                                             accessibilityDescription: "MacToolbox")
                let menu = NSMenu()
                menu.delegate = self
                item.menu = menu
                self.item = item
            } else if !isVisible, let item {
                NSStatusBar.system.removeStatusItem(item)
                self.item = nil
            }
        }
    }

    /// Built each time it opens, so the checkmarks are current.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        for tool in tools.compactMap({ $0 as? any SwitchableTool }) {
            let entry = NSMenuItem(title: tool.name, action: #selector(toggle(_:)), keyEquivalent: "")
            entry.target = self
            entry.state = tool.isOn ? .on : .off
            entry.representedObject = tool.id
            entry.image = NSImage(systemSymbolName: tool.symbol, accessibilityDescription: nil)
            menu.addItem(entry)
        }
        menu.addItem(.separator())
        menu.addItem(action("Open MacToolbox", #selector(open), symbol: "macwindow"))
        menu.addItem(action("Settings…", #selector(settings), key: ",", symbol: "gearshape"))
        menu.addItem(.separator())
        // Shows which copy is running, to tell builds apart.
        let version = NSMenuItem(title: "Version \(AppVersion.current)", action: nil, keyEquivalent: "")
        version.isEnabled = false
        menu.addItem(version)
        let quit = NSMenuItem(title: "Quit MacToolbox", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.image = NSImage(systemSymbolName: "power", accessibilityDescription: nil)
        menu.addItem(quit)
    }

    private func action(_ title: String, _ selector: Selector, key: String = "", symbol: String? = nil) -> NSMenuItem {
        let entry = NSMenuItem(title: title, action: selector, keyEquivalent: key)
        entry.target = self
        entry.image = symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
        return entry
    }

    @objc private func toggle(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String,
              let tool = tools.first(where: { $0.id == id }) as? any SwitchableTool else { return }
        tool.isOn.toggle()
    }

    @objc private func open() { openWindow() }
    @objc private func settings() { openSettings() }
}
