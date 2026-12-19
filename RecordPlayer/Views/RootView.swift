import SwiftUI
import UIKit

struct RootView: View {
    @State private var player = PlayerViewModel()
    @State private var artworkImageStore = ArtworkImageStore()
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        @Bindable var player = player

        TabView(selection: $player.selectedTab) {
            NavigationStack { LibraryView() }
                .tabItem { Label("Library", systemImage: "square.grid.2x2.fill") }
                .tag(AppTab.library)

            NowPlayingView()
                .tabItem { Label("Turntable", systemImage: "record.circle") }
                .tag(AppTab.turntable)

            NavigationStack { SettingsView() }
                .tabItem { Label("Settings", systemImage: "gearshape.fill") }
                .tag(AppTab.settings)
        }
        .environment(player)
        .environment(artworkImageStore)
        .tint(.pink)
        .task { await player.load() }
        .onChange(of: player.preventScreenSleep, initial: true) { _, preventSleep in
            UIApplication.shared.isIdleTimerDisabled = preventSleep
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
        }
        .onOpenURL { player.handleOpenURL($0) }
        .onChange(of: scenePhase) { _, newPhase in
            switch newPhase {
            case .background: player.applicationWillResignActive()
            case .active: player.applicationDidBecomeActive()
            case .inactive: break
            @unknown default: break
            }
        }
        .alert("Record Player", isPresented: Binding(
            get: { player.errorMessage != nil },
            set: { if !$0 { player.clearError() } }
        )) {
            Button("OK", role: .cancel) { player.clearError() }
        } message: {
            Text(player.errorMessage ?? "Something went wrong.")
        }
    }
}
