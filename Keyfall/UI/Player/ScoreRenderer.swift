import SwiftUI
import Observation
import PDFKit

/// Renders lines of the printed score (systems) and whole pages from the PDF, off the main thread.
@MainActor @Observable
final class ScoreRenderer {
    let song: PreparedSong
    private let doc: CGPDFDocument?
    private(set) var systemImages: [Int: CGImage] = [:]
    private(set) var systemHeight: CGFloat = 0
    private var renderGen = 0
    private var pageCache: [String: CGImage] = [:]

    init(song: PreparedSong) {
        self.song = song
        if let url = song.pdfURL { doc = CGPDFDocument(url as CFURL) } else { doc = nil }
    }

    var hasScore: Bool { doc != nil && !song.systems.isEmpty }

    /// Points per PDF point for a ribbon of the given height.
    func scale(forHeight h: CGFloat) -> CGFloat {
        let maxH = song.systems.map(\.rect.height).max() ?? 100
        return h / maxH
    }

    /// Renders every system for a ribbon height, light ink on a clear background.
    func prepareSystems(height: CGFloat, screenScale: CGFloat) {
        guard hasScore, abs(height - systemHeight) > 0.5 else { return }
        systemHeight = height
        renderGen += 1
        let gen = renderGen
        let k = scale(forHeight: height)
        let systems = song.systems
        let px = min(3, screenScale)
        nonisolated(unsafe) let doc = self.doc
        Task.detached(priority: .userInitiated) {
            guard let doc else { return }
            for s in systems {
                guard let page = doc.page(at: s.page) else { continue }
                let img = Self.renderInk(page: page, rect: s.rect, k: k * px, height: height * px)
                await MainActor.run {
                    guard self.renderGen == gen else { return }
                    if let img { self.systemImages[s.id] = img }
                }
            }
        }
    }

    nonisolated static func renderInk(page: CGPDFPage, rect: CGRect, k: CGFloat, height: CGFloat) -> CGImage? {
        let pageBox = page.getBoxRect(.mediaBox)
        let w = Int((rect.width * k).rounded(.up)), h = Int(height.rounded(.up))
        guard w > 0, h > 0 else { return nil }
        let gray = CGColorSpaceCreateDeviceGray()
        guard let g = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: gray, bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        g.setFillColor(gray: 1, alpha: 1)
        g.fill(CGRect(x: 0, y: 0, width: w, height: h))
        let yOff = (height - rect.height * k) / 2
        // PDF space is bottom up; rect is top down on a page of pageBox height.
        g.translateBy(x: -rect.minX * k, y: CGFloat(h) - yOff - (pageBox.height - rect.minY) * k)
        g.scaleBy(x: k, y: k)
        g.translateBy(x: -pageBox.minX, y: -pageBox.minY)
        g.interpolationQuality = .high
        g.drawPDFPage(page)
        guard let src = g.data else { return nil }
        let bytes = src.assumingMemoryBound(to: UInt8.self)
        let rgba = CGColorSpaceCreateDeviceRGB()
        guard let out = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: rgba,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let dst = out.data else { return nil }
        let o = dst.assumingMemoryBound(to: UInt8.self)
        for i in 0..<(w * h) {
            let a = 255 - bytes[i]
            o[i * 4] = a; o[i * 4 + 1] = a; o[i * 4 + 2] = a; o[i * 4 + 3] = a
        }
        return out.makeImage()
    }

    /// A full page on white paper for the score sheet.
    func page(_ number: Int, width: CGFloat, screenScale: CGFloat) async -> CGImage? {
        let key = "\(number)-\(Int(width))"
        if let c = pageCache[key] { return c }
        nonisolated(unsafe) let doc = self.doc
        let img = await Task.detached(priority: .userInitiated) { () -> CGImage? in
            guard let doc, let page = doc.page(at: number) else { return nil }
            let box = page.getBoxRect(.mediaBox)
            let k = width * min(3, screenScale) / box.width
            let w = Int(box.width * k), h = Int(box.height * k)
            let gray = CGColorSpaceCreateDeviceGray()
            guard let g = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: gray, bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
            g.setFillColor(gray: 1, alpha: 1)
            g.fill(CGRect(x: 0, y: 0, width: w, height: h))
            g.scaleBy(x: k, y: k)
            g.translateBy(x: -box.minX, y: -box.minY)
            g.interpolationQuality = .high
            g.drawPDFPage(page)
            return g.makeImage()
        }.value
        if let img { pageCache[key] = img }
        return img
    }

    var pageCount: Int { doc?.numberOfPages ?? 0 }

    var pageSize: CGSize {
        if let ps = song.data.pageSize, ps.count == 2 { return CGSize(width: ps[0], height: ps[1]) }
        if let p = doc?.page(at: 1) { return p.getBoxRect(.mediaBox).size }
        return CGSize(width: 595, height: 842)
    }
}

/// Where every system and measure sits on the horizontal ribbon.
struct RibbonLayout {
    let k: CGFloat
    let gap: CGFloat
    let offsets: [CGFloat]
    let widths: [CGFloat]
    let total: CGFloat
    let systemOfMeasure: [Int: Int]

    init(song: PreparedSong, k: CGFloat, gap: CGFloat = 26) {
        self.k = k
        self.gap = gap
        var offs: [CGFloat] = []
        var ws: [CGFloat] = []
        var x: CGFloat = 0
        var som: [Int: Int] = [:]
        for s in song.systems {
            offs.append(x)
            ws.append(s.rect.width * k)
            x += s.rect.width * k + gap
            for mi in s.measureIndices { som[mi] = s.id }
        }
        offsets = offs
        widths = ws
        total = max(0, x - gap)
        systemOfMeasure = som
    }

    /// Ribbon x range of a measure, by index.
    func measureSpan(_ mi: Int, song: PreparedSong) -> (CGFloat, CGFloat)? {
        guard let si = systemOfMeasure[mi], let b = song.measures[mi].box, b.count == 4 else { return nil }
        let s = song.systems[si]
        return (offsets[si] + (b[0] - s.rect.minX) * k, offsets[si] + (b[2] - s.rect.minX) * k)
    }

    /// Ribbon x for a beat, following note columns when the song has them.
    func x(beat: Double, song: PreparedSong) -> CGFloat? {
        guard !song.measures.isEmpty else { return nil }
        let mi = song.measureIndex(at: beat)
        let m = song.measures[mi]
        guard let si = systemOfMeasure[mi], let b = m.box, b.count == 4 else { return nil }
        let s = song.systems[si]
        let rel = max(0, beat - m.t)
        var pdfX: Double
        if let cols = m.xs, !cols.isEmpty {
            var pts: [(Double, Double)] = []
            let firstX = cols[0][0]
            let lead = si >= 0 && s.measureIndices.first == mi ? max(b[0], firstX - 14) : b[0]
            pts.append((0, lead))
            for c in cols where c.count == 2 { pts.append((c[1], c[0])) }
            pts.append((m.len, b[2]))
            pts.sort { $0.0 < $1.0 }
            pdfX = pts.last!.1
            for j in 0..<(pts.count - 1) where rel >= pts[j].0 && rel <= pts[j + 1].0 {
                let span = pts[j + 1].0 - pts[j].0
                let f = span > 0 ? (rel - pts[j].0) / span : 0
                pdfX = pts[j].1 + (pts[j + 1].1 - pts[j].1) * f
                break
            }
        } else {
            let first = s.measureIndices.first == mi
            let start = first ? b[0] + min(40, (b[2] - b[0]) * 0.25) : b[0]
            pdfX = start + (b[2] - start) * min(1, rel / max(m.len, 0.001))
        }
        return offsets[si] + (pdfX - s.rect.minX) * k
    }

    /// Beat at a ribbon x, the inverse of `x(beat:)` at measure precision.
    func beat(atX x: CGFloat, song: PreparedSong) -> Double? {
        for (mi, m) in song.measures.enumerated() {
            guard let (a, b) = measureSpan(mi, song: song) else { continue }
            if x >= a - gap / 2 && x <= b + gap / 2 {
                let f = Double(max(0, min(1, (x - a) / max(1, b - a))))
                return m.t + f * m.len
            }
        }
        if let last = song.measures.last, x > total { return last.t + last.len }
        return x < 0 ? 0 : nil
    }

    func measure(atX x: CGFloat, song: PreparedSong) -> Int? {
        for mi in song.measures.indices {
            guard let (a, b) = measureSpan(mi, song: song) else { continue }
            if x >= a && x <= b { return song.measures[mi].n }
        }
        return nil
    }
}
