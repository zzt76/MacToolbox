import Foundation
import os
import Testing
@testable import Tools

@Suite struct AccessNotice {
    let icon = "com.apple.accessibility.AXVisualSupportAgent"

    @Test func status() {
        func status(access: Bool = true, unsupported: Bool = false, error: Bool = false, gaveUp: Bool = false, visible: Bool?) -> IndicatorStatus {
            AccessIndicatorLogic.status(hasAccess: access, unsupported: unsupported, hasError: error, gaveUp: gaveUp, iconVisible: visible)
        }
        #expect(status(visible: false) == .hidden)
        #expect(status(visible: true) == .working)
        #expect(status(gaveUp: true, visible: true) == .failed)
        #expect(status(visible: nil) == .unverified)
        #expect(status(error: true, visible: false) == .failed)
        #expect(status(unsupported: true, error: true, visible: false) == .unsupported)
        #expect(status(access: false, visible: false) == .needsAccess)
    }

    @Test func macToolboxIsNotListed() {
        let clients = ["a", "me"].map { DetectedClient(id: $0, displayName: $0, isLiveActivityHidden: false) }
        #expect(AccessIndicatorLogic.listed(clients, chosen: [], me: "me") { $0 }.map(\.id) == ["a"])
    }

    @Test func addedAppsAreListedOnce() {
        let clients = [DetectedClient(id: "b", displayName: "b", isLiveActivityHidden: true)]
        #expect(AccessIndicatorLogic.listed(clients, chosen: ["a", "b"], me: nil) { $0 }.map(\.id) == ["a", "b"])
    }

    // MARK: The list of hidden apps

    @Test func hidingKeepsOtherApps() {
        #expect(ProtectionOverrideManager.updatedHiddenClients(["x", "y"], ids: ["y", "z"], hidden: true) == ["x", "y", "z"])
        #expect(ProtectionOverrideManager.updatedHiddenClients(["x", "y", "z"], ids: ["y"], hidden: false) == ["x", "z"])
    }

    /// Writing back after a failed read would lose the user's other apps.
    @Test func unreadableListIsNotEmpty() {
        let key = "APIUsageLiveActivityHiddenClients"
        #expect(ProtectionOverrideManager.hiddenClients(in: nil) == nil)
        #expect(ProtectionOverrideManager.hiddenClients(in: [key: 3]) == nil)
        #expect(ProtectionOverrideManager.hiddenClients(in: [:]) == [])
        #expect(ProtectionOverrideManager.hiddenClients(in: [key: ["a"]]) == ["a"])
    }

    @Test func tapOwners() {
        let taps: [(enabled: Bool, isDefault: Bool, pid: pid_t)] = [
            (true, true, 1), (true, true, 1), (false, true, 2), (true, false, 3), (true, true, 4), (true, true, 5),
        ]
        let names: [pid_t: String] = [1: "app", 2: "off", 3: "listens", 4: "com.apple.x", 5: "me"]
        #expect(ProtectionOverrideManager.filterTapOwners(taps, excludingBundleID: "me") { names[$0] } == ["app"])
    }

    @Test func onlyRecentHiddenAppsCount() {
        let now = Date()
        func used(_ ago: TimeInterval, hidden: Bool = true) -> [DetectedClient] {
            [DetectedClient(id: "a", displayName: "a", isLiveActivityHidden: hidden, lastUsed: now.addingTimeInterval(-ago))]
        }
        #expect(ProtectionOverrideManager.hasRecentlyUsedHiddenClient(in: used(10), now: now, uptime: 1000))
        #expect(!ProtectionOverrideManager.hasRecentlyUsedHiddenClient(in: used(100), now: now, uptime: 1000))
        #expect(!ProtectionOverrideManager.hasRecentlyUsedHiddenClient(in: used(10, hidden: false), now: now, uptime: 1000))
        // Before the last restart.
        #expect(!ProtectionOverrideManager.hasRecentlyUsedHiddenClient(in: used(60), now: now, uptime: 30))
    }

    // MARK: The log

    @Test func logLines() {
        let scene = "Df MenuBarAgent[123:abc] Registered new scene: \(icon) com.apple.appkit.status-items:ID"
        #expect(LiveActivityLogWatcher.classify(line: scene) == .statusItemRegistered(isSnapshot: false))
        #expect(LiveActivityLogWatcher.classify(line: scene + "-Snapshot-1") == .statusItemRegistered(isSnapshot: true))
        #expect(LiveActivityLogWatcher.classify(line: scene.replacingOccurrences(of: icon, with: "com.example")) == nil)
        #expect(LiveActivityLogWatcher.classify(line: "Df AXVisualSupportAgent[9:a] Showing the menu extra") == .menuExtraShown)
        // The header repeats the search, so it isn't an event.
        #expect(LiveActivityLogWatcher.classify(line: "Filtering the log data using \"Showing the menu extra\"") == nil)
        let connected = "Df MenuBarAgent[14759:be06] SceneWorkspace clientDidConnectWith: 13890 Optional(\"\(icon)\")"
        #expect(LiveActivityLogWatcher.connectedAgent(in: connected) == 14759)
    }

    @Test func iconCreatedAfterItsScene() {
        let signals = WakeSignals()
        let create = "Df MenuBarAgent[1:a] Creating status item 5"
        let before = signals.observe(create)
        signals.observe("Df MenuBarAgent[1:a] Registered new scene: \(icon) com.apple.appkit.status-items:ID")
        let after = signals.observe(create)
        let again = signals.observe(create)
        #expect(!before && after && !again)
    }

    // MARK: Catching a new icon

    @Test func interceptorAllowsThenDisallows() async throws {
        let writes = OSAllocatedUnfairLock(initialState: [Bool]())
        let interceptor = IconInterceptor(armDelay: 0, createDelay: 5, registerDelay: 5) { allowed in
            writes.withLock { $0.append(allowed) }
            return true
        }
        interceptor.start()
        interceptor.iconRemoved()
        interceptor.finishWrites()
        #expect(interceptor.isArmed)
        interceptor.iconCreated()
        interceptor.finishWrites()
        #expect(writes.withLock { $0 } == [true, false])
        interceptor.stop()
        #expect(writes.withLock { $0 } == [true, false])
    }

    @Test func pacingBacksOff() {
        var pacing = MenuBarPacing()
        #expect(pacing.canFlip(at: 0, pending: false, remaining: 1, failures: 0, limit: 2))
        pacing.flipped(at: 0)
        pacing.flipped(at: 10)
        #expect(pacing.flipAfter == 30)
        pacing.iconReplaced(at: 12)
        #expect(pacing.flipAfter == 12)
    }

    // MARK: Control Center's list

    /// Works on a list of its own, in a temporary folder.
    @Test func putsControlCentersListBack() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("indicator-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let domain = folder.appendingPathComponent("test.controlcenter").path
        let saved = ["access-indicator.originalTrackedEntry", "access-indicator.originalDuplicateEntries"]
        defer {
            saved.forEach { UserDefaults.standard.removeObject(forKey: $0) }
            try? FileManager.default.removeItem(at: folder)
        }
        func entry(_ id: String) -> [Any] {
            let key = ["bundle": ["_0": id]]
            return [key, ["isAllowed": true, "location": key, "extra": 7] as [String: Any]]
        }
        let original = entry("com.example.one") + entry("test.icon") + entry("com.example.two")
        let data = try PropertyListSerialization.data(fromPropertyList: original, format: .binary, options: 0)
        CFPreferencesSetValue("trackedApplications" as CFString, data as CFData, domain as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        try #require(CFPreferencesSynchronize(domain as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost))

        #expect(ControlCenterAllowlist.writeTrackedEntry(domainPath: domain, targetBundleID: "test.icon", allowed: false))
        #expect(ControlCenterAllowlist.isAllowed(domainPath: domain, targetBundleID: "test.icon") == false)
        #expect(ControlCenterAllowlist.isAllowed(domainPath: domain, targetBundleID: "com.example.one") == true)
        #expect(ControlCenterAllowlist.hasSavedOriginals)

        #expect(ControlCenterAllowlist.restore(domain: domain, target: "test.icon", key: "unused"))
        let after = try ControlCenterAllowlist.readTrackedArray(domainPath: domain)
        #expect(NSArray(array: after) == NSArray(array: original))
        #expect(!ControlCenterAllowlist.hasSavedOriginals)
    }
}
