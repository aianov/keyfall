import Foundation

struct ImportError: Error, CustomStringConvertible {
    let message: String
    init(_ message: String) { self.message = message }
    var description: String { message }
}

let args = CommandLine.arguments
guard args.count >= 3 else { print("usage: pdf2song <pdf> <out.json>"); exit(1) }
let data = try Data(contentsOf: URL(fileURLWithPath: args[1]))
let t0 = Date()
do {
    let (song, report) = try MuseScorePDF.convertWithReport(data)
    let enc = JSONEncoder()
    enc.outputFormatting = [.withoutEscapingSlashes]
    try enc.encode(song).write(to: URL(fileURLWithPath: args[2]))
    print("\(song.measures.count) measures, \(song.notes.count) notes, \(song.pedal?.count ?? 0) pedal marks, \(song.beats) beats, tempo \(song.tempo), \(String(format: "%.2f", Date().timeIntervalSince(t0))) s")
    if !report.spacingTimed.isEmpty { print("timed from spacing:", report.spacingTimed) }
    if !report.unsolved.isEmpty { print("unsolved:", report.unsolved) }
} catch {
    print("error:", error)
    exit(2)
}
