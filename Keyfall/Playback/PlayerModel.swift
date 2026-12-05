import Foundation
import Observation
import SwiftUI

/// Everything the practice screen shows and changes. Settings are saved per song in practice.json.
@MainActor @Observable
final class PlayerModel {
    let item: SongItem
    let song: PreparedSong
    let playback: Playback
    private weak var library: Library?

    private(set) var isPlaying = false
    var rate: Double { didSet { playback.setRate(rate); persist() } }
    var hands: HandMode { didSet { playback.setHands(hands.userHands); persist() } }
    var wait: Bool { didSet { playback.setWait(wait); persist() } }
    var loopOn: Bool { didSet { applyLoop(); persist() } }
    var loopFrom: Int { didSet { applyLoop(); persist() } }
    var loopTo: Int { didSet { applyLoop(); persist() } }
    var trainer: Bool { didSet { persist() } }
    var fragments: [Fragment]

    var metronome = UserDefaults.standard.bool(forKey: "metronome") {
        didSet { playback.setMetronome(metronome); UserDefaults.standard.set(metronome, forKey: "metronome") }
    }
    var countIn = UserDefaults.standard.object(forKey: "countIn") as? Bool ?? true {
        didSet { UserDefaults.standard.set(countIn, forKey: "countIn") }
    }
    var autoPedal = UserDefaults.standard.object(forKey: "autoPedal") as? Bool ?? true {
        didSet { playback.setAutoPedal(autoPedal); UserDefaults.standard.set(autoPedal, forKey: "autoPedal") }
    }
    var showSheet = UserDefaults.standard.object(forKey: "showSheet") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showSheet, forKey: "showSheet") }
    }
    var visibleBeats = UserDefaults.standard.object(forKey: "visibleBeats") as? Double ?? 7 {
        didSet { UserDefaults.standard.set(visibleBeats, forKey: "visibleBeats") }
    }
    var noteNames = NoteNames(rawValue: UserDefaults.standard.string(forKey: "noteNames") ?? "") ?? .none {
        didSet { UserDefaults.standard.set(noteNames.rawValue, forKey: "noteNames") }
    }
    var echo = UserDefaults.standard.object(forKey: "echo") as? Bool ?? true {
        didSet { UserDefaults.standard.set(echo, forKey: "echo") }
    }
    /// A mistake inside a repeat sends you back to its first measure.
    var strictLoop = UserDefaults.standard.object(forKey: "strictLoop") as? Bool ?? true {
        didSet { UserDefaults.standard.set(strictLoop, forKey: "strictLoop"); cleanPasses = 0 }
    }
    /// Lowest C played by the computer keyboard on Mac.
    var typingBase = UserDefaults.standard.object(forKey: "typingBase") as? Int ?? 60 {
        didSet { UserDefaults.standard.set(typingBase, forKey: "typingBase") }
    }
    var typingHints = UserDefaults.standard.object(forKey: "typingHints") as? Bool ?? true {
        didSet { UserDefaults.standard.set(typingHints, forKey: "typingHints") }
    }

    var showPanel = false
    var showScore = false
    var toast: String?
    private var toastTask: Task<Void, Never>?

    /// Keys the user holds now, with the time they went down.
    private(set) var held: [Int: CFTimeInterval] = [:]
    /// Short colored flashes on keys after a press: true correct, false wrong.
    private(set) var flashes: [Int: (CFTimeInterval, Bool)] = [:]
    private(set) var hits = 0
    private(set) var misses = 0
    /// Repeats in a row played without a mistake while the strict repeat is on.
    private(set) var cleanPasses = 0
    private var passHits = 0
    private var restartTask: Task<Void, Never>?
    private var sustain = false
    private var sustained: Set<Int> = []

    private var practiceTimer: Timer?
    private var lastTick = Date()
    private var unsavedSeconds: Double = 0

    init(item: SongItem, song: PreparedSong, library: Library) {
        self.item = item
        self.song = song
        self.library = library
        let p = item.practice
        playback = Playback(song: song)
        rate = p.rate
        hands = p.hands
        wait = p.wait
        loopOn = p.loopOn
        let count = max(1, song.measureCount)
        loopFrom = max(1, min(count, p.loopFrom))
        loopTo = max(1, min(count, max(p.loopFrom, p.loopTo)))
        trainer = p.trainer
        fragments = p.fragments
        playback.setRate(rate)
        playback.setHands(hands.userHands)
        playback.setWait(wait)
        playback.setMetronome(metronome)
        playback.setAutoPedal(autoPedal)
        applyLoop()
        let startMeasure = max(1, min(count, p.lastMeasure))
        playback.seek(loopOn ? song.start(of: loopFrom) : song.start(of: startMeasure))
        playback.onEvent = { [weak self] e in self?.handle(e) }
        library.updatePractice(item.id) {
            $0.sessions += 1
            $0.lastOpened = Date()
        }
        practiceTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.countPractice() }
        }
        MIDIInput.shared.onNote = { [weak self] m, v, on in
            Task { @MainActor in
                if on { self?.press(m, velocity: v, source: .midi) } else { self?.release(m) }
            }
        }
        MIDIInput.shared.onPedal = { [weak self] down in
            Task { @MainActor in self?.setSustain(down) }
        }
    }

    func close() {
        let b = playback.currentBeat
        playback.shutdown()
        practiceTimer?.invalidate()
        MIDIInput.shared.onNote = nil
        MIDIInput.shared.onPedal = nil
        flushPractice(measure: song.measureNumber(at: b))
    }

    // MARK: transport

    func togglePlay() {
        if isPlaying { pause() } else { play() }
    }

    func play() {
        restartTask?.cancel()
        restartTask = nil
        passHits = 0
        if loopOn {
            let b = playback.currentBeat
            if b < song.start(of: loopFrom) - 0.01 || b >= song.end(of: loopTo) - 0.01 { playback.seek(song.start(of: loopFrom)) }
        }
        playback.play(countIn: countIn)
        isPlaying = true
        lastTick = Date()
    }

    func pause() {
        restartTask?.cancel()
        restartTask = nil
        playback.pause()
        isPlaying = false
        flushPractice(measure: song.measureNumber(at: playback.currentBeat))
    }

    func seek(beat: Double) {
        playback.seek(beat)
    }

    func seek(measure n: Int) {
        let c = max(1, min(song.measureCount, n))
        playback.seek(song.start(of: c))
    }

    func step(_ delta: Int) {
        let cur = song.measureNumber(at: playback.currentBeat + 0.001)
        let m = song.measure(cur)
        let atStart = m.map { abs(playback.currentBeat - $0.t) < 0.25 } ?? true
        if delta < 0 && !atStart { seek(measure: cur) } else { seek(measure: cur + delta) }
    }

    func restart() {
        seek(measure: loopOn ? loopFrom : 1)
    }

    var currentMeasure: Int { song.measureNumber(at: playback.positionBeat + 0.0001) }

    // MARK: loop and fragments

    private func applyLoop() {
        if loopTo < loopFrom { loopTo = loopFrom }
        playback.setLoop(loopOn ? (song.start(of: loopFrom), song.end(of: loopTo)) : nil)
        cleanPasses = 0
        passHits = 0
    }

    /// The repeat button: turns on a repeat of the measure you are in, or turns the repeat off.
    func toggleLoop() {
        if loopOn {
            loopOn = false
            flash("Повтор выключен")
        } else {
            loopCurrentMeasure()
        }
    }

    func loopCurrentMeasure() {
        let cur = currentMeasure
        loopFrom = cur
        loopTo = cur
        loopOn = true
        if !isPlaying { seek(measure: cur) }
        flash(strictLoop && hands != .listen ? "Повтор такта \(cur), ошибка вернёт в начало" : "Повтор такта \(cur)")
    }

    /// Range picked with the steppers of the panel.
    func setLoopRange(from: Int, to: Int) {
        let a = max(1, min(song.measureCount, from)), b = max(a, min(song.measureCount, to))
        loopFrom = a
        loopTo = b
        loopOn = true
        if !isPlaying { seek(measure: a) }
    }

    private var strictActive: Bool { strictLoop && loopOn && hands != .listen }

    /// A wrong key or a note left silent.
    private func mistake(_ m: Int) {
        misses += 1
        flashes[m] = (CACurrentMediaTime(), false)
        guard strictActive, isPlaying, restartTask == nil else { return }
        cleanPasses = 0
        passHits = 0
        playback.pause()
        playback.seek(song.start(of: loopFrom))
        flash(loopFrom == loopTo ? "Ошибка, ещё раз такт \(loopFrom)" : "Ошибка, ещё раз с такта \(loopFrom)")
        restartTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(650))
            guard let self, !Task.isCancelled else { return }
            self.restartTask = nil
            self.playback.play(countIn: self.countIn)
        }
    }

    func loopHere(span: Int = 4) {
        let cur = currentMeasure
        loopFrom = cur
        loopTo = min(song.measureCount, cur + span - 1)
        loopOn = true
        if !isPlaying { seek(measure: cur) }
        flash(loopTo > loopFrom ? "Повтор тактов с \(loopFrom) по \(loopTo)" : "Повтор такта \(loopFrom)")
    }

    func setLoop(from: Int, to: Int) {
        let a = max(1, min(from, to)), b = min(song.measureCount, max(from, to))
        loopFrom = a
        loopTo = b
        loopOn = true
        seek(measure: a)
        flash(b > a ? "Повтор тактов с \(a) по \(b)" : "Повтор такта \(a)")
    }

    func saveFragment(name: String? = nil) {
        let n = name?.trimmingCharacters(in: .whitespaces).isEmpty == false ? name! :
            (loopFrom == loopTo ? "Такт \(loopFrom)" : "Такты с \(loopFrom) по \(loopTo)")
        fragments.append(Fragment(name: n, from: loopFrom, to: loopTo))
        persist()
        flash("Момент сохранён")
    }

    func useFragment(_ f: Fragment) {
        loopFrom = f.from
        loopTo = f.to
        loopOn = true
        seek(measure: f.from)
        if f.bestRate > 0 { rate = min(rate, max(0.25, f.bestRate)) }
        flash("«\(f.name)»")
    }

    func deleteFragments(_ offsets: IndexSet) {
        fragments.remove(atOffsets: offsets)
        persist()
    }

    func renameFragment(_ id: UUID, _ name: String) {
        guard let i = fragments.firstIndex(where: { $0.id == id }) else { return }
        fragments[i].name = name
        persist()
    }

    private func handle(_ e: Playback.Event) {
        switch e {
        case .finished:
            isPlaying = false
            flushPractice(measure: song.measureCount)
            flash("Конец, отличная работа")
        case .loopWrapped(let n):
            let strict = strictActive
            let clean = strict && passHits > 0
            passHits = 0
            if strict && !clean {
                flash("Круг \(n)")
                return
            }
            if clean { cleanPasses += 1 }
            if let i = fragments.firstIndex(where: { $0.from == loopFrom && $0.to == loopTo }) {
                fragments[i].plays += 1
                fragments[i].bestRate = max(fragments[i].bestRate, rate)
                persist()
            }
            let label = clean ? "Чисто \(cleanPasses) \(ruCount(cleanPasses, "раз", "раза", "раз")) подряд" : "Круг \(n)"
            if trainer && rate < 1 - 0.001 {
                rate = min(1, (rate * 100 + 5).rounded() / 100)
                flash("\(label), скорость \(Int((rate * 100).rounded()))%")
            } else {
                flash(label)
            }
        case .missed(let m):
            mistake(m)
        }
    }

    // MARK: input

    enum Source { case touch, midi, keys }

    func press(_ m: Int, velocity: Double = 0.7, source: Source) {
        guard m >= 21, m <= 108 else { return }
        if held[m] != nil, source != .midi { return }
        held[m] = CACurrentMediaTime()
        sustained.remove(m)
        if echo {
            PianoAudio.shared.noteOff(m, channel: 1)
            PianoAudio.shared.noteOn(m, velocity: velocity, channel: 1)
        }
        let r = playback.userPress(m)
        switch r {
        case .correct:
            hits += 1
            passHits += 1
            flashes[m] = (CACurrentMediaTime(), true)
        case .wrong:
            mistake(m)
        case .neutral:
            break
        }
    }

    func release(_ m: Int) {
        held[m] = nil
        if sustain { sustained.insert(m); return }
        PianoAudio.shared.noteOff(m, channel: 1)
    }

    func setSustain(_ down: Bool) {
        sustain = down
        PianoAudio.shared.pedal(down, channel: 1)
        if !down {
            for m in sustained where held[m] == nil { PianoAudio.shared.noteOff(m, channel: 1) }
            sustained.removeAll()
        }
    }

    func resetScore() {
        hits = 0
        misses = 0
    }

    var accuracy: Int? {
        let total = hits + misses
        return total < 5 ? nil : Int((Double(hits) / Double(total) * 100).rounded())
    }

    // MARK: toast

    func flash(_ text: String) {
        toastTask?.cancel()
        withAnimation(.spring(duration: 0.35)) { toast = text }
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.2))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.3)) { self?.toast = nil }
        }
    }

    // MARK: persistence

    private func persist() {
        guard let library else { return }
        let r = rate, h = hands, w = wait, lo = loopOn, lf = loopFrom, lt = loopTo, tr = trainer, fr = fragments
        library.updatePractice(item.id) {
            $0.rate = r; $0.hands = h; $0.wait = w; $0.loopOn = lo; $0.loopFrom = lf; $0.loopTo = lt
            $0.trainer = tr; $0.fragments = fr
        }
    }

    private func countPractice() {
        let now = Date()
        if isPlaying {
            unsavedSeconds += min(2, now.timeIntervalSince(lastTick))
            if !playback.isPlaying && restartTask == nil { isPlaying = false }
        }
        lastTick = now
        if unsavedSeconds >= 20 { flushPractice(measure: currentMeasure) }
    }

    private func flushPractice(measure: Int) {
        guard let library else { return }
        let secs = unsavedSeconds
        unsavedSeconds = 0
        let day = Self.dayFormatter.string(from: Date())
        library.updatePractice(item.id) { p in
            p.seconds += secs
            p.lastMeasure = measure
            p.furthestMeasure = max(p.furthestMeasure, measure)
            if secs > 0 {
                if let i = p.days.firstIndex(where: { $0.day == day }) { p.days[i].seconds += secs } else { p.days.append(DayStat(day: day, seconds: secs)) }
                if p.days.count > 120 { p.days.removeFirst(p.days.count - 120) }
            }
        }
    }

    static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()
}
