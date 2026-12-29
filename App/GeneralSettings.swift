import Observation
import ServiceManagement
import SwiftUI
import ToolKit

/// Settings for the app as a whole, rather than for one tool.
@MainActor
@Observable
final class AppSettings {
    var showInMenuBar: Bool {
        didSet {
            UserDefaults.standard.set(showInMenuBar, forKey: "showInMenuBar")
            onMenuBarChange?(showInMenuBar)
        }
    }
    @ObservationIgnored var onMenuBarChange: ((Bool) -> Void)?

    private(set) var loginStatus = SMAppService.mainApp.status
    var loginProblem: String?

    init() {
        showInMenuBar = UserDefaults.standard.object(forKey: "showInMenuBar") as? Bool ?? true
    }

    var openAtLogin: Bool {
        get { loginStatus == .enabled || loginStatus == .requiresApproval }
        set {
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                loginProblem = nil
            } catch {
                loginProblem = error.localizedDescription
            }
            loginStatus = SMAppService.mainApp.status
        }
    }

    func refresh() {
        loginStatus = SMAppService.mainApp.status
    }
}

struct GeneralSettingsView: View {
    @Bindable var settings: AppSettings

    var body: some View {
        Form {
            Section {
                Toggle("Open at login", isOn: $settings.openAtLogin)
                if settings.loginStatus == .requiresApproval {
                    LabeledContent("macOS needs you to allow it in Login Items.") {
                        Button("Open Login Items…") { SMAppService.openSystemSettingsLoginItems() }
                    }
                }
                if let problem = settings.loginProblem {
                    Warning(problem)
                }
                Toggle("Show in the menu bar", isOn: $settings.showInMenuBar)
            } footer: {
                Footnote("MacToolbox keeps running after you close its window, so your tools stay on. To quit it, use the menu bar icon, or open MacToolbox and press Command-Q.")
            }

            Section("Permissions") {
                PermissionRow(.accessibility, reason: "For Mouse Scrolling, Dock Previews, Window Switcher and Auto Quit.")
                PermissionRow(.screenRecording, reason: "For window pictures in Dock Previews and Window Switcher.")
            }

            Section("This Copy") {
                LabeledContent("Version", value: AppVersion.current.description)
                    .textSelection(.enabled)
                LabeledContent("Location") {
                    Text(Bundle.main.bundleURL.deletingLastPathComponent().path)
                        .textSelection(.enabled)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                if !Bundle.main.bundlePath.hasPrefix("/Applications/") {
                    Warning("This copy isn’t the one in Applications. To use the installed one, quit this one and open MacToolbox from Applications.")
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear { settings.refresh() }
    }
}
