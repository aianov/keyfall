import SwiftUI

@main
struct KeyfallApp: App {
    @State private var library = Library()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        #if os(macOS)
        Window("Keyfall", id: "main") { root }
            .defaultSize(width: 1280, height: 820)
            .windowResizability(.contentMinSize)
            .windowToolbarStyle(.unified)
            .commands {
                CommandGroup(replacing: .newItem) {}
            }
        #else
        WindowGroup { root }
            .onChange(of: phase) { _, p in
                if p == .active { Task { await library.reload() } }
            }
        #endif
    }

    private var root: some View {
        RootView()
            .environment(library)
            .environment(SoundBank.shared)
            .environment(MIDIInput.shared)
            .preferredColorScheme(.dark)
            .tint(Theme.accent)
            .onOpenURL { url in
                Task { await library.importFiles([url]) }
            }
            #if os(macOS)
            .frame(minWidth: 860, minHeight: 560)
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                Task { await library.reload() }
            }
            #endif
    }
}

struct RootView: View {
    @Environment(Library.self) private var library
    @State private var playing: SongItem?

    var body: some View {
        content
            .task {
                SoundBank.shared.start()
                MIDIInput.shared.start()
            }
    }

    #if os(macOS)
    /// On Mac the practice screen takes the whole window instead of covering it.
    @ViewBuilder
    private var content: some View {
        ZStack {
            if library.needsOnboarding {
                OnboardingView()
                    .transition(.opacity)
            } else if let item = playing {
                PlayerScreen(itemID: item.id) { withAnimation(.easeInOut(duration: 0.25)) { playing = nil } }
                    .transition(.opacity)
                    .navigationTitle(item.info.title)
            } else {
                LibraryView { item in withAnimation(.easeInOut(duration: 0.25)) { playing = item } }
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.3), value: library.needsOnboarding)
    }
    #else
    private var content: some View {
        LibraryView { item in playing = item }
            .fullScreenCover(item: $playing) { item in
                PlayerScreen(itemID: item.id) { playing = nil }
            }
            .fullScreenCover(isPresented: Binding(get: { library.needsOnboarding }, set: { _ in })) {
                OnboardingView()
            }
    }
    #endif
}
