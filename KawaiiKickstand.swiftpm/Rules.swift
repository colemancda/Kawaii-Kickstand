import Foundation
import simd

// Driving rules ported from the browser game (race.js / race-session.js). RealityKit physics
// owns gravity, ground contact and collisions; these rules set each rider's speed and heading.

struct Tuning {
    var top: Float = 36, accel: Float = 11, brake: Float = 22, turn: Float = 1.95
    var lean: Float = 0.41, gravel: Float = 11, driftAngle: Float = 0.31, boostAccel: Float = 14, charge: Float = 1
}

struct DriftTier { let name: String; let rgb: SIMD3<Double>; let charge: Float; let duration: Float; let force: Float }
let driftTiers = [
    DriftTier(name: "MINI-TURBO", rgb: [0.40, 0.84, 1.00], charge: 256, duration: 0.75, force: 1),
    DriftTier(name: "SUPER MINI-TURBO", rgb: [1.00, 0.68, 0.35], charge: 542, duration: 1.25, force: 1.12),
    DriftTier(name: "ULTRA MINI-TURBO", rgb: [1.00, 0.47, 0.83], charge: 828, duration: 1.70, force: 1.23),
]
let driftMinSpeed: Float = 10, minDriftSeconds: Float = 1
func driftTier(_ charge: Float, _ seconds: Float) -> Int {
    guard seconds + 1e-6 >= minDriftSeconds else { return 0 }
    return (driftTiers.lastIndex { charge >= $0.charge } ?? -1) + 1
}

let lapsToWin = 3
let countdownSeconds: Float = 3

struct Controls { var steer: Float = 0; var gas = false; var brake = false; var drift = false; var pullBack: Float = 0 }

final class Rider {
    let id: String
    let isPlayer: Bool
    var garage: GarageKey
    var paint: Int
    var lane: Float = 0
    var homeLane: Float = 0
    var tuning = Tuning()

    var speed: Float = 0, steer: Float = 0, slip: Float = 0, heading: Float = 0
    var drifting = false, driftHeld = false, driftCharge: Float = 0, driftSeconds: Float = 0
    var boost: Float = 0, boostTier = 0, turbo: Float = 0, grip: Float = 0
    var grade: Float = 0, s: Float = 0, safeS: Float = 0, distance: Float = 0
    var laps = 0, nextGate = 1, valid = true, lapTime: Float = 0, best: Float? = nil, elapsed: Float = 0
    var falling: Float = 0, rescue: Float = 0
    var finishTime: Float? = nil
    var previousPhysicsPosition: SIMD3<Float>?
    var wheelTravel: Float = 0
    var acceleration: Float = 0
    var item: RaceItem?
    var roulette = 0, flask = 0, starfruit = 0, shrink = 0, phaseTicks = 0, spin = 0
    var cpuItemTicks = 0, cpuUses = 0
    var immune: Bool { starfruit > 0 || phaseTicks > 0 || rescue > 0 || falling > 0 }
    var canCollect: Bool { item == nil && roulette == 0 && falling <= 0 }
    var itemDelay: Float = 0, stun: Float = 0, crash: Float = 0

    init(id: String, isPlayer: Bool, garage: GarageKey, paint: Int) {
        self.id = id; self.isPlayer = isPlayer; self.garage = garage; self.paint = paint
        let spec = garage.spec
        accelerationScale = spec.accel / 0.96 // The pink bike defines the baseline curve.
        tuning.charge = spec.charge
        tuning.top = (isPlayer ? tuning.top : 26.5) * spec.top
        if isPlayer {
            tuning.turn *= spec.steeringScale
            tuning.gravel = spec.runoffSpeed
        } else {
            tuning.accel = 8.4 * spec.accel
        }
    }
    private var referenceDrive = ReferenceDrive()
    private let accelerationScale: Float
    private(set) var referenceDrift = ReferenceDrift()

    var referenceEffect: ReferenceDrive.Boost? { referenceDrive.effect }
    var isBoosting: Bool { boost > 0 || turbo > 0 || referenceEffect != nil }

    func useTurbo() {
        if isPlayer { referenceDrive.activate(.turbo) }
        else { turbo = 1.25 }
    }

    func rocketStart(duration: Float) {
        if isPlayer { referenceDrive.activate(.rocket) }
        else { boost = duration; boostTier = 1 }
    }

    func cancelBoosts() {
        referenceDrive.cancelBoost()
        boost = 0
        turbo = 0
    }

    func slowAfterImpact(to limit: Float) {
        speed = min(speed, limit)
        referenceDrive.limitAfterImpact(to: speed, top: tuning.top)
    }

    private var burnoutPhase = -2
    private var burnoutRotation = 32768
    var burningOut: Bool { burnoutPhase >= -1 }
    var burnoutAngle: Float { Float(burnoutRotation - 32768) * 2 * .pi / 65536 }

    func startBurnout(revs: Float) {
        burnoutPhase = 2
        burnoutRotation = 32768
        referenceDrive.setLaunchRevs(revs)
    }

    private func stepBurnout() {
        let step = burnoutPhase < 0 ? -182 : burnoutPhase == 1 ? -364 : 364
        burnoutRotation += step
        if burnoutPhase < 0 {
            if burnoutRotation / 182 == 180 {
                burnoutPhase = -2
                burnoutRotation = 32768
                referenceDrive.finishBurnout()
            }
        } else if burnoutPhase == 1 ? burnoutRotation / 364 < 71 : burnoutRotation / 364 >= 110 {
            burnoutPhase -= 1
        }
    }

    private var tumbleTicks = 0
    private var groundedTumbleTicks = 0
    private var highTumble = false
    var tumbling: Bool { tumbleTicks > 0 }
    var hitLaunchSpeed: Float { (highTumble ? 2.2 : 1.2) * tuning.top / ReferenceDrive.terminalVelocity }
    var tumbleAngle: Float { Float(tumbleTicks) * (highTumble ? 15 : 10) * .pi / 180 }
    var throttleComboActive: Bool { referenceDrive.comboTicks > 0 }

    func hit(by ball: RaceItem) {
        cancelBoosts()
        driftCharge = 0
        driftSeconds = 0
        if isPlayer {
            highTumble = ball != .green
            if highTumble { referenceDrive = ReferenceDrive() }
            referenceDrift = ReferenceDrift()
            drifting = false
            maneuver = .forward
            tumbleTicks = 1
            groundedTumbleTicks = 0
        } else {
            slowAfterImpact(to: ball == .blue ? 2 : 5)
            stun = ball.stun
            crash = 0.65
        }
    }

    /// Advance one hit update. High tumbles can finish after four ground contacts.
    private func stepTumble(grounded: Bool) {
        speed = referenceDrive.tumbleStep(high: highTumble, speed: speed, top: tuning.top)
        if grounded { groundedTumbleTicks += 1 }
        if tumbleTicks >= (highTumble ? 228 : 104) || (highTumble && groundedTumbleTicks >= 4) {
            referenceDrive.finishTumble(high: highTumble)
            tumbleTicks = 0
        } else { tumbleTicks += 1 }
        steer = 0
        slip = 0
    }

    enum Maneuver { case forward, pivot, reverse }
    private(set) var maneuver = Maneuver.forward
    var signedSpeed: Float { maneuver == .reverse ? -speed : speed }
    var travel: Float { heading + slip }

    /// Race progress in metres, bounded by checkpoint gates so a shortcut cannot jump the standings.
    func progress(_ track: Track) -> Float {
        let fraction = wrap(s - track.start, track.length) / track.length
        let gate = Float(nextGate)
        let p: Float
        if fraction > 0.84 && nextGate == 1 { p = 0 }
        else if fraction < 0.16 && nextGate == 4 { p = 1 }
        else { p = clampf(fraction, (gate - 1) * 0.25, gate * 0.25 + 0.08) }
        return (Float(laps) + p) * track.length
    }

    /// Brake alone always stops. Pulling back selects reverse; both pedals select a pivot.
    private func maneuverStep(_ input: Controls, grounded: Bool, groundSpeed: Float, dt: Float) -> Bool {
        let previous = maneuver
        let scale = tuning.top / ReferenceDrive.terminalVelocity
        maneuver = .forward
        if grounded && input.brake && stun <= 0 && rescue <= 0 && !burningOut && crash <= 0 {
            if input.gas && max(speed, groundSpeed) <= scale {
                maneuver = .pivot
            } else if !input.gas && input.pullBack > (previous == .reverse ? 29.0 / 53 : 49.0 / 53)
                        && (previous == .reverse || max(speed, groundSpeed) <= scale * 5 / 12) {
                maneuver = .reverse
            }
        }
        guard maneuver != .forward || previous == .reverse else { return false }
        if previous == .forward {
            referenceDrive = ReferenceDrive()
            referenceDrift = ReferenceDrift()
        }
        let before = speed
        switch maneuver {
        case .pivot:
            speed = 0
            heading += steer * tuning.turn * dt
        case .reverse:
            speed = min(scale, groundSpeed + (scale * 140 * 140 / (25 * 6000) - groundSpeed * 0.116) * dt * 60)
            heading -= steer * tuning.turn * (speed / scale) * dt
        case .forward:
            speed = 0
        }
        heading = wrap(heading, 2 * .pi)
        acceleration = (speed - before) / dt
        drifting = false
        driftHeld = input.drift
        slip = 0
        grip = max(0, grip - dt)
        return true
    }

    /// Speed, drift and heading for one step (browser `step`, minus the position integration).
    @discardableResult
    func drive(_ input: Controls, dt: Float, off: Bool, groundSpeed: Float, grounded: Bool = true,
               frontShoulder: Float = 0, rearShoulder: Float = 0, inMud: Bool = false, manualGas: Bool? = nil) -> Bool {
        if isPlayer {
            referenceDrive.samplePedal(manualGas ?? input.gas)
            if burningOut { stepBurnout(); return false }
            if tumbling {
                _ = referenceDrift.update(pressed: input.drift, steer: 0, grounded: grounded, canHop: false, canSlide: false)
                let launch = tumbleTicks == 1 && grounded
                stepTumble(grounded: grounded)
                return launch
            }
        }
        if spin > 0 { spin -= 1; speed *= 0.94; return false }
        let t = tuning
        steer += (input.steer - steer) * (1 - exp(-9 * dt))
        let shoulder: Float = isPlayer ? (0.35 * frontShoulder + 0.65 * rearShoulder) : (off ? 1 : 0)
        let held = input.drift, eligible = !input.brake && shoulder < 0.5 && speed >= driftMinSpeed
        if input.brake { cancelBoosts() }
        if boost <= 0 { boostTier = 0 }
        if isPlayer && maneuverStep(input, grounded: grounded, groundSpeed: groundSpeed, dt: dt) { return false }
        let charged = driftTier(driftCharge, driftSeconds)
        var hop = false
        var releaseTurbo = false
        var turn = steer
        if isPlayer {
            let available = !input.brake && stun <= 0 && crash <= 0 && rescue <= 0 && !isBoosting
            let action = referenceDrift.update(pressed: held, steer: input.steer, grounded: grounded,
                                               canHop: available, canSlide: eligible, chargeRate: t.charge)
            hop = action == .hop
            drifting = referenceDrift.sliding
            if drifting {
                let side = referenceDrift.direction
                turn = side * (0.75 + 0.25 * steer * side)
            }
            releaseTurbo = action == .miniTurbo
        } else {
            if driftHeld && !held && !input.brake && (eligible || off) && charged > 0 && boost <= 0 && turbo <= 0 {
                boost = driftTiers[charged - 1].duration; boostTier = charged
            }
            drifting = held && eligible && abs(input.steer) > 0.18 && boost <= 0 && turbo <= 0
        }
        driftHeld = held
        let targetSlip = drifting ? -turn * t.driftAngle : 0
        let gripping = grip > 0 && shoulder < 1
        slip += (targetSlip - slip) * (1 - exp(-(drifting ? 5 : gripping ? 13 : 8) * dt))
        if !drifting && abs(slip) < 0.001 { slip = 0 }
        if drifting && !isPlayer {
            driftSeconds += dt
            driftCharge = min(driftTiers[2].charge, driftCharge + dt * (abs(input.steer) >= 0.65 ? 300 : 120) * t.charge)
        } else if !held || input.brake || !(off && charged > 0) { driftCharge = 0; driftSeconds = 0 }
        let turboOn = turbo > 0, boosting = isBoosting || referenceDrive.boostPower > 0
        let maxSpeed = (t.top + (t.gravel - t.top) * shoulder) * (shrink > 0 ? 0.6 : starfruit > 0 ? 1.25 : 1)
        let accel: Float
        if isPlayer {
            // Ground contact can change motion independently of the throttle setting.
            let next = referenceDrive.step(gas: input.gas, brake: input.brake, grade: grade,
                                           groundSpeed: min(speed, groundSpeed), top: maxSpeed, accelerationScale: accelerationScale, turn: grounded ? turn : 0, drifting: drifting)
            accel = (next - speed) / dt
        } else {
            accel = input.brake ? -t.brake : input.gas ? t.accel * (1 - 0.58 * clampf(speed / maxSpeed, 0, 1)) : -2.8
        }
        let drag: Float = drifting ? 3.1 * abs(steer) : 0
        let hill: Float = isPlayer ? 0 : -grade * (input.brake ? 3 : 8.5)
        let regain: Float = (!boosting && speed > maxSpeed) ? 8 * (1 - shoulder) : 0
        let targetMax = maxSpeed + (boosting ? (8 - 4 * shoulder) : 0)
        let tierForce = boostTier > 0 ? driftTiers[boostTier - 1].force : 1
        let boostForce = (turboOn ? 10.5 : boost > 0 ? t.boostAccel * tierForce : 0) * (1 - 0.42 * shoulder)
        let before = speed
        if !isPlayer && off && speed > targetMax {
            let slow = 3 + (speed - targetMax) * 2.1
            speed = input.brake ? max(0, speed - (slow + t.brake) * dt) : max(targetMax, speed - slow * dt)
        } else {
            speed = clampf(speed + (accel - drag - regain + boostForce + hill) * dt, 0, max(targetMax, speed))
        }
        if inMud && grounded {
            // Rolling resistance rises with speed and stops applying on exit.
            speed *= exp(-0.85 * dt)
        }
        if releaseTurbo { referenceDrive.activate(.mini) }
        acceleration = (speed - before) / max(dt, 1e-4)
        boost = max(0, boost - dt); turbo = max(0, turbo - dt); grip = max(0, grip - dt)
        var yawGain = (1 + 0.26 * min(1, abs(slip) / 0.31)) * (gripping && !drifting ? 1 + 0.24 * (1 - shoulder) : 1)
        if isPlayer && grounded && !drifting {
            let yaw = referenceDrive.roadYaw(steer: steer, groundSpeed: groundSpeed, top: t.top, braking: input.brake)
            heading = wrap(heading + yaw * garage.spec.steeringScale * yawGain * (1 - 0.30 * frontShoulder), 2 * .pi)
            return hop
        }
        if isPlayer {
            let steeringGain: Float = input.brake ? 1.38 : abs(turn) >= 45.0 / 53.0 ? 1.40 : 1.25
            yawGain *= steeringGain * (1 - 0.30 * frontShoulder) * (grounded ? 1 : 0.5)
        }
        heading = wrap(heading + turn * t.turn * yawGain * (speed / (speed + 5)) / (1 + speed * 0.061) * dt, 2 * .pi)
        return hop
    }

    /// Track the rider's place on the course from its physics position: laps, gates, safe point.
    func observe(_ loc: Track.Location, track: Track) {
        let previous = wrap(s - track.start, track.length) / track.length
        distance = loc.distance
        s = loc.s
        let direction = cos(travel - loc.heading)
        if maneuver == .forward && loc.distance < track.halfWidth * 0.65 && direction > 0.3 { safeS = loc.s }
        grade = track.slope(loc.s) * direction
        if distance > track.halfWidth + 1.5 { valid = false }
        let progress = wrap(loc.s - track.start, track.length) / track.length
        let forward = maneuver == .forward && direction > 0, onRoad = distance <= track.halfWidth
        if forward && onRoad && nextGate <= 3 && progress >= Float(nextGate) / 4 && progress < Float(nextGate) / 4 + 0.08 { nextGate += 1 }
        if forward && nextGate == 4 && previous > 0.95 && progress < 0.05 && onRoad {
            laps += 1
            if valid { best = best.map { min($0, lapTime) } ?? lapTime }
            lapTime = 0; nextGate = 1; valid = true
        }
    }

    func resetDrive() {
        tumbleTicks = 0
        burnoutPhase = -2
        maneuver = .forward
        referenceDrive = ReferenceDrive()
        referenceDrift = ReferenceDrift()
        previousPhysicsPosition = nil
        speed = 0; steer = 0; slip = 0; drifting = false; driftHeld = false
        driftCharge = 0; driftSeconds = 0; boost = 0; boostTier = 0; turbo = 0
    }
}

/// The rival's driving: looks ahead to brake before corners, drifts through suitable bends and
/// accelerates out, through the same `drive` rules as the player.
func aiControls(_ ai: Rider, position: SIMD3<Float>, track: Track, others: [Rider]) -> Controls {
    var c = Controls()
    let s = ai.s
    var lane = ai.homeLane + track.halfWidth * 0.055 * sin(s * 0.037 + ai.homeLane)
    for other in others where other !== ai {
        let gap = wrap(other.s - s, track.length)
        if gap > 0.5 && gap < 7 && abs(other.lane - ai.lane) < 1.25 { lane = other.lane + (ai.homeLane < 0 ? -2.2 : 2.2) }
    }
    lane = clampf(lane, -track.halfWidth + 1.2, track.halfWidth - 1.2)
    ai.lane += clampf(lane - ai.lane, -0.1, 0.1)
    let target = track.point(s + 6 + ai.speed * 0.34, ai.lane).position
    let desired = atan2(target.x - position.x, -(target.z - position.z))
    c.steer = clampf(angleDelta(ai.travel, desired) * 2.6, -1, 1)

    let brakeRate = ai.tuning.brake * 0.4
    func cornerSpeed(_ k: Float) -> Float { sqrt(8.2 / max(0.008, abs(k))) }
    var limit = min(ai.tuning.top, cornerSpeed(track.curvature(s)))
    for look: Float in [8, 16, 28, 40, 54] {
        limit = min(limit, sqrt(pow(cornerSpeed(track.curvature(s + look)), 2) + 2 * brakeRate * 0.72 * look))
    }
    c.gas = ai.speed < limit
    c.brake = ai.speed > limit + 2.5
    let bend = track.curvature(s), next = track.curvature(s + 9)
    let turnSign: Float = bend >= 0 ? 1 : -1
    let wants = ai.speed >= driftMinSpeed && abs(bend) >= (ai.drifting ? 0.010 : 0.016) && next * turnSign > 0.006 && !c.brake
    c.drift = wants
    return c
}

/// Three-second grid countdown and timed throttle launch.
struct StartGrid {
    var countdown: Float = countdownSeconds
    var pressAt: Float? = nil
    var launch: String? = nil
    var notice: Float = 0

    private(set) var revs: Float = 0
    private var armed = false
    private var overRevved = false
    private var ticksLeft = 180
    var rocketWindowOpen: Bool { ticksLeft > 0 && ticksLeft <= 8 }

    /// Fit the eight-update GP launch window to the final beat of our countdown.
    mutating func tickReference(gas: Bool) -> Float? {
        if gas {
            if pressAt == nil {
                armed = rocketWindowOpen
                pressAt = countdown
            }
            for (band, increment) in ReferenceDrive.increments.enumerated() {
                let lower = Float(band * 32)
                if revs >= lower && revs < lower + 32 { revs += increment * (band < 6 ? 3 : 2.5) }
            }
            revs = min(320, revs)
            if rocketWindowOpen && revs >= 288 && !armed { overRevved = true }
        } else {
            pressAt = nil
            armed = false
            revs = max(0, revs - 5)
            if revs <= 224 { overRevved = false }
        }
        ticksLeft -= 1
        countdown = Float(ticksLeft) / 60
        guard ticksLeft == 0 else { return nil }
        notice = 1.05
        if armed { launch = "boost"; return 80.0 / 60 }
        if overRevved { launch = "stall"; return -1 }
        launch = "normal"
        return 0
    }

}
