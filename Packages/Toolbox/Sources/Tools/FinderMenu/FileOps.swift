import Foundation

/// File work, kept free of any UI. Nothing here overwrites an existing file.
enum FileOps {
    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    private static let fm = FileManager.default

    /// Like fileExists, but also true for a broken symlink.
    static func exists(_ url: URL) -> Bool {
        (try? fm.attributesOfItem(atPath: url.path)) != nil
    }

    // MARK: Paste

    /// Copies or moves each source into the folder. Returns one message per failure.
    static func paste(_ sources: [URL], into folder: URL, move: Bool) -> [String] {
        var problems: [String] = []
        let target = folder.resolvingSymlinksInPath().standardizedFileURL.path

        for source in sources {
            let name = source.lastPathComponent
            guard exists(source) else {
                problems.append("“\(name)” no longer exists.")
                continue
            }
            let parent = source.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.path
            let real = parent == "/" ? "/" + name : parent + "/" + name
            if target == real || target.hasPrefix(real + "/") {
                problems.append("“\(name)” can’t be put inside itself.")
                continue
            }
            let sameFolder = parent == target
            if move && sameFolder { continue } // already there

            do {
                let destination = freeURL(for: source, in: folder, wordCopy: sameFolder)
                if move {
                    try fm.moveItem(at: source, to: destination)
                } else {
                    try fm.copyItem(at: source, to: destination)
                }
            } catch {
                problems.append("“\(name)”: \(error.localizedDescription)")
            }
        }
        return problems
    }

    /// "a.txt" if free, otherwise "a 2.txt", or "a copy.txt" when duplicating in place.
    static func freeURL(for source: URL, in folder: URL, wordCopy: Bool) -> URL {
        let name = source.lastPathComponent
        let plain = folder.appendingPathComponent(name)
        if !exists(plain) { return plain }

        var base = name
        var ext = ""
        // A folder called "v1.2" has no file extension worth keeping at the end.
        if !isPlainFolder(source) {
            ext = (name as NSString).pathExtension
            base = (name as NSString).deletingPathExtension
        }
        let tail = ext.isEmpty ? "" : "." + ext
        var n = wordCopy ? 1 : 2
        while true {
            let label = wordCopy ? (n == 1 ? " copy" : " copy \(n)") : " \(n)"
            let candidate = folder.appendingPathComponent(base + label + tail)
            if !exists(candidate) { return candidate }
            n += 1
        }
    }

    private static func isPlainFolder(_ url: URL) -> Bool {
        #if os(macOS)
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
        return values?.isDirectory == true && values?.isPackage != true
        #else
        var isDir: ObjCBool = false
        return fm.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
        #endif
    }

    // MARK: Compress

    /// Zips the items next to the originals and returns the new archive.
    @discardableResult
    static func compress(_ items: [URL]) throws -> URL {
        guard let first = items.first else { throw Failure(message: "Nothing is selected.") }
        let folder = first.deletingLastPathComponent()
        guard items.allSatisfy({ $0.deletingLastPathComponent().path == folder.path }) else {
            throw Failure(message: "Select items from a single folder to compress them together.")
        }

        let name = items.count == 1 ? first.lastPathComponent + ".zip" : "Archive.zip"
        let archive = freeURL(for: folder.appendingPathComponent(name), in: folder, wordCopy: false)

        do {
            #if os(macOS)
            if items.count == 1 {
                // ditto keeps Mac metadata, but only takes one item.
                try run("/usr/bin/ditto", ["-c", "-k", "--sequesterRsrc", "--keepParent", first.path, archive.path])
                return archive
            }
            #endif
            // "./" stops a name that starts with "-" being read as an option.
            // -nw makes zip treat characters like [ ] * literally.
            try run("/usr/bin/zip", ["-r", "-y", "-q", "-nw", archive.path] + items.map { "./" + $0.lastPathComponent },
                    in: folder)
        } catch {
            try? fm.removeItem(at: archive) // the name was free, so this is only our partial file
            throw error
        }
        return archive
    }

    private static func run(_ tool: String, _ arguments: [String], in folder: URL? = nil) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        if let folder { process.currentDirectoryURL = folder }
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            throw Failure(message: text.isEmpty ? "The archive couldn’t be created." : text)
        }
    }
}
