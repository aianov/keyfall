import SwiftUI

/// The whole score page by page. Tap a measure to jump there, or pick two measures to repeat.
struct ScoreSheetView: View {
    let model: PlayerModel
    let renderer: ScoreRenderer
    @Environment(\.displayScale) private var displayScale
    @State private var picking = false
    @State private var pickStart: Int?

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                let width = min(geo.size.width - 24, 900)
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 14) {
                            ForEach(1...max(1, renderer.pageCount), id: \.self) { p in
                                PageView(model: model, renderer: renderer, page: p, width: width, picking: picking, pickStart: pickStart) { n in
                                    tapped(n)
                                }
                                .id(p)
                            }
                        }
                        .padding(.vertical, 12)
                        .frame(maxWidth: .infinity)
                    }
                    .onAppear {
                        let mi = model.song.measureIndex(at: model.playback.currentBeat)
                        if let p = model.song.measures[safe: mi]?.page { proxy.scrollTo(p, anchor: .top) }
                    }
                }
            }
            .background(Color(white: 0.11))
            .navigationTitle(model.item.info.title)
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .barLeading) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .keyboardShortcut(.cancelAction)
                }
                ToolbarItem(placement: .barTrailing) {
                    Button {
                        picking.toggle()
                        pickStart = nil
                    } label: {
                        Label(picking ? "Отмена" : "Выбрать повтор", systemImage: "repeat")
                    }
                    .tint(picking ? Theme.left : nil)
                }
            }
            .safeAreaInset(edge: .bottom) {
                if picking {
                    Text(pickStart == nil ? "Нажми первый такт повтора" : "Теперь последний такт")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .glassEffect(.regular.tint(Theme.left.opacity(0.4)), in: Capsule())
                        .padding(.bottom, 8)
                }
            }
        }
    }

    private func dismiss() {
        withAnimation(.easeInOut(duration: 0.2)) { model.showScore = false }
    }

    private func tapped(_ n: Int) {
        if picking {
            if let a = pickStart {
                model.setLoop(from: a, to: n)
                picking = false
                pickStart = nil
                dismiss()
            } else {
                pickStart = n
            }
        } else {
            model.seek(measure: n)
            dismiss()
        }
    }
}

private struct PageView: View {
    let model: PlayerModel
    let renderer: ScoreRenderer
    let page: Int
    let width: CGFloat
    let picking: Bool
    let pickStart: Int?
    let onTap: (Int) -> Void
    @Environment(\.displayScale) private var displayScale
    @State private var image: CGImage?

    var body: some View {
        let ps = renderer.pageSize
        let k = width / ps.width
        let height = ps.height * k
        ZStack(alignment: .topLeading) {
            Color.white
            if let image {
                Image(decorative: image, scale: displayScale).resizable().interpolation(.high)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            TimelineView(.periodic(from: .now, by: 0.2)) { _ in
                let cur = model.song.measureNumber(at: model.playback.currentBeat + 0.0001)
                ZStack(alignment: .topLeading) {
                    ForEach(model.song.measures.filter { $0.page == page }, id: \.n) { m in
                        if let b = m.box, b.count == 4 {
                            let r = CGRect(x: b[0] * k, y: b[1] * k, width: (b[2] - b[0]) * k, height: (b[3] - b[1]) * k)
                            let inLoop = model.loopOn && m.n >= model.loopFrom && m.n <= model.loopTo
                            RoundedRectangle(cornerRadius: 5)
                                .fill(fill(m.n, cur: cur, inLoop: inLoop))
                                .overlay(RoundedRectangle(cornerRadius: 5).stroke(m.n == cur ? Theme.accent : .clear, lineWidth: 2))
                                .frame(width: r.width, height: r.height)
                                .offset(x: r.minX, y: r.minY)
                                .contentShape(Rectangle())
                                .onTapGesture { onTap(m.n) }
                        }
                    }
                }
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .shadow(color: .black.opacity(0.4), radius: 8, y: 3)
        .task(id: width) { image = await renderer.page(page, width: width, screenScale: displayScale) }
    }

    private func fill(_ n: Int, cur: Int, inLoop: Bool) -> Color {
        if picking, n == pickStart { return Theme.left.opacity(0.35) }
        if n == cur { return Theme.accent.opacity(0.18) }
        if inLoop { return Theme.left.opacity(0.14) }
        return Color.white.opacity(0.001)
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { i >= 0 && i < count ? self[i] : nil }
}
