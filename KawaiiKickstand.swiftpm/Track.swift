import Foundation
import simd

/// Course data exported from the browser game's own course builders.
struct TrackFile: Decodable {
    struct ItemBox: Decodable { let id: String; let at: [Float] }
    struct CollisionMesh: Decodable { let positions: [Float]; let indices: [Int] }
    let id: String
    let name: String
    let difficulty: String?
    let description: String
    let length: Float
    let halfWidth: Float
    let start: Float
    let falls: Bool
    let fallDelay: Float
    let timeOfDay: Float
    /// x, y, z, heading, barrier half-width (0 = none), one per metre of centreline.
    let samples: [[Float]]
    let gravity: Float?
    let rampLips: [RampLip]?

    let mudPuddles: [MudPuddle]?

    struct MudPuddle: Decodable {
        let distance, lateral, halfLength, halfWidth, phase: Float

        // Use the same irregular perimeter for the wet surface and its contact test.
        func rim(_ angle: Float) -> Float {
            1 + 0.09 * sin(3 * angle + phase) + 0.06 * cos(5 * angle - phase)
        }

        func contains(distanceDelta: Float, lateralOffset: Float) -> Bool {
            guard abs(distanceDelta) <= halfLength * 1.15 else { return false }
            let x = (lateralOffset - lateral) / halfWidth, y = distanceDelta / halfLength
            let radius = rim(atan2(y, x))
            return x*x + y*y <= radius*radius
        }
    }

    struct RampLip: Decodable {
        let left: SIMD3<Float>
        let right: SIMD3<Float>

        func crossed(from previous: SIMD3<Float>, to current: SIMD3<Float>) -> Bool {
            let width = SIMD2(right.x - left.x, right.z - left.z)
            let forward = SIMD2(width.y, -width.x)
            func offset(_ p: SIMD3<Float>) -> SIMD2<Float> {
                SIMD2(p.x - left.x, p.z - left.z)
            }
            let before = simd_dot(offset(previous), forward)
            let after = simd_dot(offset(current), forward)
            guard before < 0, after >= 0 else { return false }
            let crossing = previous + (current - previous) * (-before / (after - before))
            let fraction = simd_dot(offset(crossing), width) / simd_length_squared(width)
            let lipHeight = left.y + fraction * (right.y - left.y)
            return (0...1).contains(fraction) && abs(crossing.y - lipHeight) < 0.45
        }
    }
    let itemBoxes: [ItemBox]
    let collision: [CollisionMesh]
}

struct CourseInfo: Identifiable, Hashable {
    let id: String
    let name: String
    let detail: String
}

let courseList: [CourseInfo] = [
    CourseInfo(id: "meadow", name: "Meadow Rise", detail: "1.44 km · Pond crossing and rolling climbs"),
    CourseInfo(id: "redrock", name: "Redrock Switchbacks", detail: "1.62 km · Uphill hairpins and a fast descent"),
    CourseInfo(id: "cloudtop", name: "Cloudtop Pass", detail: "1.78 km · Blind ridge crests and a long descent"),
    CourseInfo(id: "rainbow", name: "Rainbow Road", detail: "1.55 km · Open skyway: leave the deck and you fall"),
    CourseInfo(id: "practice", name: "Practice Circuit", detail: "0.47 km · The original flat proving ground"),
    CourseInfo(id: "greenway", name: "Greenway Circuit", detail: "1.20 km · Green circuit and sweeping bends"),
    CourseInfo(id: "amber", name: "Amber Canopy", detail: "1.58 km · Autumn woods and winding climbs"),
    CourseInfo(id: "coral", name: "Coral Cove", detail: "1.32 km · Tropical shore and sandy corners"),
    CourseInfo(id: "cascade", name: "Cascade Falls", detail: "1.12 km · Waterfall basin and flowing curves"),
]

@inline(__always) func wrap(_ x: Float, _ m: Float) -> Float {
    let r = x.truncatingRemainder(dividingBy: m)
    return r < 0 ? r + m : r
}
@inline(__always) func angleDelta(_ a: Float, _ b: Float) -> Float { atan2(sin(b - a), cos(b - a)) }
@inline(__always) func clampf(_ x: Float, _ a: Float, _ b: Float) -> Float { max(a, min(b, x)) }

struct TrackPoint { var position: SIMD3<Float>; var heading: Float }

final class Track {
    let file: TrackFile
    let bundle: TrackBundle?
    let length: Float
    let halfWidth: Float
    let start: Float
    let falls: Bool
    let fallDelay: Float
    private let pts: [SIMD3<Float>]
    private let headings: [Float]
    private let barriers: [Float]
    private let spacing: Float
    private var tiles: [Int64: [Int]] = [:]
    private let cell: Float = 22

    init(file: TrackFile, bundle: TrackBundle? = nil) {
        self.file = file
        self.bundle = bundle
        length = file.length; halfWidth = file.halfWidth; start = file.start
        falls = file.falls; fallDelay = max(file.fallDelay, 1.35)
        pts = file.samples.map { SIMD3($0[0], $0[1], $0[2]) }
        headings = file.samples.map { $0[3] }
        barriers = file.samples.map { $0[4] }
        spacing = file.length / Float(file.samples.count)
        for (i, p) in pts.enumerated() {
            let a = Int(floor(p.x / cell)), b = Int(floor(p.z / cell))
            for x in (a - 1)...(a + 1) { for z in (b - 1)...(b + 1) { tiles[key(x, z), default: []].append(i) } }
        }
    }

    private func key(_ a: Int, _ b: Int) -> Int64 { (Int64(a) << 32) | Int64(UInt32(bitPattern: Int32(b))) }

    /// Centreline point at distance s, offset d metres to the rider's right.
    func point(_ s: Float, _ d: Float = 0) -> TrackPoint {
        let n = pts.count
        let u0 = wrap(s, length) / spacing
        let i = Int(floor(u0)) % n, j = (i + 1) % n, u = u0 - floor(u0)
        let h = headings[i] + angleDelta(headings[i], headings[j]) * u
        var p = simd_mix(pts[i], pts[j], SIMD3(repeating: u))
        p.x += d * cos(h); p.z += d * sin(h)
        return TrackPoint(position: p, heading: h)
    }

    func elevation(_ s: Float) -> Float { point(s).position.y }
    func slope(_ s: Float) -> Float { (elevation(s + 1.4) - elevation(s - 1.4)) / 2.8 }
    func barrier(_ s: Float) -> Float { barriers[Int(wrap(s, length) / spacing) % barriers.count] }
    func curvature(_ s: Float) -> Float { angleDelta(point(s - 4).heading, point(s + 4).heading) / 8 }

    struct Location { var s: Float; var heading: Float; var distance: Float; var lateral: Float; var y: Float }

    func locate(_ x: Float, _ z: Float) -> Location {
        let n = pts.count
        var best = Float.infinity, idx = 0, u: Float = 0
        func seg(_ i: Int) {
            let a = pts[i], b = pts[(i + 1) % n]
            let dx = b.x - a.x, dz = b.z - a.z
            let t = clampf(((x - a.x) * dx + (z - a.z) * dz) / max(1e-6, dx * dx + dz * dz), 0, 1)
            let q = (x - a.x - t * dx) * (x - a.x - t * dx) + (z - a.z - t * dz) * (z - a.z - t * dz)
            if q < best { best = q; idx = i; u = t }
        }
        let candidates = tiles[key(Int(floor(x / cell)), Int(floor(z / cell)))]
        candidates?.forEach(seg)
        if candidates == nil || best > 22 * 22 {
            var i = 0; while i < n { seg(i); i += 8 }
            let centre = idx
            for k in -8...8 { seg((centre + k + n) % n) }
        }
        let s = wrap((Float(idx) + u) * spacing, length)
        let p = point(s)
        let lateral = (x - p.position.x) * cos(p.heading) + (z - p.position.z) * sin(p.heading)
        return Location(s: s, heading: p.heading, distance: sqrt(best), lateral: lateral, y: p.position.y)
    }

    /// Fraction of a tyre footprint outside the racing surface. Sample both sides
    /// in bike space so crossing the edge at an angle also separates the axles.
    func shoulderCoverage(at axle: SIMD3<Float>, right: SIMD2<Float>) -> Float {
        let halfWidthOfTyre: Float = 0.12
        let offset = right * halfWidthOfTyre
        let leftEdge = locate(axle.x - offset.x, axle.z - offset.y).distance - halfWidth
        let rightEdge = locate(axle.x + offset.x, axle.z + offset.y).distance - halfWidth
        let outside = max(leftEdge, rightEdge), inside = min(leftEdge, rightEdge)
        if outside <= 0 { return 0 }
        if inside >= 0 { return 1 }
        return outside / (outside - inside)
    }

    func isMud(at location: Location) -> Bool {
        file.mudPuddles?.contains { puddle in
            var delta = location.s - puddle.distance
            if delta > length / 2 { delta -= length }
            if delta < -length / 2 { delta += length }
            return puddle.contains(distanceDelta: delta, lateralOffset: location.lateral)
        } ?? false
    }

    /// Plan-view outline for the minimap.
    func outline(step: Int = 6) -> [SIMD2<Float>] { stride(from: 0, to: pts.count, by: step).map { SIMD2(pts[$0].x, pts[$0].z) } }
}

func resourceURL(_ name: String, _ ext: String) -> URL? {
    Bundle.main.url(forResource: name, withExtension: ext)
}

func loadTrack(_ id: String) throws -> Track {
    let bundle = try TrackBundle.bundled(id)
    let file = try JSONDecoder().decode(TrackFile.self, from: Data(contentsOf: bundle.file(bundle.manifest.data)))
    guard file.id == bundle.manifest.id else { throw TrackBundleError.invalid("track data ID does not match manifest") }
    return Track(file: file, bundle: bundle)
}
