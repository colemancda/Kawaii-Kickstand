import Foundation
import RealityKit
import Metal

@main struct DrivingReplay {
    struct Sample {
        let position: SIMD3<Float>
        let velocity: SIMD3<Float>
        let phase: Phase
        let driftStage: Int
        let sliding: Bool
        let boost: ReferenceDrive.Boost?
        let maneuver: Rider.Maneuver
        let tumbling: Bool
        let combo: Bool
        let item: RaceItem?
        let roulette: Int
        let phaseTicks: Int
        let defenses: Int
    }

    @MainActor static func main() async throws {
        if CommandLine.arguments.contains("--grand-prix") { try await GrandPrix.run(); return }
        verifyRecovery()
        verifyManeuvers()
        verifyGarageProfiles()
        try verifyCornering()
        try verifyMud()
        verifyDriveBands()
        verifyDriftSequence()
        verifyBoostsAndGrid()
        let coast = try await measureStop(braking: false)
        let brake = try await measureStop(braking: true)
        precondition(abs(coast.distance - 70.31) < 0.5 && abs(coast.ticks - 320) <= 1)
        precondition(abs(brake.distance - 32.29) < 0.5 && abs(brake.ticks - 111) <= 1)
        print("Flat straight, metres / solver ticks: coast", coast, "brake", brake)
        let reference = try await run(rate: 60)
        precondition(reference.contains { $0.phase == .racing && simd_length($0.velocity) > 10 })
        for (rate, controller) in [(30.0, false), (120.0, false), (60.0, true)] {
            let replay = try await run(rate: rate, controller: controller)
            for (index, pair) in zip(reference, replay).enumerated() {
                let (a, b) = pair
                precondition(a.driftStage == b.driftStage && a.sliding == b.sliding && a.boost == b.boost &&
                             a.item == b.item && a.roulette == b.roulette && a.phaseTicks == b.phaseTicks && a.defenses == b.defenses &&
                             a.maneuver == b.maneuver && a.tumbling == b.tumbling && a.combo == b.combo, "Rule state diverged at tick \(index+1), \(rate) Hz, controller \(controller), items \(String(describing:a.item))/\(String(describing:b.item))")
                precondition(a.phase == b.phase && simd_distance(a.position, b.position) < 0.001 &&
                             simd_distance(a.velocity, b.velocity) < 0.001, "Diverged at tick \(index + 1), \(rate) Hz")
            }
        }
        for key in GarageKey.all where key != GarageKey(rider: .girl, ride: "bike") {
            _ = try await run(rate: 60, key: key)
        }
        print("Verified all six rider and vehicle combinations.")
        print("Matched 840 solver steps at 30, 60, and 120 Hz.")
    }

    static func verifyMud() throws {
        let track = try loadTrack("meadow")
        let puddles = track.file.mudPuddles ?? []
        precondition(!puddles.isEmpty)
        for puddle in puddles {
            func wet(_ side: Float) -> Bool {
                let p = track.point(puddle.distance, side).position
                return track.isMud(at: track.locate(p.x, p.z))
            }
            precondition(wet(puddle.lateral) && !wet(-puddle.lateral))
        }

        func bike() -> Rider {
            let rider = Rider(id: "mud", isPlayer: true, garage: GarageKey(rider: .girl, ride: "bike"), paint: 0)
            for _ in 0..<480 {
                rider.drive(Controls(gas: true), dt: 1/60, off: false, groundSpeed: rider.speed)
            }
            return rider
        }
        let wet = bike(), dry = bike(), airborne = bike()
        for _ in 0..<24 {
            wet.drive(Controls(gas: true), dt: 1/60, off: false, groundSpeed: wet.speed, inMud: true)
            dry.drive(Controls(gas: true), dt: 1/60, off: false, groundSpeed: dry.speed)
            airborne.drive(Controls(gas: true), dt: 1/60, off: false, groundSpeed: airborne.speed, grounded: false, inMud: true)
        }
        precondition(wet.speed < dry.speed * 0.9 && airborne.speed == dry.speed)
        let exitSpeed = wet.speed
        for _ in 0..<60 {
            wet.drive(Controls(gas: true), dt: 1/60, off: false, groundSpeed: wet.speed)
        }
        precondition(wet.speed > exitSpeed)
        print("Mud replay, km/h: dry", dry.speed * 3.6, "mud", exitSpeed * 3.6, "one second after exit", wet.speed * 3.6)
    }

    static func verifyRecovery() {
        for duration in [1, 2, 8, 9] {
            var drive = ReferenceDrive()
            for phase in 0..<5 {
                for tick in 1...(phase == 4 ? 2 : duration) {
                    drive.samplePedal(phase.isMultiple(of: 2))
                    if phase < 4 || tick == 1 { precondition(drive.comboTicks == 0) }
                }
            }
            if (2...8).contains(duration) {
                precondition(drive.comboTicks == 120)
                _ = drive.step(gas: true, brake: false, grade: 0, groundSpeed: 0, top: 36)
                precondition(drive.throttleSpeed == 4)
                for _ in 0..<119 { drive.samplePedal(true) }
                precondition(drive.comboTicks == 1)
                drive.samplePedal(true)
            }
            precondition(drive.comboTicks == 0)
        }
        let key = GarageKey(rider: .girl, ride: "bike")
        for ball in [RaceItem.green, .red, .blue] {
            for combo in [true, false] {
                let rider = Rider(id: "hit", isPlayer: true, garage: key, paint: 0)
                rider.useTurbo()
                rider.hit(by: ball)
                precondition(!rider.isBoosting)
                let duration = ball == .green ? 104 : 20
                for tick in 1...duration {
                    let gas = combo && ((tick - 1) / 2).isMultiple(of: 2)
                    let grounded = tick == 1 || tick > duration - 3
                    let hop = rider.drive(Controls(gas: gas), dt: 1/60, off: false, groundSpeed: rider.speed, grounded: grounded)
                    precondition(hop == (tick == 1))
                    precondition(rider.tumbling == (tick < duration))
                }
                rider.drive(Controls(), dt: 1/60, off: false, groundSpeed: rider.speed)
                precondition((rider.speed > 0) == (combo && ball != .green))
                rider.resetDrive()
                precondition(!rider.throttleComboActive)
            }
        }
        let rider = Rider(id: "burnout", isPlayer: true, garage: key, paint: 0)
        rider.startBurnout(revs: 320)
        for tick in 1...140 {
            rider.drive(Controls(gas: true), dt: 1/60, off: false, groundSpeed: 0)
            precondition(rider.burningOut == (tick < 140) && rider.speed == 0)
        }
        rider.drive(Controls(gas: true), dt: 1/60, off: false, groundSpeed: 0)
        precondition(rider.speed > 0)
    }

    static func verifyManeuvers() {
        let rider = Rider(id: "low-speed", isPlayer: true, garage: GarageKey(rider: .girl, ride: "bike"), paint: 0)
        func step(_ c: Controls, speed: Float = 0, grounded: Bool = true) {
            rider.drive(c, dt: 1.0 / 60, off: false, groundSpeed: speed, grounded: grounded)
        }
        let pivot = Controls(steer: 1, gas: true, brake: true)
        let reverse = Controls(steer: 1, brake: true, pullBack: 1)
        step(pivot, speed: 12)
        precondition(rider.maneuver == .forward)
        step(reverse, speed: 8)
        precondition(rider.maneuver == .forward)
        step(reverse, grounded: false)
        precondition(rider.maneuver == .forward)
        for _ in 0..<60 { step(pivot) }
        precondition(rider.maneuver == .pivot && rider.speed == 0 && rider.heading > 1)
        let facing = rider.heading
        for _ in 0..<20 { step(reverse, speed: rider.speed) }
        precondition(rider.maneuver == .reverse && rider.signedSpeed < 0 && rider.heading < facing)
        step(Controls(brake: true, pullBack: 0.7), speed: rider.speed)
        precondition(rider.maneuver == .reverse)
        step(Controls(brake: true, pullBack: 0.5), speed: rider.speed)
        precondition(rider.maneuver == .forward && rider.speed == 0)
        step(Controls(brake: true))
        precondition(rider.maneuver == .forward)
        step(reverse)
        rider.resetDrive()
        precondition(rider.maneuver == .forward && rider.signedSpeed == 0)
    }

    static func verifyGarageProfiles() {
        var launchTicks: [String: Int] = [:]
        var radii: [String: Float] = [:]
        for spec in rides {
            let key = GarageKey(rider: .boy, ride: spec.id)
            let rider = Rider(id: "garage", isPlayer: true, garage: key, paint: 0)
            func step(_ controls: Controls) {
                rider.drive(controls, dt: 1.0 / 60, off: false, groundSpeed: rider.speed)
            }
            var tick = 0
            while rider.speed < 20 && tick < 480 {
                step(Controls(gas: true))
                tick += 1
            }
            precondition(tick < 480)
            launchTicks[spec.id] = tick
            var distance: Float = 0
            for _ in 0..<60 {
                step(Controls(steer: 1, gas: true))
                distance += rider.speed / 60
            }
            radii[spec.id] = distance / rider.heading
            for _ in 0..<480 { step(Controls(gas: true)) }
            let cruise = rider.speed
            precondition(abs(cruise - 36 * spec.top) < 0.02)
            var stoppingDistance: Float = 0
            for _ in 0..<300 where rider.speed > 0 {
                step(Controls(brake: true))
                stoppingDistance += rider.speed / 60
            }
            precondition(rider.speed == 0 && stoppingDistance > 0)
            print(spec.name, "0–72 km/h ticks", tick, "radius", radii[spec.id]!, "cruise km/h", cruise * 3.6, "stop metres", stoppingDistance)
        }
        for pair in [("scooter", "dirt"), ("dirt", "bike"), ("bike", "cruiser")] {
            precondition(launchTicks[pair.0]! < launchTicks[pair.1]!)
            precondition(radii[pair.0]! < radii[pair.1]!)
        }
    }

    static func verifyCornering() throws {
        let track = try loadTrack("meadow")
        let section: Float = 35
        let center = track.point(section)
        let right = SIMD2(cos(center.heading), sin(center.heading))
        for side: Float in [-1, 1] {
            func coverage(_ offset: Float) -> Float {
                track.shoulderCoverage(at: track.point(section, side * (track.halfWidth + offset)).position, right: right)
            }
            precondition(coverage(-0.35) == 0 && coverage(0.35) == 1)
            precondition((0.3...0.7).contains(coverage(0)))
        }
        func bike(at entry: Float) -> Rider {
            let rider = Rider(id: "turn-test", isPlayer: true, garage: GarageKey(rider: .girl, ride: "bike"), paint: 0)
            for _ in 0..<480 where rider.speed < entry {
                rider.drive(Controls(gas: true), dt: 1.0 / 60, off: false, groundSpeed: rider.speed)
            }
            return rider
        }
        let bends: [(Float, Float)] = [(10, 2.07), (20, 2.98), (30, 3.78)]
        for (entry, expectedLoss) in bends {
            let turning = bike(at: entry), straight = bike(at: entry)
            var distance: Float = 0
            for _ in 0..<60 {
                turning.drive(Controls(steer: 1, gas: true), dt: 1.0 / 60, off: false, groundSpeed: turning.speed)
                straight.drive(Controls(gas: true), dt: 1.0 / 60, off: false, groundSpeed: straight.speed)
                distance += turning.speed / 60
            }
            let radius = distance / turning.heading
            let loss = straight.speed - turning.speed
            precondition(abs(loss - expectedLoss) < 0.1)
            var recovery = 0
            while abs(turning.steer) > 0.05 && recovery < 60 {
                turning.drive(Controls(gas: true), dt: 1.0 / 60, off: false, groundSpeed: turning.speed)
                recovery += 1
            }
            precondition((18...22).contains(recovery))
            print("Entry", entry, "m/s; mean turn radius", radius, "m; speed loss", loss, "m/s; steering recovery", recovery, "ticks")
        }
        func edgeSpeed(front: Float, rear: Float) -> Float {
            let rider = bike(at: 30)
            for _ in 0..<180 {
                rider.drive(Controls(gas: true), dt: 1.0 / 60, off: rear >= 0.5, groundSpeed: rider.speed,
                            frontShoulder: front, rearShoulder: rear)
            }
            return rider.speed
        }
        let coverageSpeeds = [(Float(0), Float(0)), (1, 0), (0.5, 0.5), (0, 1), (1, 1)].map { edgeSpeed(front: $0.0, rear: $0.1) }
        precondition(zip(coverageSpeeds, coverageSpeeds.dropFirst()).allSatisfy { $0 > $1 })
        precondition(abs(coverageSpeeds.last! - 11) < 0.01)
    }

    static func verifyBoostsAndGrid() {
        func launch(_ gas: (Int) -> Bool) -> Float {
            var grid = StartGrid()
            for tick in 1...180 {
                if let result = grid.tickReference(gas: gas(tick)) {
                    precondition(tick == 180)
                    return result
                }
            }
            preconditionFailure("Countdown did not finish")
        }
        precondition(launch { $0 >= 172 } == 0)
        precondition(launch { $0 >= 173 } > 0 && launch { $0 == 180 } > 0)
        precondition(launch { $0 == 173 } == 0 && launch { _ in true } < 0)
        precondition(launch { $0 < 90 || $0 >= 176 } > 0)

        func trace(_ boost: ReferenceDrive.Boost) -> [Float] {
            var drive = ReferenceDrive()
            drive.activate(boost)
            var speed: Float = 0
            var speeds: [Float] = []
            for tick in 1...150 {
                speed = drive.step(gas: false, brake: false, grade: 0, groundSpeed: speed, top: 36)
                speeds.append(speed)
                if boost == .mini {
                    if tick == 1 { precondition(drive.boostPower == 116) }
                    if tick == 30 { precondition(drive.effect == .mini) }
                    if tick == 31 { precondition(drive.effect == nil && drive.boostPower > 570) }
                } else {
                    if tick == 1 { precondition(drive.throttleSpeed == 320 && drive.boostPower == 200) }
                    if tick == 80 { precondition(abs(drive.boostPower - 360) < 0.01) }
                    if tick == 150 { precondition(drive.effect == nil && drive.boostPower == 0) }
                }
            }
            drive.cancelBoost()
            precondition(drive.effect == nil && drive.boostPower == 0)
            return speeds
        }
        let turbo = trace(.turbo)
        precondition(turbo == trace(.rocket))
        let mini = trace(.mini)
        precondition(mini[31] > mini[0] && mini[149] < mini[31])
        precondition(turbo.max()! > 36)

        for boost in [ReferenceDrive.Boost.mini, .turbo, .rocket] {
            var plain = ReferenceDrive()
            var boosted = ReferenceDrive()
            var baseline: Float = 0
            if boost != .rocket {
                for _ in 0..<420 { baseline = plain.step(gas: true, brake: false, grade: 0, groundSpeed: baseline, top: 36) }
                boosted = plain
            }
            var speed = baseline, peak = speed, gained: Float = 0
            boosted.activate(boost)
            var recovered = 0
            for tick in 1...1200 {
                speed = boosted.step(gas: true, brake: false, grade: 0, groundSpeed: speed, top: 36)
                baseline = plain.step(gas: true, brake: false, grade: 0, groundSpeed: baseline, top: 36)
                gained += (speed - baseline) / 60
                peak = max(peak, speed)
                if boosted.effect == nil && abs(speed - baseline) < 0.01 {
                    recovered = tick
                    break
                }
            }
            precondition(recovered > 31 && peak > 36 && gained > 0)
            print(boost, "activated at tick 0, peak", peak, "m/s, gained", gained, "m, recovered at tick", recovered)
        }

        let rider = Rider(id: "boost-test", isPlayer: true, garage: GarageKey(rider: .girl, ride: "bike"), paint: 0)
        func step(brake: Bool = false) {
            rider.drive(Controls(gas: !brake, brake: brake), dt: 1.0 / 60, off: false, groundSpeed: rider.speed)
        }
        for _ in 0..<420 { step() }
        let cruising = rider.speed
        rider.useTurbo()
        var peak = cruising
        var extraDistance: Float = 0
        for _ in 0..<180 {
            step()
            peak = max(peak, rider.speed)
            extraDistance += (rider.speed - cruising) / 60
        }
        precondition(!rider.isBoosting && peak > cruising && extraDistance > 0)
        print("Reference turbo from cruise: peak", peak * 3.6, "km/h, extra distance", extraDistance, "m over 3 seconds")
        rider.rocketStart(duration: 80.0 / 60)
        step(brake: true)
        precondition(!rider.isBoosting)
        rider.boost = 0.24
        for _ in 0..<14 { step() }
        precondition(rider.isBoosting && rider.referenceEffect == nil)
        step()
        precondition(!rider.isBoosting)
    }

    static func verifyDriftSequence() {
        for side: Float in [-1, 1] {
            for (ticks, expected) in [(17, 0), (18, 1), (99, 1), (100, 0)] {
                var drift = ReferenceDrift()
                for grounded in [true, false, true] {
                    _ = drift.update(pressed: true, steer: side, grounded: grounded, canHop: true, canSlide: true)
                }
                for _ in 0..<ticks {
                    _ = drift.update(pressed: true, steer: -side, grounded: true, canHop: true, canSlide: true)
                }
                _ = drift.update(pressed: true, steer: side, grounded: true, canHop: true, canSlide: true)
                precondition(drift.stage == expected)
            }
            for charge in [false, true] {
                var drift = ReferenceDrift()
                func step(_ held: Bool, _ steer: Float, grounded: Bool = true) -> ReferenceDrift.Action {
                    drift.update(pressed: held, steer: steer, grounded: grounded, canHop: true, canSlide: true)
                }
                precondition(step(true, side) == .hop)
                precondition(step(true, side, grounded: false) == .none && !drift.sliding)
                precondition(step(true, side) == .none && drift.sliding)
                for _ in 0..<60 { precondition(step(true, side) == .none) }
                precondition(drift.stage == 0)
                for _ in 0..<18 { _ = step(true, -side) }
                _ = step(true, side)
                precondition(drift.stage == 1)
                if charge {
                    for _ in 0..<8 { _ = step(true, -side) }
                    _ = step(true, side)
                    precondition(drift.stage == 2)
                }
                precondition(step(false, side) == (charge ? .miniTurbo : .none))
                precondition(step(false, side) == .none)
                precondition(step(true, side, grounded: false) == .none)
                precondition(step(true, side) == .none && !drift.sliding)
            }
        }
    }

    static func verifyDriveBands() {
        var drive = ReferenceDrive()
        var speed: Float = 0
        var ticks = [Int]()
        let thresholds: [Float] = [160, 288, 320]
        for tick in 1...314 {
            speed = drive.step(gas: true, brake: false, grade: 0, groundSpeed: speed, top: 36)
            if ticks.count < thresholds.count && drive.throttleSpeed >= thresholds[ticks.count] { ticks.append(tick) }
        }
        precondition(ticks == [87, 234, 314])
        func onGrade(_ grade: Float) -> Float {
            var bike = ReferenceDrive()
            for _ in 0..<90 { _ = bike.step(gas: true, brake: false, grade: grade, groundSpeed: 0, top: 36) }
            return bike.throttleSpeed
        }
        precondition(onGrade(-0.1) > onGrade(0) && onGrade(0) > onGrade(0.1))
        drive.limitAfterImpact(to: 0, top: 36)
        precondition(drive.throttleSpeed == 0)
    }

    /// Use the normal rider drive rules and a dynamic body on a level, uninterrupted road.
    @MainActor static func measureStop(braking: Bool) async throws -> (distance: Float, ticks: Int) {
        let root = Entity()
        root.components.set(PhysicsSimulationComponent())
        let floor = Entity()
        let slab = ShapeResource.generateBox(size: [500, 1, 1600])
        let surface = PhysicsMaterialResource.generate(staticFriction: 0, dynamicFriction: 0, restitution: 0)
        floor.components.set(CollisionComponent(shapes: [slab]))
        floor.components.set(PhysicsBodyComponent(shapes: [slab], mass: 0, material: surface, mode: .static))
        floor.position.y = -0.5
        root.addChild(floor)
        let key = GarageKey(rider: .girl, ride: "bike")
        let rider = Rider(id: "reference", isPlayer: true, garage: key, paint: 0)
        let bike = RiderEntity(model: Entity(), spec: key.spec, paint: 0)
        bike.place(at: [0, 0.02, 0], heading: 0)
        root.addChild(bike.body)
        // Keep the revs and ground speeds fixed to isolate the pinned C road-yaw
        // routine (58cfcb0, func_80033AE0, Mario, full stick, 320 revs, pavement).
        // Fit a circle to three independently integrated body positions.
        let bends: [(speed: Float, radius: Float)] = [(10, 5.589699), (20, 17.043102), (30, 21.286486)]
        let turnBikes: [(Rider, RiderEntity)] = braking ? [] : bends.enumerated().map { index, bend in
            let driver = Rider(id: "bend", isPlayer: true, garage: key, paint: 0)
            for _ in 0..<420 { driver.drive(Controls(gas: true), dt: 1/60, off: false, groundSpeed: driver.speed) }
            driver.steer = 1
            let body = RiderEntity(model: Entity(), spec: key.spec, paint: 0)
            body.place(at: [Float(index + 1) * 60, 0.02, 0], heading: 0)
            body.velocity.z = -bend.speed
            root.addChild(body.body)
            return (driver, body)
        }
        var arcs = Array(repeating: [SIMD2<Float>](), count: turnBikes.count)
        let camera = PerspectiveCamera()
        root.addChild(camera)
        let renderer = try RealityRenderer()
        renderer.entities.append(root)
        renderer.activeCamera = camera
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 8, height: 8, mipmapped: false)
        desc.usage = [.renderTarget, .shaderRead, .shaderWrite]
        let texture = MTLCreateSystemDefaultDevice()!.makeTexture(descriptor: desc)!
        let output = try RealityRenderer.CameraOutput(.singleProjection(colorTexture: texture))
        var tick = 0
        var releaseZ: Float = 0
        var result: (Float, Int)?
        func stepBends(_ tick: Int) {
            for (index, pair) in turnBikes.enumerated() where tick <= 60 {
                let (driver, body) = pair
                let bend = bends[index]
                if tick.isMultiple(of: 30) {
                    arcs[index].append(SIMD2(body.body.position.x, body.body.position.z))
                    if tick == 60 {
                        let a = arcs[index][1] - arcs[index][0]
                        let b = arcs[index][2] - arcs[index][0]
                        let area = abs(a.x * b.y - a.y * b.x) / 2
                        let radius = simd_length(a) * simd_length(b) * simd_length(b - a) / (4 * area)
                        precondition(abs(radius / bend.radius - 1) <= 0.05)
                        print("Full-lock radius at", bend.speed, "m/s:", radius, "m; C reference", bend.radius)
                    }
                }
                driver.drive(Controls(steer: 1, gas: true), dt: 1/60, off: false,
                             groundSpeed: simd_length(SIMD2(body.velocity.x, body.velocity.z)))
                body.velocity.x = sin(driver.heading) * bend.speed
                body.velocity.z = -cos(driver.heading) * bend.speed
            }
        }
        let subscription = renderer.subscribe(to: PhysicsSimulationEvents.WillSimulate.self, on: root) { event in
            MainActor.assumeIsolated {
                stepBends(tick)
                let speed = abs(bike.velocity.z)
                if tick == 314 && !braking {
                    precondition(abs(-bike.body.position.z / 95.365515 - 1) <= 0.05)
                    print("Distance at the throttle cap:", -bike.body.position.z, "m")
                }
                if tick == 420 {
                    precondition(abs(speed - rider.tuning.top) < 0.1, "Failed to reach reference road speed")
                    releaseZ = bike.body.position.z
                }
                if tick > 420 && speed < 0.01 {
                    result = (releaseZ - bike.body.position.z, tick - 420)
                    return
                }
                let gas = tick < 420
                rider.drive(Controls(gas: gas, brake: !gas && braking), dt: Float(event.deltaTime),
                            off: false, groundSpeed: speed)
                bike.velocity.z = -rider.speed
                tick += 1
            }
        }
        defer { subscription.cancel() }
        for _ in 0..<850 {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                do { try renderer.updateAndRender(deltaTime: 1.0 / 60, cameraOutput: output) { _ in continuation.resume() } }
                catch { continuation.resume(throwing: error) }
            }
            if let result { return result }
        }
        preconditionFailure("Failed to stop on the straight")
    }

    @MainActor static func run(rate: Double, controller: Bool = false, key: GarageKey = GarageKey(rider: .girl, ride: "bike")) async throws -> [Sample] {
        let device = MTLCreateSystemDefaultDevice()!
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 32, height: 32, mipmapped: false)
        desc.usage = [.renderTarget, .shaderRead, .shaderWrite]
        let output = try RealityRenderer.CameraOutput(.singleProjection(colorTexture: device.makeTexture(descriptor: desc)!))
        let renderer = try RealityRenderer()
        let game = GameModel()
        game.courseID = "meadow"
        game.selectRider(key.rider)
        game.rideID = key.ride
        let field = GarageKey.all.flatMap { ride in (ride.spec.paintable ? [0,1,2,3] : [0]).map { (ride,$0) } }
        game.start(lineup:Array(field.filter { $0.0 != key || $0.1 != 0 }.prefix(7)))
        while game.phase == .loading { try await Task.sleep(nanoseconds: 10_000_000) }
        guard let world = game.world else { fatalError(game.loadError ?? "Load failed") }
        renderer.entities.append(world.root)
        renderer.activeCamera = world.camera
        var tick = 0
        var samples: [Sample] = []
        var sawReleaseBoost = false
        var pivotOrigin = SIMD3<Float>.zero
        var pivotForward = SIMD3<Float>.zero
        let subscription = renderer.subscribe(to: PhysicsSimulationEvents.WillSimulate.self, on: world.root) { event in
            MainActor.assumeIsolated {
                guard tick < 840 else { return }
                precondition(abs(event.deltaTime - 1/60.0) < 0.000001)
                tick += 1
                game.touchGas = tick >= 181 && tick < 490
                let holding = (280..<344).contains(tick)
                let counter = (300..<319).contains(tick) || (323..<333).contains(tick)
                game.touchSteer = holding ? (counter ? 0.55 : -0.45) : 0
                game.touchDrift = holding
                game.touchBrake = tick >= 490
                if tick >= 610 {
                    game.touchGas = tick < 650 || tick >= 695
                    game.touchBrake = tick < 695
                    game.touchSteer = tick < 650 ? 1 : 0
                    game.touchPullBack = (650..<690).contains(tick) ? 1 : 0
                }
                let driver = game.riders[0]
                if tick == 181 {
                    game.itemWorld?.random = { _ in 0 }
                    game.itemWorld?.pickup(driver,rank:1,forced:.bunny)
                }
                let itemDown = tick == 231 || tick == 310
                if !controller && (itemDown || tick == 232 || tick == 311) { game.itemInput(itemDown,aim:0) }
                if tick == 721 { driver.hit(by: .red) }
                if (721...730).contains(tick) { game.touchGas = ((tick - 721) / 2).isMultiple(of: 2) }
                if controller {
                    game.applyControllerSample(ControllerSample(steer: game.touchSteer, gas: game.touchGas,
                        brake: game.touchBrake, pullBack: game.touchPullBack, drift: game.touchDrift, item:itemDown))
                    game.touchGas = false
                    game.touchDrift = false
                    game.touchBrake = false
                    game.touchSteer = 0
                    game.touchPullBack = 0
                }
                game.stepPhysics(Float(event.deltaTime))
                let rider = world.riders[0]
                let forward = rider.facing.orientation.act(SIMD3<Float>(0, 0, -1))
                if tick == 610 { pivotOrigin = rider.body.position; pivotForward = forward }
                if tick == 649 {
                    precondition(simd_distance(rider.body.position, pivotOrigin) < 0.15)
                    precondition(simd_dot(forward, pivotForward) < 0.8)
                }
                if tick == 688 { precondition(simd_dot(rider.velocity, forward) < -3) }
                if tick == 691 { precondition(abs(simd_dot(rider.velocity, forward)) < 0.05) }
                if tick == 719 { precondition(simd_dot(rider.velocity, forward) > 0.1) }
                if tick == 280 { precondition(rider.velocity.y > 3, "Grounded press must launch the bike") }
                if (345..<374).contains(tick) && game.hud.status == "MINI-TURBO" { sawReleaseBoost = true }
                if tick == 721 { precondition(driver.tumbling && rider.velocity.y > 5) }
                if tick == 730 { precondition(driver.tumbling && driver.throttleComboActive) }
                if tick == 839 { precondition(!driver.tumbling && driver.speed > 1) }
                samples.append(Sample(position: rider.body.position, velocity: rider.velocity, phase: game.phase,
                    driftStage: driver.referenceDrift.stage, sliding: driver.drifting, boost: driver.referenceEffect,
                    maneuver: driver.maneuver, tumbling: driver.tumbling, combo: driver.throttleComboActive,
                    item:driver.item,roulette:driver.roulette,phaseTicks:driver.phaseTicks,defenses:game.itemWorld?.carried(0).count ?? 0))
            }
        }
        defer { subscription.cancel() }
        for _ in 0..<Int(rate * 15) {
            if tick == 840 { break }
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                do {
                    try renderer.updateAndRender(deltaTime: 1/rate, cameraOutput: output) { _ in continuation.resume() }
                } catch { continuation.resume(throwing: error) }
            }
            game.updatePresentation(Float(1/rate))
        }
        precondition(tick == 840, "Physics clock stopped before replay completed")
        precondition(sawReleaseBoost, "Missing boost after landing and charging")
        game.quitToMenu()
        return samples
    }
}