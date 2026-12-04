import SwiftUI
import UIKit
import simd

private let lime = Color(red: 0.86, green: 0.98, blue: 0.45)
private let panel = Color(red: 0.08, green: 0.13, blue: 0.17).opacity(0.86)
private let cyan = Color(red: 0.47, green: 1.0, blue: 0.94)

private func mono(_ size: CGFloat, _ weight: Font.Weight = .heavy) -> Font { .system(size: size, weight: weight, design: .monospaced) }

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
        VStack(spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("APEX / RUN").font(mono(15)).foregroundStyle(.white)
                    Text(courseList.first { $0.id == game.courseID }?.name.uppercased() ?? "").font(mono(9, .semibold)).foregroundStyle(.white.opacity(0.6))
                }
                .padding(10).background(panel, in: RoundedRectangle(cornerRadius: 7))
                if !game.usingController {
                    Button { game.togglePause() } label: {
                        Image(systemName: "pause.fill").font(.system(size: 15, weight: .bold)).foregroundStyle(.white).frame(width: 40, height: 40)
                            .background(panel, in: RoundedRectangle(cornerRadius: 7))
                    }
                }
                Spacer()
                HStack(spacing: 18) {
                    gauge(String(format: "%03d", h.speedKmh), "KM/H", lime)
                    gauge(formatTime(h.lapTime), "LAP TIMER")
                    gauge("\(h.place) / \(h.fieldCount)", "POSITION")
                    gauge("\(h.lap) / \(lapsToWin)", "LAP")
                }
                .padding(.horizontal, 14).padding(.vertical, 8).background(panel, in: RoundedRectangle(cornerRadius: 7))
            }
            .padding(.horizontal, 14).padding(.top, 10)
            HStack(spacing: 8) {
                if let item = h.item {
                    if let icon = Self.itemIcons[item] {
                        Image(uiImage: icon)
                            .resizable().scaledToFit().frame(width: 48, height: 48)
                            .accessibilityHidden(true)
                    }
                    Text(h.rolling ? "Roulette" : item.label)
                } else { Text("Empty") }
                if let held = h.activeItem { Text("\(held.label) ×\(h.deployed)") }
                if h.flaskFraction > 0 { ProgressView(value:h.flaskFraction).frame(width:60) }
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
                Spacer()
            }.font(mono(11, .bold)).foregroundStyle(cyan).padding(.horizontal, 14).padding(.top, 6)
            if let countdown = h.countdown {
                VStack(spacing: 6) {
                    Text(countdown).font(.system(size: 76, weight: .black, design: .rounded))
                        .foregroundStyle(countdown == "GO!" ? lime : .white).shadow(radius: 6)
                    Text(h.launchHint).font(mono(11, .bold)).foregroundStyle(.white)
                        .padding(.horizontal, 10).padding(.vertical, 5).background(panel, in: RoundedRectangle(cornerRadius: 5))
                }
                .padding(.top, 18)
            }
            if !h.status.isEmpty {
                Text(h.status).font(mono(12, .bold))
                    .foregroundStyle(h.statusRGB.map { Color(red: $0.x, green: $0.y, blue: $0.z) } ?? .white)
                    .padding(.horizontal, 12).padding(.vertical, 6).background(panel, in: RoundedRectangle(cornerRadius: 6))
                    .padding(.top, 10)
            }
            Spacer()
            HStack {
                Spacer()
                MiniMap(outline: game.outline, dots: h.dots).frame(width: 150, height: 104)
                    .padding(8).background(panel, in: RoundedRectangle(cornerRadius: 8))
            }
            .padding(.trailing, 14).padding(.bottom, game.usingController ? 20 : 128)
        }
        .allowsHitTesting(true)
    }

    private func gauge(_ value: String, _ label: String, _ color: Color = .white) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value).font(mono(19)).foregroundStyle(color)
            Text(label).font(mono(8, .semibold)).foregroundStyle(.white.opacity(0.6))
        }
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
            ctx.stroke(path, with: .color(.white.opacity(0.75)), lineWidth: 2.5)
            for (i, d) in dots.enumerated().reversed() {
                let c = map(d), r: CGFloat = i == 0 ? 4.5 : 3.5
                ctx.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)), with: .color(colors[i % colors.count]))
            }
        }
    }
}

/// Hold-to-press touch buttons: steer on the left, pedals and drift on the right.
struct TouchControls: View {
    let game: GameModel

    var body: some View {
        VStack {
            Spacer()
            HStack(alignment: .bottom) {
                HStack(spacing: 12) {
                    hold("chevron.left", "") { game.touchSteer = $0 ? -1 : (game.touchSteer < 0 ? 0 : game.touchSteer) }
                    hold("chevron.right", "") { game.touchSteer = $0 ? 1 : (game.touchSteer > 0 ? 0 : game.touchSteer) }
                }
                Spacer()
                HStack(spacing: 12) {
                    HoldButton(icon:"shippingbox.fill", label:"ITEM", size:65,
                               onChange:{ game.itemInput($0,aim:game.touchItemAim) },
                               onPull:{ game.touchItemAim = clampf(Float(-$0/30),-1,1) })
                    HoldButton(icon: "arrow.down", label: "BRAKE", size: 74, onChange: { game.touchBrake = $0 },
                               onPull: { game.touchPullBack = clampf(Float($0 / 24), 0, 1) })
                    hold("wind", "DRIFT") { game.touchDrift = $0 }
                    hold("arrow.up", "GAS", big: true) { game.touchGas = $0 }
                }
            }
            .padding(.horizontal, 22).padding(.bottom, 18)
        }
    }

    private func hold(_ icon: String, _ label: String, big: Bool = false, _ set: @escaping (Bool) -> Void) -> some View {
        HoldButton(icon: icon, label: label, size: big ? 92 : 74, onChange: set)
    }
}

struct HoldButton: View {
    let icon: String
    let label: String
    let size: CGFloat
    let onChange: (Bool) -> Void
    var onPull: ((CGFloat) -> Void)?
    @State private var pressed = false

    var body: some View {
        VStack(spacing: 2) {
            Image(systemName: icon).font(.system(size: size * 0.3, weight: .bold))
            if !label.isEmpty { Text(label).font(mono(9, .bold)) }
        }
        .foregroundStyle(.white)
        .frame(width: size, height: size)
        .background(Circle().fill(pressed ? cyan.opacity(0.55) : panel.opacity(0.75)))
        .overlay(Circle().stroke(cyan.opacity(0.45), lineWidth: 1.5))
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
