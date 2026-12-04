import Foundation
import Observation
import RealityKit
import GameController
import simd

enum Phase { case menu, loading, countdown, racing, paused, finished }

/// Values the SwiftUI HUD shows, refreshed a few times a second.
struct HUDState {
    var speedKmh = 0
    var lapTime: Float = 0
    var place = 1
    var lap = 1
    var countdown: String? = nil
    var launchHint = ""
    var status = ""
    var statusRGB: SIMD3<Double>? = nil
    var dots: [SIMD2<Float>] = []
    var item: RaceItem?
    var rolling = false, deployed = 0
    var activeItem: RaceItem?
    var flaskFraction: Float = 0
    var fieldCount = RaceGrid.slots.count
}

@MainActor
@Observable
final class GameModel {
    // Garage and course choices.
    var courseID = "meadow"
    var riderChoice: RiderChoice = .girl
    var rideID = "bike"
    var paint = 0
    var autoAccelerate = false

    var phase: Phase = .menu
    var hud = HUDState()
    var resultTitle = ""
    var resultDetail = ""
    var loadError: String? = nil
    var outline: [SIMD2<Float>] = []
    var world: RaceWorld? = nil
    private(set) var usingController = false

    // Touch controls write here; a hardware keyboard is read each frame.
    @ObservationIgnored var touchSteer: Float = 0
    @ObservationIgnored var touchGas = false
    @ObservationIgnored var touchPullBack: Float = 0
    @ObservationIgnored var touchBrake = false
    @ObservationIgnored var touchDrift = false {
        didSet { if touchDrift && !oldValue && !usingController && phase == .racing { pendingHop = true } }
    }
    @ObservationIgnored private var pendingHop = false

    @ObservationIgnored private(set) var riders: [Rider] = []
    @ObservationIgnored private var grid = StartGrid()
    @ObservationIgnored private var hudClock: Float = 0
    @ObservationIgnored var raceSubscriptions: [EventSubscription] = []
    @ObservationIgnored private var raceGeneration = 0
    @ObservationIgnored private(set) var itemWorld: RaceItems?
    @ObservationIgnored private var itemKey = false
    @ObservationIgnored var touchItemAim: Float = 0
    @ObservationIgnored private var controllerState = ControllerInputState()
    @ObservationIgnored private weak var activeController: GCController?

    /// Poll outside the render loop so Menu can resume a paused game and A can start a race.
    func pollController() {
        let connected = GCController.controllers().filter { $0.extendedGamepad != nil }
        if let activeController, !connected.contains(where: { $0 === activeController }) {
            if controllerState.sample.item { itemInput(false, aim:0) }
            self.activeController = nil
            _ = controllerState.update(connected: false)
            usingController = false
        }
        func sample(_ pad: GCExtendedGamepad) -> ControllerSample {
            let axis = pad.leftThumbstick.xAxis.value
            let steer: Float = abs(axis) <= 0.15 ? 0 : copysign((abs(axis) - 0.15) / 0.85, axis)
            return ControllerSample(steer: steer,
                                    gas: pad.rightTrigger.value > 0.15,
                                    brake: pad.leftTrigger.value > 0.15,
                                    pullBack: max(0, -pad.leftThumbstick.yAxis.value),
                                    drift: pad.buttonA.isPressed,
                                    item: pad.buttonX.isPressed,
                                    aim: pad.leftThumbstick.yAxis.value,
                                    menu: pad.buttonMenu.isPressed)
        }
        if activeController == nil {
            activeController = connected.first { $0.extendedGamepad.map { sample($0).isActive } ?? false }
        }
        guard let pad = activeController?.extendedGamepad else {
            _ = controllerState.update(connected: false)
            usingController = false
            return
        }
        applyControllerSample(sample(pad))
    }

    func applyControllerSample(_ sample: ControllerSample) {
        if sample.drift && !controllerState.sample.drift && phase == .racing { pendingHop = true }
        let events = controllerState.update(connected: true, sample: sample)
        if controllerState.usingController && !usingController {
            touchSteer = 0; touchGas = false; touchBrake = false; touchDrift = false; touchPullBack = 0
        }
        usingController = controllerState.usingController
        if events.menu && (phase == .countdown || phase == .racing || phase == .paused) {
            togglePause()
        } else if events.confirm && (phase == .menu || phase == .finished) {
            start()
        } else if events.confirm && phase == .paused {
            togglePause()
        }
        if events.item { itemInput(true, aim: sample.aim) }
        if events.releaseItem { itemInput(false, aim: sample.aim) }
    }

    @ObservationIgnored private var itemActions: [(down: Bool, aim: Float)] = []
    func itemInput(_ down: Bool, aim: Float) {
        if phase == .racing { itemActions.append((down,aim)) }
    }

    #if DEBUG
    var showcaseItem: RaceItem = .cone
    var showcaseRank = 1
    func showcase(collision: Bool) {
        guard let world, let itemWorld, phase == .racing else { return }
        let player = riders[0]
        for (i,r) in riders.enumerated() {
            let rank = i == 0 ? showcaseRank : i >= showcaseRank ? i+1 : i
            let s = world.track.start + Float(9-rank)*9 + 40
            let point = world.track.point(s)
            r.resetDrive(); r.laps = 0; r.s = s; r.heading = point.heading; r.nextGate = 1
            r.stun = 0; r.rescue = 0; r.spin = 0; r.shrink = 0; r.starfruit = 0; r.phaseTicks = 0; r.flask = 0
            world.riders[i].place(at:point.position+[0,0.02,0],heading:point.heading)
            world.riders[i].velocity = .zero
        }
        itemWorld.clearActors()
        player.roulette = 0; player.item = nil
        let kind = showcaseItem.base
        if collision && [.cone,.crate,.green,.red,.blue].contains(kind) {
            _ = itemWorld.spawn(kind,owner:1,motion:.planted,position:world.riders[0].body.position+[0,0.47,0],world:world)
        } else {
            itemWorld.pickup(player,rank:showcaseRank,forced:showcaseItem)
            if collision {
                player.roulette = 0
                itemWorld.input(0,down:true,aim:0,field:riders,world:world)
                _ = itemWorld.spawn(.green,owner:1,motion:.planted,position:world.riders[0].body.position+[0,0.47,0],world:world)
            }
        }
    }
    #endif

    var playerKey: GarageKey { GarageKey(rider: riderChoice, ride: rideID) }
    var rideOptions: [RideSpec] { rides.filter { riderChoice == .boy || $0.girlModel != nil } }

    func selectRider(_ r: RiderChoice) {
        riderChoice = r
        if r == .girl && rides.first(where: { $0.id == rideID })?.girlModel == nil { rideID = "bike" }
    }

    @ObservationIgnored private lazy var audio = RaceAudio()

    func start(lineup: [(GarageKey, Int)]? = nil) {
        pendingHop = false
        audio.stop()
        raceGeneration += 1
        let generation = raceGeneration
        phase = .loading
        loadError = nil
        raceSubscriptions.forEach { $0.cancel() }
        raceSubscriptions.removeAll()
        itemActions.removeAll()
        world = nil
        let player = Rider(id: "player", isPlayer: true, garage: playerKey, paint: playerKey.spec.paintable ? paint : 0)
        let rivals = (lineup ?? rivalGarage(excluding: playerKey, paint: player.paint)).enumerated().map { i, pick in Rider(id: "rival-\(i + 1)", isPlayer: false, garage: pick.0, paint: pick.1) }
        let field = [player] + rivals
        Task { @MainActor in
            do {
                let world = try await RaceWorld.build(courseID: courseID, garages: field.map { ($0.garage, $0.paint) })
                guard generation == raceGeneration else { return }
                let items = try await RaceItems(world: world, audio: audio)
                guard generation == raceGeneration else { return }
                setUp(field, world: world, items: items)
            } catch {
                guard generation == raceGeneration else { return }
                loadError = "Could not load the race: \(error.localizedDescription)"
                phase = .menu
            }
        }
    }

    private func setUp(_ field: [Rider], world: RaceWorld, items: RaceItems) {
        let track = world.track
        let gridSlots = RaceGrid.slots
        for (i, r) in field.enumerated() {
            r.lane = gridSlots[i].lane; r.homeLane = gridSlots[i].lane
            let p = track.point(track.start - gridSlots[i].behind, gridSlots[i].lane)
            r.heading = p.heading; r.s = wrap(track.start - gridSlots[i].behind, track.length); r.safeS = r.s
        }
        riders = field
        itemWorld = items
        itemKey = false
        grid = StartGrid()
        outline = track.outline()
        self.world = world
        phase = .countdown
    }

    func quitToMenu() {
        audio.stop()
        raceGeneration += 1
        raceSubscriptions.forEach { $0.cancel() }
        raceSubscriptions.removeAll()
        itemActions.removeAll()
        world = nil
        itemWorld = nil
        phase = .menu
    }

    func togglePause() {
        pendingHop = false
        guard let world else { return }
        if phase == .racing || phase == .countdown {
            audio.stop()
            itemActions.removeAll()
            phase = .paused
            for r in world.riders { setMode(r.body, .kinematic); r.velocity = .zero }
        } else if phase == .paused {
            for r in world.riders { setMode(r.body, .dynamic) }
            phase = grid.countdown > 0 ? .countdown : .racing
        }
    }

    private func setMode(_ e: Entity, _ mode: PhysicsBodyMode) {
        guard var p = e.components[PhysicsBodyComponent.self] else { return }
        p.mode = mode; e.components.set(p)
    }

    private func readControls() -> Controls {
        let pad = controllerState.sample
        var c = usingController
            ? Controls(steer: pad.steer, gas: pad.gas, brake: pad.brake, drift: pad.drift, pullBack: pad.pullBack)
            : Controls(steer: touchSteer, gas: touchGas, brake: touchBrake, drift: touchDrift, pullBack: touchPullBack)
        if let kb = GCKeyboard.coalesced?.keyboardInput {
            func down(_ k: GCKeyCode) -> Bool { kb.button(forKeyCode: k)?.isPressed ?? false }
            if down(.leftArrow) || down(.keyA) { c.steer -= 1 }
            if down(.rightArrow) || down(.keyD) { c.steer += 1 }
            c.gas = c.gas || down(.upArrow) || down(.keyW)
            c.brake = c.brake || down(.downArrow) || down(.keyS)
            if down(.keyR) { c.pullBack = 1; c.brake = true }
            c.drift = c.drift || down(.spacebar)
        }
        c.steer = clampf(c.steer, -1, 1)
        return c
    }

    /// Apply drive rules once for the upcoming RealityKit solver step.
    func stepPhysics(_ dt: Float) {
        guard let world, phase == .countdown || phase == .racing || phase == .finished else { return }
        let track = world.track
        var input = readControls()
        input.drift = input.drift || pendingHop
        pendingHop = false

        if phase == .countdown {
            let launch = grid.tickReference(gas: input.gas)
            if let launch {
                if launch > 0 { riders[0].rocketStart(duration: launch) }
                if launch < 0 { riders[0].startBurnout(revs: grid.revs) }
                phase = .racing
            }
            for (r, e) in zip(riders, world.riders) {
                var v = e.velocity; v.x = 0; v.z = 0; e.velocity = v
                e.facing.orientation = simd_quatf(angle: -r.heading, axis: [0, 1, 0])
            }
            return
        }
        grid.notice = max(0, grid.notice - dt)
        if phase == .racing {
            if let kb = GCKeyboard.coalesced?.keyboardInput {
                let e = kb.button(forKeyCode: .keyE)?.isPressed ?? false
                if e != itemKey {
                    let up = kb.button(forKeyCode: .upArrow)?.isPressed == true
                    let down = kb.button(forKeyCode: .downArrow)?.isPressed == true
                    itemInput(e, aim: up ? 1 : down ? -1 : 0)
                    itemKey = e
                }
            }
            for action in itemActions {
                itemWorld?.input(0,down:action.down,aim:action.aim,field:riders,world:world)
            }
            itemActions.removeAll(keepingCapacity: true)
            itemWorld?.tick(dt, field: riders, world: world)
        }

        world.mudSplash?.update(dt)
        for (i, (r, e)) in zip(riders, world.riders).enumerated() {
            let pos = e.body.position(relativeTo: nil)
            if phase == .racing && r.finishTime == nil { r.elapsed += dt; r.lapTime += dt }
            r.rescue = max(0, r.rescue - dt)
            r.stun = max(0,r.stun-dt); r.crash = max(0,r.crash-dt)

            // Rainbow Road: off the deck, physics lets the rider fall until it is set back on track.
            if r.falling > 0 {
                r.falling -= dt
                if r.falling <= 0 { respawn(r, e, track: track) }
                continue
            }
            let loc = track.locate(pos.x, pos.z)
            r.observe(loc, track: track)
            if track.falls && loc.distance > track.halfWidth + RiderEntity.radius {
                r.falling = track.fallDelay; r.resetDrive()
                var v = e.velocity; v.x *= 0.53; v.z *= 0.53; e.velocity = v
                continue
            }
            if !track.falls && (loc.distance > track.halfWidth + 19 || pos.y < loc.y - 25) { respawn(r, e, track: track); continue }

            let off = loc.distance > track.halfWidth
            var c = r.isPlayer ? input : aiControls(r, position: pos, track: track, others: riders)
            if r.isPlayer && autoAccelerate && !c.brake { c.gas = true }
            if r.finishTime != nil || phase == .finished { c = Controls(steer: 0, gas: false, brake: !r.isPlayer || r.finishTime != nil, drift: false) }
            if r.stun > 0 { c.gas = false; c.drift = false; c.steer *= 0.52 }

            // A rail or wall the physics body ran into slows the rider to its real speed.
            let actual = simd_length(SIMD2(e.velocity.x, e.velocity.z))
            if r.speed > 6 && actual < r.speed * 0.6 && r.rescue <= 0 {
                if r.isPlayer && phase == .racing { audio.play(.bump) }
                r.slowAfterImpact(to: actual)
            }

            if phase == .racing, r.finishTime == nil, !c.brake, !r.tumbling, r.stun <= 0,
               !r.isBoosting, let previous = r.previousPhysicsPosition,
               track.file.rampLips?.contains(where: { $0.crossed(from: previous, to: pos) }) == true {
                r.boost = 0.24
                r.boostTier = 0
                if r.isPlayer { audio.play(.driftBoost) }
            }
            r.previousPhysicsPosition = pos

            let wasBoosting = r.isBoosting
            var grounded = false
            var frontShoulder: Float = 0, rearShoulder: Float = 0
            let inMud = track.isMud(at: loc)
            if r.isPlayer || inMud {
                let origin = pos + SIMD3<Float>(0, RiderEntity.radius, 0)
                let hit = world.root.scene?.raycast(origin: origin, direction: [0, -1, 0],
                    length: RiderEntity.radius + 0.05, query: .nearest, mask: Groups.course, relativeTo: world.root).first
                grounded = (hit?.normal.y ?? 0) > 0.6
                if grounded && !track.falls && abs(loc.distance - track.halfWidth) < max(simd_length(e.frontAxle), simd_length(e.rearAxle)) + 0.2 {
                    let right = SIMD2(cos(r.heading), sin(r.heading))
                    frontShoulder = track.shoulderCoverage(at: e.facing.convert(position: e.frontAxle, to: world.root), right: right)
                    rearShoulder = track.shoulderCoverage(at: e.facing.convert(position: e.rearAxle, to: world.root), right: right)
                } else if grounded && !track.falls && off {
                    frontShoulder = 1
                    rearShoulder = 1
                }
            }
            e.mudSprayCooldown = max(0, e.mudSprayCooldown - dt)
            if grounded && inMud && actual > 2 && e.mudSprayCooldown == 0, let spray = world.mudSplash {
                let axle = e.facing.convert(position: e.rearAxle, to: world.root)
                let contact = track.locate(axle.x, axle.z)
                if track.isMud(at: contact) {
                    spray.spray(at: [axle.x, contact.y + 0.055, axle.z], velocity: e.velocity)
                    e.mudSprayCooldown = 0.05
                }
            }
            let hop = r.drive(c, dt: dt, off: off, groundSpeed: actual * sqrt(1 + r.grade * r.grade), grounded: grounded,
                              frontShoulder: frontShoulder, rearShoulder: rearShoulder, inMud: inMud, manualGas: input.gas)
            if r.isPlayer && phase == .racing && !wasBoosting && r.isBoosting { audio.play(.driftBoost) }
            var v = e.velocity
            let horizontal = r.signedSpeed / sqrt(1 + r.grade * r.grade)
            if hop {
                // A consistent 23 cm hop on courses with different gravity.
                let gravity = track.file.gravity ?? 9.81
                v.y += r.tumbling ? r.hitLaunchSpeed : sqrt(2 * gravity * 0.23)
            }
            v.x = sin(r.travel) * horizontal
            v.z = -cos(r.travel) * horizontal
            e.velocity = v
            e.facing.orientation = simd_quatf(angle: -r.heading, axis: [0, 1, 0])
            r.wheelTravel += r.signedSpeed * dt

            if r.laps >= lapsToWin && r.finishTime == nil {
                r.finishTime = r.elapsed
                if phase == .racing { finish(winner: i) }
            }
        }
    }

    private func respawn(_ r: Rider, _ e: RiderEntity, track: Track) {
        let s = wrap(r.safeS - 4, track.length)
        let p = track.point(s)
        r.resetDrive(); r.heading = p.heading; r.s = s; r.falling = 0; r.rescue = 1
        e.place(at: p.position + [0, 0.3, 0], heading: p.heading)
    }

    private func finish(winner: Int) {
        phase = .finished
        audio.play(.finish)
        let place = standings().firstIndex { $0 === riders[0] }.map { $0 + 1 } ?? riders.count
        if winner == 0 {
            resultTitle = "You win!"
            resultDetail = "Three laps in \(formatTime(riders[0].elapsed))."
        } else {
            resultTitle = "Rival wins."
            resultDetail = "Position \(place) of \(riders.count) when the winner finished."
        }
    }

    private func standings() -> [Rider] {
        guard let track = world?.track else { return riders }
        return riders.sorted { a, b in
            if let fa = a.finishTime, let fb = b.finishTime { return fa < fb }
            if a.finishTime != nil { return true }
            if b.finishTime != nil { return false }
            return a.progress(track) > b.progress(track)
        }
    }

    func updatePresentation(_ dt: Float) {
        guard let world, phase == .countdown || phase == .racing || phase == .finished else { return }
        world.updateScenery(dt)
        let track = world.track
        for (r, e) in zip(riders, world.riders) {
            let lean = (-r.steer * r.tuning.lean + r.slip * 0.28) * min(r.speed / 12, 1)
            let pitchAhead = track.slope(r.s) * cos(r.travel - track.point(r.s).heading)
            let weight = clampf(r.acceleration * 0.008, -0.07, 0.06)
            e.bank.orientation = simd_quatf(angle: -r.slip * 0.6, axis: [0, 1, 0])
                * simd_quatf(angle: atan(pitchAhead) + weight, axis: [1, 0, 0])
                * simd_quatf(angle: lean, axis: [0, 0, 1])
            if r.falling > 0 {
                let t = 1 - r.falling / track.fallDelay
                e.bank.orientation *= simd_quatf(angle: 5*t, axis: [0.8,0.2,0.56])
            } else if r.spin > 0 {
                e.bank.orientation *= simd_quatf(angle: Float(r.spin) * .pi / 15, axis: [0,1,0])
            } else if r.burningOut {
                e.bank.orientation *= simd_quatf(angle: r.burnoutAngle, axis: [0,1,0])
            } else if r.tumbling {
                e.bank.orientation *= simd_quatf(angle: r.tumbleAngle, axis: [1,0,0])
            } else if r.crash > 0 {
                let t = 1 - r.crash / 0.65
                e.bank.orientation *= simd_quatf(angle: 2 * .pi * t, axis: [0,1,0])
                e.bank.position.y = 0.32 * sin(.pi * t)
            } else { e.bank.position.y = 0 }
            e.spinWheels(travel: r.wheelTravel)
        }

        let playerRider = riders[0]
        var tireContact: SIMD3<Float>?
        if phase == .racing && playerRider.drifting && playerRider.falling <= 0 &&
            playerRider.rescue <= 0 && playerRider.stun <= 0 {
            let ride = world.riders[0]
            let rear = ride.wheels.first { $0.entity.name == "RearWheel" }?.entity
            let axle = rear?.position(relativeTo: world.root) ??
                ride.facing.convert(position: [0, 0, 0.65], to: world.root)
            let surface = track.locate(axle.x, axle.z)
            if surface.distance <= track.halfWidth {
                tireContact = [axle.x, surface.y + 0.09, axle.z]
            }
        }
        world.driftTrail.update(dt: dt, contact: tireContact)

        // Chase camera behind the player; wider and higher on the grid.
        let player = riders[0], body = world.riders[0].body.position(relativeTo: nil)
        let heading = player.heading + player.slip * 0.8
        let f = min(1, player.speed / 36)
        let fwd = SIMD3<Float>(sin(heading), 0, -cos(heading))
        let onGrid = phase == .countdown
        let follow: Float = onGrid ? 10.8 : 4.55 + f * 1.25 + (player.isBoosting ? 0.85 : 0)
        var eye = body - fwd * follow + [0, onGrid ? 4.6 : 2.35 + f * 0.25, 0]
        eye.y = max(eye.y, track.locate(eye.x, eye.z).y + 1.55)
        let lookOffset = fwd * (onGrid ? 0.6 : 4.8 + 3 * f) + [0, 1.05, 0]
        let camera = world.camera
        let anchor = world.riders[0].body
        if player.falling > 0 {
            if camera.parent !== world.root {
                camera.setParent(world.root, preservingWorldTransform: true)
            }
            camera.look(at: body + lookOffset, from: camera.position, relativeTo: world.root)
        } else {
            let offset = eye - body
            // Share the physics translation with the bike, easing only the boom.
            let oldOffset = camera.position
            let snap = camera.parent !== anchor || oldOffset == .zero
            if camera.parent !== anchor { camera.setParent(anchor) }
            let eased = snap ? offset : simd_mix(oldOffset, offset, SIMD3(repeating: 1 - exp(-13 * dt)))
            camera.look(at: lookOffset, from: eased, relativeTo: anchor)
        }
        world.sky.position = camera.position(relativeTo: world.root)

        hudClock -= dt
        guard hudClock <= 0 else { return }
        hudClock = 0.08
        var h = HUDState()
        h.speedKmh = Int((player.speed * 3.6).rounded())
        h.lapTime = player.lapTime
        h.place = (standings().firstIndex { $0 === player } ?? 0) + 1
        h.lap = min(lapsToWin, player.laps + 1)
        if phase == .countdown {
            h.countdown = "\(Int(ceil(grid.countdown - 1e-6)))"
            h.launchHint = grid.rocketWindowOpen ? "PRESS GAS NOW" : "TIME GAS JUST BEFORE GO"
        } else if grid.notice > 0 {
            h.countdown = "GO!"
            h.launchHint = grid.launch == "boost" ? "ROCKET START" : grid.launch == "stall" ? "BURNOUT · TOO EARLY" : "NORMAL START"
        }
        let tier = player.referenceDrift.stage >= 2 ? 1 : 0
        let off = player.distance > track.halfWidth
        if player.falling > 0 { h.status = "OFF THE EDGE · RETURNING" }
        else if player.rescue > 0 { h.status = "BACK ON TRACK" }
        else if player.maneuver == .reverse { h.status = "REVERSE" }
        else if player.maneuver == .pivot { h.status = "PIVOT" }
        else if let effect = player.referenceEffect {
            switch effect {
            case .mini: h.status = "MINI-TURBO"; h.statusRGB = driftTiers[0].rgb
            case .rocket: h.status = "ROCKET START"
            case .turbo: h.status = "TURBO"
            }
        }
        else if player.boost > 0 { h.status = off ? "RUNOFF · DRIFT BOOST" : (player.boostTier > 0 ? driftTiers[player.boostTier - 1].name : "BOOST"); h.statusRGB = player.boostTier > 0 ? driftTiers[player.boostTier - 1].rgb : nil }
        else if tier > 0 && player.drifting { h.status = "\(driftTiers[tier - 1].name) READY · RELEASE DRIFT"; h.statusRGB = driftTiers[tier - 1].rgb }
        else if player.drifting { h.status = "COUNTERSTEER · \(player.referenceDrift.stage)/2" }
        else if player.tumbling { h.status = "HIT" }
        else if player.throttleComboActive { h.status = "THROTTLE COMBO" }
        else if off { h.status = "RUNOFF · GRIP REDUCED" }
        else if !player.valid { h.status = "LAP INVALID · REJOIN TRACK" }
        if let itemWorld, itemWorld.noteTime > 0, h.status.isEmpty { h.status = itemWorld.note }
        let held = itemWorld?.carried(0) ?? []
        h.deployed = held.count
        h.activeItem = held.first?.kind
        h.rolling = player.roulette > 0
        h.item = h.rolling ? RaceItem.allCases[(player.roulette / 3) % RaceItem.allCases.count] : player.item
        h.flaskFraction = Float(player.flask)/600
        h.fieldCount = riders.count
        h.dots = world.riders.map { let p = $0.body.position(relativeTo: nil); return SIMD2(p.x, p.z) }
        hud = h
    }
}

func formatTime(_ t: Float) -> String {
    let total = max(0, t)
    let m = Int(total / 60), s = total - Float(m * 60)
    return String(format: "%02d:%05.2f", m, s)
}
