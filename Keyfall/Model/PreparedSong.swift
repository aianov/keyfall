import Foundation
import CoreGraphics

/// A song ready for the player: sorted notes, measure lookup, keyboard range, score systems.
final class PreparedSong {
    let data: SongData
    let notes: [Note]
    let measures: [Measure]
    let maxDur: Double
    let lo: Int
    let hi: Int
    let pdfURL: URL?
    let pedal: [(Double, Double)]
    let systems: [ScoreSystem]

    init(data: SongData, pdfURL: URL?) {
        self.data = data
        notes = data.notes.sorted { $0.t != $1.t ? $0.t < $1.t : $0.m < $1.m }
        measures = data.measures.sorted { $0.n < $1.n }
        maxDur = notes.map(\.d).max() ?? 4
        let mn = notes.map(\.m).min() ?? 48
        let mx = notes.map(\.m).max() ?? 84
        var a = mn - (mn % 12 + 12) % 12
        var b = mx + (11 - (mx % 12 + 12) % 12)
        if b - a < 35 { a -= 12; b += 12 }
        lo = max(21, a)
        hi = min(108, b)
        self.pdfURL = pdfURL
        pedal = (data.pedal ?? []).compactMap { $0.count == 2 ? ($0[0], $0[1]) : nil }.sorted { $0.0 < $1.0 }
        systems = pdfURL == nil ? [] : ScoreSystem.build(measures: data.measures)
    }

    var title: String { data.title }
    var tempo: Double { data.tempo }
    var totalBeats: Double { data.beats }
    var measureCount: Int { measures.count }

    /// Index into `measures` for a beat.
    func measureIndex(at beat: Double) -> Int {
        guard !measures.isEmpty else { return 0 }
        var lo = 0, hi = measures.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if measures[mid].t <= beat + 1e-6 { lo = mid } else { hi = mid - 1 }
        }
        return lo
    }

    func measureNumber(at beat: Double) -> Int {
        measures.isEmpty ? 1 : measures[measureIndex(at: beat)].n
    }

    func measure(_ n: Int) -> Measure? {
        let i = n - 1
        if i >= 0, i < measures.count, measures[i].n == n { return measures[i] }
        return measures.first { $0.n == n }
    }

    func start(of n: Int) -> Double { measure(n)?.t ?? 0 }
    func end(of n: Int) -> Double {
        guard let m = measure(n) else { return totalBeats }
        return m.t + m.len
    }

    /// First note index with t >= beat.
    func lowerBound(_ beat: Double) -> Int {
        var lo = 0, hi = notes.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if notes[mid].t < beat { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    func pedalDown(at beat: Double) -> Bool {
        for (a, b) in pedal {
            if a > beat { break }
            if beat >= a && beat < b { return true }
        }
        return false
    }

    /// Seconds of the song at 100 percent speed.
    var seconds: Double { totalBeats * 60 / max(tempo, 1) }
}

/// One line of the printed score (both staves), with the measures on it.
struct ScoreSystem: Identifiable {
    let id: Int
    let page: Int
    /// Rect on the page in PDF points, top left origin.
    let rect: CGRect
    let measureIndices: [Int]

    static func build(measures: [Measure]) -> [ScoreSystem] {
        var out: [ScoreSystem] = []
        var cur: (page: Int, rect: CGRect, idx: [Int])?
        for (i, m) in measures.enumerated() {
            guard let page = m.page, let b = m.box, b.count == 4 else { continue }
            let r = CGRect(x: b[0], y: b[1], width: b[2] - b[0], height: b[3] - b[1])
            if var c = cur, c.page == page, abs(c.rect.minY - r.minY) < 20, r.minX >= c.rect.maxX - 2 {
                c.rect = c.rect.union(r)
                c.idx.append(i)
                cur = c
            } else {
                if let c = cur { out.append(ScoreSystem(id: out.count, page: c.page, rect: c.rect, measureIndices: c.idx)) }
                cur = (page, r, [i])
            }
        }
        if let c = cur { out.append(ScoreSystem(id: out.count, page: c.page, rect: c.rect, measureIndices: c.idx)) }
        return out
    }
}
