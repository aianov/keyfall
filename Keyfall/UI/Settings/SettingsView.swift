import SwiftUI
import CoreAudioKit
import UniformTypeIdentifiers

struct SettingsView: View {
    @Environment(Library.self) private var library
    @Environment(SoundBank.self) private var sound
    @Environment(MIDIInput.self) private var midi
    @Environment(\.dismiss) private var dismiss
    @State private var pickingFolder = false
    @State private var showBluetooth = false
    @AppStorage("volume") private var volume = 0.9
    @AppStorage("reverb") private var reverb = 16.0
    @AppStorage("noteNames") private var noteNames = NoteNames.none.rawValue

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 12) {
                        Image(systemName: library.isICloud ? "icloud.fill" : "folder.fill")
                            .font(.title2)
                            .foregroundStyle(library.isICloud ? Theme.accent : Theme.left)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(library.locationTitle).font(.headline)
                            Text(library.isExternal ? "Песни и практика лежат в этой папке и переживут удаление приложения" : "Сейчас всё хранится внутри приложения и пропадёт вместе с ним")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    Button { pickingFolder = true } label: {
                        Label(library.isExternal ? "Выбрать другую папку" : "Выбрать папку в iCloud Drive", systemImage: "folder.badge.plus")
                    }
                    #if os(macOS)
                    if !(library.isICloud && library.root.lastPathComponent == "Keyfall") {
                        Button { Task { _ = await library.useICloudDrive() } } label: {
                            Label("Папка Keyfall в iCloud Drive, общая с iPhone", systemImage: "icloud")
                        }
                    }
                    #endif
                    if library.isExternal {
                        Button { Task { await library.useLocal() } } label: {
                            Label("Хранить только в приложении", systemImage: Device.symbol)
                        }
                    }
                } header: {
                    Text("Библиотека")
                } footer: {
                    Text(Device.isMac ? "Удобнее всего папка Keyfall в iCloud Drive. На iPhone выбери ту же папку, и библиотека с практикой будет общей. Новые PDF можно просто класть в неё в Finder." : "Удобнее всего создать в iCloud Drive папку Keyfall и выбрать её. Тогда новые PDF можно класть туда с Mac или из Файлов, а на Mac будет та же библиотека.")
                }

                Section("Звук") {
                    HStack {
                        Label(sound.title, systemImage: "pianokeys")
                        Spacer()
                        switch sound.state {
                        case .downloading(let p): ProgressView(value: p).frame(width: 80)
                        case .sampled: Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.good)
                        default: EmptyView()
                        }
                    }
                    if sound.state == .synth || isFailed {
                        Button("Скачать рояль, около 5 МБ") { sound.download() }
                    }
                    VStack(alignment: .leading) {
                        Text("Громкость")
                        Slider(value: $volume, in: 0...1)
                            .onChange(of: volume) { _, v in PianoAudio.shared.volume = Float(v) }
                    }
                    VStack(alignment: .leading) {
                        Text("Зал")
                        Slider(value: $reverb, in: 0...50)
                            .onChange(of: reverb) { _, v in PianoAudio.shared.reverbMix = Float(v) }
                    }
                }

                Section {
                    if midi.sources.isEmpty {
                        Text("Клавиатура не подключена").foregroundStyle(.secondary)
                    } else {
                        ForEach(midi.sources, id: \.self) { Label($0, systemImage: "pianokeys.inverse") }
                    }
                    Button {
                        #if os(macOS)
                        BluetoothMIDIWindow.show()
                        #else
                        showBluetooth = true
                        #endif
                    } label: { Label("Подключить по Bluetooth", systemImage: "dot.radiowaves.left.and.right") }
                    Button { midi.connectAll() } label: { Label("Обновить список", systemImage: "arrow.clockwise") }
                } header: {
                    Text("MIDI клавиатура")
                } footer: {
                    Text(Device.isMac ? "USB клавиатура появится сама. С ней работают режим «Ждать меня», педаль и подсчёт попаданий. Без неё можно играть на клавиатуре Mac." : "USB клавиатуру можно подключить через переходник, она появится сама. С ней работают режим «Ждать меня», педаль и подсчёт попаданий.")
                }

                Section("Названия нот") {
                    Picker("Названия нот", selection: $noteNames) {
                        ForEach(NoteNames.allCases) { Text($0.title).tag($0.rawValue) }
                    }
                    .pickerStyle(.segmented)
                }

                Section {
                    LabeledContent("Версия", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0")
                    Text("Звук рояля Salamander Grand Piano, Alexander Holm, лицензия CC BY 3.0").font(.footnote).foregroundStyle(.secondary)
                } header: {
                    Text("Keyfall")
                }
            }
            .scrollContentBackground(.hidden)
            .background(AppBackground())
            .navigationTitle("Настройки")
            .inlineTitle()
            .formStyle(.grouped)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Готово") { dismiss() } }
            }
            .fileImporter(isPresented: $pickingFolder, allowedContentTypes: [.folder]) { result in
                if case .success(let url) = result { Task { await library.useFolder(url) } }
            }
            #if os(iOS)
            .sheet(isPresented: $showBluetooth) { BluetoothMIDIView().ignoresSafeArea() }
            #endif
        }
    }

    private var isFailed: Bool {
        if case .failed = sound.state { return true }
        return false
    }
}

#if os(iOS)
struct BluetoothMIDIView: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> UINavigationController {
        let vc = CABTMIDICentralViewController()
        let nav = UINavigationController(rootViewController: vc)
        vc.navigationItem.title = "Bluetooth MIDI"
        return nav
    }

    func updateUIViewController(_ vc: UINavigationController, context: Context) {}
}
#else
/// The system window that finds Bluetooth MIDI keyboards on Mac.
@MainActor
enum BluetoothMIDIWindow {
    private static var controller: CABTLEMIDIWindowController?

    static func show() {
        let c = controller ?? CABTLEMIDIWindowController()
        controller = c
        c.showWindow(nil)
        c.window?.makeKeyAndOrderFront(nil)
    }
}
#endif
