import Foundation

/// Longitudinal rules for the reference motorcycle at 60 physics updates per second.
/// Internal throttle units and measured horizontal speed have different scales.
struct ReferenceDrive {
    static let limit: Float = 320
    static let increments: [Float] = [2, 2, 2, 1.6, 1.4, 1.2, 1, 0.8, 0.6, 0.4]
    private static let friction: Float = 0.12 * 5800
    static let terminalVelocity = limit * limit / (25 * friction)

    private(set) var throttleSpeed: Float = 0
    private var pedalDown = false
    private var pedalTicks = 0
    private var qualifyingPhases = 0
    private(set) var comboTicks = 0

    /// Five alternating press/release phases qualify on their second update.
    mutating func samplePedal(_ down: Bool) {
        if comboTicks > 0 {
            comboTicks -= 1
            return
        }
        if down != pedalDown {
            if !(2...8).contains(pedalTicks) { qualifyingPhases = 0 }
            pedalDown = down
            pedalTicks = 0
        }
        pedalTicks = min(9, pedalTicks + 1)
        if pedalTicks == 2 {
            qualifyingPhases += 1
            if qualifyingPhases == 5 {
                comboTicks = 120
                qualifyingPhases = 0
                pedalTicks = 0
            }
        }
    }

    mutating func finishTumble(high: Bool) {
        throttleSpeed = high && comboTicks > 0 ? 100 : 0
    }

    mutating func tumbleStep(high: Bool, speed: Float, top: Float) -> Float {
        throttleSpeed = high ? 0 : max(0, throttleSpeed - 5)
        let fraction = throttleSpeed / Self.limit
        return high ? 0 : speed + (top * fraction * fraction - speed) * (Self.friction / 6000)
    }

    enum Boost { case mini, turbo, rocket }
    private(set) var effect: Boost?
    private var remainingTicks = 0
    private(set) var boostPower: Float = 0

    mutating func setLaunchRevs(_ revs: Float) {
        throttleSpeed = min(Self.limit, max(0, revs))
    }

    mutating func finishBurnout() { throttleSpeed /= 3 }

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

    private static let steeringResponse: [Float] = [
        0.0, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.6, 0.6, 0.6, 0.6, 0.6, 0.7, 0.7, 0.7, 0.7,
        0.7, 0.7, 0.7, 0.7, 0.7, 0.7, 0.7, 0.7, 0.6, 0.6, 0.6, 0.6, 0.6, 0.6, 0.6, 0.6,
        0.6, 0.6, 0.6, 0.6, 0.5, 0.5, 0.5, 0.5, 0.6, 0.6, 0.6, 0.6, 0.6, 0.6, 0.6, 0.6,
        0.6, 0.6, 0.7, 0.7, 0.7, 0.7, 0.7, 0.7, 0.6, 0.6, 0.6, 0.6, 0.7, 0.7, 0.7, 0.7,
        0.7, 0.7, 0.7, 0.7, 0.7, 0.7, 0.7, 0.7, 0.7, 0.7, 0.7, 0.7, 0.7, 0.7, 0.7, 0.7,
        0.7, 0.7, 0.7, 0.7, 0.7, 0.7, 0.7, 0.7, 0.7, 0.7, 0.7, 0.7, 0.7, 0.7, 0.7, 0.7,
        0.7, 0.7, 0.7, 0.7, 0.7, 0.7, 0.7, 0.7, 0.7, 0.7, 0.7, 0.7, 0.8, 0.8, 0.8, 0.8,
        0.8, 0.8, 0.8, 0.8, 0.8, 0.8, 0.8, 0.8, 0.8, 0.8, 0.8, 0.8, 0.8, 0.8, 0.8, 0.8,
        0.8, 0.8, 0.8, 0.8, 0.8, 0.8, 0.8, 0.8, 0.8, 0.8, 0.8, 0.8, 0.8, 0.8, 0.8, 0.8,
        0.8, 0.8, 0.8, 0.8, 0.8, 0.8, 0.8, 0.8, 0.8, 0.8, 0.8, 0.8,
    ]

    /// Yaw per solver tick in radians, from stick position, road speed and drive revs.
    func roadYaw(steer: Float, groundSpeed: Float, top: Float, braking: Bool) -> Float {
        let stick = Int((steer * 53).rounded())
        let nativeSpeed = groundSpeed / top * Self.terminalVelocity * 12
        let index = min(Self.steeringResponse.count - 1, max(0, Int(nativeSpeed)))
        let gain = nativeSpeed <= 25 ? Float(abs(stick / 12)) : Float(abs(stick)) / (8 + throttleSpeed / 50)
        let response = gain * Self.steeringResponse[index] * 1.5
        let strength: Float
        if braking {
            strength = response + (nativeSpeed < 8 ? 0 : nativeSpeed < 65 ? 1.5 : 1.6)
        } else {
            strength = response * (abs(stick) >= 45 ? 1.4 : 1.25)
        }
        return Float(Int(Float(stick) * strength)) * (2 * .pi / 65536)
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
                    throttleSpeed += (increment * accelerationScale + slopeAdjustment) * (comboTicks > 0 ? 2 : 1)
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
