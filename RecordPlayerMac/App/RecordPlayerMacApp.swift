import AppKit
import SwiftUI

@main
struct RecordPlayerMacApp: App {
    @NSApplicationDelegateAdaptor(MacAppDelegate.self) private var appDelegate
    @State private var model = MacAppModel()
    @State private var artworkStore = ArtworkImageStore()
    @State private var powerState = PowerStateMonitor()
    @State private var lockController = LockScreenController()

    var body: some Scene {
        WindowGroup(id: "main") {
            MainWindowView()
                .environment(model)
                .environment(artworkStore)
                .environment(powerState)
                .environment(lockController)
                .task {
                    await model.load()
                    lockController.start(model: model) {
                        AnyView(
                            LockScreenView()
                                .environment(model)
                                .environment(artworkStore)
                                .environment(powerState)
                                .environment(lockController)
                        )
                    }
                }
        }
        .defaultSize(width: 1180, height: 760)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) { }
        }

        Settings {
            MacSettingsView()
                .environment(model)
                .environment(lockController)
        }

        MenuBarExtra("Record Player", systemImage: "record.circle") {
            MenuBarMenuView()
                .environment(model)
        }
        .menuBarExtraStyle(.menu)
    }
}

/// Sets the Dock icon from the bundled artwork, so the Dock shows the Record Player
/// icon even when macOS kept a generic icon from an older build.
final class MacAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        if let icon = NSImage(named: "RecordPlayerIcon") {
            NSApplication.shared.applicationIconImage = icon
        }
    }
}

private struct MenuBarMenuView: View {
    @Environment(MacAppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if model.isDemo {
            Text("Demo Mode")
        } else if model.hasMedia {
            Text("\(model.currentTrack.title) — \(model.currentTrack.artist)")
        } else {
            Text("Spotify is idle")
        }

        Divider()

        Button(model.isArmOnRecord ? "Pause" : "Play") { model.togglePlayback() }
        Button("Next Track") { model.next() }
        Button("Previous Track") { model.previous() }

        Divider()

        Toggle("Show Lyrics", isOn: Binding(
            get: { model.showsLyrics },
            set: { model.showsLyrics = $0 }
        ))
        Toggle("Lock Screen Player", isOn: Binding(
            get: { model.lockScreenEnabled },
            set: { model.lockScreenEnabled = $0 }
        ))

        Divider()

        Button("Open Record Player") {
            openWindow(id: "main")
            NSApp.activate()
        }
        SettingsLink {
            Text("Settings…")
        }

        Divider()

        Button("Quit Record Player") { NSApp.terminate(nil) }
    }
}
