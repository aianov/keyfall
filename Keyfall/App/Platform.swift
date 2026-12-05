import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// The few places where iPhone and Mac differ, kept in one file.
enum Device {
    #if os(macOS)
    static let name = "Mac"
    static let symbol = "laptopcomputer"
    static let isMac = true
    #else
    static let name = "iPhone"
    static let symbol = "iphone"
    static let isMac = false
    #endif
}

enum AppPaths {
    /// Private support folder of the app (sound banks and the local library on Mac).
    static var support: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        #if os(macOS)
        let d = base.appendingPathComponent("Keyfall", isDirectory: true)
        #else
        let d = base
        #endif
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    /// Where the library lives when no outside folder is chosen.
    static var localLibrary: URL {
        #if os(macOS)
        support.appendingPathComponent("Библиотека", isDirectory: true)
        #else
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Библиотека", isDirectory: true)
        #endif
    }

    #if os(macOS)
    /// iCloud Drive on this Mac, when it is turned on.
    static var iCloudDrive: URL? {
        let u = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }
    #endif
}

enum Haptics {
    @MainActor static func tap() {
        #if os(iOS)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        #else
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        #endif
    }
}

/// Keeps the screen on while practising.
@MainActor
enum ScreenAwake {
    #if os(macOS)
    private static var activity: NSObjectProtocol?
    #endif

    static func set(_ on: Bool) {
        #if os(iOS)
        UIApplication.shared.isIdleTimerDisabled = on
        #else
        if on, activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(options: [.idleDisplaySleepDisabled, .userInitiated], reason: "Практика")
        } else if !on, let a = activity {
            ProcessInfo.processInfo.endActivity(a)
            activity = nil
        }
        #endif
    }
}

extension ToolbarItemPlacement {
    static var barTrailing: ToolbarItemPlacement {
        #if os(iOS)
        .topBarTrailing
        #else
        .primaryAction
        #endif
    }

    static var barLeading: ToolbarItemPlacement {
        #if os(iOS)
        .topBarLeading
        #else
        .navigation
        #endif
    }
}

extension View {
    /// Full screen on iPhone, a large sheet on Mac.
    @ViewBuilder
    func cover<Content: View>(isPresented: Binding<Bool>, @ViewBuilder content: @escaping () -> Content) -> some View {
        #if os(iOS)
        fullScreenCover(isPresented: isPresented, content: content)
        #else
        sheet(isPresented: isPresented) {
            content().frame(minWidth: 900, idealWidth: 1100, minHeight: 640, idealHeight: 820)
        }
        #endif
    }

    @ViewBuilder
    func inlineTitle() -> some View {
        #if os(iOS)
        navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }

    /// Hides phone status bar and home indicator during practice.
    @ViewBuilder
    func practiceChrome() -> some View {
        #if os(iOS)
        statusBarHidden().persistentSystemOverlays(.hidden)
        #else
        self
        #endif
    }

    /// Half and full height sheet on iPhone, a fixed size sheet on Mac.
    @ViewBuilder
    func sheetSize(width: CGFloat, height: CGFloat) -> some View {
        #if os(iOS)
        presentationDetents([.medium, .large])
        #else
        frame(minWidth: width, idealWidth: width, minHeight: height, idealHeight: height)
        #endif
    }

    @ViewBuilder
    func panelDetents() -> some View {
        #if os(iOS)
        presentationDetents([.medium, .large]).presentationBackgroundInteraction(.enabled(upThrough: .medium))
        #else
        frame(minWidth: 420, minHeight: 600)
        #endif
    }
}
