import Foundation

enum RaceItem: String, CaseIterable {
    case cone = "Spilt Ice Cream", spill = "Five-Scoop Spill", green = "Ricochet Ball", greens = "Ricochet Trio"
    case red = "Scout Ball", reds = "Scout Trio", blue = "Crown Chaser", storm = "Pocket Storm"
    case crate = "Jack-in-the-Crate", starfruit = "Starfruit", bunny = "Bunny Booster"
    case turbo = "Zip Soda", duo = "Zip Soda Duo", trio = "Zip Soda Trio", flask = "Fizzy Flask"

    var label: String { rawValue }
    var stun: Float { self == .blue ? 2.35 : self == .red ? 1.65 : 1.35 }
    var base: RaceItem {
        switch self {
        case .greens: .green
        case .reds: .red
        case .spill: .cone
        default: self
        }
    }

    // US Grand Prix rank rows, in item ID order. Double soda is only a remainder.
    static let humanOdds = [
        [30, 5, 30, 5, 5, 0, 0, 0, 10, 0, 5, 10, 0, 0, 0],
        [0, 5, 5, 10, 15, 20, 0, 5, 5, 5, 5, 5, 0, 15, 5],
        [0, 0, 0, 10, 20, 20, 0, 5, 0, 10, 0, 5, 0, 20, 10],
        [0, 0, 0, 0, 15, 20, 5, 10, 0, 15, 0, 5, 0, 20, 10],
        [0, 0, 0, 0, 10, 20, 5, 10, 0, 15, 0, 5, 0, 25, 10],
        [0, 0, 0, 0, 0, 20, 10, 15, 0, 20, 0, 0, 0, 25, 10],
        [0, 0, 0, 0, 0, 20, 10, 20, 0, 30, 0, 0, 0, 10, 10],
        [0, 0, 0, 0, 0, 20, 15, 20, 0, 30, 0, 0, 0, 5, 10],
    ]
    static let cpuOdds = [
        [60, 0, 25, 0, 0, 0, 0, 0, 10, 0, 5, 0, 0, 0, 0],
        [50, 0, 25, 5, 0, 0, 0, 0, 10, 0, 5, 5, 0, 0, 0],
        [40, 0, 25, 10, 0, 0, 0, 0, 10, 0, 5, 10, 0, 0, 0],
        [35, 0, 25, 15, 0, 0, 0, 0, 10, 0, 5, 10, 0, 0, 0],
        [30, 0, 20, 20, 0, 0, 0, 0, 5, 5, 0, 20, 0, 0, 0],
        [30, 0, 20, 20, 0, 0, 0, 0, 5, 5, 0, 20, 0, 0, 0],
        [30, 0, 20, 20, 0, 0, 0, 0, 0, 10, 0, 20, 0, 0, 0],
        [25, 0, 20, 20, 0, 0, 0, 1, 0, 10, 0, 24, 0, 0, 0],
    ]
    static func draw(rank: Int, cpu: Bool, roll: Int) -> RaceItem {
        let row = (cpu ? cpuOdds : humanOdds)[rank - 1]
        var index = roll
        for (item, count) in zip(allCases, row) {
            if index < count { return item }
            index -= count
        }
        preconditionFailure("Draw outside 0..<100")
    }
}
