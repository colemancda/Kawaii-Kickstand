import SwiftUI
import RealityKit

struct RaceRenderer: View {
    let game: GameModel
    let world: RaceWorld

    var body: some View {
        RealityView { content in
            content.camera = .virtual
            content.add(world.root)
            game.raceSubscriptions = [
                content.subscribe(to: PhysicsSimulationEvents.WillSimulate.self, on: world.root) { [weak game] event in
                    MainActor.assumeIsolated { game?.stepPhysics(Float(event.deltaTime)) }
                },
                content.subscribe(to: SceneEvents.Update.self) { [weak game] event in
                    MainActor.assumeIsolated { game?.updatePresentation(Float(event.deltaTime)) }
                }
            ]
        }
        .id(ObjectIdentifier(world))
    }
}

#if DEBUG
private struct AccelerationPreview: View {
    let course: String
    @State private var game = GameModel()

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black
            if let world = game.world {
                RaceRenderer(game: game, world: world)
                HStack {
                    Text(game.hud.countdown ?? "\(game.hud.speedKmh) km/h")
                        .monospacedDigit()
                    Button("Replay launch") { game.start() }
                }
                .padding(8)
                .background(.regularMaterial, in: Capsule())
                .padding()
            } else if let error = game.loadError {
                Text(error).foregroundStyle(.white)
            } else {
                ProgressView("Loading course").foregroundStyle(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task {
            game.courseID = course
            game.autoAccelerate = true
            game.start()
        }
        .onDisappear { game.quitToMenu() }
    }
}

#Preview("Acceleration · Practice Circuit", traits: .landscapeLeft) {
    AccelerationPreview(course: "practice")
}

#Preview("Acceleration · Meadow Rise", traits: .landscapeLeft) {
    AccelerationPreview(course: "meadow")
}
#endif
