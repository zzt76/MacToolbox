import Foundation

/// A message from the sandboxed Finder extension to the app,
/// sent as a mactoolbox:// link.
public struct Request: Codable, Equatable {
    public enum Action: String, Codable {
        case open, cut, copy, paste, compress
    }

    public var action: Action
    /// Selected items. Empty when empty space was clicked.
    public var items: [String]
    /// The folder to paste into or open.
    public var folder: String?
    /// Which app to open things with, for .open.
    public var appID: String?
    /// Any app or web page can open a mactoolbox:// link, so the app ignores
    /// links without the token. Each Mac gets its own random token, kept in a
    /// file that the extension can read and web pages can't. It isn't built
    /// into the app, because everyone who downloads the app could read it there.
    public var token: String

    public static let scheme = "mactoolbox"

    /// Next to the Finder menu settings, readable only by this user.
    public static var tokenURL: URL {
        MenuSettings.fileURL.deletingLastPathComponent().appendingPathComponent("link-token")
    }

    /// The token, or "" if the app hasn't made one yet.
    public static func storedToken(at url: URL = tokenURL) -> String {
        guard let data = try? Data(contentsOf: url) else { return "" }
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Makes the token the first time. Later calls return the same one.
    /// Only the app calls this: the extension can't write files.
    @discardableResult
    public static func makeToken(at url: URL = tokenURL) throws -> String {
        let existing = storedToken(at: url)
        if !existing.isEmpty { return existing }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let token = UUID().uuidString + UUID().uuidString
        try Data(token.utf8).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        return token
    }

    public func url() -> URL? {
        guard let data = try? JSONEncoder().encode(self) else { return nil }
        // Hex needs no escaping inside a URL.
        let hex = data.map { String(format: "%02x", $0) }.joined()
        return URL(string: "\(Request.scheme)://run/\(hex)")
    }

    public init(action: Action, items: [String] = [], folder: String? = nil,
                appID: String? = nil, token: String = Request.storedToken()) {
        self.action = action
        self.items = items
        self.folder = folder
        self.appID = appID
        self.token = token
    }

    /// Returns nil for anything malformed or not sent by our own extension.
    public init?(url: URL, expectedToken: String = Request.storedToken()) {
        guard url.scheme == Request.scheme, url.host == "run", !expectedToken.isEmpty else { return nil }
        let hex = Array(url.lastPathComponent.utf8)
        guard hex.count % 2 == 0 else { return nil }

        var data = Data(capacity: hex.count / 2)
        for i in stride(from: 0, to: hex.count, by: 2) {
            guard let byte = UInt8(String(decoding: hex[i...(i + 1)], as: UTF8.self), radix: 16) else { return nil }
            data.append(byte)
        }
        guard let request = try? JSONDecoder().decode(Request.self, from: data),
              request.token == expectedToken else { return nil }
        self = request
    }
}

/// Marks files on the clipboard as "cut" rather than copied. It disappears
/// by itself as soon as anything else is copied.
public let cutMarkerType = "mactoolbox.cut"
