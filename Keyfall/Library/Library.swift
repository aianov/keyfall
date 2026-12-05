import Foundation
import Observation
import PDFKit
import UniformTypeIdentifiers

struct SongItem: Identifiable, Hashable {
    var id: String
    var folder: URL
    var info: SongInfo
    var practice: PracticeData
    var hasScore: Bool
    var hasSong: Bool
    var sourceName: String?

    var isReady: Bool { hasSong }
    var songURL: URL { folder.appendingPathComponent(Library.songFile) }
    var scoreURL: URL { folder.appendingPathComponent(Library.scoreFile) }
    var progress: Double {
        guard let m = info.summary?.measures, m > 0 else { return 0 }
        return min(1, Double(practice.furthestMeasure) / Double(m))
    }
}

enum SortOrder: String, CaseIterable, Identifiable {
    case recent, added, title, practice
    var id: String { rawValue }
    var title: String {
        switch self {
        case .recent: "Недавние"
        case .added: "Новые"
        case .title: "По названию"
        case .practice: "Больше практики"
        }
    }
}

@MainActor @Observable
final class Library {
    static let songFile = "song.json"
    static let scoreFile = "score.pdf"
    static let infoFile = "info.json"
    static let practiceFile = "practice.json"
    static let readmeFile = "Как это устроено.txt"
    static let importable: [UTType] = [.pdf, .midi, UTType(filenameExtension: "mid") ?? .midi, .json]

    private(set) var items: [SongItem] = []
    private(set) var root: URL
    private(set) var isExternal: Bool
    private(set) var loaded = false
    var converting: Set<String> = []
    var message: String?
    var needsOnboarding: Bool
    var sort: SortOrder = .recent { didSet { UserDefaults.standard.set(sort.rawValue, forKey: "sort") } }

    init() {
        let d = UserDefaults.standard
        needsOnboarding = !d.bool(forKey: "onboarded")
        sort = SortOrder(rawValue: d.string(forKey: "sort") ?? "") ?? .recent
        if let bm = d.data(forKey: "libraryBookmark"), let url = Library.resolveBookmark(bm) {
            root = url
            isExternal = true
        } else {
            root = Library.localRoot
            isExternal = false
        }
        Task { await reload() }
    }

    static var localRoot: URL {
        AppPaths.localLibrary
    }

    var locationTitle: String {
        if !isExternal { return "В приложении на этом \(Device.name)" }
        if root.path.contains("Mobile Documents") { return "iCloud Drive › " + root.lastPathComponent }
        return "Файлы › " + root.lastPathComponent
    }

    var isICloud: Bool { isExternal && root.path.contains("Mobile Documents") }

    var sortedItems: [SongItem] {
        switch sort {
        case .recent:
            return items.sorted { ($0.practice.lastOpened ?? $0.info.addedAt) > ($1.practice.lastOpened ?? $1.info.addedAt) }
        case .added:
            return items.sorted { $0.info.addedAt > $1.info.addedAt }
        case .title:
            return items.sorted { $0.info.title.localizedCaseInsensitiveCompare($1.info.title) == .orderedAscending }
        case .practice:
            return items.sorted { $0.practice.seconds > $1.practice.seconds }
        }
    }

    var continueItem: SongItem? {
        items.filter { $0.isReady && $0.practice.lastOpened != nil }
            .max { ($0.practice.lastOpened ?? .distantPast) < ($1.practice.lastOpened ?? .distantPast) }
    }

    var totalSeconds: Double { items.reduce(0) { $0 + $1.practice.seconds } }

    func item(_ id: String) -> SongItem? { items.first { $0.id == id } }

    // MARK: loading

    private var reloading = false
    private var reloadAgain = false

    func reload() async {
        if reloading { reloadAgain = true; return }
        reloading = true
        repeat {
            reloadAgain = false
            await reloadOnce()
        } while reloadAgain
        reloading = false
    }

    private func reloadOnce() async {
        let root = self.root
        let found = await Task.detached(priority: .userInitiated) { () -> [SongItem] in
            Disk.mkdir(root)
            let marker = root.appendingPathComponent(".keyfall-seeded")
            if !FileManager.default.fileExists(atPath: marker.path), LibraryDisk.seedBundled(into: root) {
                try? Data().write(to: marker)
            }
            LibraryDisk.writeReadme(root)
            LibraryDisk.adoptLooseFiles(root)
            return LibraryDisk.scan(root)
        }.value

        var merged = found
        for i in merged.indices where converting.contains(merged[i].id) {
            merged[i].info.status = .converting
        }
        items = merged
        loaded = true
        convertPending()
    }

    func convertPending() {
        for item in items where !item.hasSong && item.info.status == .pending && !converting.contains(item.id) {
            convert(item)
        }
    }

    func retry(_ item: SongItem) {
        guard !converting.contains(item.id) else { return }
        convert(item)
    }

    private func convert(_ item: SongItem) {
        converting.insert(item.id)
        setStatus(item.id, .converting, note: nil)
        let folder = item.folder
        let info = item.info
        Task.detached(priority: .userInitiated) {
            let result = Result { try ScoreImport.convert(folder: folder, info: info) }
            await MainActor.run {
                self.converting.remove(item.id)
                switch result {
                case .success(let song):
                    var newInfo = info
                    newInfo.status = .ready
                    newInfo.statusNote = nil
                    newInfo.summary = SongSummary(song: song)
                    newInfo.convertedBy = Device.name
                    if newInfo.title.isEmpty || newInfo.title == item.id, !song.title.isEmpty { newInfo.title = song.title }
                    let enc = song
                    Disk.queue.async {
                        if let data = try? Disk.compactEncoder.encode(enc) { try? Disk.write(data, to: folder.appendingPathComponent(Library.songFile)) }
                        if let data = try? Disk.encoder.encode(newInfo) { try? Disk.write(data, to: folder.appendingPathComponent(Library.infoFile)) }
                    }
                    if let i = self.items.firstIndex(where: { $0.id == item.id }) {
                        self.items[i].info = newInfo
                        self.items[i].hasSong = true
                    }
                    self.message = "«\(newInfo.title)» готова к игре"
                case .failure(let error):
                    let note = (error as? ImportError)?.message ?? error.localizedDescription
                    self.setStatus(item.id, .failed, note: note)
                }
            }
        }
    }

    private func setStatus(_ id: String, _ status: SongStatus, note: String?) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].info.status = status
        items[i].info.statusNote = note
        if status != .converting { saveInfo(items[i]) }
    }

    // MARK: editing

    func saveInfo(_ item: SongItem) {
        if let i = items.firstIndex(where: { $0.id == item.id }) { items[i].info = item.info }
        let url = item.folder.appendingPathComponent(Library.infoFile)
        let info = item.info
        Disk.queue.async {
            if let data = try? Disk.encoder.encode(info) { try? Disk.write(data, to: url) }
        }
    }

    func updateInfo(_ id: String, _ change: (inout SongInfo) -> Void) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        change(&items[i].info)
        saveInfo(items[i])
    }

    func updatePractice(_ id: String, _ change: (inout PracticeData) -> Void) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        change(&items[i].practice)
        let url = items[i].folder.appendingPathComponent(Library.practiceFile)
        let p = items[i].practice
        Disk.queue.async {
            if let data = try? Disk.encoder.encode(p) { try? Disk.write(data, to: url) }
        }
    }

    func delete(_ item: SongItem) {
        items.removeAll { $0.id == item.id }
        let folder = item.folder
        Disk.queue.async { try? Disk.remove(folder) }
    }

    // MARK: import

    func importFiles(_ urls: [URL]) async {
        let root = self.root
        let names = await Task.detached(priority: .userInitiated) { () -> [String] in
            var made: [String] = []
            for url in urls {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                if let name = try? LibraryDisk.importFile(url, into: root) { made.append(name) }
            }
            return made
        }.value
        if names.isEmpty {
            message = "Этот файл не подходит. Нужен PDF из MuseScore, MIDI или song.json"
        } else {
            message = names.count == 1 ? "Добавил «\(names[0])»" : "Добавил файлов \(names.count)"
        }
        await reload()
    }

    func loadSong(_ item: SongItem) async throws -> PreparedSong {
        let url = item.songURL
        let score = item.hasScore ? item.scoreURL : nil
        return try await Task.detached(priority: .userInitiated) {
            let data = try Disk.read(url)
            let song = try Disk.decoder.decode(SongData.self, from: data)
            var pdf: URL?
            if let score, Disk.exists(score) {
                _ = try? Disk.read(score)
                pdf = score
            }
            return PreparedSong(data: song, pdfURL: pdf)
        }.value
    }

    // MARK: location

    func finishOnboarding() {
        UserDefaults.standard.set(true, forKey: "onboarded")
        needsOnboarding = false
    }

    /// Switches the library to a folder the user picked (for example in iCloud Drive) and moves local songs there.
    func useFolder(_ picked: URL) async {
        let scoped = picked.startAccessingSecurityScopedResource()
        guard let bm = try? picked.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) else {
            if scoped { picked.stopAccessingSecurityScopedResource() }
            message = "Не получилось запомнить эту папку"
            return
        }
        let old = root
        let wasExternal = isExternal
        let moved = await Task.detached(priority: .userInitiated) { () -> Int in
            LibraryDisk.mergeLibrary(from: old, into: picked, removeSource: !wasExternal)
        }.value
        if wasExternal, old != picked { old.stopAccessingSecurityScopedResource() }
        UserDefaults.standard.set(bm, forKey: "libraryBookmark")
        root = picked
        isExternal = true
        message = moved > 0 ? "Библиотека теперь в папке «\(picked.lastPathComponent)», перенёс песен \(moved)" : "Библиотека теперь в папке «\(picked.lastPathComponent)»"
        await reload()
    }

    #if os(macOS)
    /// One click on Mac: the Keyfall folder in iCloud Drive, shared with the iPhone.
    func useICloudDrive() async -> Bool {
        guard let drive = AppPaths.iCloudDrive else {
            message = "iCloud Drive на этом Mac выключен"
            return false
        }
        let folder = drive.appendingPathComponent("Keyfall", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            message = "Не получилось создать папку Keyfall в iCloud Drive"
            return false
        }
        await useFolder(folder)
        return true
    }
    #endif

    func useLocal() async {
        guard isExternal else { return }
        let old = root
        let local = Library.localRoot
        _ = await Task.detached { LibraryDisk.mergeLibrary(from: old, into: local, removeSource: false) }.value
        old.stopAccessingSecurityScopedResource()
        UserDefaults.standard.removeObject(forKey: "libraryBookmark")
        root = local
        isExternal = false
        message = "Библиотека снова хранится в приложении"
        await reload()
    }

    nonisolated static func resolveBookmark(_ data: Data) -> URL? {
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) else { return nil }
        let scoped = url.startAccessingSecurityScopedResource()
        #if os(iOS)
        guard scoped else { return nil }
        #else
        _ = scoped
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        #endif
        if stale, let fresh = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(fresh, forKey: "libraryBookmark")
        }
        return url
    }
}

/// Disk side of the library, safe to call off the main thread.
enum LibraryDisk {
    static func scan(_ root: URL) -> [SongItem] {
        var out: [SongItem] = []
        for folder in Disk.list(root) where Disk.isDirectory(folder) {
            if let item = loadItem(folder) { out.append(item) }
        }
        return out
    }

    static func loadItem(_ folder: URL) -> SongItem? {
        let songURL = folder.appendingPathComponent(Library.songFile)
        let scoreURL = folder.appendingPathComponent(Library.scoreFile)
        let infoURL = folder.appendingPathComponent(Library.infoFile)
        let practiceURL = folder.appendingPathComponent(Library.practiceFile)
        let hasSong = Disk.exists(songURL)
        let hasScore = Disk.exists(scoreURL)
        let files = Disk.list(folder)
        let source = files.first { ["mid", "midi"].contains($0.pathExtension.lowercased()) }
            ?? files.first { $0.pathExtension.lowercased() == "pdf" && $0.lastPathComponent != Library.scoreFile }
        guard hasSong || hasScore || source != nil else { return nil }

        var info: SongInfo
        var dirty = false
        if let data = try? Disk.read(infoURL), let decoded = try? Disk.decoder.decode(SongInfo.self, from: data) {
            info = decoded
        } else {
            let name = folder.lastPathComponent
            let (artist, title) = splitName(name)
            info = SongInfo(title: title, artist: artist, arranger: nil, addedAt: Date(), source: hasScore ? .pdf : .midi,
                            status: hasSong ? .ready : .pending, statusNote: nil, favorite: false,
                            hue: hueFor(name), summary: nil, sourceFile: source?.lastPathComponent)
            dirty = true
        }
        if hasSong {
            if info.status != .ready || info.summary == nil {
                if let data = try? Disk.read(songURL), let song = try? Disk.decoder.decode(SongData.self, from: data) {
                    info.summary = SongSummary(song: song)
                    if info.title.isEmpty { info.title = song.title }
                    if info.artist.isEmpty, let c = song.composer { info.artist = c }
                    if info.convertedBy == nil, info.status != .ready { info.convertedBy = "Mac" }
                }
                info.status = .ready
                info.statusNote = nil
                dirty = true
            }
        } else if info.status == .ready || info.status == .converting {
            info.status = .pending
            dirty = true
        }
        if dirty, let data = try? Disk.encoder.encode(info) { try? Disk.write(data, to: infoURL) }

        var practice = PracticeData()
        if let data = try? Disk.read(practiceURL), let p = try? Disk.decoder.decode(PracticeData.self, from: data) {
            practice = p
        }
        return SongItem(id: folder.lastPathComponent, folder: folder, info: info, practice: practice,
                        hasScore: hasScore, hasSong: hasSong, sourceName: source?.lastPathComponent ?? (hasScore ? Library.scoreFile : nil))
    }

    /// "artist - title" in a file name becomes two fields.
    static func splitName(_ name: String) -> (String, String) {
        for sep in [" - ", " – ", " — "] {
            if let r = name.range(of: sep) {
                let a = String(name[..<r.lowerBound]).trimmingCharacters(in: .whitespaces)
                let t = String(name[r.upperBound...]).trimmingCharacters(in: .whitespaces)
                if !a.isEmpty, !t.isEmpty { return (a, t) }
            }
        }
        return ("", name)
    }

    static func hueFor(_ s: String) -> Double {
        var h: UInt64 = 1469598103934665603
        for b in s.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        return Double(h % 1000) / 1000
    }

    static func cleanFolderName(_ s: String) -> String {
        var t = s.replacingOccurrences(of: "/", with: " ").replacingOccurrences(of: ":", with: " ")
        t = t.trimmingCharacters(in: .whitespacesAndNewlines)
        while t.hasPrefix(".") { t.removeFirst() }
        if t.isEmpty { t = "Песня" }
        return String(t.prefix(80))
    }

    static func uniqueFolder(_ root: URL, _ base: String) -> URL {
        var url = root.appendingPathComponent(base, isDirectory: true)
        var k = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = root.appendingPathComponent("\(base) \(k)", isDirectory: true)
            k += 1
        }
        return url
    }

    /// Copies an outside file into a new song folder. Returns the song title.
    static func importFile(_ url: URL, into root: URL) throws -> String {
        let ext = url.pathExtension.lowercased()
        guard ["pdf", "mid", "midi", "json"].contains(ext) else { throw ImportError("unsupported") }
        var stem = url.deletingPathExtension().lastPathComponent
        var song: SongData?
        if ext == "json" {
            let data = try Disk.read(url)
            song = try Disk.decoder.decode(SongData.self, from: data)
            if let t = song?.title, !t.isEmpty { stem = t }
        }
        var (artist, title) = splitName(stem)
        if ext == "pdf", let doc = PDFDocument(url: url) {
            let attrs = doc.documentAttributes ?? [:]
            if let t = attrs[PDFDocumentAttribute.titleAttribute] as? String, ["score", "untitled", ""].contains(title.lowercased()) {
                let clean = t.trimmingCharacters(in: .whitespaces)
                if !clean.isEmpty { title = clean }
            }
            if artist.isEmpty, let a = attrs[PDFDocumentAttribute.authorAttribute] as? String { artist = a.trimmingCharacters(in: .whitespaces) }
        }
        let folder = uniqueFolder(root, cleanFolderName(artist.isEmpty ? title : "\(title) (\(artist))"))
        Disk.mkdir(folder)
        let source: SongSource
        switch ext {
        case "pdf":
            try Disk.copy(url, to: folder.appendingPathComponent(Library.scoreFile))
            source = .pdf
        case "json":
            try Disk.copy(url, to: folder.appendingPathComponent(Library.songFile))
            source = .json
        default:
            try Disk.copy(url, to: folder.appendingPathComponent("source." + ext))
            source = .midi
        }
        let info = SongInfo(title: title, artist: artist, arranger: song?.arranger, addedAt: Date(), source: source,
                            status: song != nil ? .ready : .pending, statusNote: nil, favorite: false,
                            hue: hueFor(title + artist), summary: song.map(SongSummary.init), sourceFile: url.lastPathComponent)
        try Disk.write(Disk.encoder.encode(info), to: folder.appendingPathComponent(Library.infoFile))
        return title
    }

    /// PDF and MIDI files dropped straight into the library folder (from Files or a Mac) become songs.
    static func adoptLooseFiles(_ root: URL) {
        for url in Disk.list(root) where !Disk.isDirectory(url) {
            let ext = url.pathExtension.lowercased()
            guard ["pdf", "mid", "midi"].contains(ext) else { continue }
            guard (try? importFile(url, into: root)) != nil else { continue }
            try? Disk.remove(url)
        }
    }

    @discardableResult
    static func seedBundled(into root: URL) -> Bool {
        guard let src = Bundle.main.url(forResource: "to-be-ill-from", withExtension: nil, subdirectory: "Bundled") else { return false }
        let dst = root.appendingPathComponent("to be ill from (österreich)", isDirectory: true)
        if FileManager.default.fileExists(atPath: dst.path) { return true }
        guard let data = try? Data(contentsOf: src.appendingPathComponent(Library.songFile)),
              let song = try? Disk.decoder.decode(SongData.self, from: data) else { return false }
        Disk.mkdir(dst)
        let info = SongInfo(title: "to be ill from", artist: "österreich", arranger: song.arranger, addedAt: Date(), source: .bundled,
                            status: .ready, statusNote: nil, favorite: true, hue: 0.47, summary: SongSummary(song: song),
                            sourceFile: "osterreich - to be ill from.pdf", convertedBy: "Mac")
        if let d = try? Disk.encoder.encode(info) { try? Disk.write(d, to: dst.appendingPathComponent(Library.infoFile)) }
        try? Disk.copy(src.appendingPathComponent(Library.scoreFile), to: dst.appendingPathComponent(Library.scoreFile))
        try? Disk.copy(src.appendingPathComponent(Library.songFile), to: dst.appendingPathComponent(Library.songFile))
        return true
    }

    static func writeReadme(_ root: URL) {
        let url = root.appendingPathComponent(Library.readmeFile)
        if FileManager.default.fileExists(atPath: url.path) { return }
        let text = """
        Это библиотека Keyfall.

        Каждая папка здесь это одна песня.
        song.json это ноты для игры, score.pdf это лист с нотами, info.json это название и состояние, practice.json это твоя практика и сохранённые моменты.

        Можно просто положить сюда PDF из MuseScore или MIDI файл, приложение само сделает из него песню.
        Если песня ждёт разбора, положи song.json в её папку.

        Пока эта папка лежит в iCloud Drive, песни и практика сохранятся, даже если удалить приложение.
        """
        try? Disk.write(Data(text.utf8), to: url)
    }

    /// Copies every song folder that the destination does not have yet. Returns how many were copied.
    static func mergeLibrary(from src: URL, into dst: URL, removeSource: Bool) -> Int {
        guard src.standardizedFileURL != dst.standardizedFileURL else { return 0 }
        Disk.mkdir(dst)
        var n = 0
        for folder in Disk.list(src) where Disk.isDirectory(folder) {
            let target = dst.appendingPathComponent(folder.lastPathComponent, isDirectory: true)
            if FileManager.default.fileExists(atPath: target.path) { continue }
            Disk.mkdir(target)
            var ok = true
            for f in Disk.list(folder) {
                do { try Disk.copy(f, to: target.appendingPathComponent(f.lastPathComponent)) } catch { ok = false }
            }
            if ok {
                n += 1
                if removeSource { try? Disk.remove(folder) }
            }
        }
        return n
    }
}

struct ImportError: Error {
    let message: String
    init(_ message: String) { self.message = message }
}
