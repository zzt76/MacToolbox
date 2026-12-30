// From Disbar (https://github.com/stuible/disbar), version 1.7.3, changed for MacToolbox.
// Copyright (c) 2026 Josh Stuible. MIT License: see App/ThirdPartyLicenses.txt.

import Foundation

struct DetectedClient: Identifiable, Hashable, Sendable {
    let id: String // Client identifier passed to _AXAPIUsage* (bundle ID or executable path)
    let displayName: String
    var isLiveActivityHidden: Bool
    /// The app's bundle, when macOS reported one, for its icon.
    var bundlePath: String? = nil
    /// When the app last used Protection Override, as far as MacToolbox has seen.
    var lastUsed: Date? = nil
}
