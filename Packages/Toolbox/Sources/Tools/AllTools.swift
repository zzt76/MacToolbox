import ToolKit

/// Every tool, in sidebar order. To add a tool, make a folder next to this
/// file with a class that conforms to `Tool`, and add one line here.
@MainActor
public enum AllTools {
    public static func make() -> [any Tool] {
        [
            FinderMenuTool(),
            ScrollReverseTool(),
            DockPreviewTool(),
            WindowSwitcherTool(),
            AutoQuitTool(),
            KeepAwakeTool(),
        ]
    }
}
