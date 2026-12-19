import SwiftUI

struct VinylAppearanceSheet: View {
    @Environment(PlayerViewModel.self) private var player
    @Environment(\.dismiss) private var dismiss
    @State private var previewRotationController = VinylRotationController()

    var body: some View {
        @Bindable var player = player

        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Vinyl style").font(.headline)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 112), spacing: 14)], spacing: 14) {
                            ForEach(VinylStyle.allCases) { style in
                                Button { player.vinylStyle = style } label: {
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
                                            labelStyle: .typography,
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

                    VStack(alignment: .leading, spacing: 12) {
                        Text("Vinyl colour").font(.headline)
                        Text("Auto follows the current album artwork.")
                            .font(.caption).foregroundStyle(.secondary)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 14)], spacing: 14) {
                            ForEach(VinylColourChoice.allCases) { choice in
                                Button { player.vinylColourChoice = choice } label: {
                                    AppearanceSelectionTile(
                                        title: choice.title,
                                        isSelected: player.vinylColourChoice == choice,
                                        minimumHeight: 104,
                                        titleFont: .caption.weight(.medium)
                                    ) {
                                        ZStack {
                                            Circle()
                                                .fill(choice.resolvedColor(for: player.currentTrack))
                                                .frame(width: 48, height: 48)
                                            if choice == .automatic {
                                                Image(systemName: "wand.and.stars").foregroundStyle(.white)
                                            }
                                        }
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
                .padding(20)
            }
            .navigationTitle("Vinyl Appearance")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

private struct AppearanceSelectionTile<Preview: View>: View {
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

    var body: some View {
        VStack(spacing: 9) {
            preview()
            Text(title)
                .font(titleFont)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, minHeight: minimumHeight)
        .padding(.horizontal, 8)
        .background(.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(isSelected ? Color.accentColor : .clear, lineWidth: 2)
        }
        .overlay(alignment: .topTrailing) {
            if isSelected {
                Image(systemName: "checkmark")
                    .font(.caption2.bold())
                    .foregroundStyle(.white)
                    .frame(width: 22, height: 22)
                    .background(Color.accentColor, in: Circle())
                    .padding(8)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}
