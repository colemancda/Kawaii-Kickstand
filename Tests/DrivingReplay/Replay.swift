import Foundation
import RealityKit
import Metal

@main struct DrivingReplay {
    struct Sample {
        let position: SIMD3<Float>
        let velocity: SIMD3<Float>
        let phase: Phase
    }

    @MainActor static func main() async throws {
        let reference = try await run(rate: 60)
        precondition(reference.contains { $0.phase == .racing && simd_length($0.velocity) > 10 })
        for rate: Double in [30, 120] {
            let replay = try await run(rate: rate)
            for (index, pair) in zip(reference, replay).enumerated() {
                let (a, b) = pair
                precondition(a.phase == b.phase && simd_distance(a.position, b.position) < 0.001 &&
                             simd_distance(a.velocity, b.velocity) < 0.001, "Diverged at tick \(index + 1), \(rate) Hz")
            }
        }
        print("Matched 540 solver steps at 30, 60, and 120 Hz.")
    }

    @MainActor static func run(rate: Double) async throws -> [Sample] {
        let device = MTLCreateSystemDefaultDevice()!
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 32, height: 32, mipmapped: false)
        desc.usage = [.renderTarget, .shaderRead, .shaderWrite]
        let output = try RealityRenderer.CameraOutput(.singleProjection(colorTexture: device.makeTexture(descriptor: desc)!))
        let renderer = try RealityRenderer()
        let game = GameModel()
        game.courseID = "meadow"
        game.start()
        while game.phase == .loading { try await Task.sleep(nanoseconds: 10_000_000) }
        guard let world = game.world else { fatalError(game.loadError ?? "Load failed") }
        renderer.entities.append(world.root)
        renderer.activeCamera = world.camera
        var tick = 0
        var samples: [Sample] = []
        let subscription = renderer.subscribe(to: PhysicsSimulationEvents.WillSimulate.self, on: world.root) { event in
            MainActor.assumeIsolated {
                guard tick < 540 else { return }
                precondition(abs(event.deltaTime - 1/60.0) < 0.000001)
                tick += 1
                game.touchGas = tick >= 78 && tick < 490
                game.touchSteer = (280..<375).contains(tick) ? -0.75 : 0
                game.touchDrift = (280..<375).contains(tick)
                game.touchBrake = tick >= 490
                game.stepPhysics(Float(event.deltaTime))
                let rider = world.riders[0]
                samples.append(Sample(position: rider.body.position, velocity: rider.velocity, phase: game.phase))
            }
        }
        defer { subscription.cancel() }
        for _ in 0..<Int(rate * 11) {
            if tick == 540 { break }
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                do {
                    try renderer.updateAndRender(deltaTime: 1/rate, cameraOutput: output) { _ in continuation.resume() }
                } catch { continuation.resume(throwing: error) }
            }
            game.updatePresentation(Float(1/rate))
        }
        precondition(tick == 540, "Physics clock stopped before replay completed")
        game.quitToMenu()
        return samples
    }
}