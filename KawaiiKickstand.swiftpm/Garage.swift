import Foundation
import UIKit

enum RiderChoice: String, CaseIterable, Identifiable {
    case girl, boy
    var id: String { rawValue }
    var label: String { self == .girl ? "Girl" : "Boy" }
}

struct RideSpec: Identifiable {
    let id: String
    let name: String
    /// USDZ resource names; Girl is fitted to the pink motorcycle and the scooter only.
    let girlModel: String?
    let boyModel: String
    let wheels: [(name: String, radius: Float)]
    let accel: Float, top: Float, charge: Float
    let steeringScale: Float
    let runoffSpeed: Float
    let paintable: Bool
}

let rides: [RideSpec] = [
    RideSpec(id: "bike", name: "Pink motorcycle", girlModel: "ride-girl-bike", boyModel: "ride-boy-bike",
             wheels: [("FrontWheel", 0.320), ("RearWheel", 0.321)], accel: 0.96, top: 1.03, charge: 1.00, steeringScale: 1, runoffSpeed: 11, paintable: false),
    RideSpec(id: "scooter", name: "Bunny scooter", girlModel: "ride-girl-scooter", boyModel: "ride-boy-scooter",
             wheels: [("RearWheel", 0.241)], accel: 1.14, top: 0.94, charge: 1.09, steeringScale: 1.10, runoffSpeed: 10, paintable: false),
    RideSpec(id: "dirt", name: "Red dirt bike", girlModel: nil, boyModel: "ride-boy-dirt",
             wheels: [("FrontWheel", 0.313), ("RearWheel", 0.313)], accel: 1.04, top: 1.00, charge: 1.04, steeringScale: 1.05, runoffSpeed: 15, paintable: true),
    RideSpec(id: "cruiser", name: "Blue cruiser", girlModel: nil, boyModel: "ride-boy-cruiser",
             wheels: [("FrontWheel", 0.290), ("RearWheel", 0.290)], accel: 0.90, top: 1.04, charge: 0.97, steeringScale: 0.90, runoffSpeed: 10, paintable: true),
]

struct GarageKey: Hashable {
    let rider: RiderChoice
    let ride: String
    var spec: RideSpec { rides.first { $0.id == ride }! }
    var model: String { rider == .girl ? (spec.girlModel ?? spec.boyModel) : spec.boyModel }
    static var all: [GarageKey] {
        rides.flatMap { r in (r.girlModel != nil ? [GarageKey(rider: .girl, ride: r.id)] : []) + [GarageKey(rider: .boy, ride: r.id)] }
    }
}

/// Bike Paint: tints only the separate paint panels of the dirt bike and cruiser.
let paintOptions: [(name: String, color: UIColor?)] = [
    ("Original", nil),
    ("Amber", UIColor(red: 1.00, green: 0.71, blue: 0.21, alpha: 1)),
    ("Jade", UIColor(red: 0.21, green: 0.75, blue: 0.62, alpha: 1)),
    ("Pearl", UIColor(red: 0.95, green: 0.93, blue: 0.90, alpha: 1)),
]

enum RaceGrid {
    static let slots: [(lane: Float, behind: Float)] = (0..<8).map { i in
        (i == 0 ? 0 : (i.isMultiple(of: 2) ? -2.6 : 2.6), Float(i) * 1.6)
    }
}

func rivalGarage(excluding player: GarageKey, paint: Int = 0) -> [(GarageKey, Int)] {
    let options = GarageKey.all.flatMap { key in
        (key.spec.paintable ? Array(paintOptions.indices) : [0]).map { (key, $0) }
    }.filter { $0.0 != player || $0.1 != paint }.shuffled()
    var seen = Set<GarageKey>()
    let distinct = options.filter { seen.insert($0.0).inserted }
    let rest = options.filter { choice in !distinct.contains { $0.0 == choice.0 && $0.1 == choice.1 } }
    return Array((distinct + rest).prefix(RaceGrid.slots.count - 1))
}
