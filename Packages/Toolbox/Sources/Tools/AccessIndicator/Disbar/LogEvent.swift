// From Disbar (https://github.com/stuible/disbar), version 1.7.3, changed for MacToolbox.
// Copyright (c) 2026 Josh Stuible. MIT License: see App/ThirdPartyLicenses.txt.

/// What a line of the unified log means to MacToolbox.
enum LogEvent: Equatable, Sendable {
    /// MenuBarAgent reports a Live Activity as active.
    case liveActivityActive
    /// AXVisualSupportAgent is showing its fallback menu bar icon.
    case menuExtraShown
    /// AXVisualSupportAgent took its fallback menu bar icon away, as when the screen locks.
    case menuExtraRemoved
    /// MenuBarAgent registered a scene for the fallback icon. Snapshot variants also come back
    /// when MacToolbox's own live flip allows the icon for a moment.
    case statusItemRegistered(isSnapshot: Bool)
    /// MenuBarAgent dropped a scene of the fallback icon.
    case statusItemUnregistered
    /// Control Center's allowlist changed.
    case trackedPreferencesChanged
}
