import AppKit
import Observation
import SwiftUI
import ToolKit
import UniformTypeIdentifiers

/// Quits, or hides, chosen apps when their last window closes, the way most
/// Windows apps behave.
@MainActor
@Observable
public final class AutoQuitTool: SwitchableTool {
    public let id = "auto-quit"
    public let name = "Auto Quit"
    public let symbol = "xmark.rectangle"
    public let summary = "Quit or hide chosen apps when you close their last window."
    public let color: Color = .red

    public var isOn: Bool { didSet { save() } }
    private(set) var rules: [QuitRule] { didSet { save() } }

    @ObservationIgnored private let defaults = ToolDefaults("auto-quit")
    @ObservationIgnored private let watcher = WindowCloseWatcher()
    @ObservationIgnored private var observer: NSObjectProtocol?

    public init() {
        isOn = defaults.bool("on", default: false)
        rules = defaults.decode([QuitRule].self, "apps")
            ?? AutoQuitLogic.suggested.filter { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0.bundleID) != nil }
    }

    public func start() {
        watcher.onLastWindowClosed = { [weak self] app in self?.lastWindowClosed(app) }
        observer = NotificationCenter.default.addObserver(forName: Permissions.changed, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        }
        update()
    }

    public func makeView() -> AnyView {
        AnyView(AutoQuitView(tool: self))
    }

    func setAction(_ action: QuitRule.Action, for id: String) {
        guard let index = rules.firstIndex(where: { $0.id == id }) else { return }
        rules[index].action = action
    }

    func remove(_ id: String) {
        rules.removeAll { $0.id == id }
    }

    func addApps() {
        let panel = NSOpenPanel()
        panel.title = "Add App"
        panel.message = "Choose apps to quit when you close their last window."
        panel.prompt = "Add"
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            guard let id = Bundle(url: url)?.bundleIdentifier else { continue }
            let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
            rules = AutoQuitLogic.adding(QuitRule(bundleID: id, name: name, action: .quit), to: rules)
        }
    }

    private func save() {
        defaults.set(isOn, "on")
        defaults.encode(rules, "apps")
        update()
    }

    private func update() {
        watcher.bundleIDs = Set(rules.map(\.bundleID))
        if isOn && Permissions.shared.has(.accessibility) {
            watcher.start()
        } else {
            watcher.stop()
        }
    }

    private func lastWindowClosed(_ app: NSRunningApplication) {
        guard isOn, let rule = rules.first(where: { $0.bundleID == app.bundleIdentifier }) else { return }
        switch rule.action {
        case .quit: app.terminate() // the same as Command-Q, so unsaved work still asks first
        case .hide: app.hide()
        }
    }
}

private struct AutoQuitView: View {
    @Bindable var tool: AutoQuitTool

    var body: some View {
        ToolPage(tool, isOn: $tool.isOn) {
            Section {
                if tool.rules.isEmpty {
                    Text("No apps yet.").foregroundStyle(.secondary)
                }
                ForEach(tool.rules) { rule in
                    RuleRow(tool: tool, rule: rule)
                }
            } header: {
                Text("Apps")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Button("Add App…") { tool.addApps() }
                        Spacer()
                    }
                    Footnote("Finder can only hide, so the desktop keeps its icons. An app with a window on another desktop may still quit.")
                }
            }

            Section("Permissions") {
                PermissionRow(.accessibility, reason: "Needed to see when windows close.")
            }
        }
    }
}

private struct RuleRow: View {
    let tool: AutoQuitTool
    let rule: QuitRule

    var body: some View {
        HStack(spacing: 8) {
            if let icon = NSWorkspace.shared.appIcon(rule.bundleID) {
                Image(nsImage: icon).resizable().frame(width: 20, height: 20)
            } else {
                Image(systemName: "app.dashed").frame(width: 20, height: 20)
            }
            Text(rule.name)
            Spacer()
            Picker("When the last window closes", selection: Binding(
                get: { rule.action }, set: { tool.setAction($0, for: rule.id) })) {
                ForEach(AutoQuitLogic.actions(for: rule.bundleID), id: \.self) { action in
                    Text(action == .quit ? "Quit" : "Hide").tag(action)
                }
            }
            .labelsHidden()
            .fixedSize()
            Button { tool.remove(rule.id) } label: { Image(systemName: "minus.circle") }
                .buttonStyle(.borderless)
                .help("Remove from the list")
                .accessibilityLabel("Remove \(rule.name)")
        }
    }
}
