import Foundation

/// Longitudinal rules for the reference motorcycle at 60 physics updates per second.
/// Internal throttle units and measured horizontal speed have different scales.
struct ReferenceDrive {
    static let limit: Float = 320
    private static let increments: [Float] = [2, 2, 2, 1.6, 1.4, 1.2, 1, 0.8, 0.6, 0.4]
    private static let friction: Float = 0.12 * 5800
    private static let terminalVelocity = limit * limit / (25 * friction)

    private(set) var throttleSpeed: Float = 0
    private var previousGroundSpeed: Float = 0
    private var brakePressure: Float = 0

    /// Discard stored throttle after a wall or projectile abruptly slows the rider.
    mutating func limitAfterImpact(to speed: Float, top: Float) {
        throttleSpeed = min(throttleSpeed, Self.limit * sqrt(max(0, speed) / top))
    }

    mutating func step(gas: Bool, brake: Bool, grade: Float, groundSpeed: Float, top: Float) -> Float {
        if gas {
            let slopeAdjustment = -0.05 * atan(grade) * 180 / Float.pi
            // An increment can cross into the next band during this same update.
            for (index, increment) in Self.increments.enumerated() {
                let lower = Float(index) * 32
                if throttleSpeed >= lower && throttleSpeed < lower + 32 {
                    throttleSpeed += increment + slopeAdjustment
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

        let fraction = throttleSpeed / Self.limit
        let target = top * fraction * fraction
        let next = groundSpeed + (target - groundSpeed) * (Self.friction / 6000)
        if throttleSpeed == 0 && next / top * Self.terminalVelocity <= 0.08 { return 0 }
        return next
    }
}
