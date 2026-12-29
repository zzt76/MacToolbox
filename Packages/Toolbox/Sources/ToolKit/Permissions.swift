import AppKit
import ApplicationServices
import Observation

/// macOS permissions that some tools need.
public enum Permission: String, CaseIterable, Sendable {
    case accessibility
    case screenRecording

    public var name: String {
        switch self {
        case .accessibility: return "Accessibility"
        case .screenRecording: return "Screen Recording"
        }
    }

    public var isGranted: Bool {
        switch self {
        case .accessibility: return AXIsProcessTrusted()
        case .screenRecording: return CGPreflightScreenCaptureAccess()
        }
    }

    /// Adds the app to the list in System Settings, shows macOS's prompt if it
    /// hasn't been shown before, and opens the right page.
    @MainActor
    public func request() {
        switch self {
        case .accessibility:
            let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
        case .screenRecording:
            _ = CGRequestScreenCaptureAccess()
        }
        let page = self == .accessibility ? "Privacy_Accessibility" : "Privacy_ScreenCapture"
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(page)") {
            NSWorkspace.shared.open(url)
        }
    }
}

/// Which permissions the app has. macOS doesn't announce changes, so this
/// checks every two seconds and posts `changed` when something differs.
@MainActor
@Observable
public final class Permissions {
    public static let shared = Permissions()
    public static let changed = Notification.Name("mactoolbox.permissionsChanged")

    public private(set) var granted: Set<Permission>
    @ObservationIgnored private var timer: Timer?

    private init() {
        granted = Permissions.current()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        timer?.tolerance = 0.5
    }

    public func has(_ permission: Permission) -> Bool {
        granted.contains(permission)
    }

    public func refresh() {
        let now = Permissions.current()
        guard now != granted else { return }
        granted = now
        NotificationCenter.default.post(name: Permissions.changed, object: nil)
    }

    private static func current() -> Set<Permission> {
        Set(Permission.allCases.filter(\.isGranted))
    }
}
