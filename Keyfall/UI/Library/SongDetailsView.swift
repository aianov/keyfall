import SwiftUI

struct SongDetailsView: View {
    let itemID: String
    let open: (SongItem) -> Void
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var artist = ""
    @State private var confirmDelete = false

    var body: some View {
        NavigationStack {
            if let item = library.item(itemID) {
                Form {
                    Section {
                        HStack(spacing: 14) {
                            CoverView(info: item.info, cornerRadius: 16).frame(width: 96, height: 80)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.info.title).font(.headline)
                                if !item.info.artist.isEmpty { Text(item.info.artist).foregroundStyle(.secondary) }
                                if let a = item.info.arranger, !a.isEmpty { Text("Аранжировка \(a)").font(.caption).foregroundStyle(.secondary) }
                            }
                        }
                        if item.isReady {
                            Button {
                                dismiss()
                                open(item)
                            } label: {
                                Label("Играть", systemImage: "play.fill").frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.glassProminent)
                            .tint(Theme.accent)
                            .listRowBackground(Color.clear)
                        }
                    }

                    if !item.isReady { pendingSection(item) }

                    Section("Название") {
                        TextField("Название", text: $title)
                            .onSubmit { save(item) }
                        TextField("Исполнитель", text: $artist)
                            .onSubmit { save(item) }
                    }

                    if item.isReady {
                        Section("Практика") {
                            row("Всего", item.practice.seconds.minutesText)
                            row("Занятий", "\(item.practice.sessions)")
                            row("Дальше всего", "такт \(item.practice.furthestMeasure) из \(item.info.summary?.measures ?? 0)")
                            if let d = item.practice.lastOpened { row("Последний раз", d.formatted(.relative(presentation: .named))) }
                            row("Скорость", item.practice.rate.percentText)
                            if !item.practice.days.isEmpty { PracticeDaysChart(days: item.practice.days) }
                        }
                        if !item.practice.fragments.isEmpty {
                            Section("Моменты") {
                                ForEach(item.practice.fragments) { f in
                                    VStack(alignment: .leading) {
                                        Text(f.name)
                                        Text(f.from == f.to ? "такт \(f.from)" : "такты с \(f.from) по \(f.to)").font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                        if let s = item.info.summary {
                            Section("Ноты") {
                                row("Тактов", "\(s.measures)")
                                row("Нот", "\(s.notes)")
                                row("Темп", "\(Int(s.tempo)) в минуту")
                                row("Длительность", s.seconds.clockText)
                                row("Разобрал", item.info.convertedBy ?? Device.name)
                            }
                        }
                    }

                    Section {
                        row("Папка", item.folder.lastPathComponent)
                        if let s = item.info.sourceFile { row("Исходный файл", s) }
                        Button("Удалить песню", role: .destructive) { confirmDelete = true }
                    }
                }
                .scrollContentBackground(.hidden)
                .navigationTitle("Песня")
                .inlineTitle()
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Готово") {
                            save(item)
                            dismiss()
                        }
                    }
                }
                .onAppear {
                    title = item.info.title
                    artist = item.info.artist
                }
                .confirmationDialog("Удалить песню?", isPresented: $confirmDelete, titleVisibility: .visible) {
                    Button("Удалить вместе с практикой", role: .destructive) {
                        library.delete(item)
                        dismiss()
                    }
                }
            } else {
                ContentUnavailableView("Песни больше нет", systemImage: "music.note")
            }
        }
    }

    @ViewBuilder
    private func pendingSection(_ item: SongItem) -> some View {
        Section {
            if library.converting.contains(item.id) {
                HStack { ProgressView(); Text("Разбираю ноты") }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Label(item.info.status == .failed ? "Сам не смог разобрать" : "Ждёт разбора", systemImage: "wand.and.stars")
                        .font(.headline)
                    if let note = item.info.statusNote { Text(note).font(.footnote).foregroundStyle(.secondary) }
                    Text("Эти ноты не разобрались сами. Когда в папке «\(item.folder.lastPathComponent)» появится song.json, песня сама станет доступной.")
                        .font(.footnote)
                    if !library.isICloud {
                        Text("Держи библиотеку в iCloud Drive, тогда папку песни легко открыть на Mac.").font(.footnote).foregroundStyle(Theme.left)
                    }
                }
                Button("Попробовать разобрать снова") { library.retry(item) }
            }
        }
    }

    private func row(_ a: String, _ b: String) -> some View {
        HStack { Text(a); Spacer(); Text(b).foregroundStyle(.secondary).multilineTextAlignment(.trailing) }
    }

    private func save(_ item: SongItem) {
        let t = title.trimmingCharacters(in: .whitespaces), a = artist.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty, t != item.info.title || a != item.info.artist else { return }
        library.updateInfo(item.id) {
            $0.title = t
            $0.artist = a
        }
    }
}

struct PracticeDaysChart: View {
    let days: [DayStat]
    var body: some View {
        let last = Array(days.suffix(14))
        let mx = max(60, last.map(\.seconds).max() ?? 60)
        VStack(alignment: .leading, spacing: 6) {
            Text("Последние дни").font(.caption).foregroundStyle(.secondary)
            HStack(alignment: .bottom, spacing: 4) {
                ForEach(last, id: \.day) { d in
                    RoundedRectangle(cornerRadius: 3)
                        .fill(Theme.accent.gradient)
                        .frame(height: max(4, CGFloat(d.seconds / mx) * 60))
                        .frame(maxWidth: 18)
                }
            }
            .frame(height: 64, alignment: .bottom)
        }
    }
}
