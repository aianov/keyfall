import Foundation

/// The playable score, same format as the web page uses (song.json).
struct SongData: Codable {
    var title: String
    var composer: String?
    var arranger: String?
    var tempo: Double
    var beats: Double
    var pageSize: [Double]?
    var pages: [String]?
    var measures: [Measure]
    var notes: [Note]
    var pedal: [[Double]]?
}

struct Measure: Codable, Hashable {
    /// Measure number, 1 based.
    var n: Int
    /// Start in quarter beats.
    var t: Double
    /// Length in quarter beats.
    var len: Double
    /// PDF page, 1 based.
    var page: Int?
    /// Box on the page in PDF points, top left origin: x0, y0, x1, y1.
    var box: [Double]?
    /// Note columns as pairs of page x and beat offset inside the measure.
    var xs: [[Double]]?
}

struct Note: Codable, Hashable {
    var t: Double
    var d: Double
    var m: Int
    /// 0 is the right hand (upper staff), 1 the left hand.
    var h: Int
    var v: Double
    var n: Int?
}

/// Small summary kept in info.json so the catalog never has to open song.json.
struct SongSummary: Codable, Hashable {
    var measures: Int
    var notes: Int
    var beats: Double
    var tempo: Double
    var lo: Int
    var hi: Int
    /// Short piano roll for the cover: t, midi, duration, hand.
    var preview: [[Double]]

    var seconds: Double { beats * 60 / max(tempo, 1) }

    init(song: SongData) {
        measures = song.measures.count
        notes = song.notes.count
        beats = song.beats
        tempo = song.tempo
        lo = song.notes.map(\.m).min() ?? 48
        hi = song.notes.map(\.m).max() ?? 84
        let sorted = song.notes.sorted { $0.t < $1.t }
        let start = sorted.first?.t ?? 0
        preview = sorted.prefix { $0.t < start + 28 }.prefix(220).map {
            [($0.t - start).rounded3, Double($0.m), $0.d.rounded3, Double($0.h)]
        }
    }
}

extension Double {
    var rounded3: Double { (self * 1000).rounded() / 1000 }
}

enum SongSource: String, Codable {
    case pdf, midi, json, bundled
}

enum SongStatus: String, Codable {
    case ready, pending, converting, failed
}

/// info.json in every song folder.
struct SongInfo: Codable, Hashable {
    var title: String
    var artist: String
    var arranger: String?
    var addedAt: Date
    var source: SongSource
    var status: SongStatus
    var statusNote: String?
    var favorite: Bool
    var hue: Double
    var summary: SongSummary?
    var sourceFile: String?
    var convertedBy: String?
}

enum HandMode: String, Codable, CaseIterable, Identifiable {
    case listen, right, left, both
    var id: String { rawValue }

    var userHands: Set<Int> {
        switch self {
        case .listen: []
        case .right: [0]
        case .left: [1]
        case .both: [0, 1]
        }
    }

    var title: String {
        switch self {
        case .listen: "Слушаю"
        case .right: "Правая"
        case .left: "Левая"
        case .both: "Обе"
        }
    }

    var longTitle: String {
        switch self {
        case .listen: "Слушаю обе руки"
        case .right: "Играю правую"
        case .left: "Играю левую"
        case .both: "Играю обе"
        }
    }

    var symbol: String {
        switch self {
        case .listen: "headphones"
        case .right: "hand.raised.fill"
        case .left: "hand.raised.fill"
        case .both: "hands.clap.fill"
        }
    }
}

struct Fragment: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var from: Int
    var to: Int
    var bestRate: Double = 0
    var plays: Int = 0
    var createdAt = Date()
}

struct DayStat: Codable, Hashable {
    var day: String
    var seconds: Double
}

/// practice.json in every song folder: progress and personal settings.
struct PracticeData: Codable, Hashable {
    var seconds: Double = 0
    var sessions: Int = 0
    var lastOpened: Date?
    var lastMeasure: Int = 1
    var furthestMeasure: Int = 1
    var rate: Double = 1
    var hands: HandMode = .listen
    var wait: Bool = false
    var loopOn: Bool = false
    var loopFrom: Int = 1
    var loopTo: Int = 4
    var trainer: Bool = false
    var fragments: [Fragment] = []
    var days: [DayStat] = []

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        seconds = (try? c.decode(Double.self, forKey: .seconds)) ?? 0
        sessions = (try? c.decode(Int.self, forKey: .sessions)) ?? 0
        lastOpened = try? c.decode(Date.self, forKey: .lastOpened)
        lastMeasure = (try? c.decode(Int.self, forKey: .lastMeasure)) ?? 1
        furthestMeasure = (try? c.decode(Int.self, forKey: .furthestMeasure)) ?? 1
        rate = (try? c.decode(Double.self, forKey: .rate)) ?? 1
        hands = (try? c.decode(HandMode.self, forKey: .hands)) ?? .listen
        wait = (try? c.decode(Bool.self, forKey: .wait)) ?? false
        loopOn = (try? c.decode(Bool.self, forKey: .loopOn)) ?? false
        loopFrom = (try? c.decode(Int.self, forKey: .loopFrom)) ?? 1
        loopTo = (try? c.decode(Int.self, forKey: .loopTo)) ?? 4
        trainer = (try? c.decode(Bool.self, forKey: .trainer)) ?? false
        fragments = (try? c.decode([Fragment].self, forKey: .fragments)) ?? []
        days = (try? c.decode([DayStat].self, forKey: .days)) ?? []
    }
}

enum NoteNames: String, CaseIterable, Identifiable {
    case none, latin, solfege
    var id: String { rawValue }
    var title: String {
        switch self {
        case .none: "Нет"
        case .latin: "C D E"
        case .solfege: "До Ре Ми"
        }
    }

    static let latinNames = ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"]
    static let solfegeNames = ["До", "До♯", "Ре", "Ре♯", "Ми", "Фа", "Фа♯", "Соль", "Соль♯", "Ля", "Ля♯", "Си"]

    func name(_ midi: Int, octave: Bool = false) -> String {
        let pc = ((midi % 12) + 12) % 12
        let base: String
        switch self {
        case .none: return ""
        case .latin: base = Self.latinNames[pc]
        case .solfege: base = Self.solfegeNames[pc]
        }
        return octave ? base + String(midi / 12 - 1) : base
    }
}

enum Piano {
    static let blackPCs: Set<Int> = [1, 3, 6, 8, 10]
    static func isBlack(_ m: Int) -> Bool { blackPCs.contains(((m % 12) + 12) % 12) }
}
