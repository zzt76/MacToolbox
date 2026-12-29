import Foundation

/// Turns the jumps of a mouse wheel into a glide. Each notch adds distance,
/// and every frame scrolls a share of what is left, so the movement starts
/// quickly and eases out, the way a trackpad coasts.
struct ScrollSmoother {
    /// Seconds until a notch has scrolled 99% of its distance.
    var glide: Double

    private(set) var pendingX = 0.0
    private(set) var pendingY = 0.0
    private var carryX = 0.0
    private var carryY = 0.0

    init(glide: Double = 0.12) {
        self.glide = glide
    }

    var isIdle: Bool { pendingX == 0 && pendingY == 0 }

    /// Adds distance in points.
    mutating func add(dx: Double, dy: Double) {
        Self.add(dx, to: &pendingX, carry: &carryX)
        Self.add(dy, to: &pendingY, carry: &carryY)
    }

    /// The whole points to scroll in a frame that lasted `seconds`.
    mutating func step(seconds: Double) -> (dx: Int, dy: Int) {
        // What's left shrinks to 1% over `glide` seconds, whatever the frame rate.
        let share = 1 - pow(0.01, max(0, seconds) / max(glide, 0.001))
        return (Self.advance(&pendingX, carry: &carryX, share: share),
                Self.advance(&pendingY, carry: &carryY, share: share))
    }

    private static func add(_ delta: Double, to pending: inout Double, carry: inout Double) {
        guard delta != 0 else { return }
        // Turning the wheel the other way stops the glide at once.
        if pending != 0, (delta > 0) != (pending > 0) {
            pending = 0
            carry = 0
        }
        pending += delta
    }

    private static func advance(_ pending: inout Double, carry: inout Double, share: Double) -> Int {
        guard pending != 0 else { return 0 }
        // The last point goes in one step, so the glide always ends.
        let move = abs(pending) <= 1 ? pending : pending * share
        pending -= move
        carry += move
        let whole = carry.rounded(.towardZero)
        carry -= whole
        if pending == 0 {
            // Round off what's left rather than lose it.
            let rest = carry.rounded()
            carry = 0
            return Int(whole + rest)
        }
        return Int(whole)
    }
}
