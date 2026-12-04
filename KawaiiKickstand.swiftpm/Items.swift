import RealityKit
import UIKit

enum RaceItem: String, CaseIterable {
    case green, grip, red, turbo, blue
    var label: String {
        switch self {
        case .green: "Green Beach Ball"
        case .red: "Red Beach Ball"
        case .blue: "Blue Beach Ball"
        case .grip: "Grip"
        case .turbo: "Turbo"
        }
    }
    var speed: Float { self == .blue ? 72 : self == .red ? 42 : 39 }
    var lifetime: Float { self == .blue ? 14 : self == .red ? 5.5 : 4.5 }
    var stun: Float { self == .blue ? 2.35 : self == .red ? 1.65 : 1.35 }
    var color: UIColor { self == .blue ? .systemBlue : self == .red ? .systemRed : .systemGreen }
    static func roll(gap: Float) -> RaceItem {
        let b = clampf(gap / 105, 0, 1)
        let weights: [Float] = [44-36*b, 28-18*b, 17+11*b, 11+21*b, 22*b]
        var n = Float.random(in: 0..<weights.reduce(0,+))
        for (item, weight) in zip(allCases, weights) { if n < weight { return item }; n -= weight }
        return .turbo
    }
}

@MainActor final class RaceItems {
    struct Box {
        let root: Entity
        let at: SIMD3<Float>
        let double: Bool
        var cooldown: Float = 0
    }
    struct Ball {
        let entity: ModelEntity
        let kind: RaceItem
        let owner: Int
        let target: Int?
        var heading: Float
        var s: Float
        var lane: Float
        var life: Float
        var speed: Float
        var bounces = 0
    }
    var boxes: [Box] = []
    var balls: [Ball] = []
    var note = ""
    var noteTime: Float = 0

    private let ballMesh = MeshResource.generateSphere(radius: 0.47)
    private var ballMaterials: [RaceItem: SimpleMaterial] = [:]
    private let audio: RaceAudio

    init(world: RaceWorld, audio: RaceAudio) {
        self.audio = audio
        for kind in [RaceItem.green, .red, .blue] {
            var material = SimpleMaterial(color: kind.color, roughness: 0.32, isMetallic: false)
            if let url = resourceURL("beach-ball-" + kind.rawValue, "png"),
               let texture = try? TextureResource.load(contentsOf: url) {
                material.color = .init(tint: .white, texture: .init(texture))
            }
            ballMaterials[kind] = material
        }
        var face = UnlitMaterial(color: .systemTeal)
        if let url = resourceURL("item-box", "png"), let texture = try? TextureResource.load(contentsOf: url) {
            face.color = .init(tint: .white, texture: .init(texture))
        }
        let mesh = MeshResource.generateBox(width: 1.08, height: 1.08, depth: 1.08, splitFaces: true)
        let faces = Array(repeating: face as any Material, count: 6)
        for data in world.track.file.itemBoxes where data.at.count == 3 {
            let at = SIMD3(data.at[0], data.at[1], data.at[2]); let root = Entity()
            let double = data.id == "box-04" || data.id.hasSuffix("-double")
            for i in 0..<(double ? 2 : 1) {
                let cube = ModelEntity(mesh: mesh, materials: faces)
                cube.position = [i == 1 ? 0.36 : 0, Float(i) * 1.02, 0]
                if i == 1 { cube.scale = SIMD3(repeating: 0.78) }
                cube.orientation = simd_quatf(angle: 0.30, axis: [1, 0, 0]); root.addChild(cube)
            }
            root.position = at + [0,0.85,0]; world.root.addChild(root)
            boxes.append(Box(root: root, at: at, double: double))
        }
    }

    func use(_ index: Int, brake: Bool, field: [Rider], world: RaceWorld) {
        let r = field[index], track = world.track
        guard r.falling <= 0, r.stun <= 0, !r.items.isEmpty else { return }
        let ahead = field.indices.filter { $0 != index && field[$0].progress(track) > r.progress(track) }
            .sorted { field[$0].progress(track) < field[$1].progress(track) }
        func blocked(_ item: RaceItem) -> Bool {
            switch item {
            case .blue: ahead.isEmpty
            case .turbo: brake || r.isBoosting
            case .grip: r.grip > 0
            default: false
            }
        }
        let slot = blocked(r.items[0]) && r.items.count > 1 && !blocked(r.items[1]) ? 1 : 0
        let item = r.items[slot]
        guard !blocked(item) else { if index == 0 { report(item == .blue ? "BLUE BALL · NO LEADER AHEAD" : "ITEM NOT READY") }; return }
        r.items.remove(at: slot)
        if item == .turbo { r.useTurbo() }
        else if item == .grip { r.grip = 4 }
        else {
            let backward = brake && item != .blue
            let h = r.heading + (backward ? .pi : 0)
            let target = item == .blue ? ahead.last : item == .red && !backward ? ahead.first : nil
            let pos = world.riders[index].body.position + [1.1*sin(h), 0.55, -1.1*cos(h)]
            let loc = track.locate(pos.x,pos.z)
            let e = ModelEntity(mesh: ballMesh, materials: [ballMaterials[item]!])
            e.position = pos; world.root.addChild(e)
            let boost = target.map { min(track.length, field[$0].progress(track)-r.progress(track))/9+34 } ?? 0
            balls.append(Ball(entity: e, kind: item, owner: index, target: target, heading: h, s: loc.s, lane: loc.lateral, life: item.lifetime, speed: item == .blue ? max(boost,item.speed) : item.speed))
        }
        if index == 0 { report(item.label.uppercased() + (item == .turbo || item == .grip ? " ACTIVATED" : " LAUNCHED")) }
    }

    func report(_ text: String) { note = text; noteTime = 1.35 }

    func tick(_ dt: Float, field: [Rider], world: RaceWorld) {
        let track = world.track
        noteTime = max(0,noteTime-dt)
        let progress = field.map { $0.progress(track) }, leader = progress.max() ?? 0
        for i in boxes.indices {
            boxes[i].cooldown = max(0,boxes[i].cooldown-dt)
            let box = boxes[i]
            box.root.isEnabled = box.cooldown <= 0
            guard box.root.isEnabled else { continue }
            box.root.orientation *= simd_quatf(angle: dt*1.8, axis: [0,1,0])
            for (j,r) in field.enumerated() where r.falling <= 0 && r.items.count < 2 {
                let p = world.riders[j].body.position - box.at
                if p.x*p.x+p.z*p.z < 1.22*1.22 && abs(p.y) < 2 {
                    let count = min(2-r.items.count,box.double ? 2 : 1)
                    for _ in 0..<count { r.items.append(.roll(gap: leader-progress[j])) }
                    boxes[i].cooldown = 7; box.root.isEnabled = false; r.itemDelay = 0.8
                    if j == 0 {
                        audio.play(.pickup)
                        report(count == 2 ? "DOUBLE BOX · TWO ITEMS" : "ITEM PICKED UP")
                    }
                    break
                }
            }
        }
        for (i,r) in field.enumerated() where i > 0 && !r.items.isEmpty {
            r.itemDelay -= dt
            guard r.itemDelay <= 0 else { continue }
            let p = world.riders[i].body.position
            let close = field.indices.contains { j in
                guard j != i, progress[j] > progress[i] else { return false }
                let v = world.riders[j].body.position-p
                return simd_length(v) < 45 && simd_dot(simd_normalize(v + [0,0.0001,0]), [sin(r.heading),0,-cos(r.heading)]) > 0.7
            }
            if r.items[0] != .green || close { use(i,brake:false,field:field,world:world); r.itemDelay = 1.2 }
        }
        for i in balls.indices.reversed() {
            var b = balls[i]; b.life -= dt
            let old = b.entity.position
            var pos = old
            if let j = b.target {
                let target = field[j], raw = wrap(target.s-b.s,track.length)
                let gap = raw > track.length-3 ? raw-track.length : raw
                b.s = wrap(b.s+clampf(gap,-b.speed*dt,b.speed*dt),track.length)
                b.lane += clampf(track.locate(world.riders[j].body.position.x,world.riders[j].body.position.z).lateral-b.lane,-13*dt,13*dt)
                pos = track.point(b.s,b.lane).position + [0,0.47,0]
            } else {
                let v = SIMD2(sin(b.heading),-cos(b.heading))
                pos += [v.x*b.speed*dt,0,v.y*b.speed*dt]
                let q = track.locate(pos.x,pos.z), wall = track.barrier(q.s)
                if wall > 0 && q.distance >= wall-0.24 {
                    let n = SIMD2(cos(q.heading),sin(q.heading)) * (q.lateral < 0 ? -1 : 1)
                    let d = simd_dot(v,n)
                    if d > 0 && b.kind == .green && b.bounces < 5 {
                        let reflected = v - 2*d*n
                        b.heading = atan2(reflected.x,-reflected.y); b.bounces += 1
                        pos = track.point(q.s,(q.lateral < 0 ? -1 : 1)*(wall-0.3)).position
                    } else if d > 0 { b.life = 0 }
                } else if q.distance > track.halfWidth+(track.falls ? 0 : 4) { b.life = 0 }
                pos.y = q.y+0.47
            }
            b.entity.position = pos
            let delta = pos-old
            if b.life > 0 {
                for j in field.indices where j != b.owner && (b.kind != .blue || j == b.target) {
                    let r = field[j]; if r.falling > 0 || r.rescue > 0 { continue }
                    let p = world.riders[j].body.position + [0,0.76,0]
                    let t = clampf(simd_dot(p-old,delta)/max(1e-7,simd_length_squared(delta)),0,1)
                    if simd_distance(old+delta*t,p) <= 1.18 {
                        r.slowAfterImpact(to: b.kind == .blue ? 2 : 5); r.stun = b.kind.stun; r.crash = 0.65
                        r.cancelBoosts(); r.driftCharge = 0; r.driftSeconds = 0
                        b.life = 0
                        if j == 0 {
                            audio.play(.bump)
                            report("RIVAL HIT YOU")
                        } else if b.owner == 0 { report("DIRECT HIT · RIVAL SLOWED") }
                        break
                    }
                }
            }
            if b.life <= 0 { b.entity.removeFromParent(); balls.remove(at:i) } else { balls[i] = b }
        }
    }
}
