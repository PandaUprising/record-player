import Combine
import Observation
import SwiftUI
import UIKit

@Observable
@MainActor
final class PowerStateMonitor {
    private(set) var isLowPowerModeEnabled = ProcessInfo.processInfo.isLowPowerModeEnabled

    func refresh() {
        isLowPowerModeEnabled = ProcessInfo.processInfo.isLowPowerModeEnabled
    }
}

@Observable
@MainActor
final class SleeveFlightCoordinator {
    struct Flight: Identifiable, Equatable {
        let id = UUID()
        let artworkURL: URL?
        let palette: ArtworkPalette
        let from: CGRect
    }

    var flight: Flight?
    @ObservationIgnored var labelRect: CGRect = .zero

    func start(artworkURL: URL?, palette: ArtworkPalette, from: CGRect) {
        flight = Flight(artworkURL: artworkURL, palette: palette, from: from)
    }

    func finish(_ id: UUID) {
        if flight?.id == id { flight = nil }
    }
}

struct RootView: View {
    @State private var player = PlayerViewModel(authorization: SpotifyAuthorizationService())
    @State private var artworkImageStore = ArtworkImageStore()
    @State private var powerState = PowerStateMonitor()
    @State private var sleeveFlight = SleeveFlightCoordinator()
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
        .environment(powerState)
        .environment(sleeveFlight)
        .tint(.pink)
        .task { await player.load() }
        .overlay {
            if let flight = sleeveFlight.flight {
                GeometryReader { proxy in
                    let origin = proxy.frame(in: .global).origin
                    SleeveFlightView(flight: flight, coordinator: sleeveFlight, origin: origin)
                        .environment(artworkImageStore)
                }
                .ignoresSafeArea()
                .allowsHitTesting(false)
            }
        }
        .overlayPreferenceValue(RecordLabelAnchorKey.self) { anchor in
            GeometryReader { proxy in
                let origin = proxy.frame(in: .global).origin
                let rect = anchor.map { proxy[$0].offsetBy(dx: origin.x, dy: origin.y) } ?? .zero
                Color.clear
                    .onAppear { sleeveFlight.labelRect = rect }
                    .onChange(of: rect) { _, newRect in sleeveFlight.labelRect = newRect }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
            powerState.refresh()
        }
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
            case .active:
                powerState.refresh()
                player.applicationDidBecomeActive()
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

private struct SleeveFlightView: View {
    let flight: SleeveFlightCoordinator.Flight
    let coordinator: SleeveFlightCoordinator
    let origin: CGPoint
    @Environment(ArtworkImageStore.self) private var artworkStore
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var image: UIImage?
    @State private var currentRect: CGRect
    @State private var isFlying = false

    init(flight: SleeveFlightCoordinator.Flight, coordinator: SleeveFlightCoordinator, origin: CGPoint) {
        self.flight = flight
        self.coordinator = coordinator
        self.origin = origin
        _currentRect = State(initialValue: flight.from)
    }

    var body: some View {
        let side = min(currentRect.width, currentRect.height)
        ZStack {
            LinearGradient(colors: flight.palette.colors, startPoint: .topLeading, endPoint: .bottomTrailing)
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "record.circle")
                    .font(.system(size: side * 0.36, weight: .thin))
                    .foregroundStyle(.white.opacity(0.85))
            }
        }
        .frame(width: currentRect.width, height: currentRect.height)
        .clipShape(RoundedRectangle(cornerRadius: isFlying ? side * 0.5 : min(side * 0.12, 12), style: .continuous))
        .overlay {
            if isFlying {
                Circle().stroke(.white.opacity(0.24), lineWidth: max(0.8, side * 0.012))
            }
        }
        .shadow(color: .black.opacity(isFlying ? 0.4 : 0.25), radius: isFlying ? 18 : 10, y: isFlying ? 10 : 5)
        .position(x: currentRect.midX - origin.x, y: currentRect.midY - origin.y)
        .accessibilityHidden(true)
        .task(id: flight.id) {
            let artworkTask = Task {
                if let url = flight.artworkURL {
                    image = await artworkStore.image(for: url, targetSize: flight.from.size, scale: displayScale)
                }
            }
            defer {
                artworkTask.cancel()
                coordinator.finish(flight.id)
            }
            var target = CGRect.zero
            for _ in 0..<6 {
                target = coordinator.labelRect
                if target != .zero { break }
                try? await Task.sleep(for: .milliseconds(30))
                guard !Task.isCancelled else { return }
            }
            guard target != .zero, !reduceMotion else { return }
            withAnimation(.spring(response: 0.42, dampingFraction: 0.82)) {
                currentRect = target
                isFlying = true
            }
            try? await Task.sleep(for: .seconds(0.5))
        }
    }
}
