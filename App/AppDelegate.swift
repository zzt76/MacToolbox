import AppKit
import SwiftUI
import ToolKit
import Tools

/// MacToolbox runs in the background so its tools keep working. It shows in
/// the Dock only while one of its windows is open.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let tools = AllTools.make()
    private let settings = AppSettings()
    private var mainWindow: NSWindow?
    private var settingsWindow: NSWindow?
    private var statusMenu: StatusMenu?
    /// Opened by the Finder extension or at login, rather than by hand.
    private var openedQuietly = false
    /// Another copy that keeps running. This one passes on what it was
    /// opened for and quits.
    private var handOffTarget: NSRunningApplication?
    private var forwardedLink = false
    private var quitSignal: DispatchSourceSignal?

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSAppleEventManager.shared().setEventHandler(
            self, andSelector: #selector(handleLink(_:reply:)),
            forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL))
        if AppDelegate.launchedAtLogin() { openedQuietly = true }
        let isReport = WindowDump.wanted(CommandLine.arguments) || AccessIndicatorTool.wantsPutBack(CommandLine.arguments)
        if !isReport { handOffTarget = SingleCopy.check() }
        // A busy app can't stall MacToolbox for long. The default is 6 seconds.
        AX.limitWaiting(seconds: 1)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // A report for working out why an app's tabs don't show. See WindowDump.
        if WindowDump.wanted(CommandLine.arguments) {
            Task {
                await WindowDump.run(arguments: CommandLine.arguments)
                // Nothing to save, and a normal quit can stall this early in launch.
                exit(0)
            }
            return
        }
        // `make uninstall` puts macOS's own settings back before removing the app.
        if AccessIndicatorTool.wantsPutBack(CommandLine.arguments) {
            Task { exit(await AccessIndicatorTool.putBackForUninstall() ? 0 : 1) }
            return
        }
        if let target = handOffTarget {
            // A link from the Finder extension arrives just after launch.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                MainActor.assumeIsolated {
                    guard !self.forwardedLink else { return }
                    SingleCopy.show(target) { exit(0) }
                }
            }
            return
        }
        // `make install` asks running copies to quit with a TERM signal.
        // Quit properly, so file work in progress finishes first.
        signal(SIGTERM, SIG_IGN)
        let quitSignal = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        // Through the run loop, not this queue: see applicationShouldTerminate.
        quitSignal.setEventHandler { RunLoop.main.perform { NSApp.terminate(nil) } }
        quitSignal.resume()
        self.quitSignal = quitSignal

        NSApp.mainMenu = MainMenu.make(target: self)
        tools.forEach { $0.start() }

        let statusMenu = StatusMenu(tools: tools, settings: settings,
                                    openWindow: { [weak self] in self?.showMainWindow() },
                                    openSettings: { [weak self] in self?.showSettings() })
        statusMenu.isVisible = settings.showInMenuBar
        settings.onMenuBarChange = { [weak statusMenu] in statusMenu?.isVisible = $0 }
        self.statusMenu = statusMenu

        // A link from the Finder extension arrives just after launch.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            MainActor.assumeIsolated {
                if !self.openedQuietly { self.showMainWindow() }
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showMainWindow()
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    /// Quitting waits for a move, copy or zip that is still running.
    ///
    /// The reply goes through the run loop, in the modes AppKit runs while it
    /// waits. A reply sent with `DispatchQueue.main.async` never arrives if
    /// quitting started inside a main-queue block, such as a `Task` or a
    /// dispatch source: the app then hangs half quit, and if it's in front,
    /// the menu bar stops responding.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let idle = DispatchSemaphore(value: 0)
        Background.queue.async { idle.signal() }
        if idle.wait(timeout: .now() + 0.05) == .success { return .terminateNow }
        Background.queue.async {
            RunLoop.main.perform(inModes: [.common, .modalPanel]) {
                NSApp.reply(toApplicationShouldTerminate: true)
            }
        }
        return .terminateLater
    }

    @objc private func handleLink(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        openedQuietly = true
        guard let text = event.paramDescriptor(forKeyword: keyDirectObject)?.stringValue,
              let url = URL(string: text) else { return }
        if let target = handOffTarget {
            forwardedLink = true
            SingleCopy.forward(url, to: target) { exit(0) }
            return
        }
        for handler in tools.compactMap({ $0 as? LinkHandler }) where handler.handle(url) {
            return
        }
    }

    private static func launchedAtLogin() -> Bool {
        let event = NSAppleEventManager.shared().currentAppleEvent
        return event?.eventID == kAEOpenApplication
            && event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }

    // MARK: Windows

    @objc func showAbout() {
        NSApp.activate()
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationVersion: AppVersion.current.details,
            .credits: AppDelegate.thirdPartyLicenses,
        ])
    }

    /// Licenses of code from other projects, which must come with the app.
    private static var thirdPartyLicenses: NSAttributedString {
        let text = Bundle.main.url(forResource: "ThirdPartyLicenses", withExtension: "txt")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
        return NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize), .foregroundColor: NSColor.secondaryLabelColor,
        ])
    }

    @objc func showMainWindow() {
        if mainWindow == nil {
            let host = NSHostingController(rootView: MainView(tools: tools))
            host.sceneBridgingOptions = [.toolbars, .title]
            let window = NSWindow(contentViewController: host)
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            window.toolbarStyle = .unified
            window.title = "MacToolbox"
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.setContentSize(NSSize(width: 860, height: 620))
            window.contentMinSize = NSSize(width: 700, height: 460)
            if !window.setFrameUsingName("MainWindow") { window.center() }
            window.setFrameAutosaveName("MainWindow")
            mainWindow = window
        }
        present(mainWindow)
    }

    @objc func showSettings() {
        if settingsWindow == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: GeneralSettingsView(settings: settings)))
            window.styleMask = [.titled, .closable]
            window.title = "MacToolbox Settings"
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            settingsWindow = window
        }
        present(settingsWindow)
    }

    private func present(_ window: NSWindow?) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        let closing = notification.object as? NSWindow
        let others = [mainWindow, settingsWindow].compactMap { $0 }.filter { $0 !== closing && $0.isVisible }
        if others.isEmpty { NSApp.setActivationPolicy(.accessory) }
        // Let go of a closed window and its views, so they don't keep
        // updating, or take memory, while MacToolbox runs in the background.
        // The main window's place on screen is saved by name.
        if closing === mainWindow { mainWindow = nil }
        if closing === settingsWindow { settingsWindow = nil }
    }
}
