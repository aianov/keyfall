import SwiftUI
import UniformTypeIdentifiers

struct OnboardingView: View {
    @Environment(Library.self) private var library
    @State private var pickingFolder = false
    @State private var appear = false

    var body: some View {
        ZStack {
            AppBackground()
            FallingDecor().opacity(0.55).ignoresSafeArea()
            ScrollView {
                VStack(spacing: 26) {
                    Spacer(minLength: 40)
                    Image(systemName: "pianokeys")
                        .font(.system(size: 54, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                        .frame(width: 112, height: 112)
                        .glassEffect(.regular.tint(Theme.accent.opacity(0.25)), in: RoundedRectangle(cornerRadius: 30, style: .continuous))
                        .scaleEffect(appear ? 1 : 0.7)
                        .opacity(appear ? 1 : 0)
                    VStack(spacing: 10) {
                        Text("Keyfall").font(.system(size: 40, weight: .heavy, design: .rounded))
                        Text("Твои ноты падают на клавиши и звучат. Учи по кусочку, медленно, одной рукой, с повтором и ожиданием.")
                            .font(.body).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                    VStack(alignment: .leading, spacing: 14) {
                        Text("Где хранить библиотеку").font(.headline)
                        #if os(macOS)
                        Text("Лучше всего папка Keyfall в iCloud Drive. Если на iPhone выбрать ту же папку, песни, практика и сохранённые моменты будут общими.")
                            .font(.subheadline).foregroundStyle(.secondary)
                        Button {
                            Task { if await library.useICloudDrive() { library.finishOnboarding() } }
                        } label: {
                            Label("Папка Keyfall в iCloud Drive", systemImage: "icloud").frame(maxWidth: .infinity).padding(.vertical, 6)
                        }
                        .buttonStyle(.glassProminent)
                        .tint(Theme.accent)
                        .disabled(AppPaths.iCloudDrive == nil)
                        Button { pickingFolder = true } label: {
                            Label("Выбрать другую папку", systemImage: "folder").frame(maxWidth: .infinity).padding(.vertical, 4)
                        }
                        .buttonStyle(.glass)
                        #else
                        Text("Лучше всего папка в iCloud Drive. Тогда песни, практика и сохранённые моменты останутся, даже если удалить приложение, и их будет видно на Mac.")
                            .font(.subheadline).foregroundStyle(.secondary)
                        Button { pickingFolder = true } label: {
                            Label("Выбрать папку в iCloud Drive", systemImage: "icloud").frame(maxWidth: .infinity).padding(.vertical, 6)
                        }
                        .buttonStyle(.glassProminent)
                        .tint(Theme.accent)
                        Text("В окне выбора открой iCloud Drive, создай папку Keyfall и нажми Открыть.")
                            .font(.caption).foregroundStyle(.secondary)
                        #endif
                        Button { library.finishOnboarding() } label: {
                            Text("Пока хранить в приложении").frame(maxWidth: .infinity).padding(.vertical, 4)
                        }
                        .buttonStyle(.glass)
                    }
                    .padding(20)
                    .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 30, style: .continuous))
                    Spacer(minLength: 20)
                }
                .padding(.horizontal, 22)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
        }
        .fileImporter(isPresented: $pickingFolder, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result {
                Task {
                    await library.useFolder(url)
                    library.finishOnboarding()
                }
            }
        }
        .onAppear { withAnimation(.spring(duration: 0.8).delay(0.1)) { appear = true } }
    }
}

/// Soft falling bars behind the welcome screen.
struct FallingDecor: View {
    var body: some View {
        TimelineView(.animation) { tl in
            Canvas { ctx, size in
                let t = tl.date.timeIntervalSinceReferenceDate
                let lanes = 18
                for i in 0..<lanes {
                    let seed = Double((i * 7919) % 101) / 101
                    let speed = 40 + seed * 60
                    let len = 40 + seed * 120
                    let x = CGFloat(i) / CGFloat(lanes) * size.width + 4
                    let cycle = Double(size.height) + len
                    let y = CGFloat((t * speed + seed * 900).truncatingRemainder(dividingBy: cycle)) - CGFloat(len)
                    let color = i % 3 == 0 ? Theme.left : Theme.right
                    let r = CGRect(x: x, y: y, width: size.width / CGFloat(lanes) - 8, height: CGFloat(len))
                    ctx.fill(Path(roundedRect: r, cornerRadius: 6), with: .color(color.opacity(0.16)))
                }
            }
        }
    }
}
