import SwiftUI
import RealityKit
import Combine

@main
struct RacingApp: App {
    var body: some SwiftUI.Scene {
        WindowGroup { ContentView() }
    }
}

struct ContentView: View {
    @State private var game = GameModel()
    private let controllerTimer = Timer.publish(every: 1.0 / 60.0, on: .main, in: .common).autoconnect()

    var body: some View {
        ZStack {
            Color(red: 0.07, green: 0.11, blue: 0.14).ignoresSafeArea()
            if let world = game.world {
                RaceView(game: game, world: world)
            }
            switch game.phase {
            case .menu: MenuCard(game: game)
            case .loading: ProgressView("Loading course").tint(.white).foregroundStyle(.white)
            case .paused: PauseCard(game: game)
            case .finished: ResultCard(game: game)
            default: EmptyView()
            }
        }
        .onReceive(controllerTimer) { _ in game.pollController() }
        .preferredColorScheme(.dark)
        .persistentSystemOverlays(.hidden)
        .statusBarHidden()
    }
}

struct RaceView: View {
    let game: GameModel
    let world: RaceWorld

    var body: some View {
        ZStack {
            RaceRenderer(game: game, world: world)
                .ignoresSafeArea()
            HUDView(game: game)
            if !game.usingController { TouchControls(game: game) }
        }
    }
}
