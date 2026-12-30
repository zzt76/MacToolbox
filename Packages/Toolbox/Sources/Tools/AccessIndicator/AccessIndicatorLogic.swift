import Foundation

/// What the tool's page says about the notice right now.
enum IndicatorStatus: Equatable {
    case needsAccess
    /// macOS keeps its menu bar list in a way MacToolbox doesn't know.
    case unsupported
    case failed
    case working
    case unverified
    case hidden

    var label: String {
        switch self {
        case .needsAccess: return "Needs access to macOS settings"
        case .unsupported: return "Not supported by this version of macOS"
        case .failed: return "Still showing"
        case .working: return "Hiding…"
        case .unverified: return "Hidden, but MacToolbox can’t check the menu bar"
        case .hidden: return "Hidden"
        }
    }
}

enum AccessIndicatorLogic {
    /// The notice came with macOS 27.3.
    static let firstVersion = OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 0)

    /// `iconVisible` is nil when MacToolbox can't tell.
    static func status(hasAccess: Bool, unsupported: Bool, hasError: Bool, gaveUp: Bool, iconVisible: Bool?) -> IndicatorStatus {
        if !hasAccess { return .needsAccess }
        if unsupported { return .unsupported }
        if hasError { return .failed }
        switch iconVisible {
        case true?: return gaveUp ? .failed : .working
        case false?: return .hidden
        case nil: return .unverified
        }
    }

    /// The apps to choose from: those macOS has seen, and chosen ones it hasn't. MacToolbox is always
    /// hidden, so it isn't listed.
    static func listed(_ clients: [DetectedClient], chosen: Set<String>, me: String?,
                       name: (String) -> String) -> [DetectedClient] {
        let missing = chosen.subtracting(clients.map(\.id)).map {
            DetectedClient(id: $0, displayName: name($0), isLiveActivityHidden: false)
        }
        return (clients + missing).filter { $0.id != me }
            .sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
    }
}
