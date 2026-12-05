import Foundation

/// Writes a minimal SoundFont 2 bank: mono 16 bit samples mapped onto key ranges.
/// AVAudioUnitSampler loads it and then does pitch shifting, polyphony and the sustain pedal by itself.
struct SF2Writer {
    struct Sample {
        var name: String
        var pcm: [Int16]
        var rate: Int
        var root: Int
        var lo: Int
        var hi: Int
    }

    struct Instrument {
        var name: String
        var samples: [Sample]
        /// Release time in seconds.
        var release: Double
        var attenuation: Int = 0
    }

    var instruments: [Instrument]

    func data() -> Data {
        // sample data
        var smpl = Data()
        var headers: [(name: String, start: UInt32, end: UInt32, rate: UInt32, root: UInt8)] = []
        var sampleIndex: [[Int]] = []
        var pos: UInt32 = 0
        for inst in instruments {
            var idx: [Int] = []
            for s in inst.samples {
                let start = pos
                s.pcm.withUnsafeBufferPointer { smpl.append(Data(buffer: $0)) }
                pos += UInt32(s.pcm.count)
                let end = pos
                smpl.append(Data(count: 46 * 2))
                pos += 46
                idx.append(headers.count)
                headers.append((s.name, start, end, UInt32(s.rate), UInt8(clamping: s.root)))
            }
            sampleIndex.append(idx)
        }

        // instruments: inst, ibag, igen
        var inst = Data(), ibag = Data(), igen = Data()
        var genCount: UInt16 = 0, bagCount: UInt16 = 0
        for (ii, ins) in instruments.enumerated() {
            inst.append(name20(ins.name)); inst.append(u16(bagCount))
            let release = Int16(clamping: Int((1200 * log2(max(ins.release, 0.001))).rounded()))
            for (k, s) in ins.samples.enumerated() {
                ibag.append(u16(genCount)); ibag.append(u16(0)); bagCount += 1
                igen.append(u16(43)); igen.append(UInt8(clamping: s.lo)); igen.append(UInt8(clamping: s.hi)); genCount += 1
                igen.append(u16(38)); igen.append(s16(release)); genCount += 1
                if ins.attenuation != 0 { igen.append(u16(48)); igen.append(s16(Int16(ins.attenuation))); genCount += 1 }
                igen.append(u16(54)); igen.append(u16(0)); genCount += 1
                igen.append(u16(58)); igen.append(u16(UInt16(s.root))); genCount += 1
                igen.append(u16(53)); igen.append(u16(UInt16(sampleIndex[ii][k]))); genCount += 1
            }
        }
        inst.append(name20("EOI")); inst.append(u16(bagCount))
        ibag.append(u16(genCount)); ibag.append(u16(0))
        igen.append(Data(count: 4))
        let imod = Data(count: 10)

        // presets: one preset per instrument, program = index
        var phdr = Data(), pbag = Data(), pgen = Data()
        var pg: UInt16 = 0
        for (ii, ins) in instruments.enumerated() {
            phdr.append(name20(ins.name)); phdr.append(u16(UInt16(ii))); phdr.append(u16(0)); phdr.append(u16(UInt16(ii)))
            phdr.append(u32(0)); phdr.append(u32(0)); phdr.append(u32(0))
            pbag.append(u16(pg)); pbag.append(u16(0))
            pgen.append(u16(41)); pgen.append(u16(UInt16(ii))); pg += 1
        }
        phdr.append(name20("EOP")); phdr.append(u16(0)); phdr.append(u16(0)); phdr.append(u16(UInt16(instruments.count)))
        phdr.append(u32(0)); phdr.append(u32(0)); phdr.append(u32(0))
        pbag.append(u16(pg)); pbag.append(u16(0))
        pgen.append(Data(count: 4))
        let pmod = Data(count: 10)

        var shdr = Data()
        for h in headers {
            shdr.append(name20(h.name))
            shdr.append(u32(h.start)); shdr.append(u32(h.end))
            shdr.append(u32(h.start + 8)); shdr.append(u32(max(h.start + 9, h.end - 8)))
            shdr.append(u32(h.rate)); shdr.append(h.root); shdr.append(UInt8(0))
            shdr.append(u16(0)); shdr.append(u16(1))
        }
        shdr.append(name20("EOS")); shdr.append(Data(count: 46 - 20))

        let info = list("INFO", [chunk("ifil", u16(2) + u16(1)), chunk("isng", zstr("EMU8000")), chunk("INAM", zstr("Keyfall Piano"))])
        let sdta = list("sdta", [chunk("smpl", smpl)])
        let pdta = list("pdta", [chunk("phdr", phdr), chunk("pbag", pbag), chunk("pmod", pmod), chunk("pgen", pgen),
                                 chunk("inst", inst), chunk("ibag", ibag), chunk("imod", imod), chunk("igen", igen), chunk("shdr", shdr)])
        var body = Data("sfbk".utf8)
        body.append(info); body.append(sdta); body.append(pdta)
        var riff = Data("RIFF".utf8)
        riff.append(u32(UInt32(body.count)))
        riff.append(body)
        return riff
    }

    private func chunk(_ id: String, _ payload: Data) -> Data {
        var d = Data(id.utf8)
        d.append(u32(UInt32(payload.count)))
        d.append(payload)
        if payload.count % 2 == 1 { d.append(0) }
        return d
    }

    private func list(_ type: String, _ chunks: [Data]) -> Data {
        var payload = Data(type.utf8)
        for c in chunks { payload.append(c) }
        return chunk("LIST", payload)
    }

    private func zstr(_ s: String) -> Data {
        var d = Data(s.utf8)
        d.append(0)
        if d.count % 2 == 1 { d.append(0) }
        return d
    }

    private func name20(_ s: String) -> Data {
        var d = Data(s.utf8.prefix(19))
        d.append(Data(count: 20 - d.count))
        return d
    }

    private func u16(_ v: UInt16) -> Data { withUnsafeBytes(of: v.littleEndian) { Data($0) } }
    private func s16(_ v: Int16) -> Data { withUnsafeBytes(of: v.littleEndian) { Data($0) } }
    private func u32(_ v: UInt32) -> Data { withUnsafeBytes(of: v.littleEndian) { Data($0) } }
}
