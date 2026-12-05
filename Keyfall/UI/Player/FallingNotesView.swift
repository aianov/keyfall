import SwiftUI

/// Falling notes and the keyboard, drawn in one canvas every frame.
struct FallingNotesView: View {
    let model: PlayerModel
    var keyboardFraction: CGFloat

    @State private var dragStart: Double?
    @State private var zoomStart: Double?

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let keyH = max(64, min(170, size.height * keyboardFraction))
            let rollH = size.height - keyH
            let geom = KeyGeometry(lo: model.song.lo, hi: model.song.hi, width: size.width)
            ZStack(alignment: .topLeading) {
                TimelineView(.animation(minimumInterval: model.isPlaying ? nil : 1.0 / 40)) { tl in
                    Canvas(rendersAsynchronously: false) { ctx, sz in
                        _ = tl.date
                        MainActor.assumeIsolated {
                            NotesPainter(model: model, geom: geom, rollH: rollH, keyH: keyH, now: CACurrentMediaTime()).draw(&ctx, sz)
                        }
                    }
                }
                .allowsHitTesting(false)

                Color.clear
                    .frame(width: size.width, height: rollH)
                    .contentShape(Rectangle())
                    .onTapGesture { model.togglePlay() }
                    .gesture(scrub(rollH: rollH))
                    .simultaneousGesture(zoom)

                KeyboardTouchLayer(geometry: geom,
                                   onPress: { m, v in model.press(m, velocity: v, source: .touch) },
                                   onRelease: { m in model.release(m) })
                    .frame(width: size.width, height: keyH)
                    .offset(y: rollH)
            }
        }
    }

    private func scrub(rollH: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { v in
                if dragStart == nil {
                    if model.isPlaying { model.pause() }
                    dragStart = model.playback.currentBeat
                }
                let ppb = rollH / model.visibleBeats
                let b = (dragStart ?? 0) + Double(v.translation.height / ppb)
                model.seek(beat: max(0, min(model.song.totalBeats, b)))
            }
            .onEnded { _ in dragStart = nil }
    }

    private var zoom: some Gesture {
        MagnifyGesture()
            .onChanged { v in
                if zoomStart == nil { zoomStart = model.visibleBeats }
                model.visibleBeats = max(2.5, min(18, (zoomStart ?? 7) / Double(v.magnification)))
            }
            .onEnded { _ in zoomStart = nil }
    }
}

@MainActor
private struct NotesPainter {
    let model: PlayerModel
    let geom: KeyGeometry
    let rollH: CGFloat
    let keyH: CGFloat
    let now: CFTimeInterval

    func draw(_ ctx: inout GraphicsContext, _ size: CGSize) {
        let song = model.song
        let snap = model.playback.snapshot()
        let beat = snap.beat
        let visible = model.visibleBeats
        let ppb = rollH / visible
        let userHands = model.hands.userHands
        let names = model.noteNames

        // roll background
        ctx.fill(Path(CGRect(x: 0, y: 0, width: size.width, height: rollH)),
                 with: .linearGradient(Gradient(colors: [Color(red: 0.035, green: 0.04, blue: 0.06), Color(red: 0.06, green: 0.07, blue: 0.1)]),
                                       startPoint: .zero, endPoint: CGPoint(x: 0, y: rollH)))

        // key lanes: faint columns for black keys, lines at every C
        for m in geom.blacks {
            ctx.fill(Path(CGRect(x: geom.x(m), y: 0, width: geom.w(m), height: rollH)), with: .color(.white.opacity(0.018)))
        }
        for m in geom.whites where m % 12 == 0 {
            ctx.fill(Path(CGRect(x: geom.x(m), y: 0, width: 1, height: rollH)), with: .color(.white.opacity(0.07)))
        }
        for m in geom.whites where m % 12 == 5 {
            ctx.fill(Path(CGRect(x: geom.x(m), y: 0, width: 0.5, height: rollH)), with: .color(.white.opacity(0.035)))
        }

        // loop band
        if model.loopOn {
            let a = song.start(of: model.loopFrom), b = song.end(of: model.loopTo)
            let ya = rollH - CGFloat(a - beat) * ppb
            let yb = rollH - CGFloat(b - beat) * ppb
            let top = max(0, yb), bottom = min(rollH, ya)
            if bottom > top {
                ctx.fill(Path(CGRect(x: 0, y: top, width: size.width, height: bottom - top)), with: .color(Theme.left.opacity(0.05)))
            }
            for y in [ya, yb] where y >= 0 && y <= rollH {
                ctx.fill(Path(CGRect(x: 0, y: y - 1, width: size.width, height: 2)), with: .color(Theme.left.opacity(0.55)))
            }
        }

        // measure lines with numbers
        if !song.measures.isEmpty {
            var mi = song.measureIndex(at: beat)
            while mi < song.measures.count {
                let m = song.measures[mi]
                if m.t > beat + visible { break }
                let y = rollH - CGFloat(m.t - beat) * ppb
                if y <= rollH + 1 {
                    ctx.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 1)), with: .color(.white.opacity(0.1)))
                    ctx.draw(Text("\(m.n)").font(.system(size: 11, weight: .semibold, design: .rounded)).foregroundStyle(.white.opacity(0.32)),
                             at: CGPoint(x: 6, y: y - 3), anchor: .bottomLeading)
                }
                mi += 1
            }
        }

        // notes
        var active: [Int: Int] = [:]
        let waitSet = Set(snap.waitMidis)
        let pulse = 0.55 + 0.45 * sin(now * 7)
        var i = song.lowerBound(beat - song.maxDur - 0.01)
        let top = beat + visible
        while i < song.notes.count {
            let n = song.notes[i]
            i += 1
            if n.t > top { break }
            let end = n.t + n.d
            if end < beat - 0.02 { continue }
            guard geom.contains(n.m) else { continue }
            let isUser = userHands.contains(n.h)
            let isActive = n.t <= beat + 0.001 && end > beat
            if isActive && !isUser { active[n.m] = n.h }
            let yBottom = rollH - CGFloat(n.t - beat) * ppb
            let yTop = yBottom - CGFloat(n.d) * ppb
            let black = Piano.isBlack(n.m)
            let inset: CGFloat = black ? 1 : 1.5
            var rect = CGRect(x: geom.x(n.m) + inset, y: yTop, width: geom.w(n.m) - inset * 2, height: max(4, yBottom - yTop - 1.5))
            if rect.maxY > rollH { rect.size.height = max(0, rollH - rect.minY) }
            if rect.height <= 0 { continue }
            let radius = min(6, rect.width / 2.4)
            let path = Path(roundedRect: rect, cornerRadius: radius, style: .continuous)
            let base = Theme.hand(n.h)
            if isUser {
                let target = snap.waitBeat.map { abs($0 - n.t) < 0.08 } ?? false && waitSet.contains(n.m)
                let alpha = target ? 0.25 + 0.35 * pulse : (isActive ? 0.35 : 0.14)
                ctx.fill(path, with: .color(base.opacity(alpha)))
                ctx.stroke(path, with: .color(base.opacity(target ? 0.95 : 0.8)), lineWidth: target ? 2 : 1.4)
            } else {
                if isActive {
                    let glow = rect.insetBy(dx: -4, dy: -4)
                    ctx.fill(Path(roundedRect: glow, cornerRadius: radius + 4, style: .continuous), with: .color(base.opacity(0.25)))
                }
                let top = isActive ? Color.white.opacity(0.95) : base.opacity(black ? 0.78 : 0.95)
                let bottom = isActive ? base : base.opacity(black ? 0.6 : 0.75)
                ctx.fill(path, with: .linearGradient(Gradient(colors: [top, bottom]), startPoint: CGPoint(x: rect.midX, y: rect.minY), endPoint: CGPoint(x: rect.midX, y: rect.maxY)))
                ctx.stroke(path, with: .color(.white.opacity(isActive ? 0.7 : 0.18)), lineWidth: 0.8)
            }
            if names != .none, rect.height > 16, rect.width > 11 {
                let label = names.name(n.m)
                let size: CGFloat = min(11, rect.width * 0.55)
                ctx.draw(Text(label).font(.system(size: size, weight: .bold, design: .rounded))
                    .foregroundStyle(isUser ? base : Color.black.opacity(0.65)),
                         at: CGPoint(x: rect.midX, y: rect.maxY - 3), anchor: .bottom)
            }
        }

        // hit line
        ctx.fill(Path(CGRect(x: 0, y: rollH - 10, width: size.width, height: 10)),
                 with: .linearGradient(Gradient(colors: [.clear, Theme.accent.opacity(0.22)]), startPoint: CGPoint(x: 0, y: rollH - 10), endPoint: CGPoint(x: 0, y: rollH)))
        ctx.fill(Path(CGRect(x: 0, y: rollH - 1.5, width: size.width, height: 1.5)), with: .color(Theme.accent.opacity(0.65)))

        // glow above sounding keys
        for (m, h) in active {
            let x = geom.x(m), w = geom.w(m)
            let r = CGRect(x: x - w * 0.3, y: rollH - 34, width: w * 1.6, height: 34)
            ctx.fill(Path(ellipseIn: r), with: .radialGradient(Gradient(colors: [Theme.hand(h).opacity(0.55), .clear]),
                                                                center: CGPoint(x: r.midX, y: r.maxY), startRadius: 0, endRadius: 30))
        }

        drawKeyboard(&ctx, size, active: active, waitSet: waitSet, pulse: pulse)
    }

    private func keyColor(_ m: Int, active: [Int: Int], waitSet: Set<Int>, pulse: Double) -> (Color, Double)? {
        if let (t, ok) = model.flashes[m], now - t < 0.35 {
            return (ok ? Theme.good : Theme.wrong, 1 - (now - t) / 0.35 * 0.4)
        }
        if model.held[m] != nil { return (Theme.user, 1) }
        if let h = active[m] { return (Theme.hand(h), 1) }
        if waitSet.contains(m) { return (Theme.user, 0.35 + 0.4 * pulse) }
        return nil
    }

    private func drawKeyboard(_ ctx: inout GraphicsContext, _ size: CGSize, active: [Int: Int], waitSet: Set<Int>, pulse: Double) {
        let y0 = rollH
        ctx.fill(Path(CGRect(x: 0, y: y0, width: size.width, height: keyH)), with: .color(Color(white: 0.08)))
        let names = model.noteNames
        for m in geom.whites {
            let r = CGRect(x: geom.x(m) + 0.5, y: y0, width: geom.whiteW - 1, height: keyH - 1)
            let path = Path(roundedRect: r, cornerRadii: RectangleCornerRadii(bottomLeading: 5, bottomTrailing: 5), style: .continuous)
            if let (c, a) = keyColor(m, active: active, waitSet: waitSet, pulse: pulse) {
                ctx.fill(path, with: .color(.white))
                ctx.fill(path, with: .linearGradient(Gradient(colors: [c.opacity(a * 0.75), c.opacity(a)]), startPoint: CGPoint(x: 0, y: y0), endPoint: CGPoint(x: 0, y: y0 + keyH)))
            } else {
                ctx.fill(path, with: .linearGradient(Gradient(colors: [Color(white: 0.84), Color(white: 0.97), .white]), startPoint: CGPoint(x: 0, y: y0), endPoint: CGPoint(x: 0, y: y0 + keyH)))
            }
            let showLabel = names != .none || m % 12 == 0
            if showLabel, geom.whiteW > 9 {
                let text = names == .none ? NoteNames.latin.name(m, octave: true) : names.name(m, octave: m % 12 == 0)
                ctx.draw(Text(text).font(.system(size: min(10, geom.whiteW * 0.42), weight: .semibold, design: .rounded)).foregroundStyle(Color.black.opacity(0.4)),
                         at: CGPoint(x: r.midX, y: r.maxY - 5), anchor: .bottom)
            }
        }
        let bh = keyH * 0.62
        for m in geom.blacks {
            let r = CGRect(x: geom.x(m), y: y0, width: geom.w(m), height: bh)
            let path = Path(roundedRect: r, cornerRadii: RectangleCornerRadii(bottomLeading: 3.5, bottomTrailing: 3.5), style: .continuous)
            if let (c, a) = keyColor(m, active: active, waitSet: waitSet, pulse: pulse) {
                ctx.fill(path, with: .color(Color(white: 0.1)))
                ctx.fill(path, with: .linearGradient(Gradient(colors: [c.opacity(a * 0.7), c.opacity(a)]), startPoint: CGPoint(x: 0, y: y0), endPoint: CGPoint(x: 0, y: y0 + bh)))
            } else {
                ctx.fill(path, with: .linearGradient(Gradient(colors: [Color(white: 0.1), Color(white: 0.2), Color(white: 0.06)]), startPoint: CGPoint(x: 0, y: y0), endPoint: CGPoint(x: 0, y: y0 + bh)))
                let hl = CGRect(x: r.minX + r.width * 0.2, y: r.maxY - 7, width: r.width * 0.6, height: 4)
                ctx.fill(Path(roundedRect: hl, cornerRadius: 2), with: .color(.white.opacity(0.12)))
            }
        }
        ctx.fill(Path(CGRect(x: 0, y: y0, width: size.width, height: 3)), with: .linearGradient(Gradient(colors: [.black.opacity(0.6), .clear]), startPoint: CGPoint(x: 0, y: y0), endPoint: CGPoint(x: 0, y: y0 + 3)))
        #if os(macOS)
        if model.typingHints { drawTypingHints(&ctx, bh: bh) }
        #endif
    }

    #if os(macOS)
    /// Letters of the Mac keyboard on the keys they play.
    private func drawTypingHints(_ ctx: inout GraphicsContext, bh: CGFloat) {
        let y0 = rollH
        for (off, letter) in MacKeys.letters {
            let m = model.typingBase + off
            guard geom.contains(m) else { continue }
            let black = Piano.isBlack(m)
            let w = geom.w(m)
            guard w > 9 else { continue }
            let fs = min(12, w * 0.5)
            let center = CGPoint(x: geom.x(m) + w / 2, y: black ? y0 + bh - fs - 4 : y0 + bh + (keyH - bh) * 0.38)
            let box = CGRect(x: center.x - fs * 0.8, y: center.y - fs * 0.75, width: fs * 1.6, height: fs * 1.5)
            ctx.fill(Path(roundedRect: box, cornerRadius: 4, style: .continuous), with: .color(black ? .white.opacity(0.12) : .black.opacity(0.07)))
            ctx.draw(Text(letter).font(.system(size: fs, weight: .bold, design: .rounded))
                .foregroundStyle(black ? Color.white.opacity(0.75) : Theme.accent.opacity(0.95)), at: center, anchor: .center)
        }
    }
    #endif
}
