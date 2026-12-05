import Foundation
import AVFoundation
import Observation

/// Owns the piano sound: a synthesized fallback that is ready at once,
/// and the Salamander Grand Piano samples, downloaded once and kept on the device.
@MainActor @Observable
final class SoundBank {
    static let shared = SoundBank()

    enum State: Equatable {
        case preparing
        case synth
        case downloading(Double)
        case sampled
        case failed(String)
    }

    private(set) var state: State = .preparing
    var title: String {
        switch state {
        case .preparing: "Готовлю звук"
        case .synth: "Простой звук"
        case .downloading(let p): "Загружаю рояль \(Int(p * 100))%"
        case .sampled: "Рояль Salamander"
        case .failed: "Простой звук, рояль не скачался"
        }
    }

    static let sampleBase = "https://tonejs.github.io/audio/salamander/"
    static let pcFile = ["C", "Cs", "D", "Ds", "E", "F", "Fs", "G", "Gs", "A", "As", "B"]

    private var dir: URL {
        let d = AppPaths.support.appendingPathComponent("Sound", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    private var sampledURL: URL { dir.appendingPathComponent("salamander-v1.sf2") }
    private var synthURL: URL { dir.appendingPathComponent("synth-v1.sf2") }

    private init() {}

    func start() {
        guard state == .preparing else { return }
        let sampled = sampledURL, synth = synthURL
        Task.detached(priority: .userInitiated) {
            PianoAudio.shared.start()
            if FileManager.default.fileExists(atPath: sampled.path), PianoAudio.shared.loadBank(sampled) {
                await MainActor.run { self.state = .sampled }
                return
            }
            if !FileManager.default.fileExists(atPath: synth.path) {
                let data = SoundSynth.bank().data()
                try? data.write(to: synth, options: .atomic)
            }
            _ = PianoAudio.shared.loadBank(synth)
            await MainActor.run {
                self.state = .synth
                self.download()
            }
        }
    }

    func download() {
        if case .downloading = state { return }
        if state == .sampled { return }
        state = .downloading(0)
        let out = sampledURL
        Task.detached(priority: .utility) {
            do {
                let bank = try await Self.fetchSalamander { p in
                    Task { @MainActor in if case .downloading = self.state { self.state = .downloading(p) } }
                }
                try bank.data().write(to: out, options: .atomic)
                guard PianoAudio.shared.loadBank(out) else { throw ImportError("load") }
                await MainActor.run { self.state = .sampled }
            } catch {
                await MainActor.run { self.state = .failed(error.localizedDescription) }
            }
        }
    }

    nonisolated static func fetchSalamander(progress: @escaping @Sendable (Double) -> Void) async throws -> SF2Writer {
        let roots = Array(stride(from: 21, through: 108, by: 3))
        var samples: [Int: SF2Writer.Sample] = [:]
        var done = 0
        try await withThrowingTaskGroup(of: (Int, SF2Writer.Sample).self) { group in
            var next = 0
            func add() {
                guard next < roots.count else { return }
                let m = roots[next]
                next += 1
                group.addTask { (m, try await fetchOne(m)) }
            }
            for _ in 0..<6 { add() }
            while let (m, s) = try await group.next() {
                samples[m] = s
                done += 1
                progress(Double(done) / Double(roots.count))
                add()
            }
        }
        var list: [SF2Writer.Sample] = []
        for (i, m) in roots.enumerated() {
            guard var s = samples[m] else { continue }
            s.lo = i == 0 ? 0 : m - 1
            s.hi = i == roots.count - 1 ? 127 : m + 1
            list.append(s)
        }
        return SF2Writer(instruments: [
            SF2Writer.Instrument(name: "Salamander", samples: list, release: 0.45),
            SoundSynth.clickInstrument(),
        ])
    }

    nonisolated static func fetchOne(_ m: Int) async throws -> SF2Writer.Sample {
        let name = pcFile[m % 12] + String(m / 12 - 1)
        let url = URL(string: sampleBase + name + ".mp3")!
        let (tmp, resp) = try await URLSession.shared.download(from: url)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        let file = tmp.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".mp3")
        try FileManager.default.moveItem(at: tmp, to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let f = try AVAudioFile(forReading: file)
        let fmt = f.processingFormat
        let rate = Int(fmt.sampleRate)
        let maxSec: Double = m < 45 ? 8 : m < 72 ? 6 : 4
        let frames = AVAudioFrameCount(min(Double(f.length), maxSec * fmt.sampleRate))
        guard let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: frames) else { throw URLError(.cannotDecodeContentData) }
        try f.read(into: buf, frameCount: frames)
        let n = Int(buf.frameLength)
        let ch = Int(fmt.channelCount)
        var pcm = [Int16](repeating: 0, count: n)
        guard let data = buf.floatChannelData else { throw URLError(.cannotDecodeContentData) }
        let fade = min(n, Int(0.25 * fmt.sampleRate))
        for i in 0..<n {
            var v: Float = 0
            for c in 0..<ch { v += data[c][i] }
            v /= Float(ch)
            if i >= n - fade { v *= Float(n - i) / Float(fade) }
            pcm[i] = Int16(max(-32767, min(32767, v * 32767)))
        }
        return SF2Writer.Sample(name: name, pcm: pcm, rate: rate, root: m, lo: m, hi: m)
    }
}

/// Synthesized piano-like tones and metronome clicks.
enum SoundSynth {
    static func bank() -> SF2Writer {
        let roots = Array(stride(from: 21, through: 108, by: 6))
        var list: [SF2Writer.Sample] = []
        for (i, m) in roots.enumerated() {
            var s = tone(m)
            s.lo = i == 0 ? 0 : m - 3
            s.hi = i == roots.count - 1 ? 127 : m + 2
            list.append(s)
        }
        return SF2Writer(instruments: [
            SF2Writer.Instrument(name: "Synth Piano", samples: list, release: 0.35),
            clickInstrument(),
        ])
    }

    static func tone(_ m: Int) -> SF2Writer.Sample {
        let rate = 32000
        let f0 = 440 * pow(2, Double(m - 69) / 12)
        let dur = m < 48 ? 4.5 : m < 72 ? 3.2 : 2.2
        let n = Int(dur * Double(rate))
        var out = [Float](repeating: 0, count: n)
        let inharm = 0.00035
        var k = 1
        while k <= 18, Double(k) * f0 < Double(rate) / 2.3 {
            let fk = Double(k) * f0 * sqrt(1 + inharm * Double(k * k))
            let amp = (k == 1 ? 1.0 : 0.75 / pow(Double(k), 1.15)) * exp(-Double(k - 1) * 0.06)
            let fast = 0.35 * pow(261.6 / f0, 0.35) / (1 + 0.25 * Double(k - 1))
            let slow = 2.6 * pow(261.6 / f0, 0.45) / (1 + 0.18 * Double(k - 1))
            let w = 2 * Double.pi * fk / Double(rate)
            let detune = 1 + 0.0007 * Double(k % 3)
            for i in 0..<n {
                let t = Double(i) / Double(rate)
                let env = 0.62 * exp(-t / fast) + 0.38 * exp(-t / slow)
                out[i] += Float(amp * env * (0.6 * sin(w * Double(i)) + 0.4 * sin(w * detune * Double(i))))
            }
            k += 1
        }
        var lp: Float = 0
        var seed: UInt32 = 12345
        for i in 0..<min(n, rate / 30) {
            seed = seed &* 1664525 &+ 1013904223
            let noise = Float(Int32(bitPattern: seed)) / Float(Int32.max)
            lp += 0.25 * (noise - lp)
            out[i] += lp * 0.18 * Float(exp(-Double(i) / Double(rate) / 0.006))
        }
        let attack = Int(0.002 * Double(rate))
        for i in 0..<attack { out[i] *= Float(i) / Float(attack) }
        let fade = Int(0.08 * Double(rate))
        for i in (n - fade)..<n { out[i] *= Float(n - i) / Float(fade) }
        let peak = out.map(abs).max() ?? 1
        let g = 0.82 / max(peak, 0.0001)
        let pcm = out.map { Int16(max(-32767, min(32767, $0 * g * 32767))) }
        return SF2Writer.Sample(name: "tone\(m)", pcm: pcm, rate: rate, root: m, lo: m, hi: m)
    }

    static func clickInstrument() -> SF2Writer.Instrument {
        func click(_ freq: Double, _ name: String, root: Int, lo: Int, hi: Int, gain: Double) -> SF2Writer.Sample {
            let rate = 32000
            let n = Int(0.09 * Double(rate))
            var pcm = [Int16](repeating: 0, count: n)
            var seed: UInt32 = 777
            for i in 0..<n {
                let t = Double(i) / Double(rate)
                seed = seed &* 1664525 &+ 1013904223
                let noise = Double(Int32(bitPattern: seed)) / Double(Int32.max)
                let v = gain * (sin(2 * .pi * freq * t) * exp(-t / 0.018) + 0.25 * noise * exp(-t / 0.003))
                pcm[i] = Int16(max(-32767, min(32767, v * 32767)))
            }
            return SF2Writer.Sample(name: name, pcm: pcm, rate: rate, root: root, lo: lo, hi: hi)
        }
        return SF2Writer.Instrument(name: "Click", samples: [
            click(1250, "tick", root: 76, lo: 0, hi: 79, gain: 0.55),
            click(1900, "accent", root: 84, lo: 80, hi: 127, gain: 0.8),
        ], release: 0.05)
    }
}
