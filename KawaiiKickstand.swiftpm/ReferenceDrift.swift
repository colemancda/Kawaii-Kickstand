/// One press starts a hop. The slide direction stays fixed while the rider steers
/// against it and back into the turn to charge the release.
struct ReferenceDrift {
    enum Action { case none, hop, miniTurbo }
    private enum Phase { case idle, rising, airborne, sliding }
    private var phase = Phase.idle
    private var held = false
    private var counter: Float = 0
    private(set) var stage = 0
    private(set) var direction: Float = 0
    var sliding: Bool { phase == .sliding }

    mutating func update(pressed: Bool, steer: Float, grounded: Bool, canHop: Bool, canSlide: Bool, chargeRate: Float = 1) -> Action {
        let fresh = pressed && !held
        held = pressed
        guard pressed && canHop else {
            let launch = !pressed && sliding && stage >= 2 && grounded && canSlide && canHop
            phase = .idle
            counter = 0
            stage = 0
            direction = 0
            return launch ? .miniTurbo : .none
        }
        switch phase {
        case .idle:
            if fresh && grounded {
                phase = .rising
                return .hop
            }
        case .rising:
            if !grounded { phase = .airborne }
        case .airborne:
            if grounded {
                guard canSlide && abs(steer) >= 0.18 else { phase = .idle; return .none }
                direction = steer > 0 ? 1 : -1
                phase = .sliding
            }
        case .sliding:
            guard grounded && canSlide else {
                phase = .idle
                counter = 0
                stage = 0
                direction = 0
                return .none
            }
            if steer * direction <= -10.0 / 53.0 {
                counter = min(101, counter + chargeRate)
            } else if (10..<100).contains(counter) {
                if counter >= 18 { stage = min(3, stage + 1) }
                counter = 10
            } else {
                counter = 0
                stage = 0
            }
        }
        return .none
    }
}
