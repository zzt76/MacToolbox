import SwiftUI

/// One tool in the sidebar. Each tool lives in its own folder under
/// Sources/Tools and is listed once in `AllTools`.
@MainActor
public protocol Tool: AnyObject {
    /// Stable: it names saved settings. Never change it once released.
    var id: String { get }
    var name: String { get }
    /// SF Symbol name.
    var symbol: String { get }
    /// One short sentence, shown under the name.
    var summary: String { get }
    /// The color of its icon, as in System Settings.
    var color: Color { get }
    /// Called once, when the app starts.
    func start()
    /// The tool's page in the main window.
    func makeView() -> AnyView
}

public extension Tool {
    func start() {}
    var color: Color { .accentColor }
}

/// A tool with background work that can be switched on and off, from its
/// page and from the menu bar.
@MainActor
public protocol SwitchableTool: Tool {
    var isOn: Bool { get set }
}

/// A tool that handles mactoolbox:// links, such as the Finder menu.
@MainActor
public protocol LinkHandler: AnyObject {
    /// Returns false if the link isn't for this tool.
    func handle(_ url: URL) -> Bool
}

/// Sidebar search: every word must appear in one of the fields.
public enum ToolSearch {
    public static func matches(_ query: String, _ fields: [String]) -> Bool {
        let words = query.split(whereSeparator: \.isWhitespace)
        return words.allSatisfy { word in
            fields.contains { $0.localizedCaseInsensitiveContains(word) }
        }
    }
}

/// File work that should finish before the app quits.
public enum Background {
    public static let queue = DispatchQueue(label: "mactoolbox.work", qos: .userInitiated)
}
