import SwiftUI

/// Floating glass transport: restart, step, play, speed, hands, wait, loop, practice panel.
struct ControlCapsule: View {
    @Bindable var model: PlayerModel
    var compact: Bool

    private var size: CGFloat { compact ? 40 : 42 }

    var body: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: compact ? 6 : 8) {
                HStack(spacing: 0) {
                    if !compact {
                        button("backward.end.fill") { model.restart() }
                    }
                    button("backward.fill") { model.step(-1) }
                    Button {
                        model.togglePlay()
                    } label: {
                        Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 19, weight: .bold))
                            .foregroundStyle(.black.opacity(0.85))
                            .contentTransition(.symbolEffect(.replace))
                            .frame(width: size + 8, height: size)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.tint(Theme.accent).interactive(), in: Capsule())
                    button("forward.fill") { model.step(1) }
                }
                .padding(3)
                .glassEffect(.regular, in: Capsule())

                speedMenu
                handsMenu

                GlassIconButton(symbol: "hourglass", active: model.wait, tint: Theme.user, size: size) {
                    model.wait.toggle()
                    model.flash(model.wait ? "Жду твоих нажатий" : "Играю не дожидаясь")
                    if model.wait && model.hands == .listen { model.hands = .right }
                }
                GlassIconButton(symbol: model.loopOn && model.strictLoop && model.hands != .listen ? "repeat.1" : "repeat",
                                active: model.loopOn, tint: Theme.left, size: size) {
                    model.toggleLoop()
                }
                .contextMenu {
                    Button { model.loopCurrentMeasure() } label: { Label("Повторять этот такт", systemImage: "scope") }
                    Button { model.loopHere(span: 4) } label: { Label("Повторять 4 такта отсюда", systemImage: "arrow.right.to.line") }
                    Divider()
                    Toggle("Строгий повтор", isOn: $model.strictLoop)
                }
                GlassIconButton(symbol: "slider.horizontal.3", active: model.showPanel, tint: .white, size: size) {
                    withAnimation(.spring(duration: 0.4)) { model.showPanel.toggle() }
                }
            }
        }
    }

    private func button(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: size - 4, height: size)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var speedMenu: some View {
        Menu {
            ForEach([0.5, 0.6, 0.7, 0.8, 0.9, 1.0, 1.1, 1.25], id: \.self) { r in
                Button {
                    model.rate = r
                } label: {
                    if abs(model.rate - r) < 0.001 { Label(r.percentText, systemImage: "checkmark") } else { Text(r.percentText) }
                }
            }
            Divider()
            Toggle("Разгон по кругу", isOn: $model.trainer)
        } label: {
            Text(model.rate.percentText)
                .font(.system(size: 15, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white)
                .frame(minWidth: compact ? 50 : 58, minHeight: size)
                .padding(.horizontal, 6)
                .contentShape(Capsule())
        }
        .glassEffect(.regular.interactive(), in: Capsule())
    }

    private var handsMenu: some View {
        Menu {
            Picker("Кто играет", selection: $model.hands) {
                ForEach(HandMode.allCases) { h in
                    Label(h.longTitle, systemImage: h.symbol).tag(h)
                }
            }
        } label: {
            HandsBadge(mode: model.hands)
                .frame(minWidth: size, minHeight: size)
                .padding(.horizontal, model.hands == .listen ? 0 : 6)
                .contentShape(Capsule())
        }
        .glassEffect(model.hands == .listen ? .regular.interactive() : .regular.tint(Theme.user.opacity(0.6)).interactive(), in: Capsule())
    }
}

struct HandsBadge: View {
    let mode: HandMode
    var body: some View {
        HStack(spacing: 4) {
            switch mode {
            case .listen:
                Image(systemName: "headphones")
            case .right:
                Image(systemName: "hand.raised.fill")
                Text("П")
            case .left:
                Image(systemName: "hand.raised.fill").scaleEffect(x: -1)
                Text("Л")
            case .both:
                Image(systemName: "hands.clap.fill")
            }
        }
        .font(.system(size: 15, weight: .bold, design: .rounded))
        .foregroundStyle(.white)
    }
}

/// Small live line: measure number, accuracy, waiting hint, count in.
struct StatusOverlay: View {
    let model: PlayerModel

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.1)) { _ in
            let snap = model.playback.snapshot()
            ZStack {
                if snap.countdown > 0 {
                    Text("\(snap.countdown)")
                        .font(.system(size: 64, weight: .heavy, design: .rounded))
                        .foregroundStyle(.white)
                        .frame(width: 110, height: 110)
                        .glassEffect(.regular, in: Circle())
                        .transition(.scale.combined(with: .opacity))
                } else if snap.frozen {
                    Label("Нажми подсвеченные клавиши", systemImage: "hand.tap.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .glassEffect(.regular.tint(Theme.user.opacity(0.35)), in: Capsule())
                        .transition(.opacity)
                }
            }
            .animation(.spring(duration: 0.3), value: snap.countdown)
            .animation(.easeInOut(duration: 0.2), value: snap.frozen)
        }
    }
}

struct MeasureLabel: View {
    let model: PlayerModel
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.15)) { _ in
            let n = model.song.measureNumber(at: model.playback.currentBeat + 0.0001)
            HStack(spacing: 6) {
                Text("Такт \(n)").monospacedDigit()
                Text("из \(model.song.measureCount)").foregroundStyle(.secondary)
            }
            .font(.system(size: 13, weight: .semibold, design: .rounded))
        }
    }
}

struct ScoreChip: View {
    let model: PlayerModel
    var body: some View {
        if model.hands != .listen, model.hits + model.misses > 0 {
            HStack(spacing: 10) {
                Label("\(model.hits)", systemImage: "checkmark").foregroundStyle(Theme.good)
                Label("\(model.misses)", systemImage: "xmark").foregroundStyle(Theme.wrong)
                if let a = model.accuracy { Text("\(a)%").foregroundStyle(.white) }
            }
            .font(.system(size: 13, weight: .bold, design: .rounded))
            .monospacedDigit()
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .glassEffect(.regular.interactive(), in: Capsule())
            .onTapGesture { model.resetScore() }
        }
    }
}

struct ToastView: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 15, weight: .semibold))
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .glassEffect(.regular, in: Capsule())
            .transition(.move(edge: .top).combined(with: .opacity))
    }
}
