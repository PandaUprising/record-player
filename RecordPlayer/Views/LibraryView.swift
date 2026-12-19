import SwiftUI
import UIKit

struct LibraryView: View {
    @Environment(PlayerViewModel.self) private var player
    private let columns = [GridItem(.flexible(), spacing: 16), GridItem(.flexible(), spacing: 16)]
    @State private var selectionFeedback = 0
    @State private var pinFeedback = 0

    var body: some View {
        @Bindable var player = player
        VStack(spacing: 0) {
            Picker("Library section", selection: $player.librarySection) {
                ForEach(LibrarySection.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 20)
            .padding(.top, 10)

            content
        }
        .background(Color(.systemGroupedBackground))
        .sensoryFeedback(.impact(weight: .medium), trigger: selectionFeedback)
        .sensoryFeedback(.selection, trigger: pinFeedback)
        .navigationTitle("Your Records")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { Task { await player.reloadLibrary() } } label: { Image(systemName: "arrow.clockwise") }
                    .accessibilityLabel("Refresh library")
            }
        }
    }

    @ViewBuilder private var content: some View {
        if player.visibleLibraryItems.isEmpty {
            emptyLibrary
        } else if player.librarySection == .likedSongs {
            likedSongsLibrary
        } else {
            gridLibrary
        }
    }

    private var gridLibrary: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                statusCard
                quickPicks
                LazyVGrid(columns: columns, alignment: .leading, spacing: 24) {
                    ForEach(Array(player.visibleLibraryItems.enumerated()), id: \.element.id) { index, item in
                        LibraryItemCard(item: item, palette: palette(at: index), isPinned: player.isPinned(item)) {
                            select(item)
                        }
                        .contextMenu { pinButton(for: item) }
                    }
                }
                attribution
            }
            .padding(20)
        }
        .refreshable { await player.reloadLibrary() }
    }

    private var likedSongsLibrary: some View {
        ScrollView {
            VStack(spacing: 24) {
                statusCard
                quickPicks
                Button { select(player.likedSongs) } label: {
                    LikedSongsSleeve(item: player.likedSongs)
                }
                .buttonStyle(.plain)
                attribution
            }
            .padding(20)
        }
        .refreshable { await player.reloadLibrary() }
    }

    @ViewBuilder private var quickPicks: some View {
        if !player.quickPicks.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Quick Picks").font(.headline)
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 12) {
                        ForEach(Array(player.quickPicks.enumerated()), id: \.element.id) { index, item in
                            Button { select(item) } label: {
                                VStack(alignment: .leading, spacing: 7) {
                                    LibraryArtwork(item: item, palette: palette(at: index))
                                        .frame(width: 96, height: 96)
                                        .clipShape(RoundedRectangle(cornerRadius: 9))
                                    Text(item.title).font(.caption.weight(.semibold)).lineLimit(1)
                                    Label("Pinned", systemImage: "pin.fill").font(.caption2).foregroundStyle(.secondary)
                                }
                                .frame(width: 96, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                            .contextMenu { pinButton(for: item) }
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
        }
    }

    private var emptyLibrary: some View {
        ScrollView {
            VStack(spacing: 20) {
                statusCard
                ContentUnavailableView(
                    "No \(player.librarySection.title)",
                    systemImage: player.librarySection == .albums ? "square.stack" : "music.note.list",
                    description: Text(player.isConfigured ? "Refresh Spotify to check this part of your library." : "Add your Spotify Client ID in Settings first.")
                )
                .frame(minHeight: 360)
            }
            .padding(20)
        }
        .refreshable { await player.reloadLibrary() }
    }

    @ViewBuilder private var statusCard: some View {
        if player.connectionState != .connected && player.connectionState != .demo {
            VStack(alignment: .leading, spacing: 12) {
                Label(player.authorizationNeedsUpgrade ? "Reconnect Spotify" : "Connect Spotify", systemImage: "link.circle.fill").font(.headline)
                Text(player.authorizationNeedsUpgrade ? "Reconnect once to allow read-only access to saved albums and Liked Songs." : "Authorize Spotify on this iPhone to load your personal library.")
                    .font(.subheadline).foregroundStyle(.secondary)
                Button("Open Settings") { player.selectedTab = .settings }.buttonStyle(.borderedProminent)
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.background, in: RoundedRectangle(cornerRadius: 18))
        }
    }

    private var attribution: some View {
        Text(player.connectionState == .demo ? "Demo library artwork" : "Library data and artwork provided by Spotify")
            .font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.vertical, 8)
    }

    @ViewBuilder private func pinButton(for item: LibraryItem) -> some View {
        Button { player.togglePin(item); pinFeedback += 1 } label: {
            Label(player.isPinned(item) ? "Unpin" : "Pin to Quick Picks", systemImage: player.isPinned(item) ? "pin.slash" : "pin")
        }
    }

    private func palette(at index: Int) -> ArtworkPalette { ArtworkPalette.allCases[index % ArtworkPalette.allCases.count] }
    private func select(_ item: LibraryItem) { selectionFeedback += 1; player.select(item) }
}

private struct LibraryItemCard: View {
    let item: LibraryItem
    let palette: ArtworkPalette
    let isPinned: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                LibraryArtwork(item: item, palette: palette)
                    .aspectRatio(1, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(alignment: .topTrailing) {
                        if isPinned { Image(systemName: "pin.fill").padding(9).background(.ultraThinMaterial, in: Circle()).padding(7) }
                    }
                Text(item.title).font(.headline).lineLimit(2).multilineTextAlignment(.leading)
                Text("\(item.subtitle) · \(item.itemCount) tracks").font(.caption).foregroundStyle(.secondary).lineLimit(2)
                if item.isCollaborative || item.isPublic == false {
                    Text(item.isCollaborative ? "Collaborative" : "Private").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(item.title), \(item.itemCount) tracks, \(item.subtitle)")
        .accessibilityHint("Loads this collection on the turntable")
    }
}

private struct LikedSongsSleeve: View {
    let item: LibraryItem
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 28)
                .fill(LinearGradient(colors: [.indigo, .purple, .pink.opacity(0.85)], startPoint: .topLeading, endPoint: .bottomTrailing))
            Circle().fill(.black.opacity(0.82)).padding(42)
            ForEach(1..<7) { index in Circle().stroke(.white.opacity(0.07), lineWidth: 1).padding(CGFloat(index) * 12 + 42) }
            Circle().fill(LinearGradient(colors: [.pink, .purple], startPoint: .top, endPoint: .bottom)).frame(width: 112, height: 112)
            Image(systemName: "heart.fill").font(.system(size: 44)).foregroundStyle(.white)
            VStack(alignment: .leading) {
                Spacer()
                Text(item.title).font(.title.bold())
                Text("\(item.itemCount) saved tracks").font(.subheadline).foregroundStyle(.white.opacity(0.78))
            }
            .padding(22)
        }
        .foregroundStyle(.white)
        .aspectRatio(1, contentMode: .fit)
        .frame(maxWidth: 390)
        .shadow(color: .purple.opacity(0.35), radius: 25, y: 12)
        .accessibilityLabel("Liked Songs, \(item.itemCount) saved tracks")
        .accessibilityHint("Loads Liked Songs on the turntable")
    }
}

private struct LibraryArtwork: View {
    @Environment(ArtworkImageStore.self) private var artworkStore
    @Environment(\.displayScale) private var displayScale
    let item: LibraryItem
    let palette: ArtworkPalette
    @State private var image: UIImage?

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                LinearGradient(colors: palette.colors, startPoint: .topLeading, endPoint: .bottomTrailing)
                if let image { Image(uiImage: image).resizable().scaledToFill() }
                else if item.artworkURL != nil { ProgressView().tint(.white) }
                else if item.kind == .likedSongs { Image(systemName: "heart.fill").font(.system(size: 54)).foregroundStyle(.white) }
                else { Image(systemName: "record.circle").font(.system(size: 54, weight: .thin)).foregroundStyle(.white.opacity(0.9)) }
            }
            .clipped()
            .task(id: "\(item.artworkURL?.absoluteString ?? "fallback")#\(Int(max(proxy.size.width, proxy.size.height)))") {
                guard let url = item.artworkURL else { image = nil; return }
                image = await artworkStore.image(for: url, targetSize: proxy.size, scale: displayScale)
            }
        }
        .background(Color(.secondarySystemBackground))
    }
}
