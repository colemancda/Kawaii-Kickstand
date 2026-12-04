import RealityKit
import UIKit

@MainActor enum ToyProps {
    static func make(_ item: RaceItem?, crateMaterial: (any Material)? = nil) -> Entity {
        let root = Entity()
        let cream = UIColor(red: 1, green: 0.92, blue: 0.72, alpha: 1)
        let mint = UIColor(red: 0.29, green: 0.83, blue: 0.68, alpha: 1)
        let peach = UIColor(red: 1, green: 0.54, blue: 0.49, alpha: 1)
        let gold = UIColor(red: 1, green: 0.72, blue: 0.15, alpha: 1)
        @discardableResult func part(_ mesh: MeshResource, _ color: UIColor, _ pos: SIMD3<Float>, _ scale: SIMD3<Float>) -> ModelEntity {
            let entity = ModelEntity(mesh: mesh, materials: [SimpleMaterial(color: color, roughness: 0.32, isMetallic: color == gold)])
            entity.position = pos; entity.scale = scale; root.addChild(entity)
            return entity
        }
        func oval(_ color: UIColor, _ pos: SIMD3<Float>, _ scale: SIMD3<Float>) {
            part(.generateSphere(radius: 0.5), color, pos, scale)
        }
        @discardableResult func box(_ color: UIColor, _ pos: SIMD3<Float>, _ size: SIMD3<Float>) -> ModelEntity {
            part(.generateBox(size: size, cornerRadius: min(size.x, size.y, size.z) * 0.18), color, pos, [1,1,1])
        }
        func disk(_ color: UIColor, _ pos: SIMD3<Float>, _ radius: Float, _ height: Float) {
            part(.generateCylinder(height: height, radius: radius), color, pos, [1,1,1])
        }
        switch item {
        case nil, .crate:
            let crate = box(.systemTeal, .zero, [0.95,0.87,0.95])
            if let crateMaterial { crate.model?.materials = [crateMaterial] }
            let lid = box(mint, [0,0.46,0], [1,0.12,1])
            if item == .crate { lid.orientation = simd_quatf(angle: 0.12, axis: [0,0,1]) }
            box(gold, [item == nil ? -0.22 : 0.22,0.32,0.49], [0.16,0.23,0.055])
            if item == .crate {
                let face = part(.generateSphere(radius: 0.27), peach, [0,0.85,0], [1,1,1])
                face.name = "surprise"; face.isEnabled = false
            }
        case .cone, .spill:
            oval(peach,[0,-0.28,0],[0.95,0.12,0.70])
            for i in 0..<5 {
                let angle = Float(i)*2 * .pi/5
                oval(peach,[cos(angle)*0.34,-0.28,sin(angle)*0.26],[0.34,0.10,0.29])
            }
            oval(peach,[-0.18,-0.12,0],[0.54,0.42,0.53])
            let cone = part(.generateCone(height:0.72,radius:0.24),gold,[0.18,0.04,0],[1,1,1])
            cone.orientation = simd_quatf(angle:-1.12,axis:[0,0,1])
            for i in 0..<4 {
                let ring = part(.generateCylinder(height:0.026,radius:0.22-Float(i)*0.041),cream,
                                 [0,0,0],[1,1,1])
                ring.orientation = cone.orientation
                ring.position = cone.position + cone.orientation.act([0,Float(i)*0.12-0.29,0])
            }
        case .green, .greens:
            oval(mint, .zero, [0.94,0.94,0.94])
            disk(cream, .zero, 0.50, 0.14)
            for y: Float in [-0.25,0.25] { disk(cream,[0,y,0],0.41,0.045) }
        case .red, .reds:
            oval(peach, .zero, [0.94,0.92,0.94])
            oval(cream,[0,0,0.41],[0.57,0.57,0.16])
            let needle = box(.systemRed,[0,0,0.5],[0.07,0.38,0.035])
            needle.orientation = simd_quatf(angle: -0.6, axis: [0,0,1])
            box(gold,[0,0.47,0],[0.10,0.24,0.10])
            for x: Float in [-0.13,0.13] { oval(gold,[x,0.61,0],[0.25,0.19,0.10]) }
        case .blue:
            oval(.systemBlue,.zero,[1,1,1]); disk(gold,[0,0.43,0],0.33,0.11)
            for i in 0..<5 {
                let angle = Float(i) * 2 * .pi / 5
                part(.generateCone(height: 0.25, radius: 0.105),gold,[0.26*cos(angle),0.58,0.26*sin(angle)],[1,1,1])
            }
        case .turbo, .duo, .trio, .flask:
            let count = item == .trio ? 3 : item == .duo ? 2 : 1
            for i in 0..<count {
                let x = Float(i)*0.42-Float(count-1)*0.21
                oval(peach,[x,-0.06,0],[0.48,0.76,0.48])
                disk(cream,[x,0.30,0],0.14,0.24)
                box(gold,[x,0.46,0],[item == .flask ? 0.52 : 0.21,0.10,0.14])
            }
            if count > 1 { box(cream,[0,-0.27,0],[Float(count)*0.43,0.35,0.55]) }
            if item == .flask {
                oval(cream,[0,0.04,0.24],[0.32,0.32,0.08])
                box(.red,[0.04,0.06,0.29],[0.035,0.13,0.03])
            }
        case .starfruit:
            root.addChild(starBody())
            for x: Float in [-0.13, 0.13] {
                oval(.brown,[x,0.045,0.165],[0.09,0.11,0.04])
                oval(.white,[x-0.014,0.064,0.187],[0.032,0.036,0.015])
                oval(peach,[x*1.34,-0.04,0.15],[0.095,0.049,0.025])
            }
            for i in -3...3 {
                let x = Float(i) * 0.017
                oval(.brown,[x,-0.029 + x*x*8,0.183],[0.024,0.019,0.015])
            }
        case .storm:
            for i in -1...1 { oval(.systemPurple,[Float(i)*0.28,i == 0 ? 0.18 : 0.08,0],[0.52,0.5,0.52]) }
            box(cream,[0,-0.22,0],[0.07,0.4,0.07]); box(gold,[0,-0.44,0],[0.23,0.15,0.12])
        case .bunny:
            let lilac = UIColor(red: 0.72, green: 0.63, blue: 0.90, alpha: 1)
            oval(cream,[0,-0.08,0],[0.57,0.59,0.44])
            for side: Float in [-1,1] {
                let ear = part(.generateSphere(radius: 0.5),lilac,[side*0.16,0.39,0],[0.19,0.64,0.15])
                ear.orientation = simd_quatf(angle: -side*0.26,axis: [0,0,1])
                oval(peach,[side*0.17,0.42,0.055],[0.085,0.36,0.06])
                oval(lilac,[side*0.3,-0.15,0],[0.24,0.39,0.28])
                oval(.cyan,[side*0.30,-0.14,0.13],[0.10,0.11,0.04])
                disk(gold,[side*0.30,-0.34,0],0.09,0.045)
                oval(side < 0 ? .systemPink : .cyan,[side*0.3,-0.46,0],[0.10,0.25,0.10])
            }
        }
        return root
    }
    private static func starBody() -> ModelEntity {
        let corners = (0..<10).map { i -> SIMD2<Float> in
            let a = Float.pi/2 + Float(i)*Float.pi/5
            return SIMD2(cos(a),sin(a)) * (i.isMultiple(of: 2) ? 0.63 : 0.34)
        }
        var outline = [SIMD2<Float>]()
        for i in corners.indices {
            let center = corners[i]
            let start = center * 0.79 + corners[(i+9)%10] * 0.21
            let end = center * 0.79 + corners[(i+1)%10] * 0.21
            for step in 0..<5 {
                let t = Float(step)/4
                outline.append((1-t)*(1-t)*start + 2*t*(1-t)*center + t*t*end)
            }
        }
        var points = [SIMD3<Float>(0,0,0.185)]
        var triangles = [UInt32]()
        for (scale,z): (Float,Float) in [(0.65,0.16),(0.95,0.09),(1,0),(0.95,-0.09),(0.65,-0.16)] {
            for p in outline { points.append([p.x*scale,p.y*scale,z]) }
        }
        points.append([0,0,-0.185])
        let n = outline.count
        for i in 0..<n {
            let j = (i+1)%n
            triangles += [0,UInt32(i+1),UInt32(j+1)]
            for ring in 0..<4 {
                let a = 1 + ring*n + i, b = 1 + ring*n + j
                triangles += [a,a+n,b,b,a+n,b+n].map(UInt32.init)
            }
            triangles += [points.count-1,1+4*n+j,1+4*n+i].map(UInt32.init)
        }
        var mesh = MeshDescriptor()
        mesh.positions = MeshBuffer(points)
        mesh.primitives = .triangles(triangles)
        let material = SimpleMaterial(color: UIColor(red: 1, green: 0.83, blue: 0.20, alpha: 1), roughness: 0.24, isMetallic: false)
        return ModelEntity(mesh: (try? MeshResource.generate(from: [mesh])) ?? .generateSphere(radius: 0.45), materials: [material])
    }

}
