import Foundation

/// An app to quit or hide when its last window closes.
struct QuitRule: Codable, Equatable, Identifiable {
    enum Action: String, Codable, CaseIterable {
        case quit, hide
    }

    var bundleID: String
    var name: String
    var action: Action

    var id: String { bundleID }
}

enum AutoQuitLogic {
    static let finder = "com.apple.finder"

    /// Apps suggested the first time. Only installed ones are kept.
    static let suggested: [QuitRule] = [
        QuitRule(bundleID: "com.apple.Preview", name: "Preview", action: .quit),
        QuitRule(bundleID: "com.adobe.Acrobat.Pro", name: "Adobe Acrobat", action: .quit),
        QuitRule(bundleID: "com.adobe.Reader", name: "Adobe Acrobat Reader", action: .quit),
        QuitRule(bundleID: finder, name: "Finder", action: .hide),
    ]

    /// Quitting Finder would take the icons off the desktop, so it can only hide.
    static func actions(for bundleID: String) -> [QuitRule.Action] {
        bundleID == finder ? [.hide] : QuitRule.Action.allCases
    }

    /// Adds an app to the list, or does nothing if it's already there.
    static func adding(_ rule: QuitRule, to rules: [QuitRule]) -> [QuitRule] {
        guard !rules.contains(where: { $0.bundleID == rule.bundleID }) else { return rules }
        var rule = rule
        if !actions(for: rule.bundleID).contains(rule.action) { rule.action = actions(for: rule.bundleID)[0] }
        return rules + [rule]
    }

    /// Which windows count. Floating palettes, inspectors and the like don't,
    /// since apps keep those around without a document.
    static func counts(subrole: String?) -> Bool {
        subrole == "AXStandardWindow" || subrole == "AXDialog"
    }
}

/// Follows one app's window count, and says when it drops to zero.
struct WindowCountTracker {
    private(set) var last: Int?

    /// Returns true only when the count goes from some windows to none. An
    /// app that starts with no windows is left alone.
    mutating func update(_ count: Int) -> Bool {
        defer { last = count }
        return (last ?? 0) > 0 && count == 0
    }
}
