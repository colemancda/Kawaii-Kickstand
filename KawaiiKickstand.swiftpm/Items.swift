import RealityKit
import UIKit

@MainActor final class RaceItems {
    struct Box {
        let root: Entity
        let at: SIMD3<Float>
        var cooldown = 0
    }
    enum Motion { case trailing, orbiting, launched, planted, opening }
    final class Actor {
        let entity: Entity
        let kind: RaceItem
        let owner: Int
        var motion: Motion
        var heading: Float = 0, s: Float = 0, lane: Float = 0
        var target: Int?
        var ticks = 0, slot = 0
        var spent = false
        var struck = Set<Int>()
        var attached: Bool { motion == .trailing || motion == .orbiting }
        init(_ entity: Entity, _ kind: RaceItem, owner: Int, motion: Motion) {
            self.entity = entity; self.kind = kind; self.owner = owner; self.motion = motion
        }
    }
    private(set) var boxes: [Box] = []
    private(set) var actors: [Actor] = []
    private var models: [RaceItem: Entity] = [:]
    private var ornaments: [Int: Entity] = [:]
    private var trail: [(Entity, Int)] = []
    private var tickNumber = 0
    var note = "", noteTime: Float = 0
    let audio: RaceAudio
    var random: (Int) -> Int = { Int.random(in: 0..<$0) }

    init(world: RaceWorld, audio: RaceAudio) async throws {
        self.audio = audio
        let crate = try await ToyProps.load("Pickup Crate", extent: 1)
        for data in world.track.file.itemBoxes where data.at.count == 3 {
            let at = SIMD3(data.at[0],data.at[1],data.at[2])
            let root = crate.clone(recursive: true)
            root.position = at + [0,0.85,0]; world.root.addChild(root)
            boxes.append(Box(root: root, at: at))
        }
        for item in RaceItem.allCases where item.base == item && item != .duo && item != .trio {
            let model = try await ToyProps.load(item.rawValue, extent: item == .crate ? 1.55 : 1,
                                                bottom: item == .crate || item == .cone ? -0.34 : nil)
            if item == .crate {
                let trap = Entity()
                let disguise = crate.clone(recursive: true)
                disguise.name = "disguise"
                disguise.orientation = simd_quatf(angle: .pi - 0.10, axis: [0, 0, 1])
                trap.addChild(disguise)
                disguise.position.y = -0.34 - disguise.visualBounds(relativeTo: trap).min.y
                model.name = "surprise"
                model.isEnabled = false
                trap.addChild(model)
                models[item] = trap
            } else {
                models[item] = model
            }
        }
    }

    func clearActors() {
        for a in actors { a.entity.removeFromParent() }
        actors.removeAll()
    }

    func carried(_ owner: Int) -> [Actor] {
        actors.filter { !$0.spent && $0.owner == owner && $0.attached }
    }

    func pickup(_ rider: Rider, rank: Int, forced: RaceItem? = nil) {
        guard rider.canCollect else { return }
        rider.item = forced ?? RaceItem.draw(rank: rank, cpu: !rider.isPlayer, roll: random(100))
        rider.roulette = 48
        if rider.isPlayer { audio.play(.pickup) }
    }

    func spawn(_ item: RaceItem, owner: Int, motion: Motion, position: SIMD3<Float>, world: RaceWorld) -> Actor {
        let model = item == .duo || item == .trio ? RaceItem.turbo : item.base
        let entity = models[model]!.clone(recursive: true)
        entity.position = position
        world.root.addChild(entity)
        let actor = Actor(entity,item,owner: owner,motion: motion)
        actors.append(actor)
        return actor
    }

    func input(_ owner: Int, down: Bool, aim: Float, field: [Rider], world: RaceWorld) {
        let r = field[owner]
        guard !r.tumbling, r.spin == 0, r.stun <= 0, r.falling <= 0, r.rescue <= 0 else { return }
        let held = carried(owner)
        if let actor = held.last {
            let firesOnPress = actor.motion == .orbiting || held.count > 1 || actor.slot > 0
            if down == firesOnPress { release(actor, aim: aim, field: field, world: world) }
            return
        }
        guard down, r.roulette == 0, let item = r.item else { return }
        r.item = nil
        switch item {
        case .turbo, .duo, .trio:
            r.useTurbo()
            r.item = item == .trio ? .duo : item == .duo ? .turbo : nil
        case .flask:
            if r.flask == 0 { r.flask = 600 }
            r.item = .flask; r.useTurbo()
        case .starfruit:
            r.starfruit = 600; r.shrink = 0
        case .storm:
            for (i, other) in field.enumerated() where i != owner && !other.immune {
                other.shrink = 460
                impact(i, item: .cone, field: field)
            }
        case .bunny:
            r.phaseTicks = 420
            if r.isPlayer && random(100) < 81 {
                pickup(r, rank: order(field,world.track).firstIndex(of: owner)! + 1)
            }
        default:
            let orbit = item == .greens || item == .reds
            let count = orbit ? 3 : item == .spill ? 5 : 1
            for i in 0..<count {
                let actor = spawn(item.base, owner: owner, motion: orbit ? .orbiting : .trailing,
                                  position: world.riders[owner].body.position, world: world)
                actor.slot = item == .spill ? i+1 : i
                attach(actor, field: field, world: world)
            }
        }
        let usedProp: RaceItem
        switch item {
        case .turbo, .duo, .trio: usedProp = .turbo
        default: usedProp = item
        }
        if [.turbo, .storm, .flask].contains(usedProp), let prop = models[usedProp]?.clone(recursive: true) {
            prop.scale = SIMD3(repeating: 0.68)
            prop.position = [0, 1.4, 0.72]
            world.riders[owner].facing.addChild(prop)
            trail.append((prop, tickNumber + 30))
        }
        if owner == 0 { note = item.label; noteTime = 1.2 }
    }

    private func order(_ field: [Rider], _ track: Track) -> [Int] {
        let progress = field.map { $0.progress(track) }
        return field.indices.sorted { progress[$0] == progress[$1] ? $0 < $1 : progress[$0] > progress[$1] }
    }

    private func attach(_ a: Actor, field: [Rider], world: RaceWorld) {
        let r = field[a.owner], p = world.riders[a.owner].body.position
        if a.motion == .orbiting {
            let angle = Float(tickNumber)*0.065 + Float(a.slot)*2 * .pi/3
            a.entity.position = p + [1.35*sin(angle),0.63,1.35*cos(angle)]
        } else {
            let distance = 1.22 + Float(max(0,a.slot-1))*0.74
            a.entity.position = p + [-sin(r.heading)*distance,0.47,cos(r.heading)*distance]
        }
    }

    private func release(_ a: Actor, aim: Float, field: [Rider], world: RaceWorld) {
        let r = field[a.owner], p = world.riders[a.owner].body.position
        let backward = a.kind == .green && aim < -0.55
        a.heading = r.heading + (backward ? .pi : 0)
        let trap = a.kind == .cone || a.kind == .crate
        a.motion = trap && (a.kind == .crate || aim < 0.55) ? .planted : .launched
        let sign: Float = a.motion == .planted ? -1 : 1
        a.entity.position = p + [sign*1.5*sin(a.heading),0.47,-sign*1.5*cos(a.heading)]
        let loc = world.track.locate(a.entity.position.x,a.entity.position.z)
        a.s = loc.s; a.lane = loc.lateral; a.ticks = 0
        if a.motion == .planted { a.entity.position.y = loc.y + 0.34 }
        let ranks = order(field,world.track)
        if a.kind == .red, let rank = ranks.firstIndex(of: a.owner), rank > 0 { a.target = ranks[rank-1] }
    }

    func impact(_ index: Int, item: RaceItem, field: [Rider]) {
        let r = field[index]
        guard !r.immune, !r.tumbling, r.spin == 0, r.stun <= 0 else { return }
        for a in carried(index) { a.motion = .planted; a.ticks = 0; if a.kind != .cone && a.kind != .crate { a.spent = true } }
        if item == .cone { r.cancelBoosts(); r.slowAfterImpact(to: r.speed*0.6); r.spin = 60 }
        else { r.hit(by: item) }
        if index == 0 { audio.play(.bump) }
    }

    func tick(_ dt: Float, field: [Rider], world: RaceWorld) {
        tickNumber += 1
        noteTime = max(0,noteTime-dt)
        let ranks = order(field,world.track)
        for i in field.indices {
            let r = field[i]
            r.roulette = max(0,r.roulette-1)
            if r.flask > 0 { r.flask -= 1; if r.flask == 0 && r.item == .flask { r.item = nil } }
            r.starfruit = max(0,r.starfruit-1); r.shrink = max(0,r.shrink-1); r.phaseTicks = max(0,r.phaseTicks-1)
            if i > 0 { cpu(i, rank: ranks.firstIndex(of: i)!+1, field: field, world: world) }
            effects(i,field: field,world: world)
        }
        for i in boxes.indices {
            boxes[i].cooldown = max(0,boxes[i].cooldown-1)
            let box = boxes[i]
            box.root.isEnabled = box.cooldown == 0
            guard box.root.isEnabled else { continue }
            box.root.orientation *= simd_quatf(angle: dt*1.8,axis:[0,1,0])
            let delta = world.riders[0].body.position - box.at
            if field[0].canCollect && delta.x*delta.x+delta.z*delta.z < 1.49 && abs(delta.y)<2 {
                pickup(field[0],rank: ranks.firstIndex(of: 0)!+1)
                boxes[i].cooldown = 120; box.root.isEnabled = false
            }
        }
        for a in actors where !a.spent && a.attached { attach(a,field: field,world: world) }
        for a in actors where !a.spent { advance(a,dt: dt,ranks: ranks,field: field,world: world) }
        actors.removeAll { if $0.spent { $0.entity.removeFromParent() }; return $0.spent }
    }

    private func cpu(_ i: Int, rank: Int, field: [Rider], world: RaceWorld) {
        let r = field[i]
        guard !r.tumbling, r.falling <= 0, r.stun <= 0, r.spin == 0 else { return }
        r.cpuItemTicks += 1
        if !carried(i).isEmpty {
            if r.cpuItemTicks >= Int(r.itemDelay) {
                input(i,down:false,aim:0,field:field,world:world); r.cpuItemTicks = 0
            }
            return
        }
        guard r.cpuItemTicks >= 601, r.cpuUses < 3, r.starfruit == 0, r.phaseTicks == 0,
              r.progress(world.track) > Float(100 + i*20), r.laps < lapsToWin else { return }
        let draw = RaceItem.draw(rank: rank,cpu:true,roll:random(100))
        // These rolls have no GP CPU strategy. The next eligible update rolls again.
        guard [.crate,.bunny,.cone,.storm,.starfruit,.turbo].contains(draw) else { return }
        r.item = draw
        input(i,down:true,aim:0,field:field,world:world)
        r.cpuItemTicks = 0; r.cpuUses += 1; r.itemDelay = Float(11 + 20*random(3))
    }

    private func effects(_ i: Int, field: [Rider], world: RaceWorld) {
        let r = field[i], ride = world.riders[i]
        ride.bank.scale = SIMD3(repeating: r.shrink > 0 ? 0.55 : 1)
        if r.phaseTicks > 0 { ride.bank.components.set(OpacityComponent(opacity: 0.35)) }
        else { ride.bank.components.remove(OpacityComponent.self) }
        let visual: RaceItem? = r.starfruit > 0 ? .starfruit : r.phaseTicks > 0 ? .bunny : nil
        if ornaments[i]?.name != visual?.rawValue {
            ornaments.removeValue(forKey:i)?.removeFromParent()
            if let visual {
                let prop = models[visual]!.clone(recursive:true)
                prop.name = visual.rawValue; prop.scale = SIMD3(repeating:0.68); ride.facing.addChild(prop); ornaments[i] = prop
            }
        }
        ornaments[i]?.position = [0,1.2 + 0.07*sin(Float(tickNumber)*0.12),0.72]
        if visual != nil && tickNumber.isMultiple(of: 4) {
            let color = r.starfruit > 0 ? UIColor(hue: CGFloat(tickNumber%90)/90,saturation:0.75,brightness:1,alpha:1) : (tickNumber.isMultiple(of:8) ? UIColor.systemPink : .cyan)
            let particle = ModelEntity(mesh:.generateSphere(radius:0.09),materials:[UnlitMaterial(color:color)])
            particle.position = ride.body.position + [0,0.6,0]; world.root.addChild(particle)
            trail.append((particle,tickNumber+21))
        }
        if i == 0 { trail.removeAll { if $0.1 <= tickNumber { $0.0.removeFromParent(); return true }; return false } }
        for j in field.indices where j != i && !field[j].immune && (r.starfruit > 0 || (r.shrink == 0 && field[j].shrink > 0 && !r.immune)) {
            if simd_distance(ride.body.position,world.riders[j].body.position) < 1.25 { impact(j,item:.red,field:field) }
        }
    }

    private func advance(_ a: Actor, dt: Float, ranks: [Int], field: [Rider], world: RaceWorld) {
        let track = world.track, old = a.entity.position
        a.ticks += 1
        if a.motion == .opening { a.spent = a.ticks > 24; return }
        if a.attached && field[a.owner].falling > 0 { a.spent = true; return }
        if a.motion == .launched {
            if a.kind == .blue { a.target = ranks.first }
            var pos = old
            if let j = a.target {
                let gap = wrap(field[j].s-a.s,track.length)
                let speed: Float = a.kind == .blue ? max(72,gap/8) : 42
                a.s = wrap(a.s + min(speed*dt,gap),track.length)
                let body = world.riders[j].body.position
                let lateral = track.locate(body.x,body.z).lateral
                a.lane += clampf(lateral-a.lane,-13*dt,13*dt)
                pos = track.point(a.s,a.lane).position + [0,0.47,0]
            } else {
                let v = SIMD2(sin(a.heading),-cos(a.heading))
                let step = (a.kind == .cone ? 20 : 39)*dt
                pos += [v.x*step,0,v.y*step]
                let q = track.locate(pos.x,pos.z), wall = track.barrier(q.s)
                if wall > 0 && q.distance >= wall-0.24 {
                    let n = SIMD2(cos(q.heading),sin(q.heading))*(q.lateral < 0 ? -1 : 1)
                    let dot = simd_dot(v,n)
                    if dot > 0 {
                        if a.kind == .green {
                            let bounce = v-2*dot*n
                            a.heading = atan2(bounce.x,-bounce.y)
                            pos = track.point(q.s,(q.lateral < 0 ? -1 : 1)*(wall-0.3)).position
                        } else { a.spent = true }
                    }
                } else if q.distance > track.halfWidth+(track.falls ? 0 : 4) { a.spent = true }
                pos.y = q.y+0.47
                if a.kind == .cone {
                    pos.y += max(0,2*sin(Float(a.ticks)*Float.pi/42))
                    if a.ticks >= 42 { a.motion = .planted }
                }
            }
            a.entity.position = pos
            if a.ticks > 1200 { a.spent = true }
        }
        guard !a.spent else { return }
        let delta = a.entity.position-old
        func near(_ p: SIMD3<Float>, _ radius: Float) -> Bool {
            let t = clampf(simd_dot(p-old,delta)/max(0.000001,simd_length_squared(delta)),0,1)
            return simd_distance(old+t*delta,p) < radius
        }
        if a.motion == .launched {
            for other in actors where other !== a && !other.spent && other.owner != a.owner && other.motion != .opening {
                if near(other.entity.position,0.85) {
                    other.spent = true
                    if a.kind != .blue { a.spent = true; return }
                }
            }
        }
        for j in field.indices where !a.struck.contains(j) {
            if j == a.owner && (a.attached || a.ticks < 28) { continue }
            let r = field[j]
            if r.phaseTicks > 0 || r.falling > 0 || r.rescue > 0 { continue }
            let p = world.riders[j].body.position + [0,r.shrink > 0 ? 0.35 : 0.66,0]
            guard near(p,r.shrink > 0 ? 0.7 : 0.96) else { continue }
            impact(j,item:a.kind,field:field)
            a.struck.insert(j)
            if a.kind == .blue && j != a.target { continue }
            if a.kind == .crate {
                a.motion = .opening
                a.ticks = 0
                a.entity.findEntity(named: "disguise")?.isEnabled = false
                a.entity.findEntity(named: "surprise")?.isEnabled = true
            } else { a.spent = true }
            break
        }
    }
}
