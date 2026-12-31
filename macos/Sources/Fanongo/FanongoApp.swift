import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    var onTerminate: (() -> Void)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        if let iconPath = Bundle.main.path(forResource: "AppIcon_1024", ofType: "png"),
           let img = NSImage(contentsOfFile: iconPath) {
            NSApp.applicationIconImage = img
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationWillTerminate(_ notification: Notification) {
        onTerminate?()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

@main
struct FanongoApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var backend = BackendManager()
    @AppStorage("fanongo.themeMode") private var themeRaw: String = UIThemeMode.dark.rawValue

    private var themeMode: UIThemeMode {
        UIThemeMode(rawValue: themeRaw) ?? .dark
    }

    var body: some Scene {
        WindowGroup("TongaTune — Tonga Neural Radio") {
            ContentView(backend: backend, themeRaw: $themeRaw)
                .frame(minWidth: 1080, minHeight: 700)
                .preferredColorScheme(themeMode.preferredColorScheme)
                .onAppear {
                    appDelegate.onTerminate = {
                        MainActor.assumeIsolated {
                            backend.shutdown()
                        }
                    }
                    backend.bootstrap()
                }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1280, height: 820)
    }
}
