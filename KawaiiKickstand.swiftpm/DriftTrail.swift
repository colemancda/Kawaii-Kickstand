import RealityKit
import UIKit

@MainActor
final class DriftTrail {
    private let marks: [ModelEntity]
    private var remaining: [Float]
    private var next = 0
    private var previous: SIMD3<Float>?
    private let lifetime: Float = 1.4

    init(parent: Entity) {
        let mesh = MeshResource.generatePlane(width: 0.24, depth: 1)
        var material = UnlitMaterial(color: UIColor(red: 0.09, green: 0.07, blue: 0.10, alpha: 1))
        material.blending = .transparent(opacity: .init(floatLiteral: 0.78))
        let count = 64
        marks = (0..<count).map { _ in
            let mark = ModelEntity(mesh: mesh, materials: [material])
            mark.components.set(DynamicLightShadowComponent(castsShadow: false))
            mark.isEnabled = false
            parent.addChild(mark)
            return mark
        }
        remaining = Array(repeating: 0, count: count)
    }

    func update(dt: Float, contact: SIMD3<Float>?) {
        for i in marks.indices where remaining[i] > 0 {
            remaining[i] = max(0, remaining[i] - dt)
            marks[i].isEnabled = remaining[i] > 0
            marks[i].components.set(OpacityComponent(opacity: min(1, remaining[i] / 0.65)))
        }
        guard let contact else { previous = nil; return }
        guard let start = previous else { previous = contact; return }
        let delta = contact - start
        let length = simd_length(delta)
        guard length >= 0.46 else { return }
        previous = contact
        guard length < 4 else { return }

        let mark = marks[next]
        mark.position = (start + contact) / 2
        let yaw = atan2(delta.x, delta.z)
        let pitch = -atan2(delta.y, simd_length(SIMD2(delta.x, delta.z)))
        mark.orientation = simd_quatf(angle: yaw, axis: [0,1,0]) * simd_quatf(angle: pitch, axis: [1,0,0])
        mark.scale.z = length + 0.035
        mark.components.set(OpacityComponent(opacity: 1))
        mark.isEnabled = true
        remaining[next] = lifetime
        next = (next + 1) % marks.count
    }
}
