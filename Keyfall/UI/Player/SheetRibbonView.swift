import SwiftUI

/// The printed score as one endless line that scrolls with the music.
/// Tap a measure to jump, drag to scroll through the song, hold and drag to choose measures to repeat.
struct SheetRibbonView: View {
    let model: PlayerModel
    let renderer: ScoreRenderer

    @Environment(\.displayScale) private var displayScale
    @State private var scroll = RibbonScroll()
    @State private var dragStartX: CGFloat?
    @State private var selecting: (Int, Int)?

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let inkH = size.height - 8
            let layout = RibbonLayout(song: model.song, k: renderer.scale(forHeight: inkH))
            TimelineView(.animation(minimumInterval: model.isPlaying ? nil : 1.0 / 30)) { tl in
                Canvas { ctx, sz in
                    MainActor.assumeIsolated {
                        drawRibbon(&ctx, sz, layout: layout, inkH: inkH, now: tl.date.timeIntervalSinceReferenceDate)
                    }
                }
            }
            .contentShape(Rectangle())
            .gesture(selectGesture(layout: layout, width: size.width).exclusively(before: scrubGesture(layout: layout, width: size.width)))
            .simultaneousGesture(SpatialTapGesture().onEnded { v in
                let x = scroll.offset + v.location.x
                if let n = layout.measure(atX: x, song: model.song) { model.seek(measure: n) }
            })
            .onAppear { renderer.prepareSystems(height: inkH, screenScale: displayScale) }
            .onChange(of: inkH) { _, h in renderer.prepareSystems(height: h, screenScale: displayScale) }
        }
    }

    private var anchor: CGFloat { 0.3 }

    private func drawRibbon(_ ctx: inout GraphicsContext, _ size: CGSize, layout: RibbonLayout, inkH: CGFloat, now: Double) {
        let song = model.song
        let beat = model.playback.currentBeat
        let headX = layout.x(beat: beat, song: song) ?? 0
        let target = headX - size.width * anchor
        if dragStartX == nil {
            scroll.follow(target, now: now)
        }
        let off = scroll.offset
        let top: CGFloat = 4

        // loop measures
        if model.loopOn || selecting != nil {
            let (a, b) = selecting.map { (min($0.0, $0.1), max($0.0, $0.1)) } ?? (model.loopFrom, model.loopTo)
            for n in a...b {
                guard let (x0, x1) = layout.measureSpan(n - 1, song: song) else { continue }
                let r = CGRect(x: x0 - off, y: top, width: x1 - x0, height: inkH)
                guard r.maxX > 0, r.minX < size.width else { continue }
                ctx.fill(Path(roundedRect: r, cornerRadius: 6), with: .color(Theme.left.opacity(selecting == nil ? 0.13 : 0.22)))
            }
        }

        // current measure
        let mi = song.measureIndex(at: beat + 0.0001)
        if let (x0, x1) = layout.measureSpan(mi, song: song) {
            let r = CGRect(x: x0 - off, y: top, width: x1 - x0, height: inkH)
            ctx.fill(Path(roundedRect: r, cornerRadius: 7), with: .color(Theme.accent.opacity(0.12)))
            ctx.stroke(Path(roundedRect: r, cornerRadius: 7), with: .color(Theme.accent.opacity(0.45)), lineWidth: 1)
        }

        // ink
        for s in song.systems {
            let x = layout.offsets[s.id] - off
            let w = layout.widths[s.id]
            guard x + w > 0, x < size.width else { continue }
            if let img = renderer.systemImages[s.id] {
                let r = CGRect(x: x, y: top, width: w, height: inkH)
                ctx.opacity = 0.92
                ctx.draw(Image(decorative: img, scale: 1), in: r)
                ctx.opacity = 1
            } else {
                ctx.fill(Path(roundedRect: CGRect(x: x, y: top + inkH * 0.3, width: w, height: inkH * 0.4), cornerRadius: 8), with: .color(.white.opacity(0.05)))
            }
            if s.id > 0 {
                let sx = x - layout.gap / 2
                ctx.fill(Path(CGRect(x: sx - 0.5, y: top + inkH * 0.2, width: 1, height: inkH * 0.6)), with: .color(.white.opacity(0.12)))
            }
        }

        // playhead
        let px = headX - off
        ctx.fill(Path(roundedRect: CGRect(x: px - 1.25, y: top - 1, width: 2.5, height: inkH + 2), cornerRadius: 1.25), with: .color(Theme.accent))
        ctx.fill(Path(ellipseIn: CGRect(x: px - 4, y: top - 3, width: 8, height: 8)), with: .color(Theme.accent))

        // edge fades
        let fade: CGFloat = 26
        ctx.fill(Path(CGRect(x: 0, y: 0, width: fade, height: size.height)),
                 with: .linearGradient(Gradient(colors: [Color.black.opacity(0.55), .clear]), startPoint: .zero, endPoint: CGPoint(x: fade, y: 0)))
        ctx.fill(Path(CGRect(x: size.width - fade, y: 0, width: fade, height: size.height)),
                 with: .linearGradient(Gradient(colors: [.clear, Color.black.opacity(0.55)]), startPoint: CGPoint(x: size.width - fade, y: 0), endPoint: CGPoint(x: size.width, y: 0)))
    }

    private func scrubGesture(layout: RibbonLayout, width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 6)
            .onChanged { v in
                if dragStartX == nil {
                    if model.isPlaying { model.pause() }
                    dragStartX = scroll.offset
                }
                let off = (dragStartX ?? 0) - v.translation.width
                scroll.offset = off
                if let b = layout.beat(atX: off + width * anchor, song: model.song) {
                    model.seek(beat: max(0, min(model.song.totalBeats, b)))
                }
            }
            .onEnded { _ in
                dragStartX = nil
                scroll.snap()
            }
    }

    private func selectGesture(layout: RibbonLayout, width: CGFloat) -> some Gesture {
        LongPressGesture(minimumDuration: 0.35)
            .sequenced(before: DragGesture(minimumDistance: 0))
            .onChanged { value in
                guard case .second(true, let drag) = value else { return }
                let x = scroll.offset + (drag?.location.x ?? 0)
                guard let n = layout.measure(atX: x, song: model.song) else { return }
                if let s = selecting {
                    selecting = (s.0, n)
                } else {
                    selecting = (n, n)
                    Haptics.tap()
                }
            }
            .onEnded { _ in
                if let s = selecting { model.setLoop(from: s.0, to: s.1) }
                selecting = nil
            }
    }
}

/// Smooth scroll position of the ribbon, eased towards the playhead every frame.
final class RibbonScroll {
    var offset: CGFloat = .nan
    private var last: Double = 0
    private var snapped = true

    func follow(_ target: CGFloat, now: Double) {
        if offset.isNaN || snapped {
            offset = target
            snapped = false
            last = now
            return
        }
        let dt = max(0, min(0.1, now - last))
        last = now
        let d = target - offset
        if abs(d) > 2000 { offset = target; return }
        offset += d * CGFloat(min(1, dt * 9))
    }

    func snap() { snapped = true }
}
