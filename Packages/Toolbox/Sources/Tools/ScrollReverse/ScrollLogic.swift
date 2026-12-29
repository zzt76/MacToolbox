import CoreGraphics

/// Decides whether a scroll event came from a mouse wheel and, if so, flips it.
/// Works on plain CGEvents, so it can be tested without a real mouse.
enum ScrollLogic {
    enum Source: Equatable { case mouse, trackpad }

    /// How long after two fingers touched a trackpad its scrolls still count
    /// as trackpad scrolls.
    static let touchMemory: UInt64 = 300_000_000 // nanoseconds

    /// Whether a touch seen this recently is still good for a while, so the
    /// next ones needn't be read. A third of `touchMemory`, so a touch read
    /// later still lands well before the memory runs out.
    static func touchIsFresh(now: UInt64, lastTouch: UInt64) -> Bool {
        lastTouch != 0 && now >= lastTouch && now - lastTouch < touchMemory / 3
    }

    /// - Parameter lastTouch: timestamp of the last event that had two or more
    ///   fingers on a trackpad or Magic Mouse, or 0 if there was none.
    static func source(of event: CGEvent, lastTouch: UInt64) -> Source {
        // Trackpads, and the Magic Mouse, mark when fingers start and stop
        // moving, and when the scroll coasts on after they lift.
        if event.getIntegerValueField(.scrollWheelEventScrollPhase) != 0
            || event.getIntegerValueField(.scrollWheelEventMomentumPhase) != 0 {
            return .trackpad
        }
        if lastTouch != 0, event.timestamp >= lastTouch, event.timestamp - lastTouch < touchMemory {
            return .trackpad
        }
        return .mouse
    }

    /// Flips a mouse scroll event in place. Returns true if it changed it.
    @discardableResult
    static func reverse(_ event: CGEvent, lastTouch: UInt64, vertical: Bool, horizontal: Bool) -> Bool {
        guard source(of: event, lastTouch: lastTouch) == .mouse, vertical || horizontal else { return false }
        if vertical {
            flip(event, .scrollWheelEventDeltaAxis1, .scrollWheelEventPointDeltaAxis1, .scrollWheelEventFixedPtDeltaAxis1)
        }
        if horizontal {
            flip(event, .scrollWheelEventDeltaAxis2, .scrollWheelEventPointDeltaAxis2, .scrollWheelEventFixedPtDeltaAxis2)
        }
        return true
    }

    /// Points one wheel event should scroll when smooth, before reversing.
    /// - Parameters:
    ///   - lines: macOS's whole lines for the event. It grows as the wheel
    ///     spins faster.
    ///   - points: macOS's distance in points, with the same speed-up.
    ///   - linesPerNotch: the chosen distance for one click.
    ///   - accelerate: keep macOS's speed-up. Without it every click scrolls
    ///     the same distance, as on Windows, so the very first click moves
    ///     the page as far as later ones.
    static func smoothDistance(lines: Int64, points: Int64, linesPerNotch: Double, accelerate: Bool) -> Double {
        if accelerate { return Double(points) * linesPerNotch }
        let direction = lines != 0 ? lines.signum() : points.signum()
        return Double(direction) * linesPerNotch * pointsPerLine
    }

    /// How far macOS scrolls one line of a mouse wheel.
    static let pointsPerLine = 10.0

    /// Apps read different fields, so all three are flipped together.
    private static func flip(_ event: CGEvent, _ lines: CGEventField, _ points: CGEventField, _ fixed: CGEventField) {
        let lineDelta = event.getIntegerValueField(lines)
        let pointDelta = event.getIntegerValueField(points)
        let fixedDelta = event.getDoubleValueField(fixed)
        event.setIntegerValueField(lines, value: -lineDelta)
        event.setIntegerValueField(points, value: -pointDelta)
        event.setDoubleValueField(fixed, value: -fixedDelta)
    }
}
