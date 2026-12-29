import Foundation

/// One line in the right-click menu.
public struct MenuEntry: Codable, Equatable, Identifiable {
    public enum Kind: String, Codable {
        case app, cut, move, copy, paste, copyPath, compress
    }

    public var kind: Kind
    /// Only for .app.
    public var bundleID: String?
    public var title: String
    public var enabled: Bool
    /// Only for .app. true: opens the selected files themselves (editors).
    /// false: opens the folder that contains them (terminals).
    public var opensFiles: Bool

    public var id: String { kind == .app ? "app:\(bundleID ?? "")" : kind.rawValue }

    public init(_ kind: Kind, _ title: String, enabled: Bool = true) {
        self.kind = kind
        self.title = title
        self.enabled = enabled
        opensFiles = true
    }

    public init(app title: String, bundleID: String, opensFiles: Bool) {
        kind = .app
        self.bundleID = bundleID
        self.title = title
        enabled = true
        self.opensFiles = opensFiles
    }

    /// SF Symbol for the built-in actions. Apps use their own icon.
    public var symbol: String {
        switch kind {
        case .app: return "app"
        case .cut: return "scissors"
        case .move: return "arrow.right.doc.on.clipboard"
        case .copy: return "doc.on.doc"
        case .paste: return "doc.on.clipboard"
        case .copyPath: return "link"
        case .compress: return "archivebox"
        }
    }
}

/// What the Finder Menu page edits. The app writes it to a small file that
/// the Finder extension reads each time a menu opens.
public struct MenuSettings: Codable, Equatable {
    public var entries: [MenuEntry]
    public var groupInSubmenu = false
    public var showIcons = true
    public var includeExternalDrives = true

    public init(entries: [MenuEntry]) {
        self.entries = entries
    }

    /// Terminals open folders rather than files.
    public static let terminals: Set<String> = [
        "com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty",
        "dev.warp.Warp-Stable", "net.kovidgoyal.kitty", "com.github.wez.wezterm", "org.alacritty",
    ]

    public static let defaults = MenuSettings(entries: [
        MenuEntry(app: "Open in VS Code", bundleID: "com.microsoft.VSCode", opensFiles: true),
        MenuEntry(app: "Open in Cursor", bundleID: "com.todesktop.230313mzl4w4u92", opensFiles: true),
        MenuEntry(app: "Open in Terminal", bundleID: "com.apple.Terminal", opensFiles: false),
        MenuEntry(app: "Open in iTerm", bundleID: "com.googlecode.iterm2", opensFiles: false),
        MenuEntry(app: "Open in Ghostty", bundleID: "com.mitchellh.ghostty", opensFiles: false),
        MenuEntry(app: "Open in Warp", bundleID: "dev.warp.Warp-Stable", opensFiles: false),
        MenuEntry(.cut, "Cut"),
        MenuEntry(.move, "Move Here"),
        MenuEntry(.copyPath, "Copy Path"),
        // Off because Finder's own menu already has these.
        MenuEntry(.copy, "Copy", enabled: false),
        MenuEntry(.paste, "Paste", enabled: false),
        MenuEntry(.compress, "Compress", enabled: false),
    ])

    // MARK: File

    public static let changedNotification = "mactoolbox.finderMenu.changed"

    /// The extension's sandbox gives it a private home folder, so ask the
    /// system for the real one.
    public static let fileURL: URL = {
        var home = NSHomeDirectory()
        if let user = getpwuid(getuid()), let dir = user.pointee.pw_dir { home = String(cString: dir) }
        return URL(fileURLWithPath: home)
            .appendingPathComponent("Library/Application Support/MacToolbox/finder-menu.json")
    }()

    /// nil if nothing has been saved yet or the file can't be read.
    public static func load(from url: URL = fileURL) -> MenuSettings? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(MenuSettings.self, from: data)
    }

    public func save(to url: URL = fileURL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: url, options: .atomic)
    }
}

/// Decides which lines a menu gets. No UI code, so it can be tested anywhere.
public enum MenuPlan {
    public enum Clipboard { case noFiles, copiedFiles, cutFiles }

    public struct Context {
        /// false when empty space was clicked.
        public var onItems: Bool
        /// Exactly one folder is selected.
        public var onSingleFolder: Bool
        public var clipboard: Clipboard

        public init(onItems: Bool, onSingleFolder: Bool, clipboard: Clipboard) {
            self.onItems = onItems
            self.onSingleFolder = onSingleFolder
            self.clipboard = clipboard
        }
    }

    public static func entries(_ settings: MenuSettings, _ context: Context,
                               isInstalled: (String) -> Bool) -> [MenuEntry] {
        let hasDestination = !context.onItems || context.onSingleFolder
        return settings.entries.compactMap { entry in
            guard entry.enabled else { return nil }
            let show: Bool
            switch entry.kind {
            case .app: show = entry.bundleID.map(isInstalled) ?? false
            case .cut, .copy, .compress: show = context.onItems
            case .copyPath: show = true
            case .move: show = hasDestination && context.clipboard == .cutFiles
            case .paste: show = hasDestination && context.clipboard == .copiedFiles
            }
            guard show else { return nil }

            var line = entry
            if let original = MenuSettings.defaults.entries.first(where: { $0.id == entry.id }) {
                if line.title.trimmingCharacters(in: .whitespaces).isEmpty { line.title = original.title }
                // Say where things will go, unless the person chose their own wording.
                if context.onItems, line.title == original.title {
                    if entry.kind == .move { line.title = "Move Into This Folder" }
                    if entry.kind == .paste { line.title = "Paste Into This Folder" }
                }
            } else if line.title.trimmingCharacters(in: .whitespaces).isEmpty {
                line.title = "Open"
            }
            return line
        }
    }
}
