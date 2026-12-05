#if os(macOS)
import SwiftUI
import AppKit

/// The Mac keyboard during practice: letter rows play piano keys, other keys drive the player.
/// Works by physical key position, so the Russian layout plays the same notes.
@MainActor
final class MacKeys {
    /// Key code to semitones above the lowest C, the GarageBand musical typing layout.
    static let offsets: [UInt16: Int] = [
        0: 0, 13: 1, 1: 2, 14: 3, 2: 4, 3: 5, 17: 6, 5: 7, 16: 8, 4: 9, 32: 10, 38: 11,
        40: 12, 31: 13, 37: 14, 35: 15, 41: 16, 39: 17,
    ]
    static let letters: [Int: String] = [
        0: "A", 1: "W", 2: "S", 3: "E", 4: "D", 5: "F", 6: "T", 7: "G", 8: "Y", 9: "H", 10: "U", 11: "J",
        12: "K", 13: "O", 14: "L", 15: "P", 16: ";", 17: "'",
    ]

    enum Code {
        static let space: UInt16 = 49, left: UInt16 = 123, right: UInt16 = 124, down: UInt16 = 125, up: UInt16 = 126
        static let z: UInt16 = 6, x: UInt16 = 7, r: UInt16 = 15, tab: UInt16 = 48, escape: UInt16 = 53
        static let returnKey: UInt16 = 36, one: UInt16 = 18, two: UInt16 = 19, three: UInt16 = 20, four: UInt16 = 21, q: UInt16 = 12
    }

    weak var model: PlayerModel?
    var close: (() -> Void)?
    private var monitor: Any?
    private var resign: NSObjectProtocol?
    private var down: [UInt16: Int] = [:]

    func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] e in
            let key = Key(code: e.keyCode, up: e.type == .keyUp, repeated: e.type == .keyDown && e.isARepeat,
                          plain: e.modifierFlags.intersection([.command, .control, .option]).isEmpty)
            let used = MainActor.assumeIsolated { self?.handle(key) ?? false }
            return used ? nil : e
        }
        resign = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.releaseAll() }
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        if let resign { NotificationCenter.default.removeObserver(resign) }
        monitor = nil
        resign = nil
        releaseAll()
    }

    private func releaseAll() {
        guard let model else { down.removeAll(); return }
        for m in down.values { model.release(m) }
        down.removeAll()
        model.setSustain(false)
    }

    private struct Key: Sendable {
        let code: UInt16
        let up: Bool
        let repeated: Bool
        let plain: Bool
    }

    /// True when the key was used.
    private func handle(_ e: Key) -> Bool {
        guard let model else { return false }
        if !e.plain { return false }
        if let r = NSApp.keyWindow?.firstResponder, r is NSText { return false }
        let code = e.code

        if e.up {
            if let m = down.removeValue(forKey: code) {
                model.release(m)
                return true
            }
            if code == Code.tab {
                model.setSustain(false)
                return true
            }
            return MacKeys.offsets[code] != nil
        }

        if let off = MacKeys.offsets[code] {
            if e.repeated || down[code] != nil { return true }
            let m = model.typingBase + off
            down[code] = m
            model.press(m, velocity: 0.72, source: .keys)
            return true
        }

        if model.showScore && code != Code.space {
            if code == Code.escape {
                withAnimation(.easeInOut(duration: 0.2)) { model.showScore = false }
                return true
            }
            return false
        }

        switch code {
        case Code.space:
            if !e.repeated { model.togglePlay() }
        case Code.left:
            model.step(-1)
        case Code.right:
            model.step(1)
        case Code.up, Code.down:
            let d = code == Code.up ? 0.05 : -0.05
            model.rate = max(0.25, min(1.5, ((model.rate + d) * 100).rounded() / 100))
            model.flash("Скорость \(model.rate.percentText)")
        case Code.z, Code.x:
            if e.repeated { return true }
            releaseAll()
            let next = model.typingBase + (code == Code.z ? -12 : 12)
            model.typingBase = max(24, min(96, next))
            model.flash("Клавиши A и K теперь \(NoteNames.latin.name(model.typingBase, octave: true)) и \(NoteNames.latin.name(model.typingBase + 12, octave: true))")
        case Code.r:
            if !e.repeated { model.toggleLoop() }
        case Code.q:
            if !e.repeated {
                model.wait.toggle()
                if model.wait && model.hands == .listen { model.hands = .right }
                model.flash(model.wait ? "Жду твоих нажатий" : "Играю не дожидаясь")
            }
        case Code.one, Code.two, Code.three, Code.four:
            let modes: [UInt16: HandMode] = [Code.one: .listen, Code.two: .right, Code.three: .left, Code.four: .both]
            if let h = modes[code] {
                model.hands = h
                model.flash(h.longTitle)
            }
        case Code.returnKey:
            model.restart()
        case Code.tab:
            if !e.repeated { model.setSustain(true) }
        case Code.escape:
            if model.showPanel {
                withAnimation(.spring(duration: 0.4)) { model.showPanel = false }
            } else {
                close?()
            }
        default:
            return false
        }
        return true
    }
}

/// Turns the Mac keyboard on while the practice screen is shown.
struct MacKeysModifier: ViewModifier {
    let model: PlayerModel
    let close: () -> Void
    @State private var keys = MacKeys()

    func body(content: Content) -> some View {
        content
            .onAppear {
                keys.model = model
                keys.close = close
                keys.start()
            }
            .onDisappear { keys.stop() }
    }
}

/// What every key does, for the practice panel.
struct MacKeysCard: View {
    @Bindable var model: PlayerModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Клавиатура Mac", systemImage: "keyboard")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)
            Text("Ряд A S D F G H J K L играет белые клавиши, W E T Y U O P чёрные. Раскладка не важна.")
                .font(.footnote)
            HStack {
                Text("A это \(NoteNames.latin.name(model.typingBase, octave: true))").font(.subheadline.weight(.semibold))
                Spacer()
                Button { model.typingBase = max(24, model.typingBase - 12) } label: { Text("Z  ниже") }
                Button { model.typingBase = min(96, model.typingBase + 12) } label: { Text("X  выше") }
            }
            .buttonStyle(.glass)
            Toggle("Буквы на клавишах", isOn: $model.typingHints)
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
                row("Пробел", "играть и пауза")
                row("← →", "такт назад и вперёд")
                row("↑ ↓", "скорость")
                row("R", "повтор этого такта")
                row("Q", "ждать меня")
                row("1 2 3 4", "слушать, правая, левая, обе")
                row("Tab", "педаль, пока держишь")
                row("Return", "в начало")
                row("Esc", "закрыть панель или выйти")
            }
            .font(.footnote)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func row(_ key: String, _ action: String) -> some View {
        GridRow {
            Text(key)
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .padding(.horizontal, 7).padding(.vertical, 3)
                .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            Text(action).foregroundStyle(.secondary)
        }
    }
}
#endif
