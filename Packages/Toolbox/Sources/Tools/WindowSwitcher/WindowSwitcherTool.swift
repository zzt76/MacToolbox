import AppKit
import Observation
import SwiftUI
import ToolKit

/// Switches apps and windows the Windows way, with a picture of each.
@MainActor
@Observable
public final class WindowSwitcherTool: SwitchableTool {
    public let id = "window-switcher"
    public let name = "Window Switcher"
    public let symbol = "rectangle.on.rectangle"
    public let summary = "Switch apps with Command-Tab and windows with Command-`, with a picture of each."
    public let color: Color = .purple

    public var isOn: Bool { didSet { save() } }
    /// Command-Tab shows apps.
    var apps: Bool { didSet { save() } }
    /// Command-` shows the front app's windows.
    var windows: Bool { didSet { save() } }
    /// A tile for each tab in Command-`.
    var showTabs: Bool { didSet { save() } }
    var size: SwitcherSize { didSet { save() } }
    var theme: SwitcherTheme { didSet { save() } }
    /// Command-Tab lists apps with no windows, such as Finder showing only the desktop.
    var showWindowless: Bool { didSet { save() } }
    /// On, with permission, but macOS still refused.
    private(set) var failed = false

    @ObservationIgnored private let defaults = ToolDefaults("window-switcher")
    @ObservationIgnored private let controller = SwitcherController()
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    public init() {
        isOn = defaults.bool("on", default: false)
        apps = defaults.bool("apps", default: true)
        windows = defaults.bool("windows", default: true)
        showTabs = defaults.bool("tabs", default: true)
        size = SwitcherSize(rawValue: defaults.int("size", default: 0)) ?? .auto
        theme = SwitcherTheme(rawValue: defaults.int("theme", default: 0)) ?? .system
        showWindowless = defaults.bool("windowless", default: false)
    }

    public func start() {
        // macOS's own shortcuts stay off after a crash until switched back.
        NativeShortcuts.restoreIfLeftOff()
        observers.append(NotificationCenter.default.addObserver(forName: Permissions.changed, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        })
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            // Gives Command-Tab back to macOS.
            MainActor.assumeIsolated { self?.controller.stop() }
        })
        update()
    }

    public func makeView() -> AnyView {
        AnyView(WindowSwitcherView(tool: self))
    }

    private func save() {
        defaults.set(isOn, "on")
        defaults.set(apps, "apps")
        defaults.set(windows, "windows")
        defaults.set(showTabs, "tabs")
        defaults.set(size.rawValue, "size")
        defaults.set(theme.rawValue, "theme")
        defaults.set(showWindowless, "windowless")
        update()
    }

    private func update() {
        controller.size = size
        controller.theme = theme
        controller.showWindowless = showWindowless
        controller.showTabs = showTabs
        if isOn && Permissions.shared.has(.accessibility) {
            failed = !controller.start(apps: apps, windows: windows)
        } else {
            controller.stop()
            failed = false
        }
    }
}

private struct WindowSwitcherView: View {
    @Bindable var tool: WindowSwitcherTool

    var body: some View {
        ToolPage(tool, isOn: $tool.isOn) {
            if tool.failed {
                Section {
                    Warning("macOS didn’t let MacToolbox see the keyboard. Remove MacToolbox from Accessibility in System Settings, then allow it again.")
                }
            }
            Section {
                Toggle(isOn: $tool.apps) {
                    Text("Command-Tab switches apps")
                    Text("A tile for each app with a window, showing its front window, most recent first.")
                }
                Toggle("Show apps with no windows", isOn: $tool.showWindowless)
                    .disabled(!tool.apps)
                Toggle(isOn: $tool.windows) {
                    Text("Command-` switches windows")
                    Text("A tile for each window of the app you’re in.")
                }
                Toggle("Show tabs", isOn: $tool.showTabs)
                    .disabled(!tool.windows)
                Picker(selection: $tool.size) {
                    ForEach(SwitcherSize.allCases) { Text($0.label).tag($0) }
                } label: {
                    Text("Picture size")
                    Text(tool.size == .auto ? "Big for a few windows, smaller for many, so all fit." : "Smaller if they don’t all fit.")
                }
                .pickerStyle(.segmented)
                Picker("Theme", selection: $tool.theme) {
                    ForEach(SwitcherTheme.allCases) { Text($0.label).tag($0) }
                }
            } footer: {
                Footnote("Hold Command and press Tab or ` to move along; add Shift to go back. The arrow keys work too. Let go of Command to switch, or press Escape to stay. While choosing, Q quits the chosen app, W closes the chosen window and M minimizes it. Point at a card for buttons that do the same, and make it full screen.\n\nA quick press switches straight to the last app or the next window, without showing the pictures. Holding Command shows them at once with the pictures from last time, and fresh ones fill in. To keep those ready, MacToolbox takes a new picture of an app’s windows just after you leave it. While you type a password, macOS keeps keys private, so its own switcher works instead.")
            }

            Section("Permissions") {
                PermissionRow(.accessibility, reason: "Needed to see Command-Tab and to switch windows.")
                PermissionRow(.screenRecording, reason: "Needed to show what’s in each window.")
            }
        }
    }
}
