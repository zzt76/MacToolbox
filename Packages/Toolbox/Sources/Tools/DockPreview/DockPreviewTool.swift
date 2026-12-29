import AppKit
import Observation
import SwiftUI
import ToolKit

/// Shows an app's windows when the pointer rests on its Dock icon.
@MainActor
@Observable
public final class DockPreviewTool: SwitchableTool {
    public let id = "dock-preview"
    public let name = "Dock Previews"
    public let symbol = "dock.rectangle"
    public let summary = "See an app’s windows when you point at its icon in the Dock."
    public let color: Color = .teal

    public var isOn: Bool { didSet { save() } }
    /// Seconds before the panel appears.
    var delay: Double { didSet { save() } }
    var size: PreviewSize { didSet { save() } }
    /// Give each window a row, with a tile for each of its tabs.
    var showTabs: Bool { didSet { save() } }

    enum PreviewSize: Int, CaseIterable, Identifiable {
        case small = 150, medium = 200, large = 280
        var id: Int { rawValue }
        var label: String {
            switch self {
            case .small: return "Small"
            case .medium: return "Medium"
            case .large: return "Large"
            }
        }
    }

    @ObservationIgnored private let defaults = ToolDefaults("dock-preview")
    @ObservationIgnored private let controller = DockPreviewController()
    @ObservationIgnored private var observer: NSObjectProtocol?

    public init() {
        isOn = defaults.bool("on", default: false)
        delay = defaults.double("delay", default: 0.25)
        size = PreviewSize(rawValue: defaults.int("size", default: 200)) ?? .medium
        showTabs = defaults.bool("tabs", default: true)
    }

    public func start() {
        observer = NotificationCenter.default.addObserver(forName: Permissions.changed, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        }
        update()
    }

    public func makeView() -> AnyView {
        AnyView(DockPreviewView(tool: self))
    }

    private func save() {
        defaults.set(isOn, "on")
        defaults.set(delay, "delay")
        defaults.set(size.rawValue, "size")
        defaults.set(showTabs, "tabs")
        update()
    }

    private func update() {
        controller.delay = delay
        controller.tileWidth = CGFloat(size.rawValue)
        controller.showTabs = showTabs
        if isOn && Permissions.shared.has(.accessibility) {
            controller.start()
        } else {
            controller.stop()
        }
    }
}

private struct DockPreviewView: View {
    @Bindable var tool: DockPreviewTool

    var body: some View {
        ToolPage(tool, isOn: $tool.isOn) {
            Section {
                LabeledContent("Wait before showing") {
                    HStack {
                        Slider(value: Binding(get: { tool.delay },
                                              set: { tool.delay = ($0 * 20).rounded() / 20 }),
                               in: 0...1)
                            .labelsHidden()
                            .frame(maxWidth: 200)
                        Text("\(tool.delay, specifier: "%.2f") s")
                            .monospacedDigit()
                            .frame(width: 48, alignment: .trailing)
                    }
                }
                Picker("Preview size", selection: $tool.size) {
                    ForEach(DockPreviewTool.PreviewSize.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                Toggle("Show tabs", isOn: $tool.showTabs)
            } footer: {
                Footnote("Click a window or a tab to bring it to the front. A window macOS can’t take a picture of shows the app’s icon.\n\nWith Show tabs on, each window that has tabs gets its own row, with a tile for each tab. This works for Finder, Terminal, Chrome and other apps that let macOS see their tabs. Browsers draw only the tab in front, so their other tabs show the app’s icon.")
            }

            Section("Permissions") {
                PermissionRow(.accessibility, reason: "Needed to know which Dock icon you point at.")
                PermissionRow(.screenRecording, reason: "Needed to show what’s in each window and its title.")
            }
        }
    }
}
