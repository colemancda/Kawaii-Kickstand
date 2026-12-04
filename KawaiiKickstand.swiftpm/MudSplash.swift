import RealityKit
import UIKit

/// Short-lived clods thrown sideways from a wet tire, integrated in world space.
@MainActor
final class MudSplash {
    private struct Drop {
        var entity: ModelEntity
        var velocity: SIMD3<Float> = .zero
        var throwDirection: SIMD3<Float> = .zero
        var radius: Float = 0
        var remaining: Float = 0
    }

    private var drops: [Drop] = []
    private var next = 0

    init(parent: Entity) {
        let mesh = MeshResource.generateSphere(radius: 1)
        let colors = [UIColor(red: 0.34, green: 0.18, blue: 0.085, alpha: 1),
                      UIColor(red: 0.53, green: 0.32, blue: 0.16, alpha: 1)]
        let materials = colors.map { SimpleMaterial(color: $0, roughness: 0.55, isMetallic: false) }
        for i in 0..<96 {
            let entity = ModelEntity(mesh: mesh, materials: [materials[i % materials.count]])
            entity.name = "Mud droplet"
            entity.isEnabled = false
            entity.components.set(DynamicLightShadowComponent(castsShadow: false))
            parent.addChild(entity)
            drops.append(Drop(entity: entity))
        }
    }

    func spray(at tire: SIMD3<Float>, velocity: SIMD3<Float>) {
        let horizontal = SIMD3<Float>(velocity.x, 0, velocity.z)
        let speed = simd_length(horizontal)
        guard speed > 2 else { return }
        let forward = horizontal / speed
        let right = SIMD3<Float>(-forward.z, 0, forward.x)
        let strength = min(1, speed / 19)
        for side: Float in [-1, 1] {
            for _ in 0..<3 {
                let lateral = side * Float.random(in: 1.8...5.2) * strength
                let lift = Float.random(in: 2.5...6) * strength
                let radius = Float.random(in: 0.024...0.068)
                let entity = drops[next].entity
                entity.position = tire + right * (0.12 * side) + [0, 0.09, 0]
                let direction = right * lateral + [0, lift, 0]
                entity.orientation = simd_quatf(from: [0, 1, 0], to: simd_normalize(direction))
                entity.scale = [radius, radius * 1.8, radius]
                drops[next].throwDirection = right * lateral
                entity.isEnabled = true
                drops[next].radius = radius
                drops[next].remaining = max(0.13, 2 * lift / 21)
                drops[next].velocity = horizontal * Float.random(in: 0.56...0.78) + direction
                next = (next + 1) % drops.count
            }
        }
    }

    func update(_ dt: Float) {
        for i in drops.indices where drops[i].remaining > 0 {
            drops[i].remaining -= dt
            let entity = drops[i].entity
            entity.isEnabled = drops[i].remaining > 0
            drops[i].velocity.y -= 21 * dt
            entity.position += drops[i].velocity * dt
            let size = drops[i].radius * min(1, max(0, drops[i].remaining) * 12)
            let direction = drops[i].throwDirection + [0, drops[i].velocity.y, 0]
            entity.orientation = simd_quatf(from: [0, 1, 0], to: simd_normalize(direction))
            entity.scale = [size, size * 1.8, size]
        }
    }
}
