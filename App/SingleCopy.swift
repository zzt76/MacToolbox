import AppKit
import ToolKit

/// Keeps one copy of MacToolbox running. Two copies would run every tool
/// twice, and two scroll reversers cancel each other out.
@MainActor
enum SingleCopy {
    /// The copy this one hands over to, if another copy should keep running.
    /// Older copies are asked to quit, and waited for.
    static func check() -> NSRunningApplication? {
        let me = NSRunningApplication.current
        guard let id = Bundle.main.bundleIdentifier else { return nil }
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: id)
            .filter { $0.processIdentifier != me.processIdentifier && !$0.isTerminated }
        let decision = LaunchDecision.decide(
            mine: .current,
            others: others.map { ($0.processIdentifier, version(of: $0)) })

        switch decision {
        case .run:
            return nil
        case .handOff(let pid):
            return others.first { $0.processIdentifier == pid }
        case .replace:
            others.forEach { $0.terminate() }
            // Give them a moment to finish any file work, then insist.
            let deadline = Date().addingTimeInterval(5)
            while others.contains(where: { !$0.isTerminated }), Date() < deadline {
                RunLoop.current.run(until: Date().addingTimeInterval(0.1))
            }
            others.filter { !$0.isTerminated }.forEach { $0.forceTerminate() }
            return nil
        }
    }

    /// The version a running copy was launched from, or nil if its app has
    /// been replaced on disk since it started: then the file says nothing
    /// about the code it runs, and it counts as older.
    static func version(of app: NSRunningApplication) -> AppVersion? {
        guard let bundle = app.bundleURL, let executable = app.executableURL else { return nil }
        if let launched = app.launchDate,
           let changed = try? executable.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
           changed > launched {
            return nil
        }
        return AppVersion(appAt: bundle)
    }

    /// Passes a link from the Finder extension on to the copy that runs.
    static func forward(_ url: URL, to app: NSRunningApplication, done: @escaping @Sendable () -> Void) {
        guard let bundle = app.bundleURL else { return done() }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        NSWorkspace.shared.open([url], withApplicationAt: bundle, configuration: configuration) { _, _ in done() }
    }

    /// Brings the copy that runs forward, showing its window.
    static func show(_ app: NSRunningApplication, done: @escaping @Sendable () -> Void) {
        guard let bundle = app.bundleURL else { return done() }
        NSWorkspace.shared.openApplication(at: bundle, configuration: NSWorkspace.OpenConfiguration()) { _, _ in done() }
    }
}
