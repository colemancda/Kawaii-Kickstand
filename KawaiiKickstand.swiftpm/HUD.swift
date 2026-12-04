import SwiftUI
import UIKit
import simd

private let lime = Color(red: 0.86, green: 0.98, blue: 0.45)
private let panel = Color(red: 0.08, green: 0.13, blue: 0.17).opacity(0.86)
private let cyan = Color(red: 0.47, green: 1.0, blue: 0.94)

private func mono(_ size: CGFloat, _ weight: Font.Weight = .heavy) -> Font { .system(size: size, weight: weight, design: .monospaced) }

private let raceMint = Color(red: 0.61, green: 1, blue: 0.80)
private let racePeach = Color(red: 1, green: 0.79, blue: 0.65)
private let racePink = Color(red: 1, green: 0.68, blue: 0.79)

private extension View {
    func racePlate(radius: CGFloat, pressed: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return self.background(shape.fill(LinearGradient(
            colors: [Color(red: 0.34, green: 0.23, blue: 0.34).opacity(pressed ? 1 : 0.90),
                     Color(red: 0.14, green: 0.09, blue: 0.18).opacity(0.85)],
            startPoint: .topLeading, endPoint: .bottomTrailing)))
            .overlay(shape.strokeBorder(.white.opacity(pressed ? 1 : 0.82), lineWidth: pressed ? 2.5 : 1.5))
            .shadow(color: .black.opacity(0.28), radius: 2, y: 2)
    }
}

private func hudScale(_ size: CGSize) -> CGFloat {
    min(1.45, max(0.8, min(size.width / 770, size.height / 355)))
}

struct HUDView: View {
    let game: GameModel

    private static let itemIcons: [RaceItem: UIImage] = {
        var icons: [RaceItem: UIImage] = [:]
        for (index, item) in RaceItem.allCases.enumerated() {
            if let url = resourceURL("toy-\(index + 1)", "png") {
                icons[item] = UIImage(contentsOfFile: url.path)
            }
        }
        return icons
    }()

    var body: some View {
        let h = game.hud
        GeometryReader { geo in
            let u = hudScale(geo.size)
            ZStack(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: 6*u) {
                    HStack(spacing: 5*u) {
                        if !game.usingController {
                            Button { game.togglePause() } label: {
                                Image(systemName: "pause.fill").frame(width: 40*u, height: 34*u)
                                    .racePlate(radius: 18*u).frame(minWidth: 44, minHeight: 44)
                            }.accessibilityLabel("Pause race")
                        }
                        Text(courseList.first { $0.id == game.courseID }?.name ?? "")
                            .padding(.horizontal, 12*u).frame(height: 32*u).racePlate(radius: 16*u)
                    }
                    VStack(spacing: 2*u) {
                        if let item = h.item, let icon = Self.itemIcons[item] {
                            Image(uiImage: icon).resizable().scaledToFit().frame(height: 54*u)
                                .accessibilityHidden(true)
                        } else {
                            Image(systemName: "shippingbox").foregroundStyle(.white.opacity(0.55))
                                .frame(height: 34*u)
                        }
                        Text(h.rolling ? "Roulette" : h.item?.label ?? "Empty")
                            .font(.system(size: 12*u, weight: .heavy, design: .rounded))
                            .lineLimit(1).minimumScaleFactor(0.7)
                        if h.flaskFraction > 0 { ProgressView(value: h.flaskFraction).tint(raceMint) }
                    }
                    .padding(6*u).frame(width: 106*u).racePlate(radius: 18*u)
                    if let held = h.activeItem {
                        Text("\(held.label) ×\(h.deployed)").font(.caption.bold())
                            .padding(5).racePlate(radius: 8)
                    }
                #if DEBUG
                if game.phase == .racing {
                    Menu("Item lab") {
                        Picker("Item",selection:Binding(get:{game.showcaseItem},set:{game.showcaseItem=$0})) {
                            ForEach(RaceItem.allCases,id:\.self) { Text($0.label).tag($0) }
                        }
                        Picker("Position",selection:Binding(get:{game.showcaseRank},set:{game.showcaseRank=$0})) {
                            ForEach(1...RaceGrid.slots.count,id:\.self) { Text(String($0)).tag($0) }
                        }
                        Button("Reproduce pickup") { game.showcase(collision:false) }
                        Button("Reproduce collision") { game.showcase(collision:true) }
                    }
                }
                #endif
                }
                VStack(alignment: .trailing, spacing: 3*u) {
                    HStack(spacing: 4*u) {
                        stat("\(h.place)/\(h.fieldCount)", tint: raceMint, size: 30*u, width: 86*u)
                            .accessibilityLabel("Position \(h.place) of \(h.fieldCount)")
                        stat("LAP \(h.lap)/\(lapsToWin)", tint: raceMint, size: 16*u, width: 85*u)
                    }
                    HStack(spacing: 4*u) {
                        stat(String(format: "%03d", h.speedKmh) + " KM/H", tint: racePeach, size: 15*u, width: 86*u)
                        stat(formatTime(h.lapTime), tint: .white, size: 15*u, width: 85*u)
                            .accessibilityLabel("Lap time " + formatTime(h.lapTime))
                    }
                }.frame(maxWidth: .infinity, alignment: .trailing)
                MiniMap(outline: game.outline, dots: h.dots)
                    .padding(9*u).frame(width: 119*u, height: 90*u).racePlate(radius: 19*u)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                    .allowsHitTesting(false)
                VStack(spacing: 3*u) {
                    if let countdown = h.countdown {
                        Text(countdown).font(.system(size: 56*u, weight: .black, design: .rounded))
                            .foregroundStyle(countdown == "GO!" ? raceMint : .white)
                            .shadow(color: .black.opacity(0.6), radius: 3)
                        Text(h.launchHint).padding(6).racePlate(radius: 10)
                    }
                    if !h.status.isEmpty {
                        Text(h.status).foregroundStyle(h.statusRGB.map { Color(red: $0.x, green: $0.y, blue: $0.z) } ?? .white)
                            .padding(6).racePlate(radius: 10)
                    }
                }
                .font(.system(size: 11*u, weight: .bold, design: .rounded))
                .frame(width: geo.size.width * 0.32).position(x: geo.size.width*0.5-9*u, y: geo.size.height*0.22)
                .allowsHitTesting(false)
            }
            .font(.system(size: 16*u, weight: .heavy, design: .rounded)).foregroundStyle(.white)
            .buttonStyle(.plain).padding(9*u)
        }
    }

    private func stat(_ text: String, tint: Color, size: CGFloat, width: CGFloat) -> some View {
        Text(text).font(.system(size: size, weight: .heavy, design: .rounded)).monospacedDigit()
            .foregroundStyle(tint).lineLimit(1).minimumScaleFactor(0.8)
            .frame(width: width, height: size*1.34).racePlate(radius: size)
    }
}

struct MiniMap: View {
    let outline: [SIMD2<Float>]
    let dots: [SIMD2<Float>]
    private let colors: [Color] = [lime, Color(red: 0.41, green: 0.80, blue: 0.92), Color(red: 1.0, green: 0.71, blue: 0.40), Color(red: 0.82, green: 0.64, blue: 1.0), .pink, .mint, .yellow, .white]

    var body: some View {
        Canvas { ctx, size in
            guard let first = outline.first else { return }
            var lo = first, hi = first
            for p in outline { lo = simd_min(lo, p); hi = simd_max(hi, p) }
            let span = hi - lo
            let scale = min(Float(size.width) / max(span.x, 1), Float(size.height) / max(span.y, 1))
            func map(_ p: SIMD2<Float>) -> CGPoint {
                CGPoint(x: CGFloat((p.x - lo.x - span.x / 2) * scale) + size.width / 2, y: CGFloat((p.y - lo.y - span.y / 2) * scale) + size.height / 2)
            }
            var path = Path()
            path.move(to: map(first)); for p in outline.dropFirst() { path.addLine(to: map(p)) }; path.closeSubpath()
            ctx.stroke(path, with: .color(.white.opacity(0.75)), lineWidth: 3.5)
            for (i, d) in dots.enumerated().reversed() {
                let c = map(d), r: CGFloat = i == 0 ? 4.5 : 3.5
                ctx.fill(Path(ellipseIn: CGRect(x: c.x-r-1.5, y: c.y-r-1.5, width: 2*r+3, height: 2*r+3)), with: .color(i == 0 ? .yellow : .white))
                ctx.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)), with: .color(colors[i % colors.count]))
            }
        }
    }
}

/// Hold-to-press touch buttons: steer on the left, pedals and drift on the right.
struct TouchControls: View {
    let game: GameModel

    var body: some View {
        GeometryReader { geo in
            let u = hudScale(geo.size)
            HStack(alignment: .bottom, spacing: 5*u) {
                HoldButton(icon: "chevron.left", label: "", size: 66*u,
                           onChange: { game.touchSteer = $0 ? -1 : max(0, game.touchSteer) })
                    .accessibilityLabel("Steer left")
                HoldButton(icon: "chevron.right", label: "", size: 66*u,
                           onChange: { game.touchSteer = $0 ? 1 : min(0, game.touchSteer) })
                    .accessibilityLabel("Steer right")
                Spacer()
                HoldButton(icon: "star.fill", label: "ITEM", size: 60*u, tint: racePeach,
                           onChange: { game.itemInput($0, aim: game.touchItemAim) },
                           onPull: { game.touchItemAim = clampf(Float(-$0/30), -1, 1) })
                HoldButton(icon: "circle.circle", label: "BRAKE", size: 60*u, tint: racePink,
                           onChange: { game.touchBrake = $0 },
                           onPull: { game.touchPullBack = clampf(Float($0/24), 0, 1) })
                HoldButton(icon: "wind", label: "DRIFT", size: 60*u, tint: racePink,
                           onChange: { game.touchDrift = $0 })
                HoldButton(icon: "chevron.right.2", label: "GAS", size: 78*u, tint: raceMint,
                           onChange: { game.touchGas = $0 })
            }.padding(10*u).frame(maxHeight: .infinity, alignment: .bottom)
        }
    }
}

struct HoldButton: View {
    let icon: String
    let label: String
    let size: CGFloat
    var tint: Color = .white
    let onChange: (Bool) -> Void
    var onPull: ((CGFloat) -> Void)?
    @State private var pressed = false

    var body: some View {
        VStack(spacing: 2) {
            Image(systemName: icon).font(.system(size: size * 0.34, weight: .black)).foregroundStyle(tint)
            if !label.isEmpty { Text(label).font(.system(size: size*0.15, weight: .heavy, design: .rounded)) }
        }
        .foregroundStyle(.white)
        .frame(width: size, height: size)
        .racePlate(radius: size/2, pressed: pressed)
        .scaleEffect(pressed ? 0.95 : 1)
        .contentShape(Circle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { drag in
                if !pressed { pressed = true; onChange(true) }
                onPull?(drag.translation.height)
            }
            .onEnded { _ in pressed = false; onChange(false); onPull?(0) })
        .onDisappear { if pressed { pressed = false; onChange(false); onPull?(0) } }
    }
}

struct MenuCard: View {
    @Bindable var game: GameModel

    var body: some View {
        let course = courseList.first { $0.id == game.courseID }
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("APEX RUN / THREE-LAP RACE").font(mono(11, .bold)).foregroundStyle(.white.opacity(0.7))
                Text("Choose a course.").font(.system(size: 40, weight: .black, design: .rounded)).foregroundStyle(.white)
                Text(course?.detail ?? "").font(.subheadline).foregroundStyle(.white.opacity(0.8))
                picker("COURSE", selection: $game.courseID) { ForEach(courseList) { Text($0.name).tag($0.id) } }
                HStack(spacing: 12) {
                    picker("RIDER", selection: Binding(get: { game.riderChoice }, set: { game.selectRider($0) })) {
                        ForEach(RiderChoice.allCases) { Text($0.label).tag($0) }
                    }
                    picker("MOTORCYCLE", selection: $game.rideID) { ForEach(game.rideOptions) { Text($0.name).tag($0.id) } }
                }
                if game.playerKey.spec.paintable {
                    picker("BIKE PAINT", selection: $game.paint) { ForEach(paintOptions.indices, id: \.self) { Text(paintOptions[$0].name).tag($0) } }
                }
                Toggle("Auto-accelerate after GO", isOn: $game.autoAccelerate).tint(lime).foregroundStyle(.white)
                if let error = game.loadError { Text(error).font(.footnote).foregroundStyle(.red) }
                Button { game.start() } label: {
                    HStack { Text("Start race").fontWeight(.heavy); Spacer(); Image(systemName: "arrow.right") }
                        .padding(14).frame(maxWidth: .infinity).foregroundStyle(.black).background(lime, in: RoundedRectangle(cornerRadius: 8))
                }
                Text("Tap gas three times in quick succession to accelerate faster. Time the taps during a red or blue ball hit to recover with speed.")
                    .font(mono(10, .medium)).foregroundStyle(.white.opacity(0.6))
                Text("At low speed, hold gas and brake to pivot with steering. Reverse by sliding Brake down, holding R, or holding LT and pulling the stick back.")
                    .font(mono(10, .medium)).foregroundStyle(.white.opacity(0.6))
                Text("Controller: Left stick steer · RT gas · LT brake · A drift/start · X item · Menu pause")
                    .font(mono(10, .medium)).foregroundStyle(.white.opacity(0.6))
                Text("Keyboard: W/↑ gas · S/↓ brake · A D/← → steer · Space drift · E item").font(mono(10, .medium)).foregroundStyle(.white.opacity(0.6))
            }
            .padding(26)
        }
        .frame(maxWidth: 440, maxHeight: 620)
        .background(panel, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(lime.opacity(0.5), lineWidth: 1))
        .padding()
    }

    private func picker<V: Hashable, C: View>(_ title: String, selection: Binding<V>, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(mono(10, .bold)).foregroundStyle(.white.opacity(0.65))
            Picker(title, selection: selection, content: content).pickerStyle(.menu).tint(.white)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 6).padding(.vertical, 4)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
        }
    }
}

struct PauseCard: View {
    let game: GameModel
    var body: some View {
        card(title: "Paused.", detail: "") {
            button("Resume", lime) { game.togglePause() }
            button("Restart race", .white.opacity(0.85)) { game.start() }
            button("Garage and courses", .white.opacity(0.85)) { game.quitToMenu() }
        }
    }
}

struct ResultCard: View {
    let game: GameModel
    var body: some View {
        card(title: game.resultTitle, detail: game.resultDetail) {
            button("Race again", lime) { game.start() }
            button("Garage and courses", .white.opacity(0.85)) { game.quitToMenu() }
        }
    }
}

private func card<C: View>(title: String, detail: String, @ViewBuilder buttons: () -> C) -> some View {
    VStack(alignment: .leading, spacing: 14) {
        Text(title).font(.system(size: 38, weight: .black, design: .rounded)).foregroundStyle(.white)
        if !detail.isEmpty { Text(detail).foregroundStyle(.white.opacity(0.8)) }
        buttons()
    }
    .padding(26).frame(maxWidth: 380)
    .background(panel, in: RoundedRectangle(cornerRadius: 14))
    .overlay(RoundedRectangle(cornerRadius: 14).stroke(lime.opacity(0.5), lineWidth: 1))
}

private func button(_ label: String, _ color: Color, _ action: @escaping () -> Void) -> some View {
    Button(action: action) {
        HStack { Text(label).fontWeight(.heavy); Spacer(); Image(systemName: "arrow.right") }
            .padding(13).frame(maxWidth: .infinity).foregroundStyle(.black).background(color, in: RoundedRectangle(cornerRadius: 8))
    }
}
