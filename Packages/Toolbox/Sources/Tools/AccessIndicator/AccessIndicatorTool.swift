import AppKit
import Observation
import SwiftUI
import ToolKit
import UniformTypeIdentifiers

/// Hides the "Accessing keyboard and mouse" notice macOS 27.3 puts in the
/// menu bar. The work is done by code from Disbar, in the `Disbar` folder.
@MainActor
@Observable
public final class AccessIndicatorTool: SwitchableTool {
    public let id = "access-indicator"
    public let name = "Access Notice"
    public let symbol = "eye.slash"
    public let summary = "Hide “Accessing keyboard and mouse” from the menu bar."
    public let color: Color = .gray

    /// Older versions of macOS have no such notice.
    public static var isSupported: Bool {
        ProcessInfo.processInfo.isOperatingSystemAtLeast(AccessIndicatorLogic.firstVersion)
    }

    public var isOn: Bool { didSet { defaults.set(isOn, "on"); apply() } }
    var mode: LiveActivityMode { didSet { if mode != oldValue { applyMode() } } }

    private(set) var clients: [DetectedClient] = []
    private(set) var status = IndicatorStatus.working
    private(set) var menuBarAccess = false
    private(set) var preferencesAccess = false
    /// False until the first check, so the page doesn't ask for access it already has.
    private(set) var accessChecked = false
    /// Putting macOS's own settings back.
    private(set) var isPuttingBack = false
    private(set) var putBackFailed = false

    /// Apps chosen on the page. Kept so they come back after switching to all apps, or off and on.
    @ObservationIgnored private var chosen: Set<String>
    @ObservationIgnored private var isRunning = false
    @ObservationIgnored private let defaults = ToolDefaults("access-indicator")
    @ObservationIgnored private var observer: NSObjectProtocol?

    private var hider: ControlCenterMenuBarHider { .shared }

    public init() {
        isOn = defaults.bool("on", default: false)
        mode = ProtectionOverrideManager.mode
        chosen = Set(defaults.decode([String].self, "chosen") ?? [])
    }

    public func start() {
        observer = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                // The notice stays hidden while MacToolbox is closed. This only finishes writes.
                guard let self, self.isRunning else { return }
                self.hider.stopForTermination()
            }
        }
        if isOn || Self.hasChanges { FileAccess.restoreBookmarks() }
        // Switched off, but macOS's settings couldn't be put back then.
        if !isOn && Self.hasChanges { putBack() } else { apply() }
    }

    public func makeView() -> AnyView {
        AnyView(AccessIndicatorView(tool: self))
    }

    // MARK: On and off

    private func apply() {
        guard !isPuttingBack, isOn != isRunning else { return }
        guard isOn else { return putBack() }
        isRunning = true
        putBackFailed = false
        status = .working
        ProtectionOverrideManager.resume()
        applyMode()
        hider.hidesIcon = true
        hider.start()
        hider.expectIcon()
    }

    func putBack() {
        guard !isPuttingBack else { return }
        isPuttingBack = true
        isRunning = false
        Task {
            putBackFailed = !(await Self.restoreSettings())
            isPuttingBack = false
            // It may have been switched on again meanwhile.
            apply()
        }
    }

    private static var hasChanges: Bool {
        ControlCenterAllowlist.hasSavedOriginals || ProtectionOverrideManager.hasSavedOriginals
    }

    /// The icon first: while Live Activities are still hidden, macOS shows it
    /// again by itself, so the menu bar needn't restart.
    private static func restoreSettings() async -> Bool {
        let icon = await withCheckedContinuation { continuation in
            ControlCenterMenuBarHider.shared.restorePreferences(restartMenuBar: false) { continuation.resume(returning: $0) }
        }
        let activities = await ProtectionOverrideManager.restore()
        return icon && activities
    }

    // MARK: Uninstalling

    /// `make uninstall` opens the app with this, to put macOS's settings back.
    public static func wantsPutBack(_ arguments: [String]) -> Bool {
        arguments.contains("--put-back-notice")
    }

    public static func putBackForUninstall() async -> Bool {
        FileAccess.restoreBookmarks()
        guard await restoreSettings() else { return false }
        ToolDefaults("access-indicator").set(false, "on")
        return true
    }

    // MARK: Apps

    private func applyMode() {
        guard isRunning else {
            ProtectionOverrideManager.saveMode(mode)
            return
        }
        ProtectionOverrideManager.setMode(mode, chosen: chosen) { [weak self] in self?.show($0) }
        hider.expectIcon()
    }

    func isHidden(_ client: DetectedClient) -> Bool {
        client.isLiveActivityHidden || chosen.contains(client.id)
    }

    /// Chooses apps macOS hasn't seen yet.
    func addApps() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        panel.message = "Choose apps you trust. macOS won’t show the notice for them."
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            guard let id = Bundle(url: url)?.bundleIdentifier, id != Bundle.main.bundleIdentifier else { continue }
            setHidden(true, DetectedClient(id: id, displayName: ProtectionOverrideManager.friendlyName(for: id),
                                           isLiveActivityHidden: false))
        }
    }

    func icon(_ client: DetectedClient) -> NSImage {
        if let path = client.bundlePath { return NSWorkspace.shared.icon(forFile: path) }
        if client.id.hasPrefix("/") { return NSWorkspace.shared.icon(forFile: client.id) }
        return NSWorkspace.shared.appIcon(client.id) ?? NSWorkspace.shared.icon(for: .application)
    }

    func setHidden(_ hidden: Bool, _ client: DetectedClient) {
        if hidden { chosen.insert(client.id) } else { chosen.remove(client.id) }
        defaults.encode(chosen.sorted(), "chosen")
        if let index = clients.firstIndex(where: { $0.id == client.id }) {
            clients[index].isLiveActivityHidden = hidden
        }
        ProtectionOverrideManager.setHiddenInBackground(hidden, forClients: [client.id]) { [weak self] in self?.show($0) }
        if hidden { hider.expectIcon() }
    }

    private func show(_ found: [DetectedClient]) {
        let listed = AccessIndicatorLogic.listed(found, chosen: chosen, me: Bundle.main.bundleIdentifier,
                                                 name: ProtectionOverrideManager.friendlyName)
        if listed != clients { clients = listed }
    }

    // MARK: Access and status

    func allow(_ location: FileAccess.Location) {
        FileAccess.request([location])
        Task { await refresh(accessAge: 0) }
    }

    func tryAgain() {
        status = .working
        hider.ensureHidden(forceRestart: true)
    }

    /// Runs while the page is open and the tool is on.
    func monitor() async {
        while !Task.isCancelled {
            await refresh(accessAge: preferencesAccess ? 30 : 3)
            try? await Task.sleep(for: .seconds(2))
        }
    }

    private func refresh(accessAge: TimeInterval) async {
        guard isRunning else { return }
        let signals = hider.visibilitySignals
        let (menuBar, preferences, visible) = await Task.detached(priority: .utility) {
            (FileAccess.controlCenterReadable(), FileAccess.preferencesWritable(maxAge: accessAge),
             ControlCenterMenuBarHider.isIconVisibleNow(signals: signals))
        }.value
        guard isRunning else { return }
        let gained = accessChecked && ((menuBar && !menuBarAccess) || (preferences && !preferencesAccess))
        menuBarAccess = menuBar
        preferencesAccess = preferences
        accessChecked = true
        // Access was just given: hide right away.
        if gained {
            applyMode()
            hider.ensureHidden()
        } else {
            ProtectionOverrideManager.loadDetectedClients { [weak self] in self?.show($0) }
        }
        status = AccessIndicatorLogic.status(
            hasAccess: menuBar && preferences, unsupported: hider.isUnsupported,
            hasError: hider.statusError != nil && !gained, gaveUp: hider.hasGivenUpOnIcon, iconVisible: visible)
    }

    /// Two apps changing the same settings would undo each other's work.
    var disbarIsRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: "com.stuible.Disbar").isEmpty
    }
}

private struct AccessIndicatorView: View {
    @Bindable var tool: AccessIndicatorTool

    var body: some View {
        ToolPage(tool, isOn: $tool.isOn) {
            if tool.putBackFailed {
                Section {
                    Warning("MacToolbox couldn’t put macOS’s own settings back.")
                    Button("Try Again") { tool.putBack() }
                }
            }
            if tool.isOn && tool.disbarIsRunning {
                Section { Warning("Disbar is running too. Use only one of them, or they undo each other’s changes.") }
            }
            if tool.isOn {
                Section {
                    LabeledContent("Status") {
                        HStack {
                            Text(tool.status.label)
                            if tool.status == .failed {
                                Button("Try Again") { tool.tryAgain() }
                                    .help("Restarts the menu bar, which blinks for a moment.")
                            }
                        }
                    }
                }
                if tool.accessChecked {
                    Section("Access") {
                        AccessRow("Menu bar settings", "Control Center’s Preferences folder, to hide the icon.",
                                  allowed: tool.menuBarAccess) { tool.allow(.controlCenter) }
                        AccessRow("Live Activity settings", "com.apple.universalaccess.plist, to hide the notice.",
                                  allowed: tool.preferencesAccess) { tool.allow(.universalAccess) }
                        PermissionRow(.accessibility, reason: "To check that the icon is gone.")
                    }
                }
            }
            Section {
                Picker("Hide it for", selection: $tool.mode) {
                    Text("MacToolbox and apps I choose").tag(LiveActivityMode.selectedApps)
                    Text("All apps").tag(LiveActivityMode.allApps)
                }
                if tool.isOn && tool.mode == .selectedApps {
                    if tool.clients.isEmpty {
                        Text("No other apps yet. Apps appear here once they use your keyboard or mouse.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(tool.clients) { client in
                        Toggle(isOn: Binding { tool.isHidden(client) } set: { tool.setHidden($0, client) }) {
                            HStack {
                                Image(nsImage: tool.icon(client)).resizable().frame(width: 20, height: 20)
                                    .accessibilityHidden(true)
                                Text(client.displayName)
                            }
                        }
                    }
                    Button("Add App…") { tool.addApps() }
                }
            } footer: {
                Footnote("The notice tells you when an app can see or control your keyboard and mouse. Hide it only for apps you trust: with All apps, macOS won’t tell you about new ones either.")
            }
            Section {
                LabeledContent {
                    Link("View on GitHub", destination: URL(string: "https://github.com/stuible/disbar")!)
                } label: {
                    Text("Based on Disbar")
                    Text("By Josh Stuible, under the MIT License.")
                }
            } footer: {
                Footnote("The notice stays hidden while MacToolbox is closed. Turn this off before you delete the app, to put macOS’s settings back.")
            }
        }
        .task(id: tool.isOn) { if tool.isOn { await tool.monitor() } }
        .disabled(tool.isPuttingBack)
    }
}

private struct AccessRow: View {
    let name: String
    let reason: String
    let allowed: Bool
    let allow: () -> Void

    init(_ name: String, _ reason: String, allowed: Bool, allow: @escaping () -> Void) {
        self.name = name
        self.reason = reason
        self.allowed = allowed
        self.allow = allow
    }

    var body: some View {
        LabeledContent {
            if allowed {
                Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            } else {
                Button("Allow…", action: allow)
            }
        } label: {
            Text(name)
            Text(reason)
        }
    }
}
