import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @Environment(Library.self) private var library
    @Environment(SoundBank.self) private var sound
    let open: (SongItem) -> Void

    @State private var search = ""
    @State private var importing = false
    @State private var showSettings = false
    @State private var details: SongItem?
    @State private var deleting: SongItem?
    @State private var favoritesOnly = false

    private var filtered: [SongItem] {
        var list = library.sortedItems
        if favoritesOnly { list = list.filter { $0.info.favorite } }
        let q = search.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty {
            list = list.filter { $0.info.title.localizedCaseInsensitiveContains(q) || $0.info.artist.localizedCaseInsensitiveContains(q) }
        }
        return list
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if search.isEmpty, !favoritesOnly, let c = library.continueItem {
                        ContinueCard(item: c) { open(c) }
                    }
                    statsRow
                    header
                    if filtered.isEmpty && library.loaded {
                        EmptyLibrary(searching: !search.isEmpty || favoritesOnly) { importing = true }
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 160, maximum: 260), spacing: 16)], spacing: 20) {
                            ForEach(filtered) { item in
                                Button {
                                    if item.isReady { open(item) } else { details = item }
                                } label: {
                                    SongCard(item: item, busy: library.converting.contains(item.id))
                                }
                                .buttonStyle(CardPressStyle())
                                .contextMenu { menu(item) } preview: {
                                    CoverView(info: item.info).frame(width: 300, height: 250)
                                }
                            }
                        }
                    }
                    footer
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 40)
            }
            .scrollEdgeEffectStyle(.soft, for: .top)
            .background(AppBackground())
            .navigationTitle("Мои ноты")
            .searchable(text: $search, prompt: "Песня или исполнитель")
            .refreshable { await library.reload() }
            .toolbar {
                ToolbarItem(placement: .barTrailing) {
                    Button { showSettings = true } label: { Image(systemName: "gearshape") }
                }
                ToolbarSpacer(.fixed, placement: .barTrailing)
                ToolbarItem(placement: .barTrailing) {
                    Button { importing = true } label: { Image(systemName: "plus") }
                        .buttonStyle(.glassProminent)
                        .tint(Theme.accent)
                }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: Library.importable, allowsMultipleSelection: true) { result in
                if case .success(let urls) = result { Task { await library.importFiles(urls) } }
            }
            .sheet(item: $details) { item in
                SongDetailsView(itemID: item.id) { open($0) }
                    .sheetSize(width: 560, height: 680)
            }
            .sheet(isPresented: $showSettings) {
                SettingsView()
                    #if os(macOS)
                    .frame(minWidth: 560, idealWidth: 600, minHeight: 640, idealHeight: 720)
                    #endif
            }
            .dropDestination(for: URL.self) { urls, _ in
                let files = urls.filter(\.isFileURL)
                guard !files.isEmpty else { return false }
                Task { await library.importFiles(files) }
                return true
            }
            .confirmationDialog("Удалить песню?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
                Button("Удалить вместе с практикой", role: .destructive) {
                    if let d = deleting { withAnimation { library.delete(d) } }
                    deleting = nil
                }
            } message: {
                Text("Папка песни удалится из библиотеки")
            }
            .overlay(alignment: .bottom) {
                if let m = library.message {
                    Text(m)
                        .font(.subheadline.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 18).padding(.vertical, 12)
                        .glassEffect(.regular, in: Capsule())
                        .padding(.bottom, 20)
                        .padding(.horizontal, 20)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .task(id: m) {
                            try? await Task.sleep(for: .seconds(3))
                            withAnimation { library.message = nil }
                        }
                }
            }
            .animation(.spring(duration: 0.4), value: library.message)
        }
    }

    @ViewBuilder
    private func menu(_ item: SongItem) -> some View {
        if item.isReady {
            Button { open(item) } label: { Label("Играть", systemImage: "play.fill") }
        }
        Button {
            library.updateInfo(item.id) { $0.favorite.toggle() }
        } label: {
            Label(item.info.favorite ? "Убрать из любимых" : "В любимые", systemImage: item.info.favorite ? "heart.slash" : "heart")
        }
        Button { details = item } label: { Label("Подробнее", systemImage: "info.circle") }
        Divider()
        Button(role: .destructive) { deleting = item } label: { Label("Удалить", systemImage: "trash") }
    }

    private var statsRow: some View {
        HStack(spacing: 10) {
            let ready = library.items.filter(\.isReady).count
            StatPill(value: "\(ready)", label: ruCount(ready, "песня", "песни", "песен"), symbol: "music.note.list")
            StatPill(value: library.totalSeconds.minutesText, label: "практики", symbol: "timer")
            if case .downloading(let p) = sound.state {
                StatPill(value: "\(Int(p * 100))%", label: "рояль", symbol: "pianokeys")
            }
        }
    }

    private var header: some View {
        HStack {
            Text(favoritesOnly ? "Любимые" : "Все песни").font(.title3.bold())
            Spacer()
            Button {
                withAnimation { favoritesOnly.toggle() }
            } label: {
                Image(systemName: favoritesOnly ? "heart.fill" : "heart")
                    .foregroundStyle(favoritesOnly ? .pink : .white)
                    .frame(width: 34, height: 34)
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            Menu {
                Picker("Порядок", selection: Binding(get: { library.sort }, set: { library.sort = $0 })) {
                    ForEach(SortOrder.allCases) { Text($0.title).tag($0) }
                }
            } label: {
                Image(systemName: "arrow.up.arrow.down")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
            }
            .menuIndicator(.hidden)
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Image(systemName: library.isICloud ? "icloud.fill" : Device.symbol)
                .foregroundStyle(library.isICloud ? Theme.accent : Theme.left)
            VStack(alignment: .leading, spacing: 2) {
                Text(library.locationTitle).font(.footnote.weight(.semibold))
                Text(library.isExternal ? "Песни и практика сохранятся, даже если удалить приложение" : "Если удалить приложение, библиотека пропадёт. Выбери папку в iCloud Drive в настройках")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(14)
        .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .onTapGesture { showSettings = true }
        .padding(.top, 8)
    }
}

struct CardPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(duration: 0.25), value: configuration.isPressed)
    }
}

struct StatPill: View {
    let value: String
    let label: String
    let symbol: String
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).foregroundStyle(Theme.accent)
            VStack(alignment: .leading, spacing: 0) {
                Text(value).font(.system(size: 15, weight: .bold, design: .rounded)).monospacedDigit()
                Text(label).font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .glassEffect(.regular, in: Capsule())
    }
}

struct ContinueCard: View {
    let item: SongItem
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 16) {
                CoverView(info: item.info, cornerRadius: 18)
                    .frame(width: 112, height: 96)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Продолжить").font(.caption.weight(.bold)).foregroundStyle(Theme.accent).textCase(.uppercase)
                    Text(item.info.title).font(.title3.bold()).lineLimit(1)
                    Text("Такт \(item.practice.lastMeasure) из \(item.info.summary?.measures ?? 0)")
                        .font(.subheadline).foregroundStyle(.secondary)
                    ProgressView(value: item.progress).tint(Theme.accent)
                }
                Spacer(minLength: 0)
                Image(systemName: "play.fill")
                    .font(.title2)
                    .foregroundStyle(.black.opacity(0.85))
                    .frame(width: 54, height: 54)
                    .glassEffect(.regular.tint(Theme.accent).interactive(), in: Circle())
            }
            .padding(14)
            .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        }
        .buttonStyle(CardPressStyle())
    }
}

struct EmptyLibrary: View {
    let searching: Bool
    let add: () -> Void
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: searching ? "magnifyingglass" : "pianokeys")
                .font(.system(size: 44))
                .foregroundStyle(Theme.accent)
            Text(searching ? "Ничего не нашлось" : "Тут будут твои песни").font(.title3.bold())
            if !searching {
                Text("Добавь PDF из MuseScore или MIDI файл. Ещё можно поделиться файлом из Telegram или Файлов прямо в Keyfall")
                    .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button(action: add) { Label("Добавить ноты", systemImage: "plus") }
                    .buttonStyle(.glassProminent).tint(Theme.accent)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(30)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
    }
}
