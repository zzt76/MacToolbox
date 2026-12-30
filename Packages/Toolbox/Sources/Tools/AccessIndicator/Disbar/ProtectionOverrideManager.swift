// From Disbar (https://github.com/stuible/disbar), version 1.7.3, changed for MacToolbox.
// Copyright (c) 2026 Josh Stuible. MIT License: see App/ThirdPartyLicenses.txt.

import AppKit
import CoreFoundation
import CoreGraphics
import Darwin
import Foundation
import notify
import os

enum ProtectionOverrideManager {
    static let universalAccessDomainName = "com.apple.universalaccess"
    private static var universalAccessDomain: CFString { universalAccessDomainName as CFString }
    private static let log = Logger(subsystem: "mactoolbox.indicator", category: "liveActivity")

    private typealias GetHiddenFn = @convention(c) (CFString) -> Bool
    private typealias SetHiddenFn = @convention(c) (CFString, Bool) -> Bool

    // dlopen is reference-counted and returns the same handle each time, so no shared pointer is stored.
    private static func libAccessibilityHandle() -> UnsafeMutableRawPointer? {
        dlopen("/usr/lib/libAccessibility.dylib", RTLD_LAZY)
    }

    private static let getHiddenSymbol: GetHiddenFn? = {
        guard let handle = libAccessibilityHandle(),
              let sym = dlsym(handle, "_AXAPIUsageLiveActivityHiddenForClient") else {
            return nil
        }
        return unsafeBitCast(sym, to: GetHiddenFn.self)
    }()

    private static let setHiddenSymbol: SetHiddenFn? = {
        guard let handle = libAccessibilityHandle(),
              let sym = dlsym(handle, "_AXAPIUsageSetLiveActivityHiddenForClient") else {
            return nil
        }
        return unsafeBitCast(sym, to: SetHiddenFn.self)
    }()

    static var isPrivateAPIAvailable: Bool {
        getHiddenSymbol != nil && setHiddenSymbol != nil
    }

    static func isLiveActivityHidden(forClient clientID: String) -> Bool {
        guard let fn = getHiddenSymbol else { return false }
        return fn(clientID as CFString)
    }

    // MARK: - Reading what's saved

    private static let hiddenClientsKey = "APIUsageLiveActivityHiddenClients"
    /// Posted by `_AXAPIUsageSetLiveActivityHiddenForClient` after it saves; AXVisualSupportAgent
    /// listens for it and re-reads the list.
    private static let hiddenClientsChanged = "com.apple.accessibility.api-usage.live-activity-hidden-clients.changed"

    /// com.apple.universalaccess as saved on disk, read by a separate `defaults` process.
    ///
    /// `_AXAPIUsageSetLiveActivityHiddenForClient` writes through CFPreferences, and macOS can refuse
    /// that write. The API still reports success, and this process's own CFPreferences cache (which
    /// the getter reads) shows the unsaved value. A fresh process asks cfprefsd, so it sees the truth.
    /// Credit: this pitfall was documented by NoLive (https://github.com/syscl/NoLive).
    /// Returns nil if the read fails.
    private static func persistedDomain() -> [String: Any]? {
        guard let data = runDefaults(["export", universalAccessDomain as String, "-"]) else { return nil }
        return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
    }

    /// The saved hidden-clients list, in order. nil when the value can't be trusted (unreadable
    /// domain, or the key holds something other than a list of strings): never write back on nil,
    /// or other apps' opt-outs would be lost. A missing key is an empty list.
    static func hiddenClients(in domain: [String: Any]?) -> [String]? {
        guard let domain else { return nil }
        guard let value = domain[hiddenClientsKey] else { return [] }
        return value as? [String]
    }

    static func persistedHiddenClients() -> [String]? {
        hiddenClients(in: persistedDomain())
    }

    /// `current` with `ids` added (appended, keeping order, no duplicates) or removed.
    static func updatedHiddenClients(_ current: [String], ids: [String], hidden: Bool) -> [String] {
        var seen = Set<String>()
        let deduped = current.filter { seen.insert($0).inserted }
        if hidden {
            return deduped + ids.filter { seen.insert($0).inserted }
        }
        let removing = Set(ids)
        return deduped.filter { !removing.contains($0) }
    }

    private static func runDefaults(_ arguments: [String]) -> Data? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
        proc.arguments = arguments
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do { try proc.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        return proc.terminationStatus == 0 ? data : nil
    }

    // MARK: - Detected clients

    static func detectedClients() -> [DetectedClient] {
        detectedClients(saved: persistedDomain())
    }

    /// Seconds since the Mac started up. Unlike `systemUptime`, this includes time asleep.
    private static var timeSinceStartup: TimeInterval {
        TimeInterval(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1_000_000_000
    }

    /// For callers off `queue` (hiding or restoring the menu bar icon): true if a hidden client used
    /// Protection Override in the last 90 seconds. Runs on `queue` because reading clients
    /// also updates the saved last-use dates.
    static func hasRecentlyUsedHiddenClient() -> Bool {
        queue.sync { hasRecentlyUsedHiddenClient(in: detectedClients()) }
    }

    /// Saved last-use dates outlive a restart, but an app that used it before then isn't using it now.
    static func hasRecentlyUsedHiddenClient(in clients: [DetectedClient], now: Date = Date(),
                                            uptime: TimeInterval = timeSinceStartup) -> Bool {
        clients.contains { client in
            client.isLiveActivityHidden && client.lastUsed.map { now.timeIntervalSince($0) < min(90, uptime) } == true
        }
    }

    /// `saved` is the on-disk domain, or nil to fall back to this process's CFPreferences cache.
    private static func detectedClients(saved: [String: Any]?) -> [DetectedClient] {
        let state: Any?
        let hiddenIDs: [String]
        let persisted = hiddenClients(in: saved)
        if let saved, let persisted {
            state = saved["DisplayInUseState"]
            hiddenIDs = persisted
        } else {
            CFPreferencesAppSynchronize(universalAccessDomain)
            state = CFPreferencesCopyValue(
                "DisplayInUseState" as CFString, universalAccessDomain,
                kCFPreferencesCurrentUser, kCFPreferencesAnyHost
            )
            hiddenIDs = CFPreferencesCopyValue(
                hiddenClientsKey as CFString, universalAccessDomain,
                kCFPreferencesCurrentUser, kCFPreferencesAnyHost
            ) as? [String] ?? []
        }

        var clientsByID: [String: (name: String, path: String?)] = [:]
        var seen: [String: Date] = [:]

        // 1. Parse DisplayInUseState for all active/recent apps
        for entry in activeEntries(in: state) {
            guard let clientDict = entry["client"] as? [String: Any],
                  let identityKey = clientDict["identityKey"] as? String else {
                continue
            }
            let clientID = normalizeIdentityKey(identityKey)
            let displayName = (clientDict["displayName"] as? String) ?? clientID
            clientsByID[clientID] = (displayName, clientDict["bundlePath"] as? String)
            if let used = lastUse(in: entry) { seen[clientID] = max(seen[clientID] ?? .distantPast, used) }
        }
        // 2. Include any already-hidden clients
        for hiddenID in hiddenIDs where clientsByID[hiddenID] == nil {
            clientsByID[hiddenID] = (friendlyName(for: hiddenID), nil)
        }

        let lastUsed = recordLastUse(seen)
        return clientsByID.map { id, client in
            DetectedClient(
                id: id,
                displayName: client.name,
                isLiveActivityHidden: persisted.map { $0.contains(id) } ?? isLiveActivityHidden(forClient: id),
                bundlePath: client.path,
                lastUsed: lastUsed[id]
            )
        }
        .sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
    }

    /// The readable entries of a DisplayInUseState value.
    static func activeEntries(in state: Any?) -> [[String: Any]] {
        guard let data = state as? Data,
              let plist = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any],
              let all = plist["clients"] as? [Any] else { return [] }
        return all.compactMap { $0 as? [String: Any] }.filter {
            ($0["client"] as? [String: Any])?["identityKey"] is String
        }
    }

    /// DisplayInUseState times are seconds of system uptime. The latest one in an entry is when the
    /// app last used Protection Override (macOS saves the state every few seconds while it's in use).
    private static func lastUse(in entry: [String: Any]) -> Date? {
        var times: [Double] = []
        for key in ["addedTime", "lastTimedActivityTime"] {
            if let t = entry[key] as? Double { times.append(t) }
        }
        for tap in entry["taps"] as? [[String: Any]] ?? [] {
            if let t = tap["lastAssertedTime"] as? Double { times.append(t) }
        }
        guard let latest = times.max() else { return nil }
        let uptime = ProcessInfo.processInfo.systemUptime
        return Date().addingTimeInterval(min(0, latest - uptime))
    }

    private static let lastUsedKey = "access-indicator.liveActivityLastUsed"
    /// Last-use times seen since launch. The saved copy is only rewritten once a time is over 30 s newer.
    private static let lastUsedSinceLaunch = OSAllocatedUnfairLock(initialState: [String: Date]())

    /// Merges `seen` into the saved last-use times (which outlive a restart, unlike DisplayInUseState)
    /// and returns them all.
    private static func recordLastUse(_ seen: [String: Date]) -> [String: Date] {
        let defaults = UserDefaults.standard
        let saved = defaults.dictionary(forKey: lastUsedKey) as? [String: Date] ?? [:]
        let latest = lastUsedSinceLaunch.withLock { recent in
            recent.merge(seen, uniquingKeysWith: max)
            return saved.merging(recent, uniquingKeysWith: max)
        }
        if latest.contains(where: { $0.value > (saved[$0.key] ?? .distantPast).addingTimeInterval(30) }) {
            defaults.set(latest, forKey: lastUsedKey)
        }
        return latest
    }

    // MARK: - Writing

    /// Serializes every read-modify-write of the list, and keeps the `defaults` processes off main.
    private static let queue = DispatchQueue(label: "mactoolbox.indicator.liveActivity", qos: .utility)
    private static let applyQueued = OSAllocatedUnfairLock(initialState: false)
    private static let tapCheckQueued = OSAllocatedUnfairLock(initialState: false)

    private static let modeKey = "access-indicator.liveActivityMode"
    private static let originalsKey = "access-indicator.originalLiveActivityStates"
    private static let restoring = OSAllocatedUnfairLock(initialState: false)

    private static let unsavedKey = "access-indicator.unsavedChanges"
    /// Changes asked for but not yet read back from disk: true is hidden. Only `queue` changes it.
    private static var unsaved: [String: Bool] {
        get { UserDefaults.standard.dictionary(forKey: unsavedKey) as? [String: Bool] ?? [:] }
        set { UserDefaults.standard.set(newValue.isEmpty ? nil : newValue, forKey: unsavedKey) }
    }

    /// Whether any app's setting still differs from what it was before MacToolbox changed it.
    static var hasSavedOriginals: Bool { UserDefaults.standard.object(forKey: originalsKey) != nil }

    /// Hiding is wanted again after `restore()`, which stops every later change.
    static func resume() { queue.async { restoring.withLock { $0 = false } } }

    static var mode: LiveActivityMode {
        UserDefaults.standard.string(forKey: modeKey).flatMap(LiveActivityMode.init) ?? .selectedApps
    }

    /// The writes need ~/Library/Preferences; without access macOS rejects them.
    private static var canWrite: Bool {
        FileAccess.preferencesWritable()
    }

    /// Fast path for newly registered modifying event taps: `DisplayInUseState` can lag a new
    /// client's Live Activity by ~10 s on macOS 27.3. Inspects tap registration metadata only
    /// (without installing a tap or reading input) and hides third-party bundle owners in All Apps
    /// mode. Calls `onHidden` on main if at least one new client's hide was saved.
    static func hideActiveTapOwnersInBackground(
        onHidden: (@MainActor @Sendable () -> Void)? = nil,
        tapOwners: @escaping @Sendable () -> [String] = { activeModifyingTapBundleIDs() }
    ) {
        guard isPrivateAPIAvailable else { return }
        let alreadyQueued = tapCheckQueued.withLock { queued in
            defer { queued = true }
            return queued
        }
        guard !alreadyQueued else { return }
        queue.async {
            tapCheckQueued.withLock { $0 = false }
            guard !restoring.withLock({ $0 }), mode == .allApps else { return }
            let owners = tapOwners()
            guard !owners.isEmpty else { return }
            guard let before = persistedHiddenClients() else { return }
            let toHide = owners.filter { !before.contains($0) }
            guard !toHide.isEmpty, canWrite else { return }
            log.notice("Hiding active tap owner(s) ahead of DisplayInUseState: \(toHide.joined(separator: ", "), privacy: .public)")
            let after = setClients(toHide, hidden: true, savedBefore: before)
            if let onHidden, toHide.contains(where: { after?.contains($0) == true }) {
                DispatchQueue.main.async { onHidden() }
            }
        }
    }

    /// Bundle IDs of third-party apps currently owning an enabled, modifying (`defaultTap`) event tap.
    static func activeModifyingTapBundleIDs() -> [String] {
        var taps = Array(repeating: CGEventTapInformation(), count: 128)
        var count: UInt32 = 0
        guard CGGetEventTapList(UInt32(taps.count), &taps, &count) == .success else { return [] }
        let entries = taps.prefix(Int(min(count, UInt32(taps.count)))).map {
            (enabled: $0.enabled, isDefault: $0.options == .defaultTap, pid: $0.tappingProcess)
        }
        let myBundleID = Bundle.main.bundleIdentifier
        return filterTapOwners(entries, excludingBundleID: myBundleID) { pid in
            NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
        }
    }

    static func filterTapOwners(
        _ taps: [(enabled: Bool, isDefault: Bool, pid: pid_t)],
        excludingBundleID: String? = nil,
        resolveBundleID: (pid_t) -> String?
    ) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for tap in taps {
            guard tap.enabled, tap.isDefault, tap.pid > 0 else { continue }
            guard let bid = resolveBundleID(tap.pid),
                  !bid.isEmpty,
                  !bid.hasPrefix("com.apple."),
                  bid != excludingBundleID else { continue }
            if seen.insert(bid).inserted {
                result.append(bid)
            }
        }
        return result
    }

    /// Applies the current mode in the background: All Apps hides every detected client, Selected Apps
    /// only retries unsaved changes. MacToolbox itself is always hidden. Calls that
    /// arrive while one is already waiting to run are folded into it, so bursts of events cost one pass.
    static func applyInBackground() {
        guard isPrivateAPIAvailable else { return }
        let alreadyQueued = applyQueued.withLock { queued in
            defer { queued = true }
            return queued
        }
        guard !alreadyQueued else { return }
        queue.async {
            applyQueued.withLock { $0 = false }
            guard !restoring.withLock({ $0 }) else { return }
            switch mode {
            case .allApps:
                hideAllDetected(checkAccess: true)
            case .selectedApps:
                hideMacToolbox()
            }
        }
    }

    static func saveMode(_ mode: LiveActivityMode) {
        UserDefaults.standard.set(mode.rawValue, forKey: modeKey)
    }

    /// Saves the mode and applies it. All Apps hides every app; Selected Apps hides `chosen` and shows
    /// the other apps MacToolbox hid. Reports back on main.
    static func setMode(_ newMode: LiveActivityMode, chosen: Set<String>,
                        completion: @escaping @MainActor @Sendable ([DetectedClient]) -> Void) {
        saveMode(newMode)
        switch newMode {
        case .selectedApps:
            applyChosenInBackground(chosen, completion: completion)
        case .allApps:
            queue.async {
                unsaved = [:]
                if !restoring.withLock({ $0 }) && isPrivateAPIAvailable { hideAllDetected(checkAccess: true) }
                let clients = detectedClients()
                DispatchQueue.main.async { completion(clients) }
            }
        }
    }

    /// Hides or shows the Live Activity for specific apps (Selected Apps), then reports back on main.
    static func setHiddenInBackground(_ hidden: Bool, forClients ids: [String], completion: @escaping @MainActor @Sendable ([DetectedClient]) -> Void) {
        queue.async {
            if !restoring.withLock({ $0 }) {
                saveChanges(Dictionary(ids.map { ($0, hidden) }, uniquingKeysWith: { $1 }))
            }
            let clients = detectedClients()
            DispatchQueue.main.async { completion(clients) }
        }
    }

    /// Hides the Live Activity for `chosen` and shows it again for every other app MacToolbox hid.
    /// MacToolbox stays hidden.
    private static func applyChosenInBackground(_ chosen: Set<String>, completion: @escaping @MainActor @Sendable ([DetectedClient]) -> Void) {
        queue.async {
            if !restoring.withLock({ $0 }) && isPrivateAPIAvailable {
                let me = Bundle.main.bundleIdentifier
                // Only apps MacToolbox hid come back: one the user hid before MacToolbox stays hidden.
                let originals = UserDefaults.standard.dictionary(forKey: originalsKey) as? [String: Bool] ?? [:]
                var intended: [String: Bool] = [:]
                for (id, wasHidden) in originals where !wasHidden && id != me { intended[id] = false }
                for id in chosen { intended[id] = true }
                saveChanges(intended)
            }
            let clients = detectedClients()
            DispatchQueue.main.async { completion(clients) }
        }
    }

    /// Saves Live Activity flags: true hides, false shows. A change that can't be read back from disk
    /// stays in `unsaved`, and Selected Apps tries it again.
    private static func saveChanges(_ intended: [String: Bool]) {
        unsaved = unsaved.merging(intended) { $1 }
        if canWrite {
            for hidden in [true, false] {
                setClients(intended.filter { $0.value == hidden }.map(\.key).sorted(), hidden: hidden)
            }
        }
        guard let saved = persistedHiddenClients() else { return }
        let left = unsaved.filter { saved.contains($0.key) != $0.value }
        if left != unsaved { unsaved = left }
    }

    private static func hideMacToolbox() {
        let waiting = unsaved
        if !waiting.isEmpty { saveChanges(waiting) }
        guard let me = Bundle.main.bundleIdentifier else { return }
        setClients([me], hidden: true, checkAccess: true)
    }

    /// Reads the client list in the background (after any pending writes) and returns it on main.
    static func loadDetectedClients(completion: @escaping @MainActor @Sendable ([DetectedClient]) -> Void) {
        queue.async {
            let clients = detectedClients()
            DispatchQueue.main.async { completion(clients) }
        }
    }

    static func restore() async -> Bool {
        restoring.withLock { $0 = true }
        return await withCheckedContinuation { continuation in
            queue.async {
                let ok = restoreOriginals()
                // Restore runs right before quitting; on failure let the app keep working.
                if ok {
                    unsaved = [:]
                } else {
                    restoring.withLock { $0 = false }
                }
                continuation.resume(returning: ok)
            }
        }
    }

    private static func restoreOriginals() -> Bool {
        let defaults = UserDefaults.standard
        guard let originals = defaults.dictionary(forKey: originalsKey) as? [String: Bool] else { return true }
        for hidden in [true, false] {
            let ids = originals.filter { $0.value == hidden }.map(\.key)
            guard !ids.isEmpty else { continue }
            guard let saved = persistedHiddenClients() else { return false }
            setHidden(hidden, forClients: ids, savedBefore: saved)
        }
        guard let saved = persistedHiddenClients(),
              originals.allSatisfy({ saved.contains($0.key) == $0.value }) else { return false }
        defaults.removeObject(forKey: originalsKey)
        return true
    }

    /// Includes MacToolbox itself.
    private static func hideAllDetected(checkAccess: Bool = false) {
        let saved = persistedDomain()
        var ids = detectedClients(saved: saved).map(\.id)
        if let bid = Bundle.main.bundleIdentifier, !ids.contains(bid) {
            ids.append(bid)
        }
        // Showing covers every client in the hidden list, but only active clients count as detected
        // once shown. When switching back to All Apps, also re-hide clients MacToolbox previously hid or
        // saw recently: macOS can keep a Live Activity on screen after an unhidden app quits and
        // drops out of DisplayInUseState.
        let defaults = UserDefaults.standard
        let originals = defaults.dictionary(forKey: originalsKey) as? [String: Bool] ?? [:]
        let recentCutoff = Date().addingTimeInterval(-600)
        let lastUsed = defaults.dictionary(forKey: lastUsedKey) as? [String: Date] ?? [:]
        var extra = Set(originals.keys)
        for (id, date) in lastUsed where date >= recentCutoff {
            extra.insert(id)
        }
        for id in extra.sorted() where !ids.contains(id) {
            ids.append(id)
        }
        setClients(ids, hidden: true, savedBefore: hiddenClients(in: saved), checkAccess: checkAccess)
    }

    @discardableResult
    private static func setClients(_ ids: [String], hidden: Bool, savedBefore: [String]? = nil, checkAccess: Bool = false) -> [String]? {
        guard !ids.isEmpty else { return savedBefore }
        guard let before = savedBefore ?? persistedHiddenClients() else {
            log.error("Cannot save original Live Activity settings. Skipping change.")
            return nil
        }
        let pending = ids.filter { before.contains($0) != hidden }
        guard !pending.isEmpty else { return before }
        if checkAccess && !canWrite { return nil }
        let defaults = UserDefaults.standard
        var originals = defaults.dictionary(forKey: originalsKey) as? [String: Bool] ?? [:]
        let candidates = ids.filter { originals[$0] == nil && before.contains($0) != hidden }
        let after = setHidden(hidden, forClients: ids, savedBefore: before)
        // Record originals only for changes that actually reached disk, so a failed write never
        // makes uninstall "restore" apps MacToolbox didn't change.
        if !candidates.isEmpty, let after {
            let changed = candidates.filter { after.contains($0) == hidden }
            if !changed.isEmpty {
                for id in changed { originals[id] = !hidden }
                defaults.set(originals, forKey: originalsKey)
            }
        }
        return after
    }

    /// The private setter first. If macOS didn't save that (seen on 27.3: cfprefsd rejects the
    /// in-process write), fall back to `/usr/bin/defaults`, which runs as a separate process with
    /// MacToolbox's Full Disk Access, then post the same notification the setter would have. Writes only
    /// from a list just read back from disk, never from a failed read. Credit: Firas Aleem (#9).
    /// Returns the persisted hidden list after the write (or `savedBefore` if nothing needed writing).
    @discardableResult
    private static func setHidden(_ hidden: Bool, forClients ids: [String], savedBefore: [String]) -> [String]? {
        let pending = ids.filter { savedBefore.contains($0) != hidden }
        guard !pending.isEmpty else { return savedBefore }
        // Without the private setter, the defaults fallback below still saves the change.
        if let setter = setHiddenSymbol {
            for id in pending { _ = setter(id as CFString, hidden) }
        }

        let verb = hidden ? "hidden" : "shown"
        guard let afterSetter = persistedHiddenClients() else {
            log.error("Couldn't read back com.apple.universalaccess to verify Live Activity changes")
            return nil
        }
        let unsaved = pending.filter { afterSetter.contains($0) != hidden }
        if unsaved.isEmpty {
            log.notice("Live Activity \(verb, privacy: .public) for \(pending.count) app(s); saved on disk")
            return afterSetter
        }

        log.notice("macOS didn't save the Live Activity change for \(unsaved.joined(separator: ", "), privacy: .public); writing with defaults")
        let updated = updatedHiddenClients(afterSetter, ids: unsaved, hidden: hidden)
        if runDefaults(["write", universalAccessDomain as String, hiddenClientsKey, "-array"] + updated) != nil {
            notify_post(hiddenClientsChanged)
        }

        let afterDefaults = persistedHiddenClients()
        let stillUnsaved = afterDefaults.map { saved in unsaved.filter { saved.contains($0) != hidden } } ?? unsaved
        if stillUnsaved.isEmpty {
            log.notice("Live Activity \(verb, privacy: .public) for \(pending.count) app(s); saved on disk via defaults")
        } else {
            log.error("Couldn't save the Live Activity change for \(stillUnsaved.joined(separator: ", "), privacy: .public); check access to ~/Library/Preferences")
        }
        return afterDefaults
    }

    private static func normalizeIdentityKey(_ key: String) -> String {
        if key.hasPrefix("bundle:") {
            return String(key.dropFirst("bundle:".count))
        }
        if key.hasPrefix("path:") {
            return String(key.dropFirst("path:".count))
        }
        return key
    }

    static func friendlyName(for clientID: String) -> String {
        if clientID.hasPrefix("/") {
            return URL(fileURLWithPath: clientID).lastPathComponent
        }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: clientID) {
            return url.deletingPathExtension().lastPathComponent
        }
        return clientID
    }
}
