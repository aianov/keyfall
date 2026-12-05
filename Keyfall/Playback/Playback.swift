import Foundation
import QuartzCore

/// Plays a prepared song on its own high priority thread.
/// The clock runs in quarter beats; the UI reads `snapshot()` every frame.
final class Playback: @unchecked Sendable {
    struct Snapshot {
        var beat: Double
        var playing: Bool
        var frozen: Bool
        var countIn: Bool
        var waitMidis: [Int]
        var waitBeat: Double?
        var countdown: Int
    }

    enum PressResult { case neutral, correct, wrong }

    enum Event { case finished, loopWrapped(Int), missed(Int) }

    private struct Ev {
        var beat: Double
        var kind: UInt8     // 0 off, 1 pedal up, 2 pedal down, 3 on, 4 tick, 5 accent tick
        var midi: Int16
        var vel: Float
        var hand: Int8
        var id: Int32
    }

    private struct Group {
        var t: Double
        var midis: [Int]
    }

    let song: PreparedSong
    private let audio = PianoAudio.shared
    private let lock = NSLock()
    private var evs: [Ev] = []
    private var cursor = 0
    private var playing = false
    private var frozen = false
    private var beat0: Double = 0
    private var t0: CFTimeInterval = 0
    private var rate: Double = 1
    private var hands: Set<Int> = []
    private var wait = false
    private var groups: [Group] = []
    private var gi = 0
    private var pressedAt: [Int: Double] = [:]
    private var loop: (Double, Double)?
    private var metronome = false
    private var autoPedal = true
    private var owner: [Int16: Int32] = [:]
    private var countClicks: [Ev] = []
    private var countCursor = 0
    private var countEnd: Double = -1
    private var alive = true
    private var loopCount = 0
    /// Notes of the user's hands already answered by a press in this pass (indices into song.notes).
    private var matched = Set<Int>()
    /// Next note to check for a miss when the song does not wait.
    private var missCursor = 0
    /// The user pressed something since the last start, so silent notes count as misses.
    private var engaged = false
    private var thread: Thread?

    /// Called on the main thread.
    var onEvent: ((Event) -> Void)?

    init(song: PreparedSong) {
        self.song = song
        buildEvents()
        rebuildGroups()
        let t = Thread { [weak self] in self?.run() }
        t.qualityOfService = .userInteractive
        t.name = "keyfall.playback"
        thread = t
        t.start()
    }

    func shutdown() {
        lock.lock()
        alive = false
        playing = false
        lock.unlock()
        audio.allOff()
    }

    // MARK: setup

    private func buildEvents() {
        var list: [Ev] = []
        list.reserveCapacity(song.notes.count * 2 + song.pedal.count * 2 + Int(song.totalBeats) + 8)
        for (i, n) in song.notes.enumerated() {
            list.append(Ev(beat: n.t, kind: 3, midi: Int16(n.m), vel: Float(n.v), hand: Int8(n.h), id: Int32(i)))
            list.append(Ev(beat: n.t + max(0.05, n.d) - 0.002, kind: 0, midi: Int16(n.m), vel: 0, hand: Int8(n.h), id: Int32(i)))
        }
        for (a, b) in song.pedal {
            list.append(Ev(beat: a + 0.01, kind: 2, midi: 0, vel: 0, hand: -1, id: -1))
            list.append(Ev(beat: b, kind: 1, midi: 0, vel: 0, hand: -1, id: -1))
        }
        for m in song.measures {
            var k = 0.0
            while k < m.len - 1e-6 {
                list.append(Ev(beat: m.t + k, kind: k == 0 ? 5 : 4, midi: 0, vel: 0, hand: -1, id: -1))
                k += 1
            }
        }
        list.sort { a, b in
            if a.beat != b.beat { return a.beat < b.beat }
            return a.kind < b.kind
        }
        evs = list
    }

    private func rebuildGroups() {
        var out: [Group] = []
        for n in song.notes where hands.contains(n.h) {
            if let last = out.last, n.t - last.t < 0.07 {
                if !out[out.count - 1].midis.contains(n.m) { out[out.count - 1].midis.append(n.m) }
            } else {
                out.append(Group(t: n.t, midis: [n.m]))
            }
        }
        groups = out
    }

    // MARK: clock

    private func beatLocked(_ now: CFTimeInterval) -> Double {
        if !playing || frozen { return beat0 }
        return beat0 + (now - t0) * song.tempo / 60 * rate
    }

    func snapshot() -> Snapshot {
        lock.lock(); defer { lock.unlock() }
        let b = beatLocked(CACurrentMediaTime())
        var midis: [Int] = []
        var wb: Double?
        if wait, !hands.isEmpty, gi < groups.count, groups[gi].t - b < 4 {
            midis = groups[gi].midis
            wb = groups[gi].t
        }
        let counting = playing && b < countEnd
        let cd = counting ? Int((countEnd - b - 1e-6).rounded(.up)) : 0
        return Snapshot(beat: b, playing: playing, frozen: frozen, countIn: counting, waitMidis: midis, waitBeat: wb, countdown: cd)
    }

    var currentBeat: Double {
        lock.lock(); defer { lock.unlock() }
        return beatLocked(CACurrentMediaTime())
    }

    var isPlaying: Bool {
        lock.lock(); defer { lock.unlock() }
        return playing
    }

    /// Where the song is, counting a running count in as already at its start.
    var positionBeat: Double {
        lock.lock(); defer { lock.unlock() }
        return max(beatLocked(CACurrentMediaTime()), countEnd)
    }

    // MARK: controls

    func play(countIn: Bool) {
        audio.ensureRunning()
        lock.lock()
        guard !playing else { lock.unlock(); return }
        var start = beat0
        if start >= song.totalBeats - 0.01 { start = loop?.0 ?? 0 }
        seekLocked(start)
        countClicks = []
        countCursor = 0
        countEnd = -1
        if countIn {
            let mi = song.measureIndex(at: start)
            let len = song.measures.isEmpty ? 4 : song.measures[mi].len
            let beats = max(2, min(8, Int(len.rounded(.down))))
            for k in 0..<beats {
                countClicks.append(Ev(beat: start - Double(beats - k), kind: k == 0 ? 5 : 4, midi: 0, vel: 0, hand: -1, id: -1))
            }
            countEnd = start
            beat0 = start - Double(beats)
        }
        t0 = CACurrentMediaTime()
        playing = true
        frozen = false
        lock.unlock()
        audio.pedalBoth(autoPedal && song.pedalDown(at: max(0, start)))
    }

    func pause() {
        lock.lock()
        if playing {
            let b = beatLocked(CACurrentMediaTime())
            beat0 = max(b, countEnd > b ? countEnd : b)
            playing = false
            frozen = false
            countEnd = -1
        }
        lock.unlock()
        audio.songOff()
    }

    func seek(_ beat: Double) {
        lock.lock()
        seekLocked(max(0, min(song.totalBeats, beat)))
        let wasPlaying = playing
        lock.unlock()
        audio.songOff()
        if wasPlaying { audio.pedalBoth(autoPedal && song.pedalDown(at: beat)) }
    }

    private func seekLocked(_ b: Double) {
        beat0 = b
        t0 = CACurrentMediaTime()
        frozen = false
        cursor = lowerBound(b)
        gi = groups.firstIndex { $0.t >= b - 1e-6 } ?? groups.count
        pressedAt.removeAll()
        owner.removeAll()
        countClicks = []
        countEnd = -1
        matched.removeAll()
        missCursor = song.lowerBound(b - 1e-6)
        engaged = false
    }

    private func lowerBound(_ b: Double) -> Int {
        var lo = 0, hi = evs.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if evs[mid].beat < b - 1e-9 { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    func setRate(_ r: Double) {
        lock.lock()
        let now = CACurrentMediaTime()
        beat0 = beatLocked(now)
        t0 = now
        rate = max(0.1, min(2, r))
        lock.unlock()
    }

    func setHands(_ h: Set<Int>) {
        lock.lock()
        hands = h
        rebuildGroups()
        let b = beatLocked(CACurrentMediaTime())
        gi = groups.firstIndex { $0.t >= b - 1e-6 } ?? groups.count
        if frozen { frozen = false; t0 = CACurrentMediaTime() }
        owner.removeAll()
        matched.removeAll()
        missCursor = song.lowerBound(b - 1e-6)
        lock.unlock()
        audio.songOff()
        if isPlaying { audio.pedalBoth(autoPedal && song.pedalDown(at: currentBeat)) }
    }

    func setWait(_ on: Bool) {
        lock.lock()
        wait = on
        if !on && frozen { frozen = false; t0 = CACurrentMediaTime() }
        let b = beatLocked(CACurrentMediaTime())
        gi = groups.firstIndex { $0.t >= b - 1e-6 } ?? groups.count
        missCursor = song.lowerBound(b - 1e-6)
        lock.unlock()
    }

    func setLoop(_ range: (Double, Double)?) {
        lock.lock()
        loop = range
        loopCount = 0
        lock.unlock()
    }

    func setMetronome(_ on: Bool) {
        lock.lock(); metronome = on; lock.unlock()
    }

    func setAutoPedal(_ on: Bool) {
        lock.lock(); autoPedal = on; lock.unlock()
        if !on { audio.pedalBoth(false) }
    }

    /// A key pressed by the user (screen, MIDI keyboard).
    func userPress(_ m: Int) -> PressResult {
        lock.lock(); defer { lock.unlock() }
        let b = beatLocked(CACurrentMediaTime())
        pressedAt[m] = b
        guard playing, !hands.isEmpty, b >= countEnd else { return .neutral }
        engaged = true
        if wait {
            guard gi < groups.count else { return .neutral }
            let g = groups[gi]
            if g.midis.contains(m) { return .correct }
            return g.t - b < 1.5 ? .wrong : .neutral
        }
        let tol = missTolerance
        var j = song.lowerBound(b - tol)
        var repeated = false
        while j < song.notes.count, song.notes[j].t <= b + tol {
            let n = song.notes[j]
            if n.m == m && hands.contains(n.h) {
                if matched.insert(j).inserted { return .correct }
                repeated = true
            }
            j += 1
        }
        return repeated ? .neutral : .wrong
    }

    private var missTolerance: Double { 0.35 * max(1, rate) }

    // MARK: thread

    private func run() {
        while true {
            lock.lock()
            let isAlive = alive
            let isPlaying = playing
            lock.unlock()
            if !isAlive { return }
            if isPlaying { tick() }
            usleep(isPlaying ? 1500 : 15000)
        }
    }

    private enum Action {
        case on(Int, Float), off(Int), pedal(Bool), tick(Bool), songOff, finished, wrapped(Int), missed(Int)
    }

    private func tick() {
        var actions: [Action] = []
        lock.lock()
        guard playing else { lock.unlock(); return }
        let now = CACurrentMediaTime()
        var b = beatLocked(now)

        // count in clicks
        while countCursor < countClicks.count, countClicks[countCursor].beat <= b {
            actions.append(.tick(countClicks[countCursor].kind == 5))
            countCursor += 1
        }

        if let (la, lb) = loop, b >= lb {
            let wasEngaged = engaged
            seekLocked(la)
            engaged = wasEngaged
            loopCount += 1
            actions.append(.songOff)
            actions.append(.pedal(autoPedal && song.pedalDown(at: la)))
            actions.append(.wrapped(loopCount))
            b = la
        } else if b >= song.totalBeats + 0.5 {
            playing = false
            frozen = false
            beat0 = song.totalBeats
            actions.append(.songOff)
            actions.append(.finished)
            lock.unlock()
            perform(actions)
            return
        }

        let waiting = wait && !hands.isEmpty
        if waiting {
            while gi < groups.count, groups[gi].t <= b + 0.002, satisfied(gi) {
                if frozen {
                    frozen = false
                    beat0 = groups[gi].t
                    t0 = now
                    b = groups[gi].t
                }
                gi += 1
            }
            if gi < groups.count, b >= groups[gi].t, !frozen {
                frozen = true
                beat0 = groups[gi].t
                b = beat0
            }
        } else if frozen {
            frozen = false
            beat0 = b
            t0 = now
        }

        let boundary = waiting && gi < groups.count ? groups[gi].t - 1e-6 : Double.infinity
        while cursor < evs.count {
            let e = evs[cursor]
            if e.beat > b { break }
            if e.kind == 3 && e.beat >= boundary { break }
            cursor += 1
            switch e.kind {
            case 3:
                if hands.contains(Int(e.hand)) { continue }
                if owner[e.midi] != nil { actions.append(.off(Int(e.midi))) }
                owner[e.midi] = e.id
                actions.append(.on(Int(e.midi), e.vel))
            case 0:
                if owner[e.midi] == e.id {
                    owner[e.midi] = nil
                    actions.append(.off(Int(e.midi)))
                }
            case 1:
                if autoPedal { actions.append(.pedal(false)) }
            case 2:
                if autoPedal { actions.append(.pedal(true)) }
            case 4, 5:
                if metronome && e.beat >= countEnd { actions.append(.tick(e.kind == 5)) }
            default:
                break
            }
        }

        if !waiting, !hands.isEmpty, b >= countEnd {
            let tol = missTolerance
            while missCursor < song.notes.count, song.notes[missCursor].t + tol < b {
                let n = song.notes[missCursor]
                if engaged, hands.contains(n.h), !matched.contains(missCursor) { actions.append(.missed(n.m)) }
                missCursor += 1
            }
        }
        lock.unlock()
        perform(actions)
    }

    private func satisfied(_ i: Int) -> Bool {
        let g = groups[i]
        let prev = i > 0 ? groups[i - 1].t : -1
        let from = max(g.t - 0.6, prev + 0.01)
        for m in g.midis {
            guard let at = pressedAt[m], at >= from else { return false }
        }
        return true
    }

    private func perform(_ actions: [Action]) {
        for a in actions {
            switch a {
            case .on(let m, let v): audio.noteOn(m, velocity: Double(v), channel: 0)
            case .off(let m): audio.noteOff(m, channel: 0)
            case .pedal(let d): audio.pedalBoth(d)
            case .tick(let accent): audio.tick(accent: accent)
            case .songOff: audio.songOff()
            case .finished:
                DispatchQueue.main.async { [weak self] in self?.onEvent?(.finished) }
            case .wrapped(let n):
                DispatchQueue.main.async { [weak self] in self?.onEvent?(.loopWrapped(n)) }
            case .missed(let m):
                DispatchQueue.main.async { [weak self] in self?.onEvent?(.missed(m)) }
            }
        }
    }
}
