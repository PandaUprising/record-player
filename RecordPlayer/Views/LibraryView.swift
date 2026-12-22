import SwiftUI
import UIKit

struct LibraryView: View {
    @Environment(PlayerViewModel.self) private var player
    @Environment(SleeveFlightCoordinator.self) private var sleeveFlight
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    private let columns = [GridItem(.adaptive(minimum: 150), spacing: 16)]
    @State private var selectionFeedback = 0
    @State private var pinFeedback = 0
    @State private var searchText = ""
    @State private var showsAddPlaylist = false
    @State private var coverBoxes = CoverBoxStore()

    var body: some View {
        @Bindable var player = player
        VStack(spacing: 0) {
            sectionChips
            content
        }
        .background(Color(.systemGroupedBackground))
        .sensoryFeedback(.impact(weight: .medium), trigger: selectionFeedback)
        .sensoryFeedback(.selection, trigger: pinFeedback)
        .navigationTitle("Your Records")
        .searchable(
            text: $searchText,
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: "Search \(player.librarySection.title)"
        )
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { Task { await player.reloadLibrary() } } label: {
                    if player.isRefreshingLibrary {
                        ProgressView()
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .disabled(player.isRefreshingLibrary)
                .accessibilityLabel(player.isRefreshingLibrary ? "Refreshing library" : "Refresh library")
            }
        }
        .sheet(isPresented: $showsAddPlaylist) {
            AddSpotifyPlaylistSheet { link, name in
                player.addSavedSpotifyPlaylist(link: link, name: name)
            }
        }
    }

    private var sectionChips: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(LibrarySection.allCases) { section in
                    let isSelected = player.librarySection == section
                    Button { player.librarySection = section } label: {
                        Text(section.title)
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .foregroundStyle(isSelected ? .white : .primary)
                            .background(isSelected ? Color.pink : Color(.secondarySystemBackground), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            .padding(.horizontal, 20)
        }
        .scrollIndicators(.hidden)
        .padding(.top, 10)
        .padding(.bottom, 4)
    }

    @ViewBuilder private var content: some View {
        if !searchQuery.isEmpty {
            searchResultsLibrary
        } else if (player.isLoading || player.isRefreshingLibrary) && player.visibleLibraryItems.isEmpty {
            loadingLibrary
        } else if player.visibleLibraryItems.isEmpty {
            emptyLibrary
        } else if player.librarySection == .likedSongs {
            likedSongsLibrary
        } else {
            gridLibrary
        }
    }

    private var gridItems: [LibraryItem] {
        player.remainderLibraryItems
    }

    private var gridLibrary: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                statusCard
                quickPicks
                if player.librarySection == .playlists { madeForYouShelf }
                if gridItems.isEmpty {
                    Text(player.madeForYouPlaylists.isEmpty ? "Everything here is pinned in Quick Picks." : "Everything here is in Quick Picks or Made for You.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 40)
                } else {
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 24) {
                        ForEach(Array(gridItems.enumerated()), id: \.element.id) { _, item in
                            LibraryItemCard(
                                item: item,
                                palette: palette(for: item),
                                coverBox: coverBoxes.box(for: item.id),
                                action: { frame in select(item, from: frame) },
                                onTogglePin: { togglePin(item) }
                            )
                            .contextMenu { pinButton(for: item) }
                        }
                    }
                }
                attribution
            }
            .padding(20)
        }
        .refreshable { await player.reloadLibrary() }
    }

    private var loadingLibrary: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                statusCard
                LazyVGrid(columns: columns, alignment: .leading, spacing: 24) {
                    ForEach(0..<4, id: \.self) { _ in
                        VStack(alignment: .leading, spacing: 10) {
                            RoundedRectangle(cornerRadius: 10)
                                .fill(Color(.secondarySystemBackground))
                                .aspectRatio(1, contentMode: .fit)
                            RoundedRectangle(cornerRadius: 4)
                                .fill(Color(.secondarySystemBackground))
                                .frame(height: 17)
                            RoundedRectangle(cornerRadius: 4)
                                .fill(Color(.secondarySystemBackground))
                                .frame(width: 96, height: 12)
                        }
                        .accessibilityHidden(true)
                    }
                }
                ProgressView("Loading your library…")
                    .frame(maxWidth: .infinity)
            }
            .padding(20)
        }
        .accessibilityElement(children: .combine)
    }

    private var likedSongsLibrary: some View {
        ScrollView {
            VStack(spacing: 24) {
                statusCard
                quickPicks
                Button { select(player.likedSongs, from: coverBoxes.box(for: player.likedSongs.id).frame) } label: {
                    CoverFrameReader(box: coverBoxes.box(for: player.likedSongs.id)) {
                        LikedSongsSleeve(item: player.likedSongs)
                    }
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
                        ForEach(player.quickPicks) { item in
                            ZStack(alignment: .topTrailing) {
                                Button { select(item, from: coverBoxes.box(for: item.id).frame) } label: {
                                    VStack(alignment: .leading, spacing: 7) {
                                        CoverFrameReader(box: coverBoxes.box(for: item.id)) {
                                            LibraryArtwork(item: item, palette: palette(for: item))
                                                .frame(width: 96, height: 96)
                                                .clipShape(RoundedRectangle(cornerRadius: 9))
                                        }
                                        Text(item.title).font(.caption.weight(.semibold)).lineLimit(1)
                                        Text("Pinned").font(.caption2).foregroundStyle(.secondary)
                                    }
                                    .frame(width: 96, alignment: .leading)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("\(item.title), pinned, \(itemCountText(for: item))")
                                .accessibilityHint("Loads this collection on the turntable")

                                PinButton(
                                    systemName: "pin.slash.fill",
                                    label: "Unpin \(item.title) from Quick Picks",
                                    action: { togglePin(item) }
                                )
                            }
                            .contextMenu { pinButton(for: item) }
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
        }
    }

    private var madeForYouShelf: some View {
        let items = player.madeForYouShelfItems
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .font(.subheadline)
                    .foregroundStyle(Color(red: 0.12, green: 0.73, blue: 0.33))
                Text("Made for You")
                    .font(.headline)
                Spacer()
                Button { showsAddPlaylist = true } label: {
                    Label("Add link", systemImage: "plus")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .controlSize(.small)
                .accessibilityLabel("Add a Spotify playlist link")
            }
            ScrollView(.horizontal) {
                LazyHStack(spacing: 12) {
                    ForEach(items) { item in
                        madeForYouCell(item)
                    }
                    Button { showsAddPlaylist = true } label: {
                        VStack(spacing: 8) {
                            Image(systemName: "plus.circle.fill").font(.title)
                            Text("Add playlist").font(.caption.weight(.semibold))
                            Text("Paste a link").font(.caption2).foregroundStyle(.secondary)
                        }
                        .frame(width: 112, height: 112)
                        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
                        .overlay {
                            RoundedRectangle(cornerRadius: 10)
                                .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                                .foregroundStyle(.secondary.opacity(0.6))
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Add a Spotify playlist link")
                }
            }
            .scrollIndicators(.hidden)
        }
    }

    @ViewBuilder private func madeForYouCell(_ item: LibraryItem) -> some View {
        let saved = player.isSavedSpotifyPlaylist(item)
        ZStack(alignment: .topTrailing) {
            Button { select(item, from: coverBoxes.box(for: item.id).frame) } label: {
                VStack(alignment: .leading, spacing: 7) {
                    CoverFrameReader(box: coverBoxes.box(for: item.id)) {
                        LibraryArtwork(item: item, palette: palette(for: item))
                            .frame(width: 112, height: 112)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                    Text(item.title).font(.caption.weight(.semibold)).lineLimit(1)
                    Text(saved ? "Saved from Spotify" : "From Spotify").font(.caption2).foregroundStyle(.secondary)
                }
                .frame(width: 112, alignment: .leading)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(item.title), saved from Spotify")
            .accessibilityHint("Loads this playlist on the turntable")

            if saved {
                Button { player.removeSavedSpotifyPlaylist(item) } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.callout)
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .black.opacity(0.55))
                        .padding(5)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove \(item.title) from Made for You")
            } else {
                PinButton(
                    systemName: "pin.fill",
                    label: "Pin \(item.title) to Quick Picks",
                    action: { togglePin(item) }
                )
            }
        }
        .contextMenu {
            if saved {
                Button(role: .destructive) { player.removeSavedSpotifyPlaylist(item) } label: {
                    Label("Remove from Made for You", systemImage: "trash")
                }
            } else {
                pinButton(for: item)
            }
        }
    }

    private var emptyLibrary: some View {
        ScrollView {
            VStack(spacing: 20) {
                statusCard
                if player.librarySection == .playlists { madeForYouShelf }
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
        if player.connectionState == .demo {
            EmptyView()
        } else if !player.hasSpotifyAuthorization || player.authorizationNeedsUpgrade {
            connectionCard(
                title: player.authorizationNeedsUpgrade ? "Reconnect Spotify" : "Connect Spotify",
                systemImage: "link.circle.fill",
                message: player.authorizationNeedsUpgrade ? "Reconnect once to allow read-only access to saved albums and Liked Songs." : "Authorize Spotify on this iPhone to load your personal library."
            )
        } else if case .failed(let message) = player.connectionState {
            connectionCard(title: "Spotify connection problem", systemImage: "exclamationmark.triangle.fill", message: message)
        }
    }

    private func connectionCard(title: String, systemImage: String, message: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: systemImage).font(.headline)
            Text(message)
                .font(.subheadline).foregroundStyle(.secondary)
            Button("Open Settings") { player.selectedTab = .settings }.buttonStyle(.borderedProminent)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background, in: RoundedRectangle(cornerRadius: 18))
    }

    private var attribution: some View {
        VStack(spacing: 4) {
            if player.isRefreshingLibrary {
                Text("Updating library…")
                    .font(.caption).foregroundStyle(.secondary)
            } else if let lastRefresh = player.lastLibraryRefresh {
                TimelineView(.periodic(from: .now, by: 60)) { _ in
                    Text("Library updated \(lastRefresh.formatted(.relative(presentation: .named)))")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Text(player.connectionState == .demo ? "Demo library artwork" : "Library data and artwork provided by Spotify")
                .font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }

    @ViewBuilder private func pinButton(for item: LibraryItem) -> some View {
        Button { togglePin(item) } label: {
            Label(player.isPinned(item) ? "Unpin" : "Pin to Quick Picks", systemImage: player.isPinned(item) ? "pin.slash" : "pin")
        }
    }

    private func togglePin(_ item: LibraryItem) { player.togglePin(item); pinFeedback += 1 }

    private func palette(for item: LibraryItem) -> ArtworkPalette {
        let all = ArtworkPalette.allCases
        let seed = item.id.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
        return all[seed % all.count]
    }
    private func select(_ item: LibraryItem, from frame: CGRect = .zero) {
        selectionFeedback += 1
        if !reduceMotion, verticalSizeClass != .compact, frame.width > 0 {
            sleeveFlight.start(artworkURL: item.artworkURL, palette: palette(for: item), from: frame)
        }
        searchText = ""
        player.select(item)
    }

    private var searchQuery: String { searchText.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var searchResults: [LibraryItem] {
        guard !searchQuery.isEmpty else { return [] }
        return player.visibleLibraryItems.filter { item in
            item.title.localizedStandardContains(searchQuery) ||
            item.subtitle.localizedStandardContains(searchQuery)
        }
    }

    private var searchResultsLibrary: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if searchResults.isEmpty {
                    ContentUnavailableView.search(text: searchQuery)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 30)
                } else {
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 24) {
                        ForEach(searchResults) { item in
                            LibraryItemCard(
                                item: item,
                                palette: palette(for: item),
                                coverBox: coverBoxes.box(for: item.id),
                                action: { frame in select(item, from: frame) },
                                onTogglePin: { togglePin(item) }
                            )
                            .contextMenu { pinButton(for: item) }
                        }
                    }
                }
                attribution
            }
            .padding(20)
        }
        .scrollDismissesKeyboard(.immediately)
    }
}

private func itemCountText(for item: LibraryItem) -> String {
    switch item.kind {
    case .album: return "\(item.itemCount) \(item.itemCount == 1 ? "track" : "tracks")"
    case .playlist: return "\(item.itemCount) \(item.itemCount == 1 ? "item" : "items")"
    case .likedSongs: return "\(item.itemCount) saved \(item.itemCount == 1 ? "track" : "tracks")"
    }
}

private struct PinButton: View {
    let systemName: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().stroke(.white.opacity(0.12), lineWidth: 1))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

private struct LibraryItemCard: View {
    let item: LibraryItem
    let palette: ArtworkPalette
    let coverBox: CoverFrameBox
    let action: (CGRect) -> Void
    let onTogglePin: () -> Void

    private var visibilityLabel: String? {
        if item.isCollaborative { return "Collaborative" }
        if item.isPublic == false { return "Private" }
        return nil
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Button { action(coverBox.frame) } label: {
                VStack(alignment: .leading, spacing: 10) {
                    CoverFrameReader(box: coverBox) {
                        LibraryArtwork(item: item, palette: palette)
                            .aspectRatio(1, contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                            .overlay(alignment: .bottomLeading) {
                                if let visibilityLabel {
                                    Text(visibilityLabel)
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(.ultraThinMaterial, in: Capsule())
                                        .padding(7)
                                        .accessibilityHidden(true)
                                }
                            }
                    }
                    Text(item.title).font(.headline).lineLimit(2).multilineTextAlignment(.leading)
                    Text("\(item.subtitle) · \(itemCountText(for: item))").font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(accessibilityLabel)
            .accessibilityHint("Loads this collection on the turntable")

            PinButton(
                systemName: "pin",
                label: "Pin \(item.title) to Quick Picks",
                action: onTogglePin
            )
        }
    }

    private var accessibilityLabel: String {
        var parts = [item.title, itemCountText(for: item), item.subtitle]
        if let visibilityLabel { parts.append(visibilityLabel) }
        return parts.joined(separator: ", ")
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

final class CoverFrameBox {
    var frame: CGRect = .zero
}

final class CoverBoxStore {
    private var boxes: [String: CoverFrameBox] = [:]

    func box(for id: String) -> CoverFrameBox {
        if let box = boxes[id] { return box }
        let box = CoverFrameBox()
        boxes[id] = box
        return box
    }
}

private struct CoverFrameReader<Content: View>: View {
    let box: CoverFrameBox
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .background {
                GeometryReader { proxy in
                    let frame = proxy.frame(in: .global)
                    Color.clear
                        .onAppear { box.frame = frame }
                        .onChange(of: frame) { _, newFrame in box.frame = newFrame }
                }
            }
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
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: item.kind == .likedSongs ? "heart.fill" : "record.circle")
                        .font(.system(size: 54, weight: item.kind == .likedSongs ? .regular : .thin))
                        .foregroundStyle(.white.opacity(item.artworkURL != nil ? 0.55 : 0.9))
                    if item.artworkURL != nil {
                        ProgressView()
                            .tint(.white)
                            .scaleEffect(0.7)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                            .padding(8)
                    }
                }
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

private struct AddSpotifyPlaylistSheet: View {
    let onAdd: (String, String) -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var link = ""
    @State private var name = ""
    @State private var showsError = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Playlist link", text: $link, prompt: Text("https://open.spotify.com/playlist/…"))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    TextField("Name (optional)", text: $name, prompt: Text("e.g. On Repeat"))
                } footer: {
                    if showsError {
                        Text("That is not a Spotify playlist link. In Spotify, open the playlist, tap Share, then Copy Link and paste it here.")
                            .foregroundStyle(.red)
                    } else {
                        Text("In Spotify, open the playlist, tap Share, then Copy Link. This works for On Repeat, Discover Weekly, and other Spotify playlists.")
                    }
                }
            }
            .navigationTitle("Add Spotify Playlist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        if onAdd(link, name) { dismiss() } else { showsError = true }
                    }
                    .disabled(link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}
