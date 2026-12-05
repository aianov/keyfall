import Foundation

/// Turns a song folder's source file into song.json data.
enum ScoreImport {
    static func convert(folder: URL, info: SongInfo) throws -> SongData {
        let files = Disk.list(folder)
        if let mid = files.first(where: { ["mid", "midi"].contains($0.pathExtension.lowercased()) }) {
            var song = try MIDIImport.convert(try Disk.read(mid))
            if song.title.isEmpty { song.title = info.title }
            if song.composer == nil, !info.artist.isEmpty { song.composer = info.artist }
            return song
        }
        let pdf = folder.appendingPathComponent(Library.scoreFile)
        guard Disk.exists(pdf) else { throw ImportError("В папке нет нот") }
        let data = try Disk.read(pdf)
        var song = try MuseScorePDF.convert(data)
        if song.title.isEmpty { song.title = info.title }
        if song.composer == nil || song.composer?.isEmpty == true { song.composer = info.artist }
        return song
    }
}

/// Standard MIDI file to song: tracks or pitch split into hands, tempo changes folded into one tempo.
enum MIDIImport {
    struct RawNote { var tick: Int; var end: Int; var key: Int; var vel: Int; var track: Int; var channel: Int }

    static func convert(_ data: Data) throws -> SongData {
        let b = [UInt8](data)
        var p = 0
        func u32() throws -> Int {
            guard p + 4 <= b.count else { throw ImportError("MIDI файл обрезан") }
            defer { p += 4 }
            return Int(b[p]) << 24 | Int(b[p + 1]) << 16 | Int(b[p + 2]) << 8 | Int(b[p + 3])
        }
        func u16() throws -> Int {
            guard p + 2 <= b.count else { throw ImportError("MIDI файл обрезан") }
            defer { p += 2 }
            return Int(b[p]) << 8 | Int(b[p + 1])
        }
        guard b.count > 14, String(bytes: b[0..<4], encoding: .ascii) == "MThd" else { throw ImportError("Это не MIDI файл") }
        p = 4
        let hlen = try u32()
        _ = try u16()
        let ntracks = try u16()
        let division = try u16()
        p = 8 + hlen
        guard division & 0x8000 == 0, division > 0 else { throw ImportError("Этот MIDI записан в формате SMPTE, такой не поддерживается") }

        var notes: [RawNote] = []
        var tempos: [(Int, Double)] = []
        var sigs: [(Int, Int, Int)] = []
        var pedals: [(Int, Bool)] = []
        var title = ""

        for track in 0..<ntracks {
            guard p + 8 <= b.count else { break }
            let id = String(bytes: b[p..<(p + 4)], encoding: .ascii)
            p += 4
            let len = try u32()
            let end = min(b.count, p + len)
            if id != "MTrk" { p = end; continue }
            var tick = 0
            var running: UInt8 = 0
            var open: [Int: [(Int, Int)]] = [:]
            func vlq() -> Int {
                var v = 0
                while p < end {
                    let c = b[p]; p += 1
                    v = (v << 7) | Int(c & 0x7F)
                    if c & 0x80 == 0 { break }
                }
                return v
            }
            while p < end {
                tick += vlq()
                guard p < end else { break }
                var status = b[p]
                if status & 0x80 != 0 { p += 1; if status < 0xF0 { running = status } } else { status = running }
                if status == 0xFF {
                    guard p < end else { break }
                    let type = b[p]; p += 1
                    let l = vlq()
                    let payload = Array(b[p..<min(end, p + l)])
                    p += l
                    switch type {
                    case 0x51 where payload.count == 3:
                        let us = Int(payload[0]) << 16 | Int(payload[1]) << 8 | Int(payload[2])
                        tempos.append((tick, 60_000_000 / Double(max(us, 1))))
                    case 0x58 where payload.count >= 2:
                        sigs.append((tick, Int(payload[0]), 1 << Int(payload[1])))
                    case 0x03 where title.isEmpty && track == 0:
                        title = String(decoding: payload, as: UTF8.self)
                    default: break
                    }
                } else if status == 0xF0 || status == 0xF7 {
                    let l = vlq(); p += l
                } else {
                    let kind = status & 0xF0
                    let ch = Int(status & 0x0F)
                    let d1 = p < end ? Int(b[p]) : 0
                    let needs2 = !(kind == 0xC0 || kind == 0xD0)
                    let d2 = needs2 && p + 1 < end ? Int(b[p + 1]) : 0
                    p += needs2 ? 2 : 1
                    let key = ch * 128 + d1
                    if kind == 0x90 && d2 > 0 {
                        open[key, default: []].append((tick, d2))
                    } else if kind == 0x80 || (kind == 0x90 && d2 == 0) {
                        if var list = open[key], !list.isEmpty {
                            let (t0, v) = list.removeFirst()
                            open[key] = list
                            if ch != 9 { notes.append(RawNote(tick: t0, end: max(tick, t0 + 1), key: d1, vel: v, track: track, channel: ch)) }
                        }
                    } else if kind == 0xB0 && d1 == 64 {
                        pedals.append((tick, d2 >= 64))
                    }
                }
            }
            p = end
        }
        guard !notes.isEmpty else { throw ImportError("В MIDI файле нет нот") }

        // Fold tempo changes into seconds, then into beats at the first tempo.
        tempos.sort { $0.0 < $1.0 }
        let baseTempo = tempos.first(where: { $0.0 == 0 })?.1 ?? tempos.first?.1 ?? 120
        var segs: [(tick: Int, sec: Double, bpm: Double)] = [(0, 0, tempos.first(where: { $0.0 == 0 })?.1 ?? 120)]
        for (t, bpm) in tempos where t > 0 {
            let last = segs[segs.count - 1]
            let sec = last.sec + Double(t - last.tick) / Double(division) * 60 / last.bpm
            segs.append((t, sec, bpm))
        }
        func beat(_ tick: Int) -> Double {
            var s = segs[0]
            for x in segs where x.tick <= tick { s = x }
            let sec = s.sec + Double(tick - s.tick) / Double(division) * 60 / s.bpm
            return sec * baseTempo / 60
        }

        // Hands: two or more tracks with notes means first is right; one track splits at middle C.
        let tracks = Array(Set(notes.map(\.track))).sorted()
        let channels = Array(Set(notes.map(\.channel))).sorted()
        func hand(_ n: RawNote) -> Int {
            if tracks.count >= 2 {
                let avg = tracks.map { t -> Double in
                    let ks = notes.filter { $0.track == t }.map(\.key)
                    return Double(ks.reduce(0, +)) / Double(max(1, ks.count))
                }
                let hiTrack = tracks[avg.firstIndex(of: avg.max()!)!]
                return n.track == hiTrack ? 0 : 1
            }
            if channels.count >= 2 { return n.channel == channels[0] ? 0 : 1 }
            return n.key >= 60 ? 0 : 1
        }
        var trackHand: [Int: Int] = [:]
        if tracks.count >= 2 {
            var avg: [Int: Double] = [:]
            for t in tracks {
                let ks = notes.filter { $0.track == t }.map(\.key)
                avg[t] = Double(ks.reduce(0, +)) / Double(max(1, ks.count))
            }
            let top = avg.max { $0.value < $1.value }!.key
            for t in tracks { trackHand[t] = t == top ? 0 : 1 }
        }

        var out: [Note] = []
        for n in notes {
            let t = beat(n.tick)
            let h = tracks.count >= 2 ? (trackHand[n.track] ?? 0) : hand(n)
            out.append(Note(t: t.rounded3, d: max(0.05, beat(n.end) - t).rounded3, m: n.key, h: h, v: (Double(n.vel) / 127).rounded3, n: nil))
        }
        out.sort { $0.t < $1.t }
        let total = (out.map { $0.t + $0.d }.max() ?? 0)

        // Measures from time signatures.
        sigs.sort { $0.0 < $1.0 }
        if sigs.first?.0 != 0 { sigs.insert((0, 4, 4), at: 0) }
        var measures: [Measure] = []
        var t = 0.0
        var si = 0
        var n = 1
        while t < total - 0.001 {
            while si + 1 < sigs.count, beat(sigs[si + 1].0) <= t + 0.001 { si += 1 }
            let len = Double(sigs[si].1) * 4 / Double(sigs[si].2)
            measures.append(Measure(n: n, t: t.rounded3, len: len, page: nil, box: nil, xs: nil))
            t += len
            n += 1
        }
        for i in out.indices { out[i].n = measures.last(where: { $0.t <= out[i].t + 0.0001 })?.n }

        var pedal: [[Double]] = []
        var down: Double?
        for (tick, on) in pedals.sorted(by: { $0.0 < $1.0 }) {
            if on, down == nil { down = beat(tick) }
            if !on, let d = down { pedal.append([d.rounded3, beat(tick).rounded3]); down = nil }
        }

        return SongData(title: title.trimmingCharacters(in: .whitespacesAndNewlines), composer: nil, arranger: nil,
                        tempo: baseTempo, beats: t, pageSize: nil, pages: nil, measures: measures, notes: out, pedal: pedal)
    }
}
