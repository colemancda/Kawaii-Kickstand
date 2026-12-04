import Foundation

/// Longitudinal rules for the reference motorcycle at 60 physics updates per second.
/// Internal throttle units and measured horizontal speed have different scales.
struct ReferenceDrive {
    static let limit: Float = 320
    static let increments: [Float] = [2, 2, 2, 1.6, 1.4, 1.2, 1, 0.8, 0.6, 0.4]
    private static let friction: Float = 0.12 * 5800
    private static let terminalVelocity = limit * limit / (25 * friction)

    private(set) var throttleSpeed: Float = 0
    enum Boost { case mini, turbo, rocket }
    private(set) var effect: Boost?
    private var remainingTicks = 0
    private(set) var boostPower: Float = 0

    mutating func activate(_ boost: Boost) {
        effect = boost
        remainingTicks = boost == .mini ? 31 : 80
        boostPower = 0
    }

    mutating func cancelBoost() {
        effect = nil
        remainingTicks = 0
        boostPower = 0
    }

    private mutating func stepBoost() {
        switch effect {
        case .mini:
            boostPower += (580 - boostPower) * 0.2
            remainingTicks -= 1
            if remainingTicks == 0 { effect = nil }
        case .turbo, .rocket:
            throttleSpeed = Self.limit
            remainingTicks = max(0, remainingTicks - 1)
            if remainingTicks > 0 { boostPower += (400 - boostPower) * 0.5 }
            else { boostPower *= 0.9 }
            if boostPower <= 1 { cancelBoost() }
        case nil:
            boostPower *= 0.99
            if boostPower < 0.001 { boostPower = 0 }
        }
    }

    private var previousGroundSpeed: Float = 0
    private var turnLoss: Float = 0
    private var brakePressure: Float = 0

    /// Discard stored throttle after a wall or projectile abruptly slows the rider.
    mutating func limitAfterImpact(to speed: Float, top: Float) {
        throttleSpeed = min(throttleSpeed, Self.limit * sqrt(max(0, speed) / top))
    }

    mutating func step(gas: Bool, brake: Bool, grade: Float, groundSpeed: Float, top: Float, accelerationScale: Float = 1, turn: Float = 0, drifting: Bool = false) -> Float {
        if gas {
            let slopeAdjustment = -0.05 * atan(grade) * 180 / Float.pi
            // An increment can cross into the next band during this same update.
            for (index, increment) in Self.increments.enumerated() {
                let lower = Float(index) * 32
                if throttleSpeed >= lower && throttleSpeed < lower + 32 {
                    throttleSpeed += increment * accelerationScale + slopeAdjustment
                }
            }
        } else {
            throttleSpeed -= 1
        }
        throttleSpeed = min(Self.limit, max(0, throttleSpeed))

        let nativeVelocity = groundSpeed / top * Self.terminalVelocity
        if brake {
            brakePressure = groundSpeed < previousGroundSpeed ? min(2, brakePressure + 0.02) : 0
            let lowSpeedReduction: Float = nativeVelocity * 12 <= 20 ? 4 : 0
            throttleSpeed = max(0, throttleSpeed - lowSpeedReduction - (brakePressure >= 2 ? 2.5 : 1.2))
        } else {
            brakePressure = 0
        }
        previousGroundSpeed = groundSpeed

        stepBoost()
        let fraction = throttleSpeed / Self.limit
        // Scale bike steering to a 12-degree cornering angle. Ease the drive
        // reduction over multiple ticks, including recovery on corner exit.
        let desiredLoss = abs(turn) * 12 * (drifting ? 0.004 : 0.01)
        turnLoss += (desiredLoss - turnLoss) * 0.05
        let appliedLoss = effect == .turbo || effect == .rocket ? 0 : turnLoss
        let target = top * (1 - appliedLoss) * (fraction * fraction + boostPower * 25 / (Self.limit * Self.limit))
        let next = groundSpeed + (target - groundSpeed) * (Self.friction / 6000)
        if throttleSpeed == 0 && boostPower == 0 && next / top * Self.terminalVelocity <= 0.08 { return 0 }
        return next
    }
}
