import Foundation

/// Which build of the app this is. `make build` stamps each build with the
/// date and time and the git commit, so two copies can always be told apart.
public struct AppVersion: Comparable, CustomStringConvertible, Sendable {
    /// Like "0.1.0".
    public let version: String
    /// The build's date and time, like "20261228.171230". "1" from Xcode.
    public let build: String
    /// Like "da6e5cb", with "-modified" if the code had uncommitted changes.
    public let commit: String?

    public init(version: String, build: String, commit: String?) {
        self.version = version
        self.build = build
        self.commit = commit.flatMap { $0.isEmpty || $0 == "dev" ? nil : $0 }
    }

    public init(info: [String: Any]) {
        self.init(version: info["CFBundleShortVersionString"] as? String ?? "0",
                  build: info["CFBundleVersion"] as? String ?? "0",
                  commit: info["MTBCommit"] as? String)
    }

    /// This running copy.
    public static let current = AppVersion(info: Bundle.main.infoDictionary ?? [:])

    /// Another copy of the app on disk. Reads the file each time, since
    /// `Bundle` keeps what it read first, even after the app is replaced.
    public init?(appAt url: URL) {
        let plist = url.appendingPathComponent("Contents/Info.plist")
        guard let info = NSDictionary(contentsOf: plist) as? [String: Any] else { return nil }
        self.init(info: info)
    }

    /// Like "0.1.0 (build 20261228.171230, da6e5cb)".
    public var description: String { "\(version) (\(details))" }

    /// Like "build 20261228.171230, da6e5cb".
    public var details: String {
        ["build \(build)", commit].compactMap { $0 }.joined(separator: ", ")
    }

    /// Newer means a higher version, or the same version built later.
    public static func < (lhs: AppVersion, rhs: AppVersion) -> Bool {
        let byVersion = lhs.version.compare(rhs.version, options: .numeric)
        if byVersion != .orderedSame { return byVersion == .orderedAscending }
        return lhs.build.compare(rhs.build, options: .numeric) == .orderedAscending
    }

    /// Same version and build. The commit doesn't count.
    public static func == (lhs: AppVersion, rhs: AppVersion) -> Bool {
        !(lhs < rhs) && !(rhs < lhs)
    }
}

/// What a copy of the app does at launch when other copies are running.
/// Only one copy may run, or every tool would work twice: two scroll
/// reversers cancel out.
public enum LaunchDecision: Equatable, Sendable {
    /// No other copy is running.
    case run
    /// Others are older: ask them to quit, then run.
    case replace([pid_t])
    /// One is as new or newer: bring it forward and quit this one.
    case handOff(pid_t)

    /// The newest copy wins. On a tie the one already running stays. A copy
    /// whose version can't be read, such as one deleted from disk, counts as
    /// older.
    public static func decide(mine: AppVersion, others: [(pid: pid_t, version: AppVersion?)]) -> LaunchDecision {
        guard !others.isEmpty else { return .run }
        let keepers = others.compactMap { other in other.version.map { (other.pid, $0) } }
            .filter { $0.1 >= mine }
        if let newest = keepers.max(by: { $0.1 < $1.1 }) { return .handOff(newest.0) }
        return .replace(others.map(\.pid))
    }
}
