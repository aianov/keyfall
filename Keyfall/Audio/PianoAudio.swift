import Foundation
import AVFoundation
#if os(macOS)
import CoreAudio
#endif

/// The audio graph: a piano sampler through a light reverb, and a separate sampler for metronome clicks.
/// Note calls are safe from any thread. Channel 0 plays the song, channel 1 plays what the user presses.
final class PianoAudio: @unchecked Sendable {
    static let shared = PianoAudio()

    let engine = AVAudioEngine()
    let piano = AVAudioUnitSampler()
    let click = AVAudioUnitSampler()
    let reverb = AVAudioUnitReverb()
    private var bankURL: URL?
    private let lock = NSLock()
    private var started = false

    var volume: Float {
        get { engine.mainMixerNode.outputVolume }
        set { engine.mainMixerNode.outputVolume = newValue }
    }

    var reverbMix: Float {
        get { reverb.wetDryMix }
        set { reverb.wetDryMix = newValue }
    }

    private init() {
        engine.attach(piano)
        engine.attach(click)
        engine.attach(reverb)
        reverb.loadFactoryPreset(.mediumHall)
        reverb.wetDryMix = Float(UserDefaults.standard.object(forKey: "reverb") as? Double ?? 16)
        engine.connect(piano, to: reverb, format: nil)
        engine.connect(reverb, to: engine.mainMixerNode, format: nil)
        engine.connect(click, to: engine.mainMixerNode, format: nil)
        engine.mainMixerNode.outputVolume = Float(UserDefaults.standard.object(forKey: "volume") as? Double ?? 0.9)
        NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self] _ in
            self?.restart()
        }
        #if os(iOS)
        NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: nil) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  AVAudioSession.InterruptionType(rawValue: raw) == .ended else { return }
            self?.restart()
        }
        #endif
    }

    /// Short output buffer so a key sounds right away.
    private func lowLatency() {
        #if os(iOS)
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(.playback, mode: .default, options: [])
        try? s.setPreferredIOBufferDuration(0.005)
        try? s.setActive(true)
        #else
        guard let au = engine.outputNode.audioUnit else { return }
        var frames: UInt32 = 128
        AudioUnitSetProperty(au, kAudioDevicePropertyBufferFrameSize, kAudioUnitScope_Global, 0, &frames, UInt32(MemoryLayout<UInt32>.size))
        #endif
    }

    func start() {
        lock.lock(); defer { lock.unlock() }
        guard !started else { return }
        lowLatency()
        engine.prepare()
        do {
            try engine.start()
            started = true
        } catch {
            started = false
        }
    }

    func restart() {
        lock.lock()
        started = false
        lock.unlock()
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(true)
        #else
        lowLatency()
        #endif
        if !engine.isRunning { try? engine.start() }
        lock.lock(); started = engine.isRunning; lock.unlock()
        if let url = bankURL { _ = loadBank(url) }
    }

    func ensureRunning() {
        if !engine.isRunning { restart() }
    }

    @discardableResult
    func loadBank(_ url: URL) -> Bool {
        do {
            try piano.loadSoundBankInstrument(at: url, program: 0, bankMSB: UInt8(kAUSampler_DefaultMelodicBankMSB), bankLSB: UInt8(kAUSampler_DefaultBankLSB))
            try click.loadSoundBankInstrument(at: url, program: 1, bankMSB: UInt8(kAUSampler_DefaultMelodicBankMSB), bankLSB: UInt8(kAUSampler_DefaultBankLSB))
            bankURL = url
            return true
        } catch {
            return false
        }
    }

    func noteOn(_ m: Int, velocity: Double, channel: UInt8 = 0) {
        let v = UInt8(max(1, min(127, Int(18 + pow(max(0, min(1, velocity)), 1.1) * 109))))
        piano.startNote(UInt8(clamping: m), withVelocity: v, onChannel: channel)
    }

    func noteOff(_ m: Int, channel: UInt8 = 0) {
        piano.stopNote(UInt8(clamping: m), onChannel: channel)
    }

    func pedal(_ down: Bool, channel: UInt8) {
        piano.sendController(64, withValue: down ? 127 : 0, onChannel: channel)
    }

    func pedalBoth(_ down: Bool) {
        pedal(down, channel: 0)
        pedal(down, channel: 1)
    }

    /// Silences the song channel; the user's own notes keep ringing.
    func songOff() {
        piano.sendController(64, withValue: 0, onChannel: 0)
        piano.sendController(123, withValue: 0, onChannel: 0)
    }

    func allOff() {
        for ch: UInt8 in [0, 1] {
            piano.sendController(64, withValue: 0, onChannel: ch)
            piano.sendController(123, withValue: 0, onChannel: ch)
        }
    }

    func tick(accent: Bool) {
        click.startNote(accent ? 84 : 76, withVelocity: accent ? 120 : 90, onChannel: 0)
    }
}
