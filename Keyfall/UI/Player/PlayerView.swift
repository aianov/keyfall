import SwiftUI

/// Loads a song and shows the practice screen.
struct PlayerScreen: View {
    let itemID: String
    let onClose: () -> Void
    @Environment(Library.self) private var library
    @State private var model: PlayerModel?
    @State private var renderer: ScoreRenderer?
    @State private var error: String?

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            if let model, let renderer {
                PlayerView(model: model, renderer: renderer) {
                    model.close()
                    onClose()
                }
            } else if let error {
                VStack(spacing: 16) {
                    Image(systemName: "exclamationmark.triangle.fill").font(.largeTitle).foregroundStyle(Theme.left)
                    Text(error).multilineTextAlignment(.center)
                    Button("Назад") { onClose() }.buttonStyle(.glass)
                }
                .padding(30)
            } else {
                ProgressView().controlSize(.large)
            }
        }
        .task {
            guard model == nil, let item = library.item(itemID) else { return }
            do {
                let song = try await library.loadSong(item)
                SoundBank.shared.start()
                renderer = ScoreRenderer(song: song)
                model = PlayerModel(item: library.item(itemID) ?? item, song: song, library: library)
            } catch {
                self.error = "Не получилось открыть песню. \(error.localizedDescription)"
            }
        }
        .onAppear { ScreenAwake.set(true) }
        .onDisappear { ScreenAwake.set(false) }
        .practiceChrome()
    }
}

struct PlayerView: View {
    @Bindable var model: PlayerModel
    let renderer: ScoreRenderer
    let close: () -> Void

    var body: some View {
        GeometryReader { geo in
            let landscape = geo.size.width > geo.size.height
            ZStack {
                if landscape { landscapeLayout(geo) } else { portraitLayout(geo) }
                if let t = model.toast {
                    VStack {
                        ToastView(text: t).padding(.top, landscape ? (model.showSheet && renderer.hasScore ? 160 : 120) : 160)
                        Spacer()
                    }
                    .allowsHitTesting(false)
                }
            }
            .sheet(isPresented: Binding(get: { model.showPanel && !landscape }, set: { if !$0 { model.showPanel = false } })) {
                PracticePanel(model: model, onClose: { model.showPanel = false }, onOpenScore: renderer.hasScore ? { model.showPanel = false; model.showScore = true } : nil)
                    .panelDetents()
            }
            #if os(iOS)
            .fullScreenCover(isPresented: $model.showScore) {
                ScoreSheetView(model: model, renderer: renderer)
            }
            #else
            .overlay {
                if model.showScore {
                    ScoreSheetView(model: model, renderer: renderer)
                        .transition(.opacity)
                }
            }
            #endif
        }
        .background(Theme.bg.ignoresSafeArea())
        #if os(macOS)
        .modifier(MacKeysModifier(model: model, close: close))
        #endif
    }

    // MARK: landscape

    private func landscapeLayout(_ geo: GeometryProxy) -> some View {
        let showRibbon = model.showSheet && renderer.hasScore
        return ZStack(alignment: .top) {
            VStack(spacing: 6) {
                HStack(spacing: 10) {
                    backButton
                    if showRibbon {
                        SheetRibbonView(model: model, renderer: renderer)
                            .frame(height: 84)
                            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    } else {
                        titleBlock
                        Spacer()
                    }
                    if renderer.hasScore {
                        GlassIconButton(symbol: "doc.richtext", size: 40) { model.showScore = true }
                    }
                }
                .padding(.horizontal, 4)
                .padding(.top, 6)

                FallingNotesView(model: model, keyboardFraction: 0.27)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .ignoresSafeArea(edges: .bottom)
            }

            HStack(alignment: .top) {
                ScoreChip(model: model)
                Spacer()
                ControlCapsule(model: model, compact: false)
                Spacer()
                if showRibbon { MeasureLabel(model: model).padding(.horizontal, 12).padding(.vertical, 8).glassEffect(.regular, in: Capsule()) }
            }
            .padding(.top, showRibbon ? 102 : 64)
            .padding(.horizontal, 10)

            StatusOverlay(model: model)
                .frame(maxHeight: .infinity)
                .padding(.bottom, geo.size.height * 0.2)
                .allowsHitTesting(false)

            if model.showPanel {
                HStack {
                    Spacer()
                    PracticePanel(model: model, onClose: { withAnimation(.spring(duration: 0.4)) { model.showPanel = false } },
                                  onOpenScore: renderer.hasScore ? { model.showScore = true } : nil)
                        .frame(width: min(380, geo.size.width * 0.46))
                        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
                        .padding(.vertical, 6)
                }
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
    }

    // MARK: portrait

    private func portraitLayout(_ geo: GeometryProxy) -> some View {
        let showRibbon = model.showSheet && renderer.hasScore
        return VStack(spacing: 10) {
            HStack(spacing: 10) {
                backButton
                titleBlock
                Spacer()
                if renderer.hasScore {
                    GlassIconButton(symbol: "doc.richtext", size: 40) { model.showScore = true }
                }
            }
            .padding(.horizontal, 14)

            if showRibbon {
                SheetRibbonView(model: model, renderer: renderer)
                    .frame(height: min(150, geo.size.height * 0.17))
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .padding(.horizontal, 10)
            }

            ZStack(alignment: .top) {
                FallingNotesView(model: model, keyboardFraction: 0.2)
                HStack {
                    ScoreChip(model: model)
                    Spacer()
                }
                .padding(10)
                StatusOverlay(model: model)
                    .frame(maxHeight: .infinity)
                    .allowsHitTesting(false)
            }

            ControlCapsule(model: model, compact: true)
                .padding(.bottom, 4)
        }
    }

    private var backButton: some View {
        GlassIconButton(symbol: "chevron.left", size: 40) { close() }
    }

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(model.item.info.title).font(.system(size: 16, weight: .bold)).lineLimit(1)
            MeasureLabel(model: model).foregroundStyle(.secondary)
        }
    }
}
