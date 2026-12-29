import AppKit
import FinderMenuCore
import SwiftUI
import ToolKit

/// Adds actions to Finder's right-click menu. The menu itself is built by the
/// Finder extension, which is sandboxed and sends each click here as a link.
@MainActor
public final class FinderMenuTool: Tool, LinkHandler {
    public let id = "finder-menu"
    public let name = "Finder Menu"
    public let symbol = "contextualmenu.and.cursorarrow"
    public let summary = "Add your own actions to Finder’s right-click menu."
    public let color: Color = .blue

    private let model = FinderMenuModel()

    public init() {
        // The extension needs the token before its first click can reach us.
        do { try Request.makeToken() } catch { NSLog("MacToolbox: couldn't save the link token: \(error)") }
    }

    public func makeView() -> AnyView {
        AnyView(FinderMenuView(tool: self, model: model))
    }

    public func handle(_ url: URL) -> Bool {
        guard let request = Request(url: url) else { return false }
        handle(request)
        return true
    }

    // MARK: Actions

    private func handle(_ request: Request) {
        let items = request.items.map { URL(fileURLWithPath: $0) }
        let folder = request.folder.map { URL(fileURLWithPath: $0, isDirectory: true) }

        switch request.action {
        case .open:
            open(items.isEmpty ? [folder].compactMap { $0 } : items, appID: request.appID)
        case .cut:
            putOnClipboard(items, cut: true)
        case .copy:
            putOnClipboard(items, cut: false)
        case .paste:
            if let folder { paste(into: folder) }
        case .compress:
            Background.queue.async {
                do { try FileOps.compress(items) } catch {
                    Alerts.show("Couldn’t compress", error.localizedDescription)
                }
            }
        }
    }

    private func open(_ urls: [URL], appID: String?) {
        guard !urls.isEmpty,
              let appID,
              // Only apps that are in the menu.
              model.settings.entries.contains(where: { $0.kind == .app && $0.bundleID == appID }),
              let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: appID)
        else { return }

        NSWorkspace.shared.open(urls, withApplicationAt: appURL,
                                configuration: NSWorkspace.OpenConfiguration()) { _, error in
            let name = appURL.deletingPathExtension().lastPathComponent
            if let error { Alerts.show("Couldn’t open \(name)", error.localizedDescription) }
        }
    }

    private func putOnClipboard(_ urls: [URL], cut: Bool) {
        let entries: [NSPasteboardItem] = urls.map { url in
            let entry = NSPasteboardItem()
            entry.setString(url.absoluteString, forType: .fileURL)
            if cut { entry.setString("1", forType: NSPasteboard.PasteboardType(cutMarkerType)) }
            return entry
        }
        guard !entries.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects(entries)
    }

    private func paste(into folder: URL) {
        let clipboard = NSPasteboard.general
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        let read = clipboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL] ?? []
        let sources = read.map { URL(fileURLWithPath: $0.path) } // resolves Finder's file-ID links
        guard !sources.isEmpty else {
            Alerts.show("Nothing to paste", "There are no files on the clipboard.")
            return
        }
        let isCut = clipboard.types?.contains(NSPasteboard.PasteboardType(cutMarkerType)) ?? false
        let version = clipboard.changeCount

        Background.queue.async {
            let problems = FileOps.paste(sources, into: folder, move: isCut)
            DispatchQueue.main.async {
                // The cut files have moved, so the old locations are no use any more.
                let clipboard = NSPasteboard.general
                if isCut, clipboard.changeCount == version { clipboard.clearContents() }
            }
            if !problems.isEmpty {
                Alerts.show("Some items couldn’t be pasted", problems.prefix(8).joined(separator: "\n"))
            }
        }
    }
}
