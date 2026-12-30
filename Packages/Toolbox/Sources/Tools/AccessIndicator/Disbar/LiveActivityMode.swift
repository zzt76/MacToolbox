// From Disbar (https://github.com/stuible/disbar), version 1.7.3, changed for MacToolbox.
// Copyright (c) 2026 Josh Stuible. MIT License: see App/ThirdPartyLicenses.txt.

/// What MacToolbox does with the Protection Override Live Activity.
enum LiveActivityMode: String, CaseIterable, Sendable {
    /// Hidden for every app that uses Protection Override, including new ones.
    case allApps
    /// Hidden for MacToolbox and the apps chosen on the tool's page.
    case selectedApps
}
