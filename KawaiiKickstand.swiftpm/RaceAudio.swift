import AVFAudio
import OSLog

@MainActor
final class RaceAudio {
    enum Cue: String, CaseIterable {
        case pickup = "sfx_coin"
        case driftBoost = "powerUp6"
        case bump = "sfx_bump"
        case finish = "jingles-retro_00"
    }

    private var players: [Cue: AVAudioPlayer] = [:]
    private var lastBump = -Double.infinity

    init() {
        let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "KawaiiKickstand", category: "RaceAudio")
        for cue in Cue.allCases {
            do {
                guard let url = resourceURL(cue.rawValue, "wav") else {
                    throw CocoaError(.fileNoSuchFile)
                }
                let player = try AVAudioPlayer(contentsOf: url)
                player.volume = cue == .bump ? 0.55 : 0.8
                player.prepareToPlay()
                players[cue] = player
            } catch {
                logger.error("Unable to load race cue \(cue.rawValue): \(error.localizedDescription)")
            }
        }
    }

    func play(_ cue: Cue) {
        if cue == .bump {
            let now = ProcessInfo.processInfo.systemUptime
            guard now - lastBump >= 0.35 else { return }
            lastBump = now
        }
        guard let player = players[cue] else { return }
        player.currentTime = 0
        player.play()
    }

    func stop() {
        for player in players.values where player.isPlaying { player.stop() }
        lastBump = -Double.infinity
    }
}
