import Foundation
import RealityKit
import UIKit
import CoreGraphics

/// Collision groups: riders touch the course but pass through one another, as in the browser game.
enum Groups {
    static let course = CollisionGroup(rawValue: 1 << 0)
    static let riders = CollisionGroup(rawValue: 1 << 1)
}

/// One rider's entities: `body` carries the RealityKit physics body; `bank` leans and pitches the model.
@MainActor
final class RiderEntity {
    let body = Entity()
    let facing = Entity()
    let bank = Entity()
    let model: Entity
    var mudSprayCooldown: Float = 0
    var wheels: [(entity: Entity, base: simd_quatf, radius: Float)] = []
    private(set) var frontAxle = SIMD3<Float>(0, 0, -0.65)
    private(set) var rearAxle = SIMD3<Float>(0, 0, 0.65)
    static let radius: Float = 0.42

    init(model: Entity, spec: RideSpec, paint: Int) {
        self.model = model
        body.addChild(facing)
        facing.addChild(bank)
        let holder = Entity()
        holder.orientation = simd_quatf(angle: .pi, axis: [0, 1, 0])
        holder.addChild(model)
        bank.addChild(holder)
        for wheel in spec.wheels {
            if let e = model.findEntity(named: wheel.name) { wheels.append((e, e.orientation, wheel.radius)) }
        }
        if let front = model.findEntity(named: "FrontWheel") {
            frontAxle = front.position(relativeTo: facing)
        }
        if let rear = model.findEntity(named: "RearWheel") {
            rearAxle = rear.position(relativeTo: facing)
        }
        if spec.paintable, let color = paintOptions[paint].color, let panels = model.findEntity(named: "PaintPanels") {
            visitModels(panels) { e, component in
                var c = component
                c.materials = c.materials.map { m in
                    guard var pbr = m as? PhysicallyBasedMaterial else { return m }
                    pbr.baseColor = .init(tint: color, texture: nil)
                    return pbr
                }
                e.components.set(c)
            }
        }
        // As in the browser build, the ride casts no real-time shadow; a soft oval sits beneath it.
        visitModels(model) { e, _ in e.components.set(DynamicLightShadowComponent(castsShadow: false)) }
        if let oval = RiderEntity.ovalShadow() { oval.position.y = 0.03; facing.addChild(oval) }

        let shape = ShapeResource.generateSphere(radius: RiderEntity.radius).offsetBy(translation: [0, RiderEntity.radius, 0])
        body.components.set(CollisionComponent(shapes: [shape], mode: .default,
                                               filter: CollisionFilter(group: Groups.riders, mask: Groups.course)))
        var physics = PhysicsBodyComponent(massProperties: .init(mass: 180),
                                           material: .generate(staticFriction: 0, dynamicFriction: 0, restitution: 0),
                                           mode: .dynamic)
        physics.isRotationLocked = (x: true, y: true, z: true)
        physics.linearDamping = 0
        body.components.set(physics)
        body.components.set(PhysicsMotionComponent())
    }

    var velocity: SIMD3<Float> {
        get { body.components[PhysicsMotionComponent.self]?.linearVelocity ?? .zero }
        set { var m = body.components[PhysicsMotionComponent.self] ?? PhysicsMotionComponent(); m.linearVelocity = newValue; m.angularVelocity = .zero; body.components.set(m) }
    }

    func place(at p: SIMD3<Float>, heading: Float) {
        body.position = p
        facing.orientation = simd_quatf(angle: -heading, axis: [0, 1, 0])
        velocity = .zero
    }

    func spinWheels(travel: Float) {
        for w in wheels { w.entity.orientation = w.base * simd_quatf(angle: wrap(travel / w.radius, 2 * .pi), axis: [1, 0, 0]) }
    }

    private static var ovalMaterial: UnlitMaterial?
    static func ovalShadow() -> ModelEntity? {
        if ovalMaterial == nil, let image = radialImage(size: 128) {
            let texture = try? TextureResource(image: image, options: .init(semantic: .raw))
            var m = UnlitMaterial(color: UIColor(red: 0.12, green: 0.16, blue: 0.21, alpha: 1))
            if let texture { m.blending = .transparent(opacity: .init(scale: 0.42, texture: .init(texture))) }
            ovalMaterial = m
        }
        guard let material = ovalMaterial else { return nil }
        let e = ModelEntity(mesh: .generatePlane(width: 1.56, depth: 2.2), materials: [material])
        e.components.set(DynamicLightShadowComponent(castsShadow: false))
        return e
    }
}

func visitModels(_ root: Entity, _ body: (Entity, ModelComponent) -> Void) {
    if let c = root.components[ModelComponent.self] { body(root, c) }
    for child in root.children { visitModels(child, body) }
}

func radialImage(size: Int) -> CGImage? {
    let space = CGColorSpaceCreateDeviceGray()
    guard let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size, space: space, bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
    let colors = [CGColor(gray: 1, alpha: 1), CGColor(gray: 0.6, alpha: 1), CGColor(gray: 0, alpha: 1)] as CFArray
    guard let gradient = CGGradient(colorsSpace: space, colors: colors, locations: [0, 0.55, 1]) else { return nil }
    let c = CGPoint(x: size / 2, y: size / 2)
    ctx.drawRadialGradient(gradient, startCenter: c, startRadius: 0, endCenter: c, endRadius: CGFloat(size) / 2, options: [])
    return ctx.makeImage()
}

/// Sky gradient, used both as the backdrop and as the scene's image-based light.
func skyImage(night: Bool) -> CGImage? {
    let w = 512, h = 256
    let space = CGColorSpaceCreateDeviceRGB()
    guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    let stops: [(CGFloat, UIColor)] = night
        ? [(0, UIColor(red: 0.04, green: 0.06, blue: 0.16, alpha: 1)), (0.5, UIColor(red: 0.16, green: 0.20, blue: 0.38, alpha: 1)), (1, UIColor(red: 0.07, green: 0.09, blue: 0.18, alpha: 1))]
        : [(0, UIColor(red: 0.29, green: 0.52, blue: 0.86, alpha: 1)), (0.47, UIColor(red: 0.78, green: 0.87, blue: 0.96, alpha: 1)), (0.53, UIColor(red: 0.62, green: 0.66, blue: 0.55, alpha: 1)), (1, UIColor(red: 0.33, green: 0.38, blue: 0.27, alpha: 1))]
    guard let gradient = CGGradient(colorsSpace: space, colors: stops.map { $0.1.cgColor } as CFArray, locations: stops.map { $0.0 }) else { return nil }
    ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: h), end: CGPoint(x: 0, y: 0), options: [])
    return ctx.makeImage()
}

func uiColor(hex: Substring) -> UIColor {
    let v = UInt32(hex, radix: 16) ?? 0xffffff
    return UIColor(red: CGFloat((v >> 16) & 255) / 255, green: CGFloat((v >> 8) & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
}

/// The RealityKit scene for one race: the course, its static colliders, sky, light, riders and camera.
@MainActor
final class RaceWorld {
    let root = Entity()
    lazy var driftTrail = DriftTrail(parent: root)
    private(set) var mudSplash: MudSplash?
    let camera = PerspectiveCamera()
    let sky = Entity()
    let track: Track
    private(set) var waterfalls: [CastleWaterfall] = []
    private var waterfallImpacts: [WaterfallImpact] = []
    private var windmillRotors: [Entity] = []
    private var windmillAngle: Float = 0
    var riders: [RiderEntity] = []

    private init(track: Track) { self.track = track }

    func updateScenery(_ dt: Float) {
        for waterfall in waterfalls { waterfall.update(dt) }
        for impact in waterfallImpacts { impact.update(dt) }
        guard !windmillRotors.isEmpty else { return }
        // Six revolutions per minute around the authored local shaft.
        windmillAngle = (windmillAngle + dt * .pi / 5).truncatingRemainder(dividingBy: 2 * .pi)
        let rotation = simd_quatf(angle: windmillAngle, axis: [0, 1, 0])
        for rotor in windmillRotors { rotor.orientation = rotation }
    }

    static func build(courseID: String, garages: [(GarageKey, Int)]) async throws -> RaceWorld {
        let track = try loadTrack(courseID)
        let world = RaceWorld(track: track)
        var physics = PhysicsSimulationComponent()
        if let gravity = track.file.gravity {
            physics.gravity = [0, -gravity, 0]
        }
        world.root.components.set(physics)
        guard let bundle = track.bundle else { throw TrackBundleError.missing("course bundle") }
        let courseURL = try bundle.file(bundle.manifest.course)
        let course = try await Entity(contentsOf: courseURL)
        RaceWorld.applyCourseMaterials(course, surfaceColors: bundle.manifest.surfaceColors ?? [:])
        world.root.addChild(course)
        if let puddles = track.file.mudPuddles, !puddles.isEmpty {
            let albedo = try await TextureResource(contentsOf: bundle.file("assets/wet-clay.png"))
            let roughness = try await TextureResource(contentsOf: bundle.file("assets/clay-roughness.jpg"), options: .init(semantic: .raw))
            var mud = PhysicallyBasedMaterial()
            mud.baseColor.texture = .init(albedo)
            mud.roughness = .init(texture: .init(roughness))
            mud.specular = 0.22
            mud.blending = .transparent(opacity: .init(floatLiteral: 1))
            for puddle in puddles {
                world.root.addChild(try mudSurface(puddle, track: track, material: mud))
            }
            world.mudSplash = MudSplash(parent: world.root)
        }

        // Optional scenery lives in this .swtrack folder; one source can have many placements.
        let scenery = Entity()
        scenery.name = "TrackScenery"
        world.root.addChild(scenery)
        for asset in bundle.manifest.scenery {
            let template = try await Entity(contentsOf: bundle.file(asset.model))
            let sources = asset.waterfalls ?? []
            var waterTexture: TextureResource?
            if !sources.isEmpty {
                guard let url = resourceURL("castle-water-flow", "png") else {
                    throw TrackBundleError.missing("castle-water-flow.png")
                }
                waterTexture = try await TextureResource(contentsOf: url)
            }
            for placement in asset.placements {
                guard placement.position.count == 3 else { throw TrackBundleError.invalid("scenery position") }
                // Preserve the imported model’s axis conversion and authored scale.
                let object = Entity()
                object.addChild(template.clone(recursive: true))
                if let rotor = object.findEntity(named: "WindmillRotor") {
                    world.windmillRotors.append(rotor)
                }
                object.position = SIMD3(placement.position[0], placement.position[1], placement.position[2])
                object.orientation = simd_quatf(angle: placement.rotationY ?? 0, axis: [0, 1, 0])
                let scale = placement.scale ?? 1
                let width = placement.widthScale ?? 1
                object.scale = SIMD3(scale * width, scale, scale * width)
                if let waterTexture {
                    if let impact = WaterfallImpact(in: object) {
                        world.waterfallImpacts.append(impact)
                    }
                    for source in sources {
                        let fall = try CastleWaterfall(source: source, texture: waterTexture)
                        object.addChild(fall.entity)
                        world.waterfalls.append(fall)
                    }
                }
                scenery.addChild(object)
            }
        }

        // Static colliders from the course's road, runoff, verge and terrain surfaces.
        let colliders = Entity()
        let shapes = try await RaceWorld.staticShapes(track.file.collision)
        let material = PhysicsMaterialResource.generate(staticFriction: 0, dynamicFriction: 0, restitution: 0)
        colliders.components.set(CollisionComponent(shapes: shapes, isStatic: true, filter: CollisionFilter(group: Groups.course, mask: .all)))
        colliders.components.set(PhysicsBodyComponent(shapes: shapes, mass: 0, material: material, mode: .static))
        world.root.addChild(colliders)

        // Course panoramas supply both the distant landscape and its ambient light.
        let image: CGImage?
        if let panorama = bundle.manifest.panorama {
            let url = try bundle.file(panorama)
            guard let decoded = UIImage(contentsOfFile: url.path)?.cgImage else {
                throw TrackBundleError.invalid("unreadable panorama \(panorama)")
            }
            image = decoded
        } else {
            image = skyImage(night: track.falls)
        }
        let daylight = bundle.manifest.panorama != nil || !track.falls
        if let image {
            if let env = try? await EnvironmentResource(equirectangular: image) {
                world.root.components.set(ImageBasedLightComponent(source: .single(env), intensityExponent: daylight ? 0.75 : 0.6))
            }
            if let texture = try? await TextureResource(image: image, options: .init(semantic: .color)) {
                var m = UnlitMaterial(); m.color = .init(tint: .white, texture: .init(texture))
                let dome = ModelEntity(mesh: .generateSphere(radius: 1), materials: [m])
                dome.scale = [-1, 1, 1]  // inverted so it is seen from inside
                dome.components.set(DynamicLightShadowComponent(castsShadow: false))
                world.sky.addChild(dome)
                world.sky.scale = SIMD3(repeating: 1400)
                world.root.addChild(world.sky)
            }
        }
        if daylight {
            let sun = DirectionalLight()
            sun.light.intensity = 3200
            sun.shadow = DirectionalLightComponent.Shadow(maximumDistance: 45, depthBias: 2.5)
            sun.look(at: .zero, from: [32, 70, 24], relativeTo: nil)
            world.root.addChild(sun)
        }

        let grid = RaceGrid.slots
        var loaded: [String: Entity] = [:]
        for (i, (key, paint)) in garages.enumerated() {
            let template: Entity
            if let cached = loaded[key.model] { template = cached }
            else {
                guard let url = resourceURL(key.model, "usdz") else { throw CocoaError(.fileNoSuchFile) }
                template = try await Entity(contentsOf: url)
                loaded[key.model] = template
            }
            let rider = RiderEntity(model: template.clone(recursive: true), spec: key.spec, paint: paint)
            let p = track.point(track.start - grid[i].behind, grid[i].lane)
            rider.place(at: p.position + [0, 0.25, 0], heading: p.heading)
            world.root.addChild(rider.body)
            world.riders.append(rider)
        }
        // Every model receives the sky light.
        visitModels(world.root) { e, _ in e.components.set(ImageBasedLightReceiverComponent(imageBasedLight: world.root)) }
        if !daylight, let fill = skyImage(night: false), let environment = try? await EnvironmentResource(equirectangular: fill) {
            let sceneryFill = Entity()
            sceneryFill.components.set(ImageBasedLightComponent(source: .single(environment), intensityExponent: 0.25))
            world.root.addChild(sceneryFill)
            visitModels(scenery) { e, _ in e.components.set(ImageBasedLightReceiverComponent(imageBasedLight: sceneryFill)) }
        }

        world.camera.camera.fieldOfViewInDegrees = 62
        world.camera.camera.near = 0.1
        world.camera.camera.far = 3000
        world.riders[0].body.addChild(world.camera)
        return world
    }

    private static func mudSurface(_ puddle: TrackFile.MudPuddle, track: Track, material: PhysicallyBasedMaterial) throws -> Entity {
        let segments = 64, rings = 6
        var points = [track.point(puddle.distance, puddle.lateral).position + [0, 0.055, 0]]
        var uv: [SIMD2<Float>] = [[0.5, 0.5]]
        var indices: [UInt32] = []
        for ring in 1...rings {
            let fraction = Float(ring) / Float(rings)
            for i in 0..<segments {
                let angle = 2 * Float.pi * Float(i) / Float(segments)
                let radius = fraction * puddle.rim(angle)
                let s = puddle.distance + puddle.halfLength * radius * sin(angle)
                let d = puddle.lateral + puddle.halfWidth * radius * cos(angle)
                points.append(track.point(s, d).position + [0, 0.055, 0])
                let texAngle = angle + puddle.phase
                uv.append([0.5 + 0.5 * fraction * cos(texAngle), 0.5 + 0.5 * fraction * sin(texAngle)])
                let a = UInt32(1 + (ring - 1) * segments + i)
                let b = UInt32(1 + (ring - 1) * segments + (i + 1) % segments)
                if ring == 1 { indices += [0, a, b] }
                else { let n = UInt32(segments); indices += [a-n, a, b, a-n, b, b-n] }
            }
        }
        var mesh = MeshDescriptor()
        mesh.positions = .init(points)
        mesh.textureCoordinates = .init(uv)
        mesh.primitives = .triangles(indices)
        let entity = ModelEntity(mesh: try MeshResource.generate(from: [mesh]), materials: [material])
        entity.name = "Mud puddle"
        entity.components.set(DynamicLightShadowComponent(castsShadow: false))
        return entity
    }

    /// Course meshes are named by their browser material: `unlit_<hex>_<roughness>_<opacity>` were
    /// unlit paint, lamps and Rainbow Road bands; restore them as RealityKit unlit materials.
    static func applyCourseMaterials(_ course: Entity, surfaceColors: [String: String]) {
        visitModels(course) { e, component in
            if let color = surfaceColors[e.name] {
                var painted = component
                painted.materials = component.materials.map { original in
                    guard var material = original as? PhysicallyBasedMaterial else {
                        return SimpleMaterial(color: uiColor(hex: color[...]), roughness: 0.95, isMetallic: false)
                    }
                    material.baseColor.tint = uiColor(hex: color[...])
                    return material
                }
                e.components.set(painted)
                return
            }
            let name = e.name.hasPrefix("unlit_") ? e.name : (e.parent?.name ?? "")
            guard name.hasPrefix("unlit_") else { return }
            let parts = name.split(separator: "_")
            guard parts.count >= 4 else { return }
            var m = UnlitMaterial(color: uiColor(hex: parts[1]))
            let opacity = Float(parts[3]).map { $0 / 100 } ?? 1
            if opacity < 1 { m.blending = .transparent(opacity: .init(floatLiteral: opacity)) }
            var c = component
            c.materials = Array(repeating: m, count: max(1, c.materials.count))
            e.components.set(c)
        }
    }

    /// Static triangle-mesh shapes, split so each chunk fits 16-bit indices.
    static func staticShapes(_ meshes: [TrackFile.CollisionMesh]) async throws -> [ShapeResource] {
        var shapes: [ShapeResource] = []
        for mesh in meshes {
            var map: [Int: UInt16] = [:]
            var verts: [SIMD3<Float>] = []
            var faces: [UInt16] = []
            func flush() async throws {
                if !faces.isEmpty { shapes.append(try await ShapeResource.generateStaticMesh(positions: verts, faceIndices: faces)) }
                map.removeAll(keepingCapacity: true); verts.removeAll(keepingCapacity: true); faces.removeAll(keepingCapacity: true)
            }
            var t = 0
            while t + 2 < mesh.indices.count {
                if verts.count > 64_000 { try await flush() }
                for k in 0..<3 {
                    let vi = mesh.indices[t + k]
                    if let local = map[vi] { faces.append(local) }
                    else {
                        let local = UInt16(verts.count)
                        map[vi] = local
                        verts.append(SIMD3(mesh.positions[vi * 3], mesh.positions[vi * 3 + 1], mesh.positions[vi * 3 + 2]))
                        faces.append(local)
                    }
                }
                t += 3
            }
            try await flush()
        }
        return shapes
    }
}
