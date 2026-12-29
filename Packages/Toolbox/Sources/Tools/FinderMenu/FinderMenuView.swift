import AppKit
import FinderMenuCore
import FinderSync
import SwiftUI
import ToolKit

struct FinderMenuView: View {
    let tool: FinderMenuTool
    let model: FinderMenuModel

    var body: some View {
        ToolPage(tool) {
            Section {
                LabeledContent {
                    Button(model.extensionOn ? "Extension Settings…" : "Turn On…") {
                        FIFinderSyncController.showExtensionManagementInterface()
                    }
                } label: {
                    Label(model.extensionOn ? "The menu is on" : "The menu is off",
                          systemImage: model.extensionOn ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(model.extensionOn ? .green : .orange)
                }
            } footer: {
                Footnote("Finder doesn’t show it in iCloud Drive, Dropbox, OneDrive or Google Drive folders.")
            }

            Section {
                ForEach(model.settings.entries) { entry in
                    EntryRow(model: model, entry: entry)
                }
                .onMove { model.move(from: $0, to: $1) }
            } header: {
                Text("Menu Items")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Button("Add App…") { model.addApps() }
                        Spacer()
                        Button("Restore Defaults") { model.restoreDefaults() }
                    }
                    Footnote("Drag to reorder. Click a name to change it.")
                    if let problem = model.problem {
                        Text(problem).foregroundStyle(.red)
                    }
                }
            }

            Section("Menu") {
                Toggle("Show icons", isOn: option(\.showIcons))
                Toggle("Group everything under one item", isOn: option(\.groupInSubmenu))
                Toggle("Show on external drives", isOn: option(\.includeExternalDrives))
            }

            Section {
                Toggle("Show the path bar at the bottom",
                       isOn: Binding(get: { model.pathBar }, set: { model.setPathBar($0) }))
                Toggle("Show the full path in the title",
                       isOn: Binding(get: { model.pathInTitle }, set: { model.setPathInTitle($0) }))
            } header: {
                Text("Finder Windows")
            } footer: {
                Footnote("Finder restarts when you change these.")
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refresh() // you may be coming back from System Settings
        }
    }

    private func option(_ key: WritableKeyPath<MenuSettings, Bool>) -> Binding<Bool> {
        Binding(get: { model.settings[keyPath: key] },
                set: { value in model.change { $0[keyPath: key] = value } })
    }
}

private struct EntryRow: View {
    let model: FinderMenuModel
    let entry: MenuEntry

    var body: some View {
        HStack(spacing: 8) {
            Toggle("Show \(entry.title)",
                   isOn: Binding(get: { entry.enabled }, set: { model.setEnabled(entry, $0) }))
                .labelsHidden()
            icon.frame(width: 18, height: 18)
            TextField("Name", text: Binding(
                get: { entry.title },
                set: { value in model.edit(entry.id) { $0.title = value } }))
                .textFieldStyle(.plain)
                .labelsHidden()
            if let note {
                Text(note).font(.caption).foregroundStyle(.secondary).fixedSize()
            }
            if entry.kind == .app {
                Picker("Opens", selection: Binding(
                    get: { entry.opensFiles },
                    set: { value in model.edit(entry.id) { $0.opensFiles = value } })) {
                    Text("Opens the item").tag(true)
                    Text("Opens its folder").tag(false)
                }
                .labelsHidden()
                .fixedSize()
                Button { model.remove(entry.id) } label: { Image(systemName: "minus.circle") }
                    .buttonStyle(.borderless)
                    .help("Remove from the menu")
                    .accessibilityLabel("Remove \(entry.title)")
            }
        }
        .contextMenu {
            Button("Move Up") { model.nudge(entry.id, by: -1) }
            Button("Move Down") { model.nudge(entry.id, by: 1) }
        }
    }

    @ViewBuilder private var icon: some View {
        if entry.kind == .app, let url = FinderMenuModel.appURL(entry) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable()
        } else {
            Image(systemName: entry.symbol)
        }
    }

    private var note: String? {
        switch entry.kind {
        case .app: return FinderMenuModel.appURL(entry) == nil ? "Not installed" : nil
        case .move: return "Appears after a Cut"
        case .copy, .paste, .compress: return "Already in Finder’s menu"
        case .cut, .copyPath: return nil
        }
    }
}
