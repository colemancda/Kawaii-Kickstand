import RealityKit
import Metal

/// A curved sheet attached to the castle in model space. Its texture repeats
/// along the stream while the lip stays fixed to the grassy shelf.
@MainActor
final class CastleWaterfall {
    let entity: ModelEntity
    private var material: UnlitMaterial
    private var phase: Float
    private let speed: Float

    init(source: TrackBundleManifest.Scenery.Waterfall, texture: TextureResource) throws {
        guard source.lip.count == 3, source.width > 0, source.drop > 0 else {
            throw TrackBundleError.invalid("waterfall dimensions")
        }
        speed = source.cyclesPerSecond
        phase = source.phase
        var sampler = MaterialParameters.Texture.Sampler()
        sampler.modify {
            $0.sAddressMode = .clampToEdge
            $0.tAddressMode = .repeat
        }
        var water = UnlitMaterial()
        water.color = .init(tint: .white, texture: .init(texture, sampler: sampler))
        water.faceCulling = .none
        water.blending = .transparent(opacity: .init(floatLiteral: 0.88))
        water.textureCoordinateTransform.offset.y = phase
        material = water

        let rows = 40, columns = 10
        var points: [SIMD3<Float>] = []
        var uv: [SIMD2<Float>] = []
        var indices: [UInt32] = []
        for row in 0...rows {
            let t = Float(row) / Float(rows)
            for column in 0...columns {
                let u = Float(column) / Float(columns)
                let across = u * 2 - 1
                let width = source.width * (1 + 0.22 * t)
                // Split the lower edge into uneven tongues of water.
                let fringe = 0.065 * sin(17*u) + 0.035 * cos(31*u)
                let y = -source.drop * t * t * (1 + fringe * pow(t, 4))
                let z = source.width * (1.7 * (1 - exp(-4*t)) - 0.65)
                    - source.width * 0.12 * across * across
                points.append([across * width / 2, y, z])
                uv.append([u, t * 3])
                if row < rows && column < columns {
                    let a = UInt32(row * (columns + 1) + column), b = a + UInt32(columns + 1)
                    indices.append(contentsOf: [a, b, a+1, a+1, b, b+1])
                }
            }
        }
        var mesh = MeshDescriptor(name: "Castle waterfall")
        mesh.positions = .init(points)
        mesh.textureCoordinates = .init(uv)
        mesh.primitives = .triangles(indices)
        entity = ModelEntity(mesh: try MeshResource.generate(from: [mesh]), materials: [water])
        entity.name = "Castle waterfall"
        entity.position = SIMD3(source.lip[0], source.lip[1], source.lip[2])
        entity.components.set(DynamicLightShadowComponent(castsShadow: false))
    }

    func update(_ dt: Float) {
        phase = (phase + dt * speed).truncatingRemainder(dividingBy: 1)
        material.textureCoordinateTransform.offset.y = phase
        entity.model?.materials = [material]
    }
}
