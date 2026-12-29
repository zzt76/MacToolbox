import AppKit
import CoreGraphics
import os

struct ScrollSettings: Equatable, Sendable {
    var vertical = true
    var horizontal = true
    var smooth = true
    /// How far one notch scrolls when smooth, in lines. macOS scrolls 1.
    var distance = 3.0
    /// Seconds a smooth scroll takes to come to rest.
    var glide = 0.12
    /// Scroll further when the wheel spins fast, as macOS does.
    var accelerate = false
}

/// Sees every scroll event on the Mac before apps do, and changes the ones
/// from a mouse wheel. It runs on its own thread, so a busy app window never
/// delays scrolling. Needs the Accessibility permission.
@MainActor
final class ScrollTap {
    var settings: ScrollSettings {
        get { shared.withLock { $0 } }
        set { shared.withLock { $0 = newValue } }
    }
    var isRunning: Bool { worker != nil }

    private let shared = OSAllocatedUnfairLock(initialState: ScrollSettings())
    private var worker: TapWorker?
    /// Keeps macOS from slowing the app's timers while it sits in the
    /// background (App Nap), which would make scrolling lag.
    private var activity: NSObjectProtocol?

    /// Returns false if macOS refused, which means the permission is missing.
    func start() -> Bool {
        if worker != nil { return true }
        guard let worker = TapWorker(settings: shared) else { return false }
        self.worker = worker
        activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical],
            reason: "Scrolling the mouse wheel")
        return true
    }

    func stop() {
        worker?.stop()
        worker = nil
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
    }
}

/// Owns the event tap and its thread. Everything below runs on that thread,
/// apart from init and stop.
private final class TapWorker: @unchecked Sendable {
    /// Marks the events this tap posts itself, so it lets them through.
    static let marker: Int64 = 0x4D_54_42 // "MTB"

    private let settings: OSAllocatedUnfairLock<ScrollSettings>
    private var port: CFMachPort?
    private var runLoop: CFRunLoop?
    private var thread: Thread?

    private var lastTouch: UInt64 = 0
    private var smoother = ScrollSmoother()
    private var frameTimer: CFRunLoopTimer?
    private var lastFrame: CFAbsoluteTime = 0
    private var flags: CGEventFlags = []

    init?(settings: OSAllocatedUnfairLock<ScrollSettings>) {
        self.settings = settings
        let mask = CGEventMask(1) << CGEventType.scrollWheel.rawValue | CGEventMask(1) << gestureEventType
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: mask, callback: scrollTapCallback,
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
        thread.name = "MacToolbox scrolling"
        thread.qualityOfService = .userInteractive
        self.thread = thread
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

    // MARK: On the tap's thread

    func process(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            // macOS switches a tap off if it is ever slow. Switch it back on.
            if let port { CGEvent.tapEnable(tap: port, enable: true) }
            return pass
        }
        if type.rawValue == gestureEventType {
            // Fingers on a trackpad send these many times a second. Reading
            // their touches is slow, so skip it while a recent reading
            // still counts.
            guard !ScrollLogic.touchIsFresh(now: event.timestamp, lastTouch: lastTouch) else { return pass }
            if let touches = NSEvent(cgEvent: event)?.touches(matching: .touching, in: nil), touches.count >= 2 {
                lastTouch = event.timestamp
            }
            return pass
        }
        guard type == .scrollWheel,
              event.getIntegerValueField(.eventSourceUserData) != Self.marker,
              ScrollLogic.source(of: event, lastTouch: lastTouch) == .mouse
        else { return pass }

        let settings = settings.withLock { $0 }
        guard settings.smooth else {
            ScrollLogic.reverse(event, lastTouch: lastTouch, vertical: settings.vertical, horizontal: settings.horizontal)
            return pass
        }
        var dy = ScrollLogic.smoothDistance(
            lines: event.getIntegerValueField(.scrollWheelEventDeltaAxis1),
            points: event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1),
            linesPerNotch: settings.distance, accelerate: settings.accelerate)
        var dx = ScrollLogic.smoothDistance(
            lines: event.getIntegerValueField(.scrollWheelEventDeltaAxis2),
            points: event.getIntegerValueField(.scrollWheelEventPointDeltaAxis2),
            linesPerNotch: settings.distance, accelerate: settings.accelerate)
        if settings.vertical { dy = -dy }
        if settings.horizontal { dx = -dx }
        smoother.glide = settings.glide
        smoother.add(dx: dx, dy: dy)
        flags = event.flags
        startFrames()
        return nil // replaced by the glide
    }

    private func startFrames() {
        guard frameTimer == nil, let runLoop else { return }
        // Move at once, rather than waiting for the first tick.
        lastFrame = CFAbsoluteTimeGetCurrent() - 1.0 / 120
        frame()
        guard !smoother.isIdle else { return }
        let timer = CFRunLoopTimerCreateWithHandler(nil, CFAbsoluteTimeGetCurrent() + 1.0 / 120, 1.0 / 120, 0, 0) { [weak self] _ in
            self?.frame()
        }
        CFRunLoopTimerSetTolerance(timer, 0)
        CFRunLoopAddTimer(runLoop, timer, .commonModes)
        frameTimer = timer
    }

    private func frame() {
        let now = CFAbsoluteTimeGetCurrent()
        let step = smoother.step(seconds: min(now - lastFrame, 0.05))
        lastFrame = now
        if step.dx != 0 || step.dy != 0 { post(dx: step.dx, dy: step.dy) }
        if smoother.isIdle, let frameTimer {
            CFRunLoopTimerInvalidate(frameTimer)
            self.frameTimer = nil
        }
    }

    /// A pixel scroll, like a trackpad's, at the pointer.
    private func post(dx: Int, dy: Int) {
        guard let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                                  wheel1: Int32(dy), wheel2: Int32(dx), wheel3: 0) else { return }
        event.flags = flags
        event.setIntegerValueField(.eventSourceUserData, value: Self.marker)
        // At the session tap, so macOS finds the window under the pointer.
        // It comes back through this tap, which lets it pass by its marker.
        // Don't post at the annotated session tap: the window is picked
        // before that point, so events posted there reach no app.
        event.post(tap: .cgSessionEventTap)
    }
}

/// NSEvent.EventType.gesture: sent while fingers are on a trackpad or Magic Mouse.
private let gestureEventType: UInt32 = 29

private func scrollTapCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent,
                               refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    guard let refcon else { return Unmanaged.passUnretained(event) }
    let worker = Unmanaged<TapWorker>.fromOpaque(refcon).takeUnretainedValue()
    return worker.process(type, event)
}
