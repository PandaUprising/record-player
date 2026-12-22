import SwiftUI

struct VinylAppearanceSheet: View {
    @Environment(PlayerViewModel.self) private var player
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var previewRotationController = VinylRotationController()
    @State private var selectionFeedback = 0

    private static let defaultStyle = PlayerViewModel.defaultVinylStyle
    private static let defaultColour = PlayerViewModel.defaultVinylColour
    private static let defaultFinish = PlayerViewModel.defaultPlinthFinish

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    livePreview
                    styleSection
                    colourSection
                    finishSection
                }
                .padding(20)
            }
            .navigationTitle("Vinyl Appearance")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Reset", action: resetAppearance)
                        .disabled(player.vinylStyle == Self.defaultStyle && player.vinylColourChoice == Self.defaultColour && player.plinthFinish == Self.defaultFinish)
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .sensoryFeedback(.selection, trigger: selectionFeedback)
            .onAppear { previewRotationController.setPlaying(true) }
        }
    }

    private var livePreview: some View {
        VStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 30, style: .continuous)
                    .fill(LinearGradient(colors: player.plinthFinish.colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay(RoundedRectangle(cornerRadius: 30, style: .continuous).stroke(player.plinthFinish.trimColour, lineWidth: 1))
                    .shadow(color: .black.opacity(0.45), radius: 18, y: 10)

                VinylRecordView(
                    track: player.currentTrack,
                    fallbackArtworkURL: player.selectedLibraryItem?.artworkURL,
                    style: player.vinylStyle,
                    colourChoice: player.vinylColourChoice,
                    rotationController: previewRotationController,
                    isVisible: true,
                    reduceMotion: reduceMotion
                )
                .frame(width: 150, height: 150)
                .shadow(color: .black.opacity(0.35), radius: 10, y: 5)
            }
            .frame(width: 204, height: 204)
            .accessibilityHidden(true)

            VStack(spacing: 4) {
                Text("\(player.plinthFinish.title) · \(player.vinylStyle.title) · \(player.vinylColourChoice.title)")
                    .font(.headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(player.currentTrack.title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Preview, \(player.plinthFinish.title) finish, \(player.vinylStyle.title) vinyl, \(player.vinylColourChoice.title) colour, \(player.currentTrack.title)")
    }

    private var styleSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Vinyl style").font(.headline)
            LazyVGrid(columns: styleColumns, spacing: 14) {
                ForEach(VinylStyle.allCases) { style in
                    Button { selectStyle(style) } label: {
                        AppearanceSelectionTile(
                            title: style.title,
                            isSelected: player.vinylStyle == style,
                            minimumHeight: 140
                        ) {
                            VinylRecordView(
                                track: player.currentTrack,
                                fallbackArtworkURL: player.selectedLibraryItem?.artworkURL,
                                style: style,
                                colourChoice: player.vinylColourChoice,
                                rotationController: previewRotationController,
                                isVisible: false,
                                reduceMotion: true
                            )
                            .frame(width: 82, height: 82)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(style.title) vinyl")
                    .accessibilityValue(player.vinylStyle == style ? "Selected" : "Not selected")
                    .accessibilityAddTraits(player.vinylStyle == style ? .isSelected : [])
                }
            }
        }
    }

    private var colourSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Vinyl colour").font(.headline)
            Text("Auto follows the current album artwork.")
                .font(.caption).foregroundStyle(.secondary)
            LazyVGrid(columns: colourColumns, spacing: 14) {
                ForEach(VinylColourChoice.allCases) { choice in
                    Button { selectColour(choice) } label: {
                        AppearanceSelectionTile(
                            title: choice.title,
                            isSelected: player.vinylColourChoice == choice,
                            minimumHeight: 104,
                            titleFont: .caption.weight(.medium)
                        ) {
                            VinylColourSwatch(choice: choice, style: player.vinylStyle, track: player.currentTrack)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(choice.title) vinyl colour")
                    .accessibilityValue(player.vinylColourChoice == choice ? "Selected" : "Not selected")
                    .accessibilityAddTraits(player.vinylColourChoice == choice ? .isSelected : [])
                }
            }
        }
    }

    private var finishSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Turntable finish").font(.headline)
            LazyVGrid(columns: finishColumns, spacing: 14) {
                ForEach(PlinthFinish.allCases) { finish in
                    Button { selectFinish(finish) } label: {
                        AppearanceSelectionTile(
                            title: finish.title,
                            isSelected: player.plinthFinish == finish,
                            minimumHeight: 98,
                            titleFont: .caption.weight(.medium)
                        ) {
                            PlinthSwatch(
                                finish: finish,
                                labelColour: player.vinylColourChoice.resolvedColor(for: player.currentTrack)
                            )
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(finish.title) turntable finish")
                    .accessibilityValue(player.plinthFinish == finish ? "Selected" : "Not selected")
                    .accessibilityAddTraits(player.plinthFinish == finish ? .isSelected : [])
                }
            }
        }
    }

    private var finishColumns: [GridItem] {
        dynamicTypeSize.isAccessibilitySize
            ? [GridItem(.flexible())]
            : [GridItem(.adaptive(minimum: 70), spacing: 14)]
    }

    private var styleColumns: [GridItem] {
        dynamicTypeSize.isAccessibilitySize
            ? [GridItem(.flexible())]
            : [GridItem(.adaptive(minimum: 112), spacing: 14)]
    }

    private var colourColumns: [GridItem] {
        dynamicTypeSize.isAccessibilitySize
            ? [GridItem(.flexible())]
            : [GridItem(.adaptive(minimum: 88), spacing: 14)]
    }

    private func selectStyle(_ style: VinylStyle) {
        guard player.vinylStyle != style else { return }
        player.vinylStyle = style
        selectionFeedback += 1
    }

    private func selectColour(_ choice: VinylColourChoice) {
        guard player.vinylColourChoice != choice else { return }
        player.vinylColourChoice = choice
        selectionFeedback += 1
    }

    private func selectFinish(_ finish: PlinthFinish) {
        guard player.plinthFinish != finish else { return }
        player.plinthFinish = finish
        selectionFeedback += 1
    }

    private func resetAppearance() {
        guard player.vinylStyle != Self.defaultStyle || player.vinylColourChoice != Self.defaultColour || player.plinthFinish != Self.defaultFinish else { return }
        player.vinylStyle = Self.defaultStyle
        player.vinylColourChoice = Self.defaultColour
        player.plinthFinish = Self.defaultFinish
        selectionFeedback += 1
    }
}

private struct PlinthSwatch: View {
    let finish: PlinthFinish
    let labelColour: Color

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(LinearGradient(colors: finish.colors, startPoint: .topLeading, endPoint: .bottomTrailing))
            Circle()
                .fill(.black.opacity(0.84))
                .overlay(Circle().stroke(.white.opacity(0.14), lineWidth: 0.8))
                .padding(7)
            Circle()
                .fill(labelColour)
                .frame(width: 16, height: 16)
            Circle()
                .fill(.white.opacity(0.75))
                .frame(width: 2.5, height: 2.5)
        }
        .frame(width: 58, height: 58)
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(finish.trimColour, lineWidth: 1))
        .shadow(color: .black.opacity(0.28), radius: 4, y: 2)
        .accessibilityHidden(true)
    }
}

private struct VinylColourSwatch: View {
    let choice: VinylColourChoice
    let style: VinylStyle
    let track: PlayerTrack

    private var colours: [Color] {
        choice.resolvedSurfacePalette(for: track, style: style)
    }

    var body: some View {
        ZStack {
            VinylSurface(
                style: style,
                colours: colours,
                seed: StableVinylSeed.value(for: track.artworkIdentifier ?? track.id)
            )
            Circle().fill(.black.opacity(0.85)).frame(width: 8, height: 8)
            Circle().fill(.white.opacity(0.85)).frame(width: 2.5, height: 2.5)
        }
        .frame(width: 54, height: 54)
        .clipShape(Circle())
        .overlay(Circle().stroke(.white.opacity(0.22), lineWidth: 1))
        .overlay(alignment: .bottomTrailing) {
            if choice == .automatic {
                Image(systemName: "wand.and.stars")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 18, height: 18)
                    .background(Color.accentColor, in: Circle())
                    .overlay(Circle().stroke(.white.opacity(0.35), lineWidth: 1))
                    .offset(x: 2, y: 2)
            }
        }
        .accessibilityHidden(true)
    }
}

private struct AppearanceSelectionTile<Preview: View>: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let title: String
    let isSelected: Bool
    let minimumHeight: CGFloat
    let titleFont: Font
    @ViewBuilder let preview: () -> Preview

    init(
        title: String,
        isSelected: Bool,
        minimumHeight: CGFloat,
        titleFont: Font = .subheadline.weight(.semibold),
        @ViewBuilder preview: @escaping () -> Preview
    ) {
        self.title = title
        self.isSelected = isSelected
        self.minimumHeight = minimumHeight
        self.titleFont = titleFont
        self.preview = preview
    }

    private var usesRowLayout: Bool { dynamicTypeSize.isAccessibilitySize }

    var body: some View {
        Group {
            if usesRowLayout {
                HStack(spacing: 14) {
                    preview()
                    Text(title)
                        .font(titleFont)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, minHeight: 76, alignment: .leading)
                .padding(.leading, 14)
                .padding(.trailing, 40)
                .padding(.vertical, 10)
            } else {
                VStack(spacing: 9) {
                    preview()
                    Text(title)
                        .font(titleFont)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .frame(maxWidth: .infinity, minHeight: minimumHeight)
                .padding(.horizontal, 8)
            }
        }
        .background(.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(isSelected ? Color.accentColor : Color.clear, lineWidth: 2)
        }
        .overlay(alignment: .topTrailing) {
            if isSelected {
                Image(systemName: "checkmark")
                    .font(.caption2.bold())
                    .foregroundStyle(.white)
                    .frame(width: 22, height: 22)
                    .background(Color.accentColor, in: Circle())
                    .padding(8)
                    .transition(.scale.combined(with: .opacity))
                    .accessibilityHidden(true)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .animation(.spring(response: 0.28, dampingFraction: 0.72), value: isSelected)
    }
}
