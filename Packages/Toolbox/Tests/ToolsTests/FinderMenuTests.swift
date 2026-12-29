import FinderMenuCore
import Foundation
import Testing
@testable import Tools

/// A throwaway folder, deleted when the test ends. Tests never touch your own files.
final class TempFolder {
    let root: URL
    private let fm = FileManager.default

    init() throws {
        root = fm.temporaryDirectory.appendingPathComponent("mactoolbox-tests-\(UUID().uuidString)")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
    }

    deinit { try? fm.removeItem(at: root) }

    @discardableResult
    func folder(_ path: String) throws -> URL {
        let url = root.appendingPathComponent(path, isDirectory: true)
        try fm.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @discardableResult
    func file(_ path: String, _ text: String = "x") throws -> URL {
        let url = root.appendingPathComponent(path)
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    func read(_ path: String) -> String? {
        try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }

    func names(_ url: URL) throws -> [String] {
        try fm.contentsOfDirectory(atPath: url.path).sorted()
    }

    func url(_ path: String) -> URL { root.appendingPathComponent(path) }
}

@Suite struct CopyAndMove {
    @Test func copy() throws {
        let t = try TempFolder()
        try t.folder("a")
        let note = try t.file("a/note.txt", "A")
        let b = try t.folder("b")
        #expect(FileOps.paste([note], into: b, move: false).isEmpty)
        #expect(t.read("b/note.txt") == "A")
        #expect(t.read("a/note.txt") == "A")
    }

    @Test func copyNeverOverwrites() throws {
        let t = try TempFolder()
        try t.folder("a")
        let note = try t.file("a/note.txt", "A")
        try t.folder("b")
        try t.file("b/note.txt", "B")
        #expect(FileOps.paste([note], into: t.url("b"), move: false).isEmpty)
        #expect(t.read("b/note.txt") == "B")
        #expect(t.read("b/note 2.txt") == "A")
    }

    @Test func duplicateInTheSameFolder() throws {
        let t = try TempFolder()
        let a = try t.folder("a")
        let note = try t.file("a/note.txt", "A")
        _ = FileOps.paste([note], into: a, move: false)
        _ = FileOps.paste([note], into: a, move: false)
        #expect(try t.names(a) == ["note copy 2.txt", "note copy.txt", "note.txt"])
    }

    @Test func moveNeverOverwrites() throws {
        let t = try TempFolder()
        try t.folder("a")
        let b = try t.folder("b")
        let note = try t.file("a/note.txt", "A")
        try t.file("b/note.txt", "B")
        #expect(FileOps.paste([note], into: b, move: true).isEmpty)
        #expect(t.read("b/note 2.txt") == "A")
        #expect(t.read("a/note.txt") == nil)
        #expect(t.read("b/note.txt") == "B")
    }

    @Test func moveToTheSameFolderDoesNothing() throws {
        let t = try TempFolder()
        let b = try t.folder("b")
        let note = try t.file("b/note.txt", "B")
        #expect(FileOps.paste([note], into: b, move: true).isEmpty)
        #expect(try t.names(b) == ["note.txt"])
    }

    @Test func missingFileIsReported() throws {
        let t = try TempFolder()
        let b = try t.folder("b")
        #expect(FileOps.paste([t.url("gone.txt")], into: b, move: true).count == 1)
    }

    @Test func folderCantGoInsideItself() throws {
        let t = try TempFolder()
        let version = try t.folder("a/v1.2")
        let inner = try t.folder("a/v1.2/inner")
        try t.file("a/v1.2/keep", "K")
        #expect(FileOps.paste([version], into: version, move: true).count == 1)
        #expect(FileOps.paste([version], into: inner, move: false).count == 1)
        #expect(t.read("a/v1.2/keep") == "K")
    }

    @Test func norThroughASymlink() throws {
        let t = try TempFolder()
        let a = try t.folder("a")
        let version = try t.folder("a/v1.2")
        try t.folder("a/v1.2/inner")
        try t.file("a/v1.2/keep", "K")
        try FileManager.default.createSymbolicLink(at: t.url("link"), withDestinationURL: a)
        #expect(FileOps.paste([version], into: t.url("link/v1.2/inner"), move: true).count == 1)
        #expect(t.read("a/v1.2/keep") == "K")
    }

    @Test func dotInAFolderNameIsntAnExtension() throws {
        let t = try TempFolder()
        let version = try t.folder("a/v1.2")
        let similar = try t.folder("a/v1.2x")
        _ = FileOps.paste([version], into: similar, move: false)
        _ = FileOps.paste([version], into: similar, move: false)
        #expect(try t.names(similar) == ["v1.2", "v1.2 2"])
    }

    @Test func brokenLinkIsntReplaced() throws {
        let t = try TempFolder()
        let b = try t.folder("b")
        try t.folder("a")
        try FileManager.default.createSymbolicLink(atPath: b.appendingPathComponent("dead").path, withDestinationPath: "/nope")
        let dead = try t.file("a/dead", "D")
        #expect(FileOps.paste([dead], into: b, move: false).isEmpty)
        #expect(t.read("b/dead 2") == "D")
    }
}

@Suite struct Compress {
    @Test func zipNeverOverwrites() throws {
        let t = try TempFolder()
        try t.folder("z")
        let odd = [try t.file("z/-rf.txt"), try t.file("z/a[1].txt"), try t.file("z/star*.txt"), try t.folder("z/sub")]
        try t.file("z/sub/deep.txt")
        #expect(try FileOps.compress(odd).lastPathComponent == "Archive.zip")
        #expect(try FileOps.compress(odd).lastPathComponent == "Archive 2.zip")
        #expect(try FileOps.compress([odd[3]]).lastPathComponent == "sub.zip")
    }

    @Test func failedZipLeavesNothingBehind() throws {
        let t = try TempFolder()
        let z = try t.folder("z")
        try t.file("z/keep.txt")
        let before = try t.names(z)
        #expect(throws: (any Error).self) { try FileOps.compress([z.appendingPathComponent("gone1"), z.appendingPathComponent("gone2")]) }
        #expect(try t.names(z) == before)
    }

    @Test func zipAcrossFoldersIsRefused() throws {
        let t = try TempFolder()
        try t.folder("a")
        try t.folder("b")
        let one = try t.file("a/1.txt"), two = try t.file("b/2.txt")
        #expect(throws: (any Error).self) { try FileOps.compress([one, two]) }
    }
}

@Suite struct Messages {
    let request = Request(action: .paste, items: ["/a b/ü\"%?#&.txt"], folder: "/x/日本", token: "T")

    @Test func roundTrip() throws {
        let link = try #require(request.url())
        let received = try #require(Request(url: link, expectedToken: "T"))
        #expect(received == request)
    }

    @Test func wrongTokenIsRefused() throws {
        let link = try #require(request.url())
        #expect(Request(url: link, expectedToken: "other") == nil)
        #expect(Request(url: link, expectedToken: "") == nil)
    }

    @Test func tokenIsMadeOnceAndKept() throws {
        let t = try TempFolder()
        let file = t.url("sub/link-token")
        #expect(Request.storedToken(at: file) == "")
        let first = try Request.makeToken(at: file)
        #expect(first.count >= 64)
        #expect(Request.storedToken(at: file) == first)
        let again = try Request.makeToken(at: file)
        #expect(again == first)
        let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
    }

    @Test(arguments: ["zz", "abc", ""])
    func junkIsRefused(_ junk: String) throws {
        let link = try #require(URL(string: "mactoolbox://run/\(junk)"))
        #expect(Request(url: link, expectedToken: "T") == nil)
    }

    @Test func otherLinksAreRefused() throws {
        let original = try #require(request.url())
        var link = try #require(URLComponents(url: original, resolvingAgainstBaseURL: false))
        link.scheme = "finderextras"
        let other = try #require(link.url)
        #expect(Request(url: other, expectedToken: "T") == nil)
    }
}

@Suite struct MenuContents {
    var settings = MenuSettings.defaults

    func menu(_ settings: MenuSettings, items: Bool, folder: Bool, _ clipboard: MenuPlan.Clipboard) -> [String] {
        MenuPlan.entries(settings, .init(onItems: items, onSingleFolder: folder, clipboard: clipboard)) {
            ["com.microsoft.VSCode", "com.apple.Terminal"].contains($0)
        }.map(\.title)
    }

    let apps = ["Open in VS Code", "Open in Terminal"]

    @Test func onAFile() {
        #expect(menu(settings, items: true, folder: false, .noFiles) == apps + ["Cut", "Copy Path"])
    }

    @Test func onEmptySpace() {
        #expect(menu(settings, items: false, folder: false, .copiedFiles) == apps + ["Copy Path"])
    }

    @Test func afterACut() {
        #expect(menu(settings, items: false, folder: false, .cutFiles) == apps + ["Move Here", "Copy Path"])
    }

    @Test func onAFolderAfterACut() {
        #expect(menu(settings, items: true, folder: true, .cutFiles) == apps + ["Cut", "Move Into This Folder", "Copy Path"])
    }

    @Test func renameReorderAndBlankName() throws {
        var settings = settings
        let move = try #require(settings.entries.firstIndex { $0.kind == .move })
        settings.entries[move].title = "移动到这里"
        settings.entries.swapAt(0, move)
        #expect(menu(settings, items: true, folder: true, .cutFiles).first == "移动到这里")
        settings.entries[0].title = "  "
        #expect(menu(settings, items: false, folder: false, .cutFiles).first == "Move Here")
    }

    @Test func saveAndReload() throws {
        let t = try TempFolder()
        let saved = t.url("settings/settings.json")
        #expect(MenuSettings.load(from: saved) == nil)
        try settings.save(to: saved)
        #expect(MenuSettings.load(from: saved) == settings)
        try "junk".write(to: saved, atomically: true, encoding: .utf8)
        #expect(MenuSettings.load(from: saved) == nil)
    }
}
