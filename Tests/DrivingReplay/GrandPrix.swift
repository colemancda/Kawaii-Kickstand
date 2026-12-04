import Foundation
import RealityKit
import Metal

@MainActor enum GrandPrix {
    static func run() async throws {
        for cpu in [false,true] {
            for rank in 1...8 {
                let counts = (0..<100).map { RaceItem.draw(rank:rank,cpu:cpu,roll:$0) }
                let row = (cpu ? RaceItem.cpuOdds : RaceItem.humanOdds)[rank-1]
                precondition(zip(RaceItem.allCases,row).allSatisfy { item, count in counts.filter { $0 == item }.count == count })
            }
        }
        for course in courseList {
            try await race(course.id)
            print("Eight entrants finished GP race simulation on",course.name)
            fflush(stdout)
        }
    }

    static func race(_ course: String) async throws {
        let game = GameModel()
        game.courseID = course
        game.start()
        while game.phase == .loading { try await Task.sleep(nanoseconds:10_000_000) }
        guard let w = game.world, let items = game.itemWorld else { fatalError(game.loadError ?? "World missing") }
        precondition(game.riders.count == 8 && Set(game.riders.map(\.id)).count == 8)
        let renderer = try RealityRenderer()
        renderer.entities.append(w.root)
        let camera = PerspectiveCamera()
        camera.position = [0,10000,0]
        renderer.entities.append(camera); renderer.activeCamera = camera
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.bgra8Unorm_srgb,width:4,height:4,mipmapped:false)
        desc.usage = [.renderTarget,.shaderRead,.shaderWrite]
        let output = try RealityRenderer.CameraOutput(.singleProjection(colorTexture:MTLCreateSystemDefaultDevice()!.makeTexture(descriptor:desc)!))
        var seed: UInt64 = 417
        items.random = { n in seed = seed &* 6364136223846793005 &+ 1; return Int((seed >> 32) % UInt64(n)) }
        if course == "meadow" { exercise(items,game:game,world:w) }
        var ticks = 0
        let subscription = renderer.subscribe(to:PhysicsSimulationEvents.WillSimulate.self,on:w.root) { e in
            MainActor.assumeIsolated { game.stepPhysics(Float(e.deltaTime)); ticks += 1 }
        }
        defer { subscription.cancel(); game.quitToMenu() }
        while game.phase != .finished && ticks < 72_000 {
            try await withCheckedThrowingContinuation { (c:CheckedContinuation<Void,Error>) in
                do { try renderer.updateAndRender(deltaTime:1/15,cameraOutput:output) { _ in c.resume() } }
                catch { c.resume(throwing:error) }
            }
        }
        precondition(game.phase == .finished && game.riders.contains { $0.laps >= lapsToWin }, "Race failed to finish on " + course)
    }

    static func exercise(_ items: RaceItems, game: GameModel, world: RaceWorld) {
        let field = game.riders, player = field[0]
        let saved = field.map { ($0.s,$0.heading) }
        func tick(_ count: Int = 1) { for _ in 0..<count { items.tick(1/60,field:field,world:world) } }
        func press(_ down: Bool = true, aim: Float = 0) { items.input(0,down:down,aim:aim,field:field,world:world) }
        func reset() {
            items.clearActors()
            for (i,r) in field.enumerated() {
                r.resetDrive(); r.item = nil; r.roulette = 0; r.flask = 0; r.spin = 0; r.starfruit = 0
                r.phaseTicks = 0; r.shrink = 0; r.stun = 0; r.crash = 0; r.cpuUses = 3
                r.s = world.track.start + Float(i+1)*10; let p = world.track.point(r.s)
                r.heading = p.heading; world.riders[i].place(at:p.position,heading:p.heading)
            }
        }
        func award(_ item: RaceItem) {
            items.pickup(player,rank:8,forced:item)
            press(); precondition(player.item == item && player.roulette == 48)
            tick(48); press()
        }
        let oldRandom = items.random
        for item in RaceItem.allCases {
            reset(); award(item)
            switch item {
            case .green,.red,.blue,.cone,.crate:
                precondition(items.carried(0).count == 1)
                press(false,aim:item == .cone ? 1 : 0)
                precondition(items.carried(0).isEmpty)
                if item == .cone { tick(42); precondition(items.actors.first?.motion == .planted) }
                if item == .crate {
                    let trap = items.actors.first!
                    let disguise = trap.entity.findEntity(named: "disguise")
                    let jack = trap.entity.findEntity(named: "surprise")
                    precondition(disguise?.isEnabled == true && jack?.isEnabled == false)
                    trap.entity.position = world.riders[1].body.position + [0, 0.66, 0]
                    tick()
                    precondition(trap.motion == .opening && disguise?.isEnabled == false && jack?.isEnabled == true)
                    tick(25)
                    precondition(trap.spent)
                }
                if item == .blue {
                    tick(); precondition(items.actors.first?.target == 7)
                    field[5].s = field[7].s+5; tick(); precondition(items.actors.first?.target == 5)
                }
            case .spill,.greens,.reds:
                press(false)
                let count = item == .spill ? 5 : 3
                precondition(items.carried(0).count == count)
                let shield = items.carried(0).last!
                let incoming = items.spawn(.red,owner:1,motion:.launched,position:shield.entity.position,world:world)
                incoming.heading = player.heading
                tick()
                precondition(items.carried(0).count == count-1 && incoming.spent)
                for _ in 1..<count { press(); press(false) }
                precondition(items.carried(0).isEmpty)
            case .trio,.duo,.turbo:
                if item == .trio { precondition(player.item == .duo); press() }
                if item != .turbo { precondition(player.item == .turbo); press() }
                precondition(player.item == nil && player.referenceEffect == .turbo)
            case .flask:
                precondition(player.flask == 600); tick(599); press()
                precondition(player.flask == 1); tick(); precondition(player.item == nil)
            case .starfruit:
                precondition(player.immune); items.impact(0,item:.red,field:field)
                precondition(!player.tumbling); tick(600); precondition(!player.immune)
            case .bunny:
                precondition(player.immune); tick(420); precondition(!player.immune)
            case .storm:
                precondition(field[1].shrink > 0 && player.shrink == 0); tick(460); precondition(field[1].shrink == 0)
            }
        }
        for (roll,reward) in [(80,true),(81,false)] {
            reset(); items.random = { _ in roll }; award(.bunny)
            precondition((player.item != nil) == reward)
        }
        reset(); field[1].starfruit = 100; field[2].phaseTicks = 100
        award(.storm); precondition(field[1].shrink == 0 && field[2].shrink == 0 && field[3].shrink > 0)
        items.random = oldRandom
        reset(); tick(1)
        for (i,r) in field.enumerated() {
            r.s = saved[i].0; r.safeS = r.s; r.heading = saved[i].1
            let p = world.track.point(r.s,r.homeLane); world.riders[i].place(at:p.position+[0,0.25,0],heading:r.heading)
            r.cpuUses = 0; r.cpuItemTicks = 0
        }
        print("Verified 1,600 draw outcomes and all 15 item states.")
        fflush(stdout)
    }
}
