import AppKit
import SwiftUI

/// The standard layout for a tool's page: a header with its name, summary
/// and on/off switch, then the tool's own sections.
public struct ToolPage<Content: View>: View {
    private let tool: any Tool
    private let isOn: Binding<Bool>?
    private let content: Content

    public init(_ tool: any Tool, isOn: Binding<Bool>? = nil, @ViewBuilder content: () -> Content) {
        self.tool = tool
        self.isOn = isOn
        self.content = content()
    }

    public var body: some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    ToolIcon(tool, size: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(tool.name).font(.title3.weight(.semibold))
                        Text(tool.summary).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let isOn {
                        Toggle("Turn \(tool.name) on or off", isOn: isOn)
                            .toggleStyle(.switch)
                            .labelsHidden()
                    }
                }
                .padding(.vertical, 4)
            }
            content
        }
        .formStyle(.grouped)
    }
}

/// A tool's symbol, white on a rounded square of its color, as System
/// Settings shows its panes.
public struct ToolIcon: View {
    private let symbol: String
    private let color: Color
    private let size: CGFloat

    public init(_ tool: any Tool, size: CGFloat) {
        symbol = tool.symbol
        color = tool.color
        self.size = size
    }

    public var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.52, weight: .medium))
            .symbolRenderingMode(.monochrome)
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(color.gradient, in: RoundedRectangle(cornerRadius: size * 0.26, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// A row that says whether a permission is allowed, with a button to allow it.
public struct PermissionRow: View {
    private let permission: Permission
    private let reason: String

    public init(_ permission: Permission, reason: String) {
        self.permission = permission
        self.reason = reason
    }

    public var body: some View {
        LabeledContent {
            if Permissions.shared.has(permission) {
                Label("Allowed", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            } else {
                Button("Allow…") { permission.request() }
            }
        } label: {
            Text(permission.name)
            Text(reason)
        }
    }
}

/// Explanation under a section, aligned with the rows above it.
public struct Footnote: View {
    private let text: String

    public init(_ text: String) {
        self.text = text
    }

    public var body: some View {
        Text(text)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A one-line warning inside a form.
public struct Warning: View {
    private let text: String

    public init(_ text: String) {
        self.text = text
    }

    public var body: some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .foregroundStyle(.orange)
    }
}

public enum Alerts {
    /// Safe to call from any thread.
    public static func show(_ title: String, _ detail: String) {
        DispatchQueue.main.async {
            let alert = NSAlert()
            alert.messageText = title
            alert.informativeText = detail
            NSApp.activate()
            alert.runModal()
        }
    }
}

public extension NSWorkspace {
    /// The icon of an installed app, or nil if it isn't installed.
    func appIcon(_ bundleID: String) -> NSImage? {
        urlForApplication(withBundleIdentifier: bundleID).map { icon(forFile: $0.path) }
    }
}
