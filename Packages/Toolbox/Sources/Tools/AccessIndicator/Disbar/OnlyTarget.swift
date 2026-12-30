// From Disbar (https://github.com/stuible/disbar), version 1.7.3, changed for MacToolbox.
// Copyright (c) 2026 Josh Stuible. MIT License: see App/ThirdPartyLicenses.txt.

import AppKit
import Foundation

/// Lets the Open panel enable only the one file or folder MacToolbox asked for.
@MainActor
final class OnlyTarget: NSObject, NSOpenSavePanelDelegate {
    let path: String
    init(path: String) { self.path = path }

    func panel(_ sender: Any, shouldEnable url: URL) -> Bool {
        // Only the target, and (when the panel opens inside it) the folder itself.
        url.standardizedFileURL.path == path
    }
}
