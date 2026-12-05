import SwiftUI

/// Song cover: a mesh gradient in the song's color with a little piano roll of its first bars.
struct CoverView: View {
    let info: SongInfo
    var cornerRadius: CGFloat = 22

    var body: some View {
        ZStack {
            MeshGradient(width: 3, height: 3, points: [
                [0, 0], [0.5, 0], [1, 0],
                [0, 0.5], [0.55, 0.45], [1, 0.5],
                [0, 1], [0.5, 1], [1, 1],
            ], colors: Theme.cover(info.hue))
            if let s = info.summary, !s.preview.isEmpty {
                Canvas { ctx, size in
                    let lo = Double(s.preview.map { Int($0[1]) }.min() ?? 40) - 2
                    let hi = Double(s.preview.map { Int($0[1]) }.max() ?? 80) + 2
                    let span = max(1, s.preview.map { $0[0] + $0[2] }.max() ?? 1)
                    let h = size.height * 0.62, top = size.height * 0.16
                    for p in s.preview {
                        let x = CGFloat(p[0] / span) * size.width
                        let w = max(2, CGFloat(p[2] / span) * size.width - 1)
                        let y = top + h - CGFloat((p[1] - lo) / (hi - lo)) * h
                        let r = CGRect(x: x, y: y - 1.6, width: w, height: 3.2)
                        ctx.fill(Path(roundedRect: r, cornerRadius: 1.6), with: .color(.white.opacity(p[3] == 0 ? 0.85 : 0.5)))
                    }
                }
                .blendMode(.plusLighter)
                .opacity(0.85)
            } else {
                Image(systemName: "music.quarternote.3")
                    .font(.system(size: 40, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.7))
            }
            LinearGradient(colors: [.clear, .black.opacity(0.35)], startPoint: .center, endPoint: .bottom)
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

struct ProgressRing: View {
    let value: Double
    var size: CGFloat = 26
    var body: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.2), lineWidth: 3)
            Circle().trim(from: 0, to: max(0.02, value)).stroke(Theme.accent, style: StrokeStyle(lineWidth: 3, lineCap: .round)).rotationEffect(.degrees(-90))
        }
        .frame(width: size, height: size)
    }
}

struct SongCard: View {
    let item: SongItem
    let busy: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .bottomLeading) {
                CoverView(info: item.info)
                    .aspectRatio(1.2, contentMode: .fit)
                    .overlay {
                        if !item.isReady {
                            RoundedRectangle(cornerRadius: 22, style: .continuous)
                                .fill(.black.opacity(0.45))
                            StatusBadge(item: item, busy: busy)
                        }
                    }
                if item.isReady {
                    HStack {
                        if item.info.favorite {
                            Image(systemName: "heart.fill").font(.system(size: 12, weight: .bold)).foregroundStyle(.pink)
                                .frame(width: 28, height: 28).glassEffect(.regular, in: Circle())
                        }
                        Spacer()
                        if item.practice.seconds > 30 { ProgressRing(value: item.progress) }
                    }
                    .padding(9)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(item.info.title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                Text(item.info.artist.isEmpty ? " " : item.info.artist).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
                Text(detail).font(.system(size: 11, weight: .medium)).foregroundStyle(.tertiary).lineLimit(1)
            }
            .padding(.horizontal, 4)
        }
        .contentShape(Rectangle())
    }

    private var detail: String {
        guard let s = item.info.summary, item.isReady else {
            return item.info.source == .pdf ? "PDF" : "MIDI"
        }
        var parts = ["\(s.measures) \(ruCount(s.measures, "такт", "такта", "тактов"))", s.seconds.clockText]
        if item.practice.seconds > 30 { parts.append(item.practice.seconds.minutesText) }
        return parts.joined(separator: " · ")
    }
}

struct StatusBadge: View {
    let item: SongItem
    let busy: Bool
    var body: some View {
        VStack(spacing: 8) {
            if busy || item.info.status == .converting {
                ProgressView().tint(.white)
                Text("Разбираю ноты").font(.caption.weight(.semibold))
            } else if item.info.status == .failed {
                Image(systemName: "wand.and.stars").font(.title2)
                Text("Ждёт разбора").font(.caption.weight(.semibold))
            } else {
                Image(systemName: "clock").font(.title2)
                Text("Ждёт разбора").font(.caption.weight(.semibold))
            }
        }
        .foregroundStyle(.white)
        .padding(12)
    }
}
