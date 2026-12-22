import SwiftUI
import UIKit

struct NowPlayingView: View {
    @Environment(PlayerViewModel.self) private var player
    @Environment(PowerStateMonitor.self) private var powerState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.scenePhase) private var scenePhase
    @State private var sliderProgress = 0.0
    @State private var showsAppearance = false
    @State private var showsQueue = false
    @State private var landscapeControlsVisible = true
    @State private var controlsTask: Task<Void, Never>?
    @State private var rotationController = VinylRotationController()
    @State private var optionFeedback = 0

    var body: some View {
        GeometryReader { proxy in
            let isLandscape = proxy.size.width > proxy.size.height
            ZStack {
                background
                if isLandscape {
                    landscapeShowcase(size: proxy.size)
                } else {
                    portraitPlayer
                }
                if let next = nextUpPreview, !(isLandscape && landscapeControlsVisible) {
                    nextUpBar(next)
                        .padding(.horizontal, 20)
                        .padding(.bottom, 8)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .allowsHitTesting(false)
                }
            }
            .animation(.easeInOut(duration: reduceMotion ? 0 : 0.25), value: nextUpPreview)
        }
        .preferredColorScheme(.dark)
        .sensoryFeedback(.selection, trigger: optionFeedback)
        .toolbar(verticalSizeClass == .compact ? .hidden : .visible, for: .tabBar)
        .background(TabBarVisibilityController(isHidden: verticalSizeClass == .compact))
        .onChange(of: player.progress, initial: true) { _, newValue in sliderProgress = newValue }
        .onChange(of: player.isArmOnRecord, initial: true) { _, isOnRecord in
            rotationController.setPlaying(isOnRecord)
        }
        .onDisappear { controlsTask?.cancel() }
        .sheet(isPresented: $showsAppearance) {
            VinylAppearanceSheet()
                .environment(player)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showsQueue) {
            UpNextSheet()
                .environment(player)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
    }

    private var portraitPlayer: some View {
        ScrollView {
            VStack(spacing: 0) {
                header.padding(.bottom, 20)

                ZStack(alignment: .bottomTrailing) {
                    TurntableView(
                        track: player.currentTrack,
                        fallbackArtworkURL: player.selectedLibraryItem?.artworkURL,
                        labelOverrideURL: labelOverrideURL,
                        vinylStyle: player.vinylStyle,
                        vinylColourChoice: player.vinylColourChoice,
                        plinthFinish: player.plinthFinish,
                        isPlaying: player.isPlaying,
                        isArmOnRecord: player.isArmOnRecord,
                        rotationController: rotationController,
                        isVisible: isRenderingActive,
                        tonearmGroovePosition: tonearmGroovePosition,
                        onTonearmLanding: handleTonearmLanding
                    )
                    .frame(maxWidth: 520)

                    appearanceButton
                        .padding(16)
                }

                trackDetails.padding(.top, 26)
                progressControl.padding(.top, 24)
                playbackControls.padding(.top, 22)
                playbackOptions.padding(.top, 16)
                statusPill.padding(.top, 28)
            }
            .padding(.horizontal, 24)
            .padding(.top, 14)
            .padding(.bottom, 34)
        }
        .scrollIndicators(.hidden)
        .contentMargins(.bottom, player.showsNextUp ? 44 : 0, for: .scrollContent)
    }

    private func landscapeShowcase(size: CGSize) -> some View {
        let contentHeight = max(size.height - 20, 180)
        let artworkSize = min(contentHeight * 0.78, size.width * 0.38)
        let recordSize = min(contentHeight * 0.88, size.width * 0.42)

        return ZStack {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { toggleLandscapeControls() }

            HStack(spacing: -recordSize * 0.12) {
                TrackArtworkView(track: player.currentTrack, fallbackURL: player.selectedLibraryItem?.artworkURL)
                    .aspectRatio(1, contentMode: .fit)
                    .frame(width: artworkSize, height: artworkSize)
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    .rotationEffect(.degrees(reduceMotion ? 0 : -2.5))
                    .shadow(color: .black.opacity(0.55), radius: 25, y: 18)
                    .accessibilityLabel("Album artwork for \(player.currentTrack.album)")

                ZStack {
                    VinylRecordView(
                        track: player.currentTrack,
                        fallbackArtworkURL: player.selectedLibraryItem?.artworkURL,
                        style: player.vinylStyle,
                        colourChoice: player.vinylColourChoice,
                        labelStyle: .typography,
                        rotationController: rotationController,
                        isVisible: isRenderingActive,
                        reduceMotion: reduceMotion
                    )
                    .frame(width: recordSize, height: recordSize)
                    .shadow(color: vinylColor.opacity(0.3), radius: 28)

                    InteractiveTonearm(
                        geometry: .landscape(size: recordSize),
                        accent: vinylColor,
                        isOnRecord: player.isArmOnRecord,
                        groovePosition: tonearmGroovePosition,
                        onLanding: { destination in
                            revealLandscapeControls()
                            handleTonearmLanding(destination)
                        }
                    )
                }
                .frame(width: recordSize * 1.08, height: recordSize)
            }
            .offset(y: -6)
            .contentShape(Rectangle())
            .onTapGesture { toggleLandscapeControls() }

            if landscapeControlsVisible || voiceOverEnabled {
                landscapeControls
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: reduceMotion ? 0 : 0.25), value: landscapeControlsVisible)
        .onAppear { revealLandscapeControls() }
    }

    private var landscapeControls: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(player.currentTrack.title).font(.headline).lineLimit(1)
                Text(player.currentTrack.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(width: 105, alignment: .leading)

            Button { controlAction(player.previous) } label: {
                Image(systemName: "backward.fill").frame(width: 34, height: 34)
            }
            Button { controlAction(player.togglePlayback) } label: {
                Image(systemName: player.isArmOnRecord ? "pause.fill" : "play.fill")
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 44, height: 44)
                    .background(vinylColor, in: Circle())
            }
            Button { controlAction(player.next) } label: {
                Image(systemName: "forward.fill").frame(width: 34, height: 34)
            }
            Button {
                revealLandscapeControls()
                optionFeedback += 1
                player.shuffleEnabled.toggle()
            } label: {
                Image(systemName: "shuffle")
                    .frame(width: 36, height: 36)
                    .foregroundStyle(player.shuffleEnabled ? vinylColor : .white)
                    .background(player.shuffleEnabled ? vinylColor.opacity(0.16) : .clear, in: Circle())
            }
            .accessibilityLabel("Shuffle")
            .accessibilityValue(player.shuffleEnabled ? "On" : "Off")

            Button {
                optionFeedback += 1
                controlAction(player.cycleRepeatMode)
            } label: {
                Image(systemName: player.repeatMode.symbol)
                    .frame(width: 36, height: 36)
                    .foregroundStyle(player.repeatMode == .off ? .white : vinylColor)
            }
            .accessibilityLabel(player.repeatMode.title)

            Button(action: showQueue) {
                Image(systemName: "text.line.first.and.arrowtriangle.forward").frame(width: 36, height: 36)
            }
            .accessibilityLabel("Up Next")

            VStack(spacing: 0) {
                Slider(value: $sliderProgress, in: 0...1, onEditingChanged: { editing in
                    revealLandscapeControls()
                    if !editing { player.seek(to: sliderProgress) }
                })
                .tint(vinylColor)
                HStack {
                    Text(player.elapsedTime.formattedDuration)
                    Spacer()
                    Text(player.currentTrack.duration.formattedDuration)
                }
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
            }
            .frame(maxWidth: 145)

            appearanceButton
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().stroke(.white.opacity(0.12), lineWidth: 1))
        .shadow(color: .black.opacity(0.35), radius: 18, y: 8)
    }

    private var background: some View {
        AnimatedArtworkBackground(
            colours: player.vinylColourChoice.resolvedPalette(for: player.currentTrack),
            reduceMotion: reduceMotion,
            isAnimating: isRenderingActive && player.isPlaying && !powerState.isLowPowerModeEnabled
        )
        .id(player.currentTrack.id)
        .transition(.opacity)
        .animation(.easeInOut(duration: 1.2), value: player.currentTrack.id)
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("VINYL").font(.system(.title3, design: .rounded, weight: .black)).tracking(4)
                Text("NOW PLAYING").font(.caption2.weight(.semibold)).tracking(2).foregroundStyle(.secondary)
            }
            Spacer()
            Label(player.modeLabel, systemImage: player.connectionState == .demo ? "sparkles" : "music.note")
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(.white.opacity(0.08), in: Capsule())
                .foregroundStyle(.secondary)
        }
    }

    private var trackDetails: some View {
        VStack(spacing: 7) {
            Text(player.currentTrack.title)
                .font(.system(.title, design: .rounded, weight: .bold))
                .multilineTextAlignment(.center)
                .contentTransition(.numericText())
            Text("\(player.currentTrack.artist)  ·  \(player.currentTrack.album)")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .accessibilityElement(children: .combine)
        .animation(.easeInOut(duration: 0.35), value: player.currentTrack.id)
    }

    private var progressControl: some View {
        VStack(spacing: 5) {
            Slider(value: $sliderProgress, in: 0...1, onEditingChanged: { editing in
                if !editing { player.seek(to: sliderProgress) }
            })
            .tint(vinylColor)
            HStack {
                Text(player.elapsedTime.formattedDuration)
                Spacer()
                Text(player.currentTrack.duration.formattedDuration)
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }

    private var playbackControls: some View {
        HStack(spacing: 40) {
            controlButton(symbol: "backward.fill", label: "Previous track", action: player.previous)
            Button(action: player.togglePlayback) {
                Image(systemName: player.isArmOnRecord ? "pause.fill" : "play.fill")
                    .font(.system(size: 26, weight: .bold))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 72, height: 72)
                    .background(vinylColor, in: Circle())
                    .foregroundStyle(.white)
                    .shadow(color: vinylColor.opacity(0.45), radius: 20, y: 8)
            }
            .buttonStyle(PressableButtonStyle())
            .accessibilityLabel(player.isArmOnRecord ? "Pause" : "Play")
            controlButton(symbol: "forward.fill", label: "Next track", action: player.next)
        }
    }

    private var statusPill: some View {
        HStack(spacing: 10) {
            Image(systemName: "iphone.gen3").foregroundStyle(vinylColor)
            Text(statusText).font(.caption).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16).padding(.vertical, 11)
        .background(.white.opacity(0.055), in: Capsule())
    }

    private var playbackOptions: some View {
        HStack(spacing: 12) {
            optionButton(title: player.shuffleEnabled ? "Shuffle On" : "Shuffle Off", symbol: "shuffle", active: player.shuffleEnabled) {
                optionFeedback += 1
                player.shuffleEnabled.toggle()
            }
            optionButton(title: player.repeatMode.title, symbol: player.repeatMode.symbol, active: player.repeatMode != .off) {
                optionFeedback += 1
                player.cycleRepeatMode()
            }
            optionButton(title: "Up Next", symbol: "text.line.first.and.arrowtriangle.forward", active: false, action: showQueue)
        }
    }

    private func optionButton(title: String, symbol: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .frame(width: 46, height: 42)
                .foregroundStyle(active ? vinylColor : .secondary)
                .background(.white.opacity(0.065), in: Capsule())
                .overlay(Capsule().stroke(active ? vinylColor.opacity(0.55) : .white.opacity(0.08), lineWidth: 1))
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityLabel(title)
    }

    private var appearanceButton: some View {
        Button {
            revealLandscapeControls()
            showsAppearance = true
        } label: {
            Image(systemName: "paintpalette.fill")
                .font(.system(size: 16, weight: .semibold))
                .frame(width: 42, height: 42)
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().stroke(.white.opacity(0.15), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .accessibilityLabel("Customize vinyl")
    }

    private var vinylColor: Color { player.vinylColourChoice.resolvedColor(for: player.currentTrack) }
    private var isRenderingActive: Bool { player.selectedTab == .turntable && scenePhase == .active }
    private var tonearmGroovePosition: Double {
        player.isArmOnRecord ? player.tonearmProgress : 0
    }
    private var labelOverrideURL: URL? {
        player.phase == .ready ? player.selectedLibraryItem?.artworkURL : nil
    }
    private var nextUpPreview: QueueTrack? { player.nextUpPreview }

    private func nextUpBar(_ next: QueueTrack) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "text.line.first.and.arrowtriangle.forward")
                .font(.caption.weight(.semibold))
                .foregroundStyle(vinylColor)
            Text("Next up")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            Text("\(next.title) · \(next.artist)")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().stroke(.white.opacity(0.12), lineWidth: 1))
        .shadow(color: .black.opacity(0.3), radius: 12, y: 6)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Next up: \(next.title) by \(next.artist)")
    }

    private var statusText: String {
        if player.phase == .pendingCrackle { return "Vinyl crackle…" }
        if let item = player.selectedLibraryItem { return "Loaded: \(item.title) · Shuffle \(player.shuffleEnabled ? "on" : "off")" }
        if player.isFollowingSpotifyPlayback {
            let source = player.currentContextName.map { "Playing: \($0)" } ?? "Playing from Spotify"
            return "\(source) · Shuffle \(player.shuffleEnabled ? "on" : "off")"
        }
        return player.connectionState == .demo ? "Choose a demo playlist from Library" : "Choose a Spotify playlist from Library"
    }

    private func controlButton(symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 22, weight: .semibold))
                .frame(width: 50, height: 50)
                .background(.white.opacity(0.08), in: Circle())
                .foregroundStyle(.white)
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityLabel(label)
    }

    private func controlAction(_ action: () -> Void) {
        revealLandscapeControls()
        action()
    }

    private func showQueue() {
        revealLandscapeControls()
        showsQueue = true
        Task { await player.loadQueue() }
    }

    private func handleTonearmLanding(_ destination: TonearmDestination) {
        player.setTonearm(onRecord: destination == .record)
    }

    private func revealLandscapeControls() {
        controlsTask?.cancel()
        landscapeControlsVisible = true
        guard !voiceOverEnabled else { return }
        controlsTask = Task {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            await MainActor.run { landscapeControlsVisible = false }
        }
    }

    private func toggleLandscapeControls() {
        guard !voiceOverEnabled else {
            revealLandscapeControls()
            return
        }
        controlsTask?.cancel()
        if landscapeControlsVisible {
            landscapeControlsVisible = false
        } else {
            revealLandscapeControls()
        }
    }
}

private struct UpNextSheet: View {
    @Environment(PlayerViewModel.self) private var player
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if player.isQueueLoading && player.queueTracks.isEmpty {
                    ProgressView("Loading Up Next…")
                } else if let message = player.queueErrorMessage, player.queueTracks.isEmpty {
                    ContentUnavailableView("Couldn’t Load Queue", systemImage: "exclamationmark.arrow.triangle.2.circlepath", description: Text(message))
                } else if player.queueTracks.isEmpty {
                    ContentUnavailableView("Nothing Up Next", systemImage: "text.line.first.and.arrowtriangle.forward", description: Text("Spotify’s current queue is empty."))
                } else {
                    List(player.queueTracks) { track in
                        Button {
                            player.playQueueTrack(track)
                            dismiss()
                        } label: {
                            HStack(spacing: 12) {
                                QueueArtwork(url: track.artworkURL)
                                    .frame(width: 52, height: 52)
                                    .clipShape(RoundedRectangle(cornerRadius: 7))
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(track.title).font(.headline).lineLimit(1)
                                    Text("\(track.artist) · \(track.album)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer()
                                Text(track.duration.formattedDuration).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Starts this track now")
                    }
                    .listStyle(.plain)
                    .refreshable { await player.loadQueue() }
                }
            }
            .navigationTitle("Up Next")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .task { if player.queueTracks.isEmpty { await player.loadQueue() } }
    }
}

private struct QueueArtwork: View {
    @Environment(ArtworkImageStore.self) private var artworkStore
    @Environment(\.displayScale) private var displayScale
    let url: URL?
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            LinearGradient(colors: [.indigo, .pink], startPoint: .topLeading, endPoint: .bottomTrailing)
            if let image { Image(uiImage: image).resizable().scaledToFill() }
            else { Image(systemName: "music.note").foregroundStyle(.white) }
        }
        .clipped()
        .task(id: url) {
            guard let url else { image = nil; return }
            image = await artworkStore.image(for: url, targetSize: CGSize(width: 52, height: 52), scale: displayScale)
        }
    }
}

private struct AnimatedArtworkBackground: View {
    let colours: [Color]
    let reduceMotion: Bool
    let isAnimating: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 10.0, paused: reduceMotion || !isAnimating)) { timeline in
            GeometryReader { proxy in
                let time = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate
                let extent = max(proxy.size.width, proxy.size.height)

                ZStack {
                    Color(red: 0.035, green: 0.035, blue: 0.055)

                    glow(colour: colour(at: 0), diameter: extent * 1.18)
                        .position(
                            x: proxy.size.width * (0.22 + 0.15 * sin(time / 16)),
                            y: proxy.size.height * (0.18 + 0.20 * cos(time / 21))
                        )

                    glow(colour: colour(at: 1), diameter: extent * 1.05)
                        .position(
                            x: proxy.size.width * (0.78 + 0.14 * cos(time / 19)),
                            y: proxy.size.height * (0.42 + 0.24 * sin(time / 25))
                        )

                    glow(colour: colour(at: 2), diameter: extent * 0.92)
                        .position(
                            x: proxy.size.width * (0.48 + 0.22 * sin(time / 27)),
                            y: proxy.size.height * (0.88 + 0.12 * cos(time / 18))
                        )

                    LinearGradient(
                        colors: [.black.opacity(0.08), .clear, .black.opacity(0.42)],
                        startPoint: .top,
                        endPoint: .bottom
                    )

                    LinearGradient(
                        colors: [.black.opacity(0.72), .black.opacity(0.18), .clear],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: min(proxy.size.height * 0.34, 210))
                    .frame(maxHeight: .infinity, alignment: .top)
                }
                .clipped()
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func colour(at index: Int) -> Color {
        let fallback: [Color] = [.purple, .blue, .pink]
        let palette = colours.isEmpty ? fallback : colours
        return palette[index % palette.count]
    }

    private func glow(colour: Color, diameter: CGFloat) -> some View {
        Circle()
            .fill(
                RadialGradient(
                    colors: [colour.opacity(0.48), colour.opacity(0.16), .clear],
                    center: .center,
                    startRadius: 0,
                    endRadius: diameter / 2
                )
            )
            .frame(width: diameter, height: diameter)
            .blendMode(.screen)
    }
}

/// SwiftUI's tab-bar visibility can be ignored during an in-place rotation on
/// some iOS releases. This narrow bridge keeps the native tab bar in sync.
private struct TabBarVisibilityController: UIViewControllerRepresentable {
    let isHidden: Bool

    func makeUIViewController(context: Context) -> UIViewController {
        UIViewController()
    }

    func updateUIViewController(_ controller: UIViewController, context: Context) {
        DispatchQueue.main.async {
            controller.tabBarController?.tabBar.isHidden = isHidden
        }
    }

    static func dismantleUIViewController(_ controller: UIViewController, coordinator: Void) {
        controller.tabBarController?.tabBar.isHidden = false
    }
}

private struct PressableButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

extension TimeInterval {
    var formattedDuration: String {
        let seconds = max(Int(self), 0)
        return "\(seconds / 60):\(String(format: "%02d", seconds % 60))"
    }
}
