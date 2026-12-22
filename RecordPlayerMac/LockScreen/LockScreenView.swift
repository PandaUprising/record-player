import SwiftUI

/// Full-screen player on the lock screen. Landscape layout like the iPhone: the album
/// sleeve on the left, the spinning record and tonearm on the right, then the track
/// details and controls underneath.
struct LockScreenView: View {
    @Environment(MacAppModel.self) private var model
    @Environment(LockScreenController.self) private var controller
    @Environment(PowerStateMonitor.self) private var powerState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var rotationController = VinylRotationController()
    @State private var sliderProgress = 0.0
    @State private var isEditingSlider = false

    private var accent: Color {
        model.vinylColourChoice.resolvedColor(for: model.currentTrack)
    }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack {
                // One stable view tree, so revealing the password field never reloads
                // the artwork or rebuilds the spinning record.
                lockContent(size: size)
                    .mask {
                        PasswordCutoutMask(showsHole: controller.showsUnlockCutout && controller.isUnlockZoneRevealed)
                    }
                if controller.isPreviewing {
                    previewChrome
                } else if controller.showsUnlockCutout && !controller.isUnlockZoneRevealed {
                    unlockPrompt
                }
                if controller.isQueuePopupPresented {
                    queuePopup
                        .transition(.opacity.combined(with: .scale(scale: 0.97)))
                }
            }
            .frame(width: size.width, height: size.height)
            .animation(.easeInOut(duration: reduceMotion ? 0 : 0.18), value: controller.isQueuePopupPresented)
        }
        .ignoresSafeArea()
        .preferredColorScheme(.dark)
        .onChange(of: model.isArmOnRecord, initial: true) { _, onRecord in
            rotationController.setPlaying(onRecord)
        }
        .onChange(of: model.progress, initial: true) { _, value in
            if !isEditingSlider { sliderProgress = value }
        }
        .onExitCommand {
            if controller.isQueuePopupPresented {
                controller.isQueuePopupPresented = false
            } else if controller.isPreviewing {
                controller.stopPreview()
            }
        }
    }

    // MARK: - Background

    private func backdrop(size: CGSize) -> some View {
        let colours = model.vinylColourChoice.resolvedPalette(for: model.currentTrack)
        let extent = max(size.width, size.height)
        return ZStack {
            Color(red: 0.03, green: 0.03, blue: 0.05)
            // A soft, blurred copy of the cover art gives the glow its colour.
            TrackArtworkView(track: model.currentTrack, fallbackURL: model.selectedLibraryItem?.artworkURL)
                .frame(width: size.width, height: size.height)
                .scaleEffect(1.35)
                .blur(radius: 80)
                .saturation(1.3)
                .opacity(0.5)
            AnimatedArtworkBackground(
                colours: colours,
                reduceMotion: reduceMotion,
                isAnimating: controller.isPanelVisible && model.isPlaying && !powerState.isLowPowerModeEnabled,
                includesBase: false
            )
            .id(model.currentTrack.id)
            .transition(.opacity)
            .animation(.easeInOut(duration: 1.2), value: model.currentTrack.id)
            RadialGradient(
                colors: [.clear, .black.opacity(0.6)],
                center: .center,
                startRadius: extent * 0.16,
                endRadius: extent * 0.84
            )
        }
        .frame(width: size.width, height: size.height)
        .clipped()
    }

    // MARK: - Main content

    private func lockContent(size: CGSize) -> some View {
        ZStack {
            backdrop(size: size)
            content(size: size)
        }
        .frame(width: size.width, height: size.height)
    }

    private func content(size: CGSize) -> some View {
        let showsLyrics = model.showsLyrics
        let bottomInset: CGFloat = controller.showsUnlockCutout ? LockScreenController.unlockCutoutHeight + 12 : 36
        // In preview mode the content starts below the preview pill row.
        let topInset: CGFloat = controller.isPreviewing ? 64 : max(20, size.height * 0.035)
        let horizontal = max(28, size.width * 0.04)
        return HStack(spacing: 24) {
            playerColumn
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if showsLyrics {
                LyricsPanelView(style: .lockScreen)
                    .frame(width: min(420, max(300, size.width * 0.28)))
                    .padding(.vertical, 6)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .padding(.horizontal, horizontal)
        .padding(.top, topInset)
        .padding(.bottom, bottomInset)
        .frame(width: size.width, height: size.height)
        .animation(.easeInOut(duration: reduceMotion ? 0 : 0.22), value: showsLyrics)
    }

    private var playerColumn: some View {
        GeometryReader { proxy in
            let availableWidth = proxy.size.width
            let availableHeight = proxy.size.height
            // The title, progress bar, transport controls and option buttons need about
            // this much height. Whatever is left goes to the sleeve and record.
            let controlsHeight: CGFloat = 252
            let showcaseHeight = max(160, availableHeight - controlsHeight)
            let recordSize = min(showcaseHeight, availableWidth * 0.46, 400)
            let artworkSize = recordSize * 0.86
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                showcase(recordSize: recordSize, artworkSize: artworkSize)
                    .frame(width: min(artworkSize + recordSize * 0.94, availableWidth), height: recordSize)
                titleBlock
                    .padding(.top, 16)
                progressControl
                    .padding(.top, 12)
                transportControls
                    .padding(.top, 12)
                optionsRow
                    .padding(.top, 10)
                Spacer(minLength: 0)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
    }

    private func showcase(recordSize: CGFloat, artworkSize: CGFloat) -> some View {
        HStack(alignment: .center, spacing: -recordSize * 0.14) {
            TrackArtworkView(track: model.currentTrack, fallbackURL: model.selectedLibraryItem?.artworkURL)
                .frame(width: artworkSize, height: artworkSize)
                .clipShape(RoundedRectangle(cornerRadius: artworkSize * 0.04, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: artworkSize * 0.04, style: .continuous)
                        .stroke(.white.opacity(0.1), lineWidth: 1)
                )
                .rotationEffect(.degrees(-2.5))
                .shadow(color: .black.opacity(0.55), radius: 28, y: 18)
                .accessibilityLabel("Album artwork for \(model.currentTrack.album)")

            ZStack {
                VinylRecordView(
                    track: model.currentTrack,
                    fallbackArtworkURL: model.selectedLibraryItem?.artworkURL,
                    style: model.vinylStyle,
                    colourChoice: model.vinylColourChoice,
                    labelStyle: .typography,
                    rotationController: rotationController,
                    isVisible: controller.isPanelVisible,
                    reduceMotion: reduceMotion
                )
                .frame(width: recordSize, height: recordSize)
                .shadow(color: accent.opacity(0.32), radius: 30)

                InteractiveTonearm(
                    geometry: .landscape(size: recordSize),
                    accent: accent,
                    isOnRecord: model.isArmOnRecord,
                    groovePosition: model.isArmOnRecord ? model.tonearmProgress : 0,
                    onLanding: { destination in
                        model.setTonearm(onRecord: destination == .record)
                    }
                )
            }
            .frame(width: recordSize * 1.08, height: recordSize)
        }
    }

    private var titleBlock: some View {
        VStack(spacing: 4) {
            Text(model.displayedTitle)
                .font(.system(size: 28, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(model.displayedSubtitle)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.white.opacity(0.68))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: 560)
        .accessibilityElement(children: .combine)
    }

    private var progressControl: some View {
        VStack(spacing: 4) {
            Slider(value: $sliderProgress, in: 0...1, onEditingChanged: { editing in
                isEditingSlider = editing
                if !editing { model.seek(to: sliderProgress) }
            })
            .tint(accent)
            HStack {
                Text(model.elapsedTime.formattedDuration)
                Spacer()
                Text(model.currentTrack.duration.formattedDuration)
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.white.opacity(0.6))
        }
        .frame(maxWidth: 440)
    }

    private var transportControls: some View {
        HStack(spacing: 34) {
            Button(action: model.previous) {
                Image(systemName: "backward.fill")
                    .font(.system(size: 20, weight: .semibold))
                    .frame(width: 48, height: 48)
                    .background(.white.opacity(0.1), in: Circle())
                    .foregroundStyle(.white)
            }
            .buttonStyle(LockPressableButtonStyle())
            .accessibilityLabel("Previous track")

            Button(action: model.togglePlayback) {
                Image(systemName: model.isArmOnRecord ? "pause.fill" : "play.fill")
                    .font(.system(size: 24, weight: .bold))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 66, height: 66)
                    .background(accent, in: Circle())
                    .foregroundStyle(.white)
                    .shadow(color: accent.opacity(0.45), radius: 18, y: 7)
            }
            .buttonStyle(LockPressableButtonStyle())
            .accessibilityLabel(model.isArmOnRecord ? "Pause" : "Play")

            Button(action: model.next) {
                Image(systemName: "forward.fill")
                    .font(.system(size: 20, weight: .semibold))
                    .frame(width: 48, height: 48)
                    .background(.white.opacity(0.1), in: Circle())
                    .foregroundStyle(.white)
            }
            .buttonStyle(LockPressableButtonStyle())
            .accessibilityLabel("Next track")
        }
    }

    private var optionsRow: some View {
        HStack(spacing: 10) {
            optionButton(
                symbol: "shuffle",
                label: model.shuffleEnabled ? "Shuffle on" : "Shuffle off",
                active: model.shuffleEnabled
            ) { model.shuffleEnabled.toggle() }

            optionButton(
                symbol: model.repeatMode.symbol,
                label: model.repeatMode.title,
                active: model.repeatMode != .off
            ) { model.cycleRepeatMode() }

            optionButton(
                symbol: "text.line.first.and.arrowtriangle.forward",
                label: "Up Next",
                active: controller.isQueuePopupPresented
            ) { toggleQueue() }

            optionButton(
                symbol: model.showsLyrics ? "text.bubble.fill" : "text.bubble",
                label: model.showsLyrics ? "Hide lyrics" : "Show lyrics",
                active: model.showsLyrics
            ) { withAnimation(.easeInOut(duration: 0.2)) { model.showsLyrics.toggle() } }
        }
    }

    private func optionButton(symbol: String, label: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .frame(width: 42, height: 36)
                .foregroundStyle(active ? accent : .white.opacity(0.8))
                .background(.white.opacity(active ? 0.16 : 0.08), in: Capsule())
                .overlay(Capsule().stroke(active ? accent.opacity(0.5) : .white.opacity(0.08), lineWidth: 1))
        }
        .buttonStyle(LockPressableButtonStyle())
        .accessibilityLabel(label)
    }

    // MARK: - Up Next popup

    private var queuePopup: some View {
        ZStack {
            Color.black.opacity(0.55)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { closeQueue() }
                .accessibilityHidden(true)
            QueuePopover(onSelect: closeQueue, onClose: closeQueue)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(.white.opacity(0.14), lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.55), radius: 40, y: 18)
                .accessibilityElement(children: .contain)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func toggleQueue() {
        if controller.isQueuePopupPresented {
            closeQueue()
        } else {
            // The popup loads the queue itself when it appears.
            controller.isQueuePopupPresented = true
        }
    }

    private func closeQueue() {
        controller.isQueuePopupPresented = false
    }

    // MARK: - Unlock prompt and password cutout

    private var unlockPrompt: some View {
        VStack(spacing: 6) {
            Image(systemName: "lock.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.85))
            Text("Hover here to unlock")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.white.opacity(0.55))
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .frame(minWidth: 150)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().stroke(.white.opacity(0.18), lineWidth: 1))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .padding(.bottom, 18)
        .accessibilityLabel("Password. Hover or click to unlock.")
    }

    // MARK: - Preview chrome

    private var previewChrome: some View {
        VStack {
            HStack {
                Label("Lock Screen Preview", systemImage: "lock.display")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.85))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().stroke(.white.opacity(0.14), lineWidth: 1))
                Spacer()
                Button(action: controller.stopPreview) {
                    Label("Close Preview", systemImage: "xmark")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(.white.opacity(0.16), in: Capsule())
                        .overlay(Capsule().stroke(.white.opacity(0.2), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel("Close lock screen preview")
            }
            Spacer()
        }
        .padding(18)
    }
}

/// Full-screen mask with a rounded hole at the bottom centre, so the real macOS
/// password field shows through the panel.
private struct PasswordCutoutMask: View {
    let showsHole: Bool

    var body: some View {
        Rectangle()
            .overlay(alignment: .bottom) {
                RoundedRectangle(cornerRadius: LockScreenController.unlockCornerRadius, style: .continuous)
                    .frame(width: LockScreenController.unlockCutoutWidth, height: LockScreenController.unlockCutoutHeight)
                    .opacity(showsHole ? 1 : 0)
                    .blendMode(.destinationOut)
            }
            .compositingGroup()
    }
}

private struct LockPressableButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}
