import AppKit
import CoreGraphics
import os

/// Sees every key press before apps do, and takes the ones the switcher
/// uses. Runs on its own thread, so a busy main thread never delays typing.
/// Needs the Accessibility permission.
final class SwitcherTap: @unchecked Sendable {
    let keys: OSAllocatedUnfairLock<SwitcherKeys>
    private let send: @Sendable (SwitcherCommand) -> Void
    private var port: CFMachPort?
    private var runLoop: CFRunLoop?

    /// `send` is called on the tap's thread.
    init?(keys: OSAllocatedUnfairLock<SwitcherKeys>, send: @escaping @Sendable (SwitcherCommand) -> Void) {
        self.keys = keys
        self.send = send
        let mask = [CGEventType.keyDown, .keyUp, .flagsChanged].reduce(CGEventMask(0)) { $0 | CGEventMask(1) << $1.rawValue }
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: mask, callback: switcherTapCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque())
        else { return nil }
        self.port = port

        let source = CFMachPortCreateRunLoopSource(nil, port, 0)
        let ready = DispatchSemaphore(value: 0)
        let thread = Thread { [self] in
            let loop = CFRunLoopGetCurrent()
            runLoop = loop
            CFRunLoopAddSource(loop, source, .commonModes)
            CGEvent.tapEnable(tap: port, enable: true)
            ready.signal()
            CFRunLoopRun() // until stop()
        }
        thread.name = "MacToolbox switcher keys"
        thread.qualityOfService = .userInteractive
        thread.start()
        ready.wait()
    }

    func stop() {
        if let port {
            CGEvent.tapEnable(tap: port, enable: false)
            CFMachPortInvalidate(port)
        }
        if let runLoop { CFRunLoopStop(runLoop) }
        port = nil
    }

    fileprivate func process(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)
        let outcome: SwitcherKeys.Outcome
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            // macOS switches a tap off if it is ever slow. Switch it back on.
            if let port { CGEvent.tapEnable(tap: port, enable: true) }
            return pass
        case .keyDown:
            let flags = event.flags
            let code = event.getIntegerValueField(.keyboardEventKeycode)
            outcome = keys.withLock {
                $0.keyDown(code, command: flags.contains(.maskCommand), shift: flags.contains(.maskShift),
                           other: flags.contains(.maskControl) || flags.contains(.maskAlternate))
            }
        case .keyUp:
            outcome = keys.withLock { $0.keyUp() }
        case .flagsChanged:
            let command = event.flags.contains(.maskCommand)
            outcome = keys.withLock { $0.flagsChanged(command: command) }
        default:
            return pass
        }
        if let command = outcome.command { send(command) }
        return outcome.swallow ? nil : pass
    }
}

private func switcherTapCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent,
                                 refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    guard let refcon else { return Unmanaged.passUnretained(event) }
    return Unmanaged<SwitcherTap>.fromOpaque(refcon).takeUnretainedValue().process(type, event)
}

/// macOS's own Command-Tab and Command-` shortcuts. While they're on, macOS
/// handles those keys itself and no app sees them, so the switcher turns
/// them off while it runs and back on when it stops.
///
/// The switch is in the window server, not in public headers, and is what
/// other app switchers use too. It lasts until it's switched back or you log
/// out, so `restoreIfLeftOff` puts it back after a crash.
enum NativeShortcuts {
    /// Command-Tab and Command-Shift-Tab.
    static let appSwitcher: [Int32] = [1, 2]
    /// Command-`, "Move focus to next window".
    static let nextWindow: [Int32] = [27]

    private typealias SetEnabled = @convention(c) (Int32, Bool) -> Int32
    private typealias GetValue = @convention(c) (Int32, UnsafeMutablePointer<UInt16>, UnsafeMutablePointer<UInt16>,
                                                  UnsafeMutablePointer<UInt32>) -> Int32

    private static func symbol(_ name: String) -> UnsafeMutableRawPointer? {
        // RTLD_DEFAULT: CoreGraphics brings these in from SkyLight.
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), name)
    }

    static func setEnabled(_ enabled: Bool, _ ids: [Int32]) {
        guard let pointer = symbol("CGSSetSymbolicHotKeyEnabled") else { return }
        let set = unsafeBitCast(pointer, to: SetEnabled.self)
        for id in ids { _ = set(id, enabled) }
        let defaults = ToolDefaultsKey.store
        var off = Set(defaults.array(forKey: ToolDefaultsKey.off) as? [Int] ?? [])
        for id in ids { if enabled { off.remove(Int(id)) } else { off.insert(Int(id)) } }
        defaults.set(off.sorted(), forKey: ToolDefaultsKey.off)
    }

    /// The key code a shortcut uses, such as the key above Tab, which
    /// differs between keyboards.
    static func keyCode(_ id: Int32) -> Int64? {
        guard let pointer = symbol("CGSGetSymbolicHotKeyValue") else { return nil }
        let get = unsafeBitCast(pointer, to: GetValue.self)
        var character: UInt16 = 0
        var code: UInt16 = 0
        var modifiers: UInt32 = 0
        guard get(id, &character, &code, &modifiers) == 0, code != 0xFFFF else { return nil }
        return Int64(code)
    }

    /// Switches back on any shortcut this app turned off and didn't restore,
    /// for example because it crashed.
    static func restoreIfLeftOff() {
        let off = ToolDefaultsKey.store.array(forKey: ToolDefaultsKey.off) as? [Int] ?? []
        if !off.isEmpty { setEnabled(true, off.map(Int32.init)) }
    }

    private enum ToolDefaultsKey {
        static let off = "window-switcher.nativeShortcutsOff"
        static var store: UserDefaults { .standard }
    }
}
