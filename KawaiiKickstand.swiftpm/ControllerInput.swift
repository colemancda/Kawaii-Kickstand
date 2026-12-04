import Foundation

/// An extended gamepad sample and its edge-triggered actions, independent of hardware.
struct ControllerSample {
    var steer: Float = 0
    var gas = false
    var brake = false
    var pullBack: Float = 0
    var drift = false
    var item = false
    var aim: Float = 0
    var menu = false

    var isActive: Bool {
        abs(steer) > 0.15 || pullBack > 0.55 || gas || brake || drift || item || menu
    }
}

struct ControllerEvents {
    var item = false
    var releaseItem = false
    var menu = false
    var confirm = false
}

/// Hide touch controls only after genuine input, not merely when a controller connects.
/// Reset on disconnect so stale steering/buttons never carry over to touch or keyboard.
struct ControllerInputState {
    private(set) var usingController = false
    private(set) var sample = ControllerSample()
    private var previous = ControllerSample()

    mutating func update(connected: Bool, sample next: ControllerSample = ControllerSample()) -> ControllerEvents {
        guard connected else {
            usingController = false
            sample = ControllerSample()
            previous = ControllerSample()
            return ControllerEvents()
        }
        if next.isActive { usingController = true }
        let events = ControllerEvents(item: next.item && !previous.item,
                                      releaseItem: !next.item && previous.item,
                                      menu: next.menu && !previous.menu,
                                      confirm: next.drift && !previous.drift)
        sample = next
        previous = next
        return events
    }
}
