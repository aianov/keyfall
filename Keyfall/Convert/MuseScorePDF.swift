import Foundation

/// Turns a MuseScore PDF export into a song, the same way tools/musescore_pdf_to_song.py does:
/// noteheads, stems, beams, flags, dots, rests, accidentals, clefs, key and time signatures, ties,
/// pedal marks and dynamics are read as vectors, so pitch is exact and rhythm comes from beams and flags.
enum MuseScorePDF {
    struct Report {
        var spacingTimed: [Int] = []
        var unsolved: [Int] = []
    }

    static func convert(_ data: Data) throws -> SongData {
        try convertWithReport(data).0
    }

    // MARK: model objects

    final class Obj {
        let g: PDFVectors.Glyph
        let sys: Int, k: Int, pos: Int, top: Double
        var grace = false
        var stems: [Stem] = []
        var acc: Int?
        var keyn: Int?
        init(_ g: PDFVectors.Glyph, sys: Int, k: Int, pos: Int, top: Double) {
            self.g = g; self.sys = sys; self.k = k; self.pos = pos; self.top = top
        }
        var x: Double { g.x }
        var y: Double { g.y }
        var u: String { g.u }
        var p: Int { g.p }
    }

    final class Stem {
        let p: Int, x: Double, y0: Double, y1: Double
        var notes: [Obj] = []
        init(p: Int, x: Double, y0: Double, y1: Double) { self.p = p; self.x = x; self.y0 = y0; self.y1 = y1 }
    }

    final class Beam {
        let p: Int, xl: Double, xr: Double, yl: Double, yr: Double
        init(p: Int, xl: Double, xr: Double, yl: Double, yr: Double) { self.p = p; self.xl = xl; self.xr = xr; self.yl = yl; self.yr = yr }
    }

    class Ev {
        var p: Int, sys: Int, k: Int, x: Double
        var dur = Q(1)
        var t = Q.zero
        var isRest: Bool { false }
        init(p: Int, sys: Int, k: Int, x: Double) { self.p = p; self.sys = sys; self.k = k; self.x = x }
    }

    final class Chord: Ev {
        var stem: Stem?
        var notes: [Obj]
        var grace: Bool
        var stemless: Bool
        var type: String
        var beams: [Beam] = []
        init(p: Int, sys: Int, k: Int, x: Double, stem: Stem?, notes: [Obj], grace: Bool, stemless: Bool, type: String) {
            self.stem = stem; self.notes = notes; self.grace = grace; self.stemless = stemless; self.type = type
            super.init(p: p, sys: sys, k: k, x: x)
        }
    }

    final class Rest: Ev {
        let whole: Bool
        let y: Double
        init(p: Int, sys: Int, k: Int, x: Double, y: Double, whole: Bool) {
            self.whole = whole; self.y = y
            super.init(p: p, sys: sys, k: k, x: x)
        }
        override var isRest: Bool { true }
    }

    struct Staff { var p: Int; var top: Double; var x0: Double; var x1: Double }

    final class System {
        let p: Int, st: [Staff], x0: Double, x1: Double, i: Int
        var bars: [Double] = []
        init(p: Int, st: [Staff], i: Int) { self.p = p; self.st = st; x0 = st[0].x0; x1 = st[0].x1; self.i = i }
    }

    final class Meas {
        let sys: Int, p: Int, xa: Double, xb: Double, top: Double, bot: Double
        var n = 0
        var len = Q(4)
        var key = 0
        var events: [Ev] = []
        var cols: [[Ev]] = []
        init(sys: Int, p: Int, xa: Double, xb: Double, top: Double, bot: Double) {
            self.sys = sys; self.p = p; self.xa = xa; self.xb = xb; self.top = top; self.bot = bot
        }
    }

    final class N {
        var t: Q, d: Q, midi: Int, k: Int, n: Int
        let h: Obj
        let chord: Chord
        var grace = false
        var dead = false
        var tiedTo: N?
        init(t: Q, d: Q, midi: Int, k: Int, n: Int, h: Obj, chord: Chord) {
            self.t = t; self.d = d; self.midi = midi; self.k = k; self.n = n; self.h = h; self.chord = chord
        }
    }

    // SMuFL code points
    static let noteheads: [String: String] = ["\u{E0A4}": "b", "\u{E0A3}": "h", "\u{E0A2}": "w"]
    static let restKinds: [String: Q?] = ["\u{E4E3}": nil, "\u{E4E4}": Q(2), "\u{E4E5}": Q(1), "\u{E4E6}": Q(1, 2), "\u{E4E7}": Q(1, 4), "\u{E4E8}": Q(1, 8)]
    static let accidentals: [String: Int] = ["\u{E262}": 1, "\u{E260}": -1, "\u{E261}": 0, "\u{E263}": 2, "\u{E264}": -2]
    static let flagBeams: [String: Int] = ["\u{E240}": 1, "\u{E241}": 1, "\u{E242}": 2, "\u{E243}": 2, "\u{E244}": 3, "\u{E245}": 3]
    static let sharp = "\u{E262}", flat = "\u{E260}", natural = "\u{E261}"
    static let sharpOrder = [3, 0, 4, 1, 5, 2, 6]
    static let flatOrder = [6, 2, 5, 1, 4, 0, 3]
    static let step = [0, 2, 4, 5, 7, 9, 11]

    static func fdiv(_ a: Int, _ b: Int) -> Int { Int((Double(a) / Double(b)).rounded(.down)) }
    static func fmod(_ a: Int, _ b: Int) -> Int { ((a % b) + b) % b }
    static func r(_ v: Double, _ places: Int) -> Double {
        let m = pow(10, Double(places))
        return (v * m).rounded(.toNearestOrEven) / m
    }

    static func mode<T: Hashable>(_ xs: [T]) -> T? {
        var c: [T: Int] = [:]
        for x in xs { c[x, default: 0] += 1 }
        return c.max { $0.value < $1.value }?.key
    }

    // MARK: conversion

    static func convertWithReport(_ data: Data) throws -> (SongData, Report) {
        guard let v = PDFVectors(data: data) else { throw ImportError("Не получилось открыть PDF") }
        let G = v.glyphs, L = v.lines, F = v.fills, C = v.curves
        var report = Report()

        // the music font is the one that draws noteheads
        guard let musicFont = mode(G.filter { noteheads[$0.u] != nil }.map(\.f)) else {
            throw ImportError("В этом PDF не нашлось нот в векторе. Похоже это скан или картинка, его нужно разобрать вручную")
        }

        // staff geometry
        let longH = L.filter { $0.horizontal && abs($0.ax - $0.bx) > 30 }
        let staffW = mode(longH.map(\.w)) ?? 0.4
        var tempo = 120
        for g in G where g.u == "\u{ECA5}" {
            let run = G.filter { $0.p == g.p && abs($0.y - g.y) < 3 && $0.x - g.x > 0 && $0.x - g.x < 40 && $0.u.count == 1 && ($0.u.first?.isASCII ?? false) && ($0.u.first?.isNumber ?? false) }.map(\.u)
            if !run.isEmpty, let t = Int(run.joined()) { tempo = t }
        }

        var staves: [Staff] = []
        var gaps: [Double] = []
        for p in Set(G.map(\.p)).sorted() {
            let ys = Array(Set(longH.filter { $0.p == p && abs($0.w - staffW) < 1e-6 }.map { r($0.ay, 1) })).sorted()
            for (a, b) in zip(ys, ys.dropFirst()) where b - a < 12 { gaps.append(r(b - a, 1)) }
        }
        let SP = mode(gaps) ?? 5.0
        let half = SP / 2
        let sc = SP / 5
        for p in Set(G.map(\.p)).sorted() {
            let ys = Array(Set(longH.filter { $0.p == p && abs($0.w - staffW) < 1e-6 }.map { r($0.ay, 1) })).sorted()
            var grp: [Double] = []
            for y in ys + [1e9] {
                if let last = grp.last, abs(y - last - SP) < 0.3 {
                    grp.append(y)
                } else {
                    if grp.count == 5 {
                        let xs = L.filter { $0.p == p && abs($0.w - staffW) < 1e-6 && abs($0.ay - grp[0]) < 0.2 }.flatMap { [$0.ax, $0.bx] }
                        if let mn = xs.min(), let mx = xs.max() { staves.append(Staff(p: p, top: grp[0], x0: mn, x1: mx)) }
                    }
                    grp = [y]
                }
            }
        }
        guard staves.count >= 2 else { throw ImportError("Не нашёл нотных станов") }
        var systems: [System] = []
        var si = 0
        while si + 1 < staves.count {
            systems.append(System(p: staves[si].p, st: [staves[si], staves[si + 1]], i: systems.count))
            si += 2
        }

        func staffOf(_ p: Int, _ y: Double) -> (System, Int)? {
            var best: (Double, System, Int)?
            for s in systems where s.p == p {
                for (k, st) in s.st.enumerated() {
                    let d = abs(y - (st.top + 2 * SP))
                    if best == nil || d < best!.0 { best = (d, s, k) }
                }
            }
            return best.map { ($0.1, $0.2) }
        }

        // widths of stems and barlines
        let verticals = L.filter { $0.vertical }
        let stemW = mode(verticals.filter { abs($0.ay - $0.by) > 2.5 * SP && abs($0.ay - $0.by) < 8 * SP }.map(\.w)) ?? 0.65
        let barMin = stemW + 0.08

        for s in systems {
            let t1 = s.st[1].top
            var xs = verticals.filter { $0.p == s.p && $0.w >= barMin && abs(min($0.ay, $0.by) - t1) < 0.6 && abs($0.ay - $0.by) > 19 * sc }.map(\.ax)
            for f in F where f.p == s.p {
                let fx = f.pts.map(\.0), fy = f.pts.map(\.1)
                guard let a = fx.min(), let b = fx.max(), let c = fy.min(), let d = fy.max() else { continue }
                if b - a < 3 * sc && c <= t1 + 0.6 && d >= t1 + 19 * sc { xs.append((a + b) / 2) }
            }
            xs.sort()
            var ded: [Double] = []
            for x in xs {
                if let last = ded.last, x - last < 4 * sc { ded[ded.count - 1] = x } else { ded.append(x) }
            }
            s.bars = [s.x0] + ded.filter { $0 - s.x0 > 3 }
        }

        var measures: [Meas] = []
        for s in systems {
            for (a, b) in zip(s.bars, s.bars.dropFirst()) {
                measures.append(Meas(sys: s.i, p: s.p, xa: a, xb: b, top: s.st[0].top, bot: s.st[1].top + 4 * SP))
            }
        }
        guard !measures.isEmpty else { throw ImportError("Не нашёл тактовых черт") }
        for (i, m) in measures.enumerated() { m.n = i + 1 }
        func measureAt(_ sysi: Int, _ x: Double) -> Meas? {
            measures.first { $0.sys == sysi && $0.xa - 0.5 <= x && x < $0.xb + 0.5 }
        }

        // music glyphs with staff position
        var objs: [Obj] = []
        for g in G where g.f == musicFont {
            guard let (s, k) = staffOf(g.p, g.y) else { continue }
            let st = s.st[k]
            objs.append(Obj(g, sys: s.i, k: k, pos: Int(((g.y - st.top) / half).rounded(.toNearestOrEven)), top: st.top))
        }

        var clefs: [String: [(Double, String)]] = [:]
        for o in objs {
            if o.u == "\u{E050}" { clefs["\(o.sys)-\(o.k)", default: []].append((o.x, "G")) }
            if o.u == "\u{E062}" { clefs["\(o.sys)-\(o.k)", default: []].append((o.x, "F")) }
        }
        for key in clefs.keys { clefs[key]!.sort { $0.0 != $1.0 ? $0.0 < $1.0 : $0.1 < $1.1 } }
        func clefAt(_ sysi: Int, _ k: Int, _ x: Double) -> String? {
            var c: String?
            for (cx, t) in clefs["\(sysi)-\(k)"] ?? [] where cx <= x + 0.1 { c = t }
            return c
        }
        func dia(_ sysi: Int, _ k: Int, _ x: Double, _ pos: Int) -> Int {
            (clefAt(sysi, k, x) == "G" ? 38 : 26) - pos
        }

        // key signatures: chains of sharps or flats in the standard order
        let accs = objs.filter { accidentals[$0.u] != nil }
        var keyGlyph = Set<ObjectIdentifier>()
        let shT = [0, 3, -1, 2, 5, 1, 4], shB = [2, 5, 1, 4, 7, 3, 6]
        let flT = [4, 1, 5, 2, 6, 3, 7], flB = [6, 3, 7, 4, 8, 5, 9]
        func afterClef(_ a: Obj) -> Bool {
            (clefs["\(a.sys)-\(a.k)"] ?? []).contains { a.x - $0.0 > 2 && a.x - $0.0 < 16 * sc }
        }
        func afterBar(_ a: Obj) -> Bool {
            measures.contains { $0.sys == a.sys && a.x - $0.xa > 0 && a.x - $0.xa < 12 * sc }
        }
        for a in accs {
            guard a.u == sharp || a.u == flat || a.u == natural, !keyGlyph.contains(ObjectIdentifier(a)) else { continue }
            let g = clefAt(a.sys, a.k, a.x) == "G"
            var pats: [[Int]] = []
            if a.u == sharp { pats = [g ? shT : shB] }
            if a.u == flat { pats = [g ? flT : flB] }
            if a.u == natural { pats = [g ? shT : shB, g ? flT : flB] }
            for pat in pats {
                guard a.pos == pat[0] else { continue }
                var chain = [a]
                while chain.count < 7 {
                    guard let nxt = accs.first(where: { $0.sys == a.sys && $0.k == a.k && $0.u == a.u && $0.pos == pat[chain.count] && $0.x - chain.last!.x > 2.5 * sc && $0.x - chain.last!.x < 8 * sc }) else { break }
                    chain.append(nxt)
                }
                let ok: Bool
                if a.u == natural {
                    let followed = accs.contains { ($0.u == sharp || $0.u == flat) && $0.sys == a.sys && $0.k == a.k && $0.x > chain.last!.x && $0.x - chain.last!.x < 10 * sc }
                    ok = chain.count >= 2 && !followed && (afterBar(a) || afterClef(a))
                } else {
                    ok = chain.count >= 2 || (chain.count == 1 && afterClef(a))
                }
                if ok {
                    for b in chain { keyGlyph.insert(ObjectIdentifier(b)) }
                    a.keyn = a.u == sharp ? chain.count : a.u == flat ? -chain.count : 0
                    break
                }
            }
        }
        // naturals that cancel the old key just before a new key belong to the signature too
        for a in accs where a.u == natural && !keyGlyph.contains(ObjectIdentifier(a)) {
            if accs.contains(where: { $0.keyn != nil && $0.u != natural && $0.sys == a.sys && $0.k == a.k && $0.x > a.x && $0.x - a.x < 30 * sc }) && (afterBar(a) || afterClef(a)) {
                keyGlyph.insert(ObjectIdentifier(a))
            }
        }
        let keysigs = accs.compactMap { a in a.keyn.map { (a.sys, a.k, a.x, $0) } }

        // time signatures
        let tsDigits = Dictionary(uniqueKeysWithValues: (0..<10).map { (String(UnicodeScalar(0xE080 + $0)!), $0) })
        let tsg = objs.filter { tsDigits[$0.u] != nil }
        var used = Set<ObjectIdentifier>()
        var tsl: [(Int, Double, Int, Int)] = []
        for o in tsg.sorted(by: { ($0.sys, $0.k, $0.x) < ($1.sys, $1.k, $1.x) }) {
            if used.contains(ObjectIdentifier(o)) { continue }
            let grp = tsg.filter { $0.sys == o.sys && $0.k == o.k && abs($0.x - o.x) < 9 * sc }
            for q in grp { used.insert(ObjectIdentifier(q)) }
            let num = Int(grp.filter { $0.pos < 4 }.sorted { $0.x < $1.x }.map { String(tsDigits[$0.u]!) }.joined())
            let den = Int(grp.filter { $0.pos > 4 }.sorted { $0.x < $1.x }.map { String(tsDigits[$0.u]!) }.joined())
            if o.k == 0, let num, let den, den > 0 { tsl.append((o.sys, grp.map(\.x).min()!, num, den)) }
        }

        // stems and noteheads
        var stems: [Stem] = []
        for l in verticals where abs(l.w - stemW) < 1e-6 {
            stems.append(Stem(p: l.p, x: l.ax, y0: min(l.ay, l.by), y1: max(l.ay, l.by)))
        }
        let heads = objs.filter { noteheads[$0.u] != nil }
        let normal = mode(heads.map(\.g.s)) ?? 20.002
        for h in heads { h.grace = h.g.s < normal - 1 }
        for st in stems {
            for h in heads where h.p == st.p && st.y0 - 1.2 <= h.y && h.y <= st.y1 + 1.2 {
                let dx = st.x - h.x
                if (-0.9 < dx && dx < 0.9) || ((h.grace ? 4.0 : 5.0) * sc < dx && dx < 6.6 * sc) {
                    st.notes.append(h)
                    h.stems.append(st)
                }
            }
        }
        let NW = 6.6 * sc
        var chords: [Chord] = []
        for st in stems where !st.notes.isEmpty {
            let ny = st.notes.map(\.y)
            let up = abs(ny.max()! - st.y1) < abs(ny.min()! - st.y0)
            var main = st.notes.filter { (5 * sc < st.x - $0.x && st.x - $0.x < 6.8 * sc) == up }
            if main.isEmpty { main = st.notes }
            let o = st.notes[0]
            chords.append(Chord(p: st.p, sys: o.sys, k: o.k, x: main.map(\.x).min()!, stem: st, notes: st.notes,
                                grace: st.notes.allSatisfy(\.grace), stemless: false, type: o.u))
        }
        for h in heads where h.stems.isEmpty {
            if let c = chords.first(where: { $0.stemless && $0.sys == h.sys && $0.k == h.k && abs($0.x - h.x) < 1.5 }) {
                c.notes.append(h)
            } else {
                chords.append(Chord(p: h.p, sys: h.sys, k: h.k, x: h.x, stem: nil, notes: [h], grace: h.grace, stemless: true, type: h.u))
            }
        }

        // beams, flags, dots and durations
        var beams: [Beam] = []
        for f in F {
            let xs = f.pts.map(\.0)
            guard let xl = xs.min(), let xr = xs.max(), xr - xl >= 3 else { continue }
            let yl = f.pts.filter { abs($0.0 - xl) < 0.01 }.map(\.1)
            let yr = f.pts.filter { abs($0.0 - xr) < 0.01 }.map(\.1)
            guard !yl.isEmpty, !yr.isEmpty else { continue }
            beams.append(Beam(p: f.p, xl: xl, xr: xr, yl: yl.reduce(0, +) / Double(yl.count), yr: yr.reduce(0, +) / Double(yr.count)))
        }
        let flags = objs.filter { flagBeams[$0.u] != nil }
        let dots = objs.filter { $0.u == "\u{E1E7}" }
        for c in chords {
            var nb = 0
            if let st = c.stem {
                for b in beams where b.p == st.p && b.xl - 0.8 <= st.x && st.x <= b.xr + 0.8 {
                    let t = (st.x - b.xl) / max(b.xr - b.xl, 1e-6)
                    let y = b.yl + (b.yr - b.yl) * min(max(t, 0), 1)
                    if st.y0 - 1.8 <= y && y <= st.y1 + 1.8 { c.beams.append(b) }
                }
                var nf = 0
                for fl in flags where fl.p == st.p && abs(fl.x - st.x) < 1.6 && (abs(fl.y - st.y0) < 2.5 || abs(fl.y - st.y1) < 2.5) {
                    nf = flagBeams[fl.u]!
                }
                nb = max(c.beams.count, nf)
            }
            let base: Q = c.type == "\u{E0A2}" ? Q(4) : c.type == "\u{E0A3}" ? Q(2) : Q(1, 1 << nb)
            let rx = c.notes.map(\.x).max()! + NW
            let ys = c.notes.map(\.y)
            let dcols = Array(Set(dots.filter { $0.p == c.p && ys.min()! - 2.8 <= $0.y && $0.y <= ys.max()! + 2.8 && 0.8 <= $0.x - rx && $0.x - rx <= 8 * sc }
                .map { $0.x.rounded(.toNearestOrEven) })).sorted()
            var nd = 0
            if let first = dcols.first, first - rx <= 4.5 * sc {
                nd = 1
                if dcols.count > 1 && dcols[1] - dcols[0] < 4 * sc { nd = 2 }
            }
            c.dur = base * (nd == 1 ? Q(3, 2) : nd == 2 ? Q(7, 4) : Q(1))
        }

        var rests: [Rest] = []
        for o in objs {
            guard let kind = restKinds[o.u] else { continue }
            let r = Rest(p: o.p, sys: o.sys, k: o.k, x: o.x, y: o.y, whole: kind == nil)
            let dotted = dots.contains { $0.p == o.p && $0.x - o.x > 2 && $0.x - o.x < 12 && abs($0.y - o.y) < 6 }
            if let kind { r.dur = kind * (dotted ? Q(3, 2) : Q(1)) }
            rests.append(r)
        }

        // meters and keys per measure
        var tsm: [Int: Q] = [:]
        for (sysi, x, num, den) in tsl {
            guard let m = measureAt(sysi, x) else { continue }
            let inm = chords.filter { $0.sys == sysi && m.xa < $0.x && $0.x < m.xb }.map(\.x) + rests.filter { $0.sys == sysi && m.xa < $0.x && $0.x < m.xb }.map(\.x)
            if let mx = inm.max(), x > mx { continue }
            tsm[m.n] = Q(num * 4, den)
        }
        var curLen = Q(4)
        for m in measures { curLen = tsm[m.n] ?? curLen; m.len = curLen }
        var keyAt: [Int: Int] = [:]
        for (sysi, k, x, n) in keysigs where k == 0 {
            guard let m = measureAt(sysi, x) else {
                if let nxt = measures.first(where: { $0.sys == sysi + 1 }) { keyAt[nxt.n] = n }
                continue
            }
            let inm = chords.filter { $0.sys == sysi && m.xa < $0.x && $0.x < m.xb }.map(\.x)
            if let mx = inm.max(), x > mx { keyAt[m.n + 1] = n } else { keyAt[m.n] = n }
        }
        var curKey = 0
        for m in measures { curKey = keyAt[m.n] ?? curKey; m.key = curKey }

        // triplets drawn over beams
        let tupletGlyphs = G.filter { ($0.u == "3" && $0.f != musicFont && $0.f.lowercased().contains("italic")) || $0.u == "\u{E883}" }
        var tupled = Set<ObjectIdentifier>()
        for g in tupletGlyphs {
            guard let (s, _) = staffOf(g.p, g.y) else { continue }
            var bm: Beam?
            for c in chords where c.sys == s.i && !c.beams.isEmpty {
                for b in c.beams where b.xl - 2 <= g.x && g.x <= b.xr + 2 && abs((b.yl + b.yr) / 2 - g.y) < 14 * sc { bm = b }
            }
            guard let bm else { continue }
            for c in chords where c.beams.contains(where: { $0 === bm }) && !tupled.contains(ObjectIdentifier(c)) {
                c.dur = c.dur * Q(2, 3)
                tupled.insert(ObjectIdentifier(c))
            }
        }

        // timing inside every measure
        for m in measures {
            var evs: [Ev] = chords.filter { $0.sys == m.sys && m.xa < $0.x && $0.x < m.xb + 0.1 && !$0.grace }
            let rs = rests.filter { $0.sys == m.sys && m.xa < $0.x && $0.x < m.xb }
            var full: [Ev] = []
            for r in rs {
                let alone = !evs.contains { $0.k == r.k } && rs.filter { $0.k == r.k }.count == 1
                if alone {
                    r.t = .zero
                    r.dur = m.len
                    full.append(r)
                } else {
                    if r.whole { r.dur = Q(4) }
                    evs.append(r)
                }
            }
            m.events = evs + full
            if evs.isEmpty { m.cols = []; continue }
            let cols = cluster(evs, tol: 6.8 * sc)
            m.cols = cols
            let mind = evs.map(\.dur).min()!
            var ts = minPending(cols)
            let ev = evaluate(cols, ts, m.len)
            if ev == nil || ev!.0 != m.len || ev!.1 > 0 {
                if let b = beamSearch(cols, m.len, mind) {
                    if !(ev != nil && ev!.0 == m.len) { report.spacingTimed.append(m.n) }
                    ts = b
                } else {
                    report.unsolved.append(m.n)
                }
            }
            for (col, t) in zip(cols, ts) { for e in col { e.t = t } }
        }

        // pitches
        let accsNote = accs.filter { !keyGlyph.contains(ObjectIdentifier($0)) }
        for a in accsNote {
            let cand = heads.filter { $0.sys == a.sys && $0.k == a.k && $0.pos == a.pos && $0.x - a.x > 0 && $0.x - a.x < 26 * sc }
            if let h = cand.min(by: { $0.x - a.x < $1.x - a.x }), h.acc == nil { h.acc = accidentals[a.u] }
        }
        func keyAlt(_ key: Int, _ d: Int) -> Int {
            let s = fmod(d, 7)
            if key > 0 { return sharpOrder.prefix(key).contains(s) ? 1 : 0 }
            if key < 0 { return flatOrder.prefix(-key).contains(s) ? -1 : 0 }
            return 0
        }
        var mstart: [Int: Q] = [:]
        var accT = Q.zero
        for m in measures { mstart[m.n] = accT; accT = accT + m.len }
        let total = accT
        var notes: [N] = []
        for m in measures {
            var state: [String: Int] = [:]
            let evs = m.events.compactMap { $0 as? Chord }.enumerated().sorted { a, b in
                if a.element.t != b.element.t { return a.element.t < b.element.t }
                if a.element.x != b.element.x { return a.element.x < b.element.x }
                return a.offset < b.offset
            }.map(\.element)
            for c in evs {
                var seen = Set<Int>()
                for h in c.notes.enumerated().sorted(by: { $0.element.x != $1.element.x ? $0.element.x < $1.element.x : $0.offset < $1.offset }).map(\.element) {
                    if seen.contains(h.pos) { continue }
                    seen.insert(h.pos)
                    let d = dia(c.sys, c.k, h.x, h.pos)
                    if let a = h.acc { state["\(c.k)-\(d)"] = a }
                    let alt = state["\(c.k)-\(d)"] ?? keyAlt(m.key, d)
                    let midi = 12 * (fdiv(d, 7) + 1) + step[fmod(d, 7)] + alt
                    notes.append(N(t: mstart[m.n]! + c.t, d: c.dur, midi: midi, k: c.k, n: m.n, h: h, chord: c))
                }
            }
        }
        for c in chords where c.grace {
            guard let m = measureAt(c.sys, c.x) else { continue }
            let nxt = m.events.filter { !$0.isRest && $0.k == c.k && $0.x > c.x }
            guard let tgt = nxt.min(by: { $0.x < $1.x }) else { continue }
            for h in c.notes {
                let d = dia(c.sys, c.k, h.x, h.pos)
                let alt = h.acc ?? keyAlt(m.key, d)
                let n = N(t: mstart[m.n]! + tgt.t - Q(1, 8), d: Q(1, 8), midi: 12 * (fdiv(d, 7) + 1) + step[fmod(d, 7)] + alt, k: c.k, n: m.n, h: h, chord: c)
                n.grace = true
                notes.append(n)
            }
        }

        // ties
        for cv in C where cv.pts.count >= 2 {
            let (sx, sy) = cv.pts[0], (ex, ey) = cv.pts[1]
            if abs(ey - sy) > 3 || ex <= sx { continue }
            let src = notes.filter { $0.h.p == cv.p && sx - ($0.h.x + NW) > -5 && sx - ($0.h.x + NW) < 4 && abs(sy - $0.h.y) < 5.5 }
            for n in src {
                let end = n.t + n.d
                let tg = notes.filter { $0 !== n && $0.k == n.k && $0.midi == n.midi && end - Q(1, 100) <= $0.t && $0.t <= end + Q(1, 2) && !$0.dead }
                let same = tg.filter { $0.h.p == cv.p && abs($0.h.x - ex) < 9 }
                let cross = tg.filter { _ in ex > systems[n.h.sys].x1 - 14 }
                let pick = same.isEmpty ? cross : same
                if let q = pick.min(by: { $0.t < $1.t }) {
                    n.d = q.t + q.d - n.t
                    q.dead = true
                    n.tiedTo = q
                }
            }
        }
        for n in notes {
            var q = n.tiedTo
            while let qq = q, let rr = qq.tiedTo {
                n.d = rr.t + rr.d - n.t
                q = rr
            }
        }
        var uniq: [String: N] = [:]
        var order: [String] = []
        for n in notes where !n.dead {
            let key = "\(n.t)-\(n.midi)"
            if let u = uniq[key] {
                if n.d > u.d { uniq[key] = n }
            } else {
                uniq[key] = n
                order.append(key)
            }
        }
        let live = order.map { uniq[$0]! }.sorted { $0.t != $1.t ? $0.t < $1.t : $0.midi < $1.midi }

        // x to time on every system, for pedal and dynamics
        var xmaps: [Int: [(Double, Double)]] = [:]
        func xmap(_ si: Int) -> [(Double, Double)] {
            if let c = xmaps[si] { return c }
            var pts: [(Double, Double)] = []
            for m in measures where m.sys == si {
                let ms = mstart[m.n]!
                pts.append((m.xa, ms.double))
                for col in m.cols { pts.append((col[0].x, (ms + col[0].t).double)) }
                pts.append((m.xb - 0.01, (ms + m.len).double))
            }
            pts.sort { $0.0 != $1.0 ? $0.0 < $1.0 : $0.1 < $1.1 }
            xmaps[si] = pts
            return pts
        }
        func x2t(_ si: Int, _ x: Double) -> Double {
            let pts = xmap(si)
            guard let first = pts.first else { return 0 }
            if x <= first.0 { return first.1 }
            for (a, b) in zip(pts, pts.dropFirst()) where a.0 <= x && x <= b.0 {
                return b.0 > a.0 ? a.1 + (b.1 - a.1) * (x - a.0) / max(b.0 - a.0, 1e-6) : a.1
            }
            return pts.last!.1
        }
        func snap(_ si: Int, _ t: Double, tol: Double = 0.375) -> Double {
            var cs: [Double] = []
            for m in measures where m.sys == si {
                for col in m.cols { cs.append((mstart[m.n]! + col[0].t).double) }
            }
            for m in measures where m.sys == si { cs.append(mstart[m.n]!.double) }
            for m in measures where m.sys == si { cs.append((mstart[m.n]! + m.len).double) }
            guard let best = cs.min(by: { abs($0 - t) < abs($1 - t) }) else { return t }
            return abs(best - t) <= tol ? best : t
        }
        func sysBelow(_ p: Int, _ y: Double) -> System? {
            var best: System?
            for s in systems where s.p == p {
                let lt = s.st[1].top
                if y > lt && (best == nil || lt > best!.st[1].top) { best = s }
            }
            return best
        }

        // pedal
        let peds = G.filter { $0.u == "\u{E650}" }
        let ticks = verticals.filter { abs($0.w - 0.15 * SP) < 0.02 && abs($0.ay - $0.by) > SP }
        var pedal: [(Double, Double)] = []
        for g in peds.sorted(by: { ($0.p, $0.y, $0.x) < ($1.p, $1.y, $1.x) }) {
            guard let s = sysBelow(g.p, g.y) else { continue }
            let tk = ticks.filter { $0.p == g.p && $0.ax > g.x + 4 && min($0.ay, $0.by) - 10 < g.y && g.y < max($0.ay, $0.by) + 10 }
            let nextPed = peds.filter { $0.p == g.p && abs($0.y - g.y) < 3 && $0.x > g.x + 1 }
            var ex = tk.map(\.ax).min() ?? s.x1
            if let np = nextPed.map(\.x).min(), np < ex - 3 { ex = np }
            let t0 = snap(s.i, x2t(s.i, g.x + 1)), t1 = snap(s.i, x2t(s.i, ex))
            if t1 > t0 { pedal.append((t0, t1)) }
        }
        pedal.sort { $0.0 != $1.0 ? $0.0 < $1.0 : $0.1 < $1.1 }

        // dynamics and crescendo
        let dynLevels: [String: Double] = ["pp": 0.38, "p": 0.46, "mp": 0.56, "mf": 0.66, "f": 0.8, "ff": 0.9, "ppp": 0.3, "fff": 0.95]
        let dynChar: [String: Character] = ["\u{E520}": "p", "\u{E521}": "m", "\u{E522}": "f"]
        let dg = G.filter { dynChar[$0.u] != nil && $0.f != musicFont }
            .sorted { ($0.p, $0.y, $0.x) < ($1.p, $1.y, $1.x) }
        var words: [(p: Int, x: Double, xe: Double, y: Double, w: String)] = []
        for g in dg {
            let ch = dynChar[g.u]!
            if let last = words.last, last.p == g.p, abs(last.y - g.y) < 2, g.x - last.xe > 0, g.x - last.xe < 11 {
                words[words.count - 1].w.append(ch)
                words[words.count - 1].xe = g.x
            } else {
                words.append((g.p, g.x, g.x, g.y, String(ch)))
            }
        }
        var dyn: [(Double, String)] = []
        for w in words {
            var best: (Double, System)?
            for s in systems where s.p == w.p {
                let d = s.st.map { abs(w.y - ($0.top + 2 * SP)) }.min()!
                if best == nil || d < best!.0 { best = (d, s) }
            }
            guard let s = best?.1, dynLevels[w.w] != nil else { continue }
            dyn.append((snap(s.i, x2t(s.i, w.x)), w.w))
        }
        var cres: [Double] = []
        for g in G where g.u == "c" && g.f != musicFont {
            let nxt = G.filter { $0.p == g.p && $0.f == g.f && abs($0.y - g.y) < 1 && $0.x - g.x > 0 && $0.x - g.x < 6 }
            if nxt.first?.u == "r" {
                let best = systems.min { a, b in
                    let ka = (a.p != g.p ? 1 : 0, a.st.map { abs(g.y - ($0.top + 2 * SP)) }.min()!)
                    let kb = (b.p != g.p ? 1 : 0, b.st.map { abs(g.y - ($0.top + 2 * SP)) }.min()!)
                    return ka < kb
                }!
                cres.append(x2t(best.i, g.x))
            }
        }
        dyn.sort { $0.0 != $1.0 ? $0.0 < $1.0 : $0.1 < $1.1 }
        func velAt(_ t: Double) -> Double {
            var cur = 0.62
            var prev: Int?
            for (i, (td, w)) in dyn.enumerated() where td <= t {
                cur = dynLevels[w]!
                prev = i
            }
            if let p = prev, p + 1 < dyn.count {
                let (t0, w0) = dyn[p], (t1, w1) = dyn[p + 1]
                if cres.contains(where: { t0 <= $0 && $0 <= t1 }) && dynLevels[w1]! > dynLevels[w0]! && t1 > t0 {
                    cur = dynLevels[w0]! + (dynLevels[w1]! - dynLevels[w0]!) * (t - t0) / (t1 - t0)
                }
            }
            return cur
        }

        // arpeggios roll the chord
        let arps = objs.filter { $0.u == "\u{EAA9}" || $0.u == "\u{EAAD}" }
        var arpChords = Set<ObjectIdentifier>()
        for a in arps {
            for c in chords where c.sys == a.sys && c.x - a.x > 0 && c.x - a.x < 14 * sc {
                let ys = c.notes.map(\.y)
                if ys.min()! - 6 < a.y && a.y < ys.max()! + 12 { arpChords.insert(ObjectIdentifier(c)) }
            }
        }

        var outNotes: [Note] = []
        for n in live {
            var t = n.t
            if arpChords.contains(ObjectIdentifier(n.chord)) {
                let grp = live.filter { $0.chord === n.chord }.sorted { $0.midi < $1.midi }
                if let idx = grp.firstIndex(where: { $0 === n }) { t = t + Q(idx, 14) }
            }
            var vel = velAt(n.t.double) + (n.k == 0 ? 0.06 : -0.04)
            if n.grace { vel -= 0.08 }
            outNotes.append(Note(t: r(t.double, 4), d: r(n.d.double, 4), m: n.midi, h: n.k, v: r(min(max(vel, 0.15), 1), 3), n: n.n))
        }
        guard !outNotes.isEmpty else { throw ImportError("Ноты не нашлись") }
        if report.unsolved.count > max(2, measures.count / 10) {
            throw ImportError("Ритм не сошёлся в тактах \(report.unsolved.prefix(8).map(String.init).joined(separator: ", ")), нужна ручная разметка")
        }

        let measOut = measures.map { m in
            Measure(n: m.n, t: mstart[m.n]!.double, len: m.len.double, page: m.p + 1,
                    box: [r(m.xa, 1), r(m.top - 14 * sc, 1), r(m.xb, 1), r(m.bot + 12 * sc, 1)],
                    xs: m.cols.map { [r($0[0].x, 1), r($0[0].t.double, 4)] })
        }
        let pages = (measures.map(\.p).max() ?? 0) + 1
        let size = v.pageSizes.first ?? CGSize(width: 595, height: 842)
        let song = SongData(title: "", composer: nil, arranger: nil, tempo: Double(tempo), beats: total.double,
                            pageSize: [Double(size.width), Double(size.height)], pages: (1...pages).map { "page-\($0).png" },
                            measures: measOut, notes: outNotes, pedal: pedal.map { [r($0.0, 4), r($0.1, 4)] })
        return (song, report)
    }

    // MARK: timing helpers

    static func cluster(_ evs: [Ev], tol: Double) -> [[Ev]] {
        let sorted = evs.enumerated().sorted { $0.element.x != $1.element.x ? $0.element.x < $1.element.x : $0.offset < $1.offset }.map(\.element)
        var cols: [[Ev]] = []
        for e in sorted {
            if let last = cols.last?.last, e.x - last.x <= tol { cols[cols.count - 1].append(e) } else { cols.append([e]) }
        }
        return cols
    }

    static func evaluate(_ cols: [[Ev]], _ ts: [Q], _ L: Q) -> (Q, Int)? {
        var starts: [Int: Set<Q>] = [:]
        for (col, t) in zip(cols, ts) { for e in col { starts[e.k, default: []].insert(t) } }
        var viol = 0
        var mx = Q.zero
        for (col, t) in zip(cols, ts) {
            for e in col {
                let en = t + e.dur
                if en > mx { mx = en }
                if en > L { return nil }
                if en < L && !(starts[e.k]?.contains(en) ?? false) { viol += 1 }
            }
        }
        return (mx, viol)
    }

    static func spacingCost(_ cols: ArraySlice<[Ev]>, _ ts: [Q], _ mind: Q) -> Double {
        var r: [Double] = [], sv: [Double] = []
        let c = Array(cols)
        for i in 0..<(c.count - 1) {
            let dx = c[i + 1][0].x - c[i][0].x
            let dt = ts[i + 1] - ts[i]
            if dt <= .zero { return 1e9 }
            r.append(dx)
            sv.append(1 + 0.865617 * log((dt / mind).double))
        }
        if r.isEmpty { return 0 }
        let u = zip(r, sv).map { $0 * $1 }.reduce(0, +) / sv.map { $0 * $0 }.reduce(0, +)
        return zip(r, sv).map { pow(($0 - u * $1) / u, 2) }.reduce(0, +)
    }

    static func minPending(_ cols: [[Ev]]) -> [Q] {
        var t = Q.zero
        var ends: [Q] = []
        var ts: [Q] = []
        for (i, col) in cols.enumerated() {
            if i > 0 {
                let pend = ends.filter { $0 > t }
                t = pend.min() ?? (t + Q(1, 2))
            }
            ts.append(t)
            for e in col { ends.append(t + e.dur) }
        }
        return ts
    }

    static func beamSearch(_ cols: [[Ev]], _ L: Q, _ mind: Q, K: Int = 400) -> [Q]? {
        var states: [(Double, [Q], [Q])] = [(0, [.zero], cols[0].map(\.dur))]
        for i in 1..<max(1, cols.count) where cols.count > 1 {
            var nxt: [(Double, [Q], [Q])] = []
            for (_, ts, ends) in states {
                let tp = ts.last!
                var cand = Set(ends.filter { $0 > tp })
                var k = 1
                while tp + Q(k) * mind < L && k <= 24 {
                    cand.insert(tp + Q(k) * mind)
                    k += 1
                }
                for t in cand.sorted() where t < L {
                    let ne = ends + cols[i].map { t + $0.dur }
                    if ne.max()! > L { continue }
                    let nts = ts + [t]
                    nxt.append((spacingCost(cols[0...i], nts, mind), nts, ne))
                }
            }
            nxt.sort { $0.0 < $1.0 }
            states = Array(nxt.prefix(K))
        }
        var best: (Double, [Q])?
        for (sc, ts, _) in states {
            guard let ev = evaluate(cols, ts, L), ev.0 == L else { continue }
            let tot = sc + 0.6 * Double(ev.1)
            if best == nil || tot < best!.0 { best = (tot, ts) }
        }
        return best?.1
    }
}
