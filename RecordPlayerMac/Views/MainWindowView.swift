import AppKit
import SwiftUI

struct MainWindowView: View {
    @Environment(MacAppModel.self) private var model
    @Environment(ArtworkImageStore.self) private var artworkStore
    @Environment(PowerStateMonitor.self) private var powerState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var sliderProgress = 0.0
    @State private var isEditingSlider = false
    @State private var showsAppearance = false
    @State private var showsQueue = false
    @State private var showsAddPlaylist = false
    @State private var searchText = ""
    @State private var rotationController = VinylRotationController()
    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    private var accent: Color { model.vinylColourChoice.resolvedColor(for: model.currentTrack) }

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            sidebar
                .navigationSplitViewColumnWidth(min: 280, ideal: 300, max: 360)
        } detail: {
            playerDetail
        }
        .navigationSplitViewStyle(.balanced)
        .frame(minWidth: 980, minHeight: 680)
        .preferredColorScheme(.dark)
        .tint(.pink)
        .onChange(of: model.progress) { _, newValue in
            if !isEditingSlider { sliderProgress = newValue }
        }
        .onChange(of: model.isArmOnRecord, initial: true) { _, onRecord in
            rotationController.setPlaying(onRecord)
        }
        .sheet(isPresented: $showsAddPlaylist) {
            AddPlaylistSheet { link, name in
                model.addSavedSpotifyPlaylist(link: link, name: name)
            }
            .environment(model)
        }
        .popover(isPresented: $showsAppearance, arrowEdge: .bottom) {
            VinylAppearancePopover()
                .environment(model)
                .environment(artworkStore)
                .environment(powerState)
        }
        .popover(isPresented: $showsQueue, arrowEdge: .bottom) {
            QueuePopover()
                .environment(model)
                .environment(artworkStore)
        }
        .alert("Record Player", isPresented: Binding(
            get: { model.errorMessage != nil },
            set: { if !$0 { model.clearError() } }
        )) {
            Button("OK", role: .cancel) { model.clearError() }
        } message: {
            Text(model.errorMessage ?? "Something went wrong.")
        }
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        VStack(spacing: 0) {
            searchField
                .padding(.horizontal, 14)
                .padding(.top, 12)
                .padding(.bottom, 8)
            if model.isDemo && searchQuery.isEmpty {
                demoCard
                    .padding(.horizontal, 14)
                    .padding(.bottom, 8)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if !searchQuery.isEmpty {
                        searchResultsSection
                    } else {
                        if !model.quickPicks.isEmpty { quickPicksSection }
                        libraryPicker
                            .padding(.horizontal, 14)
                        if model.librarySection == .playlists { madeForYouSection }
                        libraryListSection
                    }
                }
                .padding(.top, 4)
                .padding(.bottom, 18)
            }
            .scrollIndicators(.hidden)
            sidebarFooter
        }
        .background(Color(red: 0.065, green: 0.065, blue: 0.09))
    }

    private var searchField: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.45))
            TextField("Search library", text: $searchText)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(.white)
            if !searchText.isEmpty {
                Button { searchText = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.white.opacity(0.4))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private var demoCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Demo Mode", systemImage: "sparkles")
                .font(.caption.weight(.bold))
                .foregroundStyle(.white)
            Text("Connect Spotify in Settings to load your library and control playback.")
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.6))
                .fixedSize(horizontal: false, vertical: true)
            SettingsLink {
                Label("Connect Spotify", systemImage: "gearshape.fill")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .tint(.pink)
            .padding(.top, 2)
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(.white.opacity(0.08), lineWidth: 1))
    }

    private var quickPicksSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader("Quick Picks")
                .padding(.horizontal, 14)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 10) {
                    ForEach(model.quickPicks) { item in
                        Button { select(item) } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                SidebarArtwork(item: item, palette: palette(for: item), size: 72)
                                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                                Text(item.title)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                Text("Pinned")
                                    .font(.caption2)
                                    .foregroundStyle(.white.opacity(0.45))
                            }
                            .frame(width: 72, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button { model.togglePin(item) } label: {
                                Label("Unpin from Quick Picks", systemImage: "pin.slash")
                            }
                        }
                        .accessibilityLabel("\(item.title), pinned")
                    }
                }
                .padding(.horizontal, 14)
            }
        }
    }

    private var libraryPicker: some View {
        @Bindable var model = model
        return Picker("Library section", selection: $model.librarySection) {
            ForEach(LibrarySection.allCases) { section in
                Text(section.title).tag(section)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
    }

    private var madeForYouSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .font(.caption)
                    .foregroundStyle(Color(red: 0.25, green: 0.82, blue: 0.45))
                Text("Made for You")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.9))
                Spacer()
                Button { showsAddPlaylist = true } label: {
                    Label("Add link", systemImage: "plus")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.pink)
                .accessibilityLabel("Add a Spotify playlist link")
            }
            .padding(.horizontal, 14)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 10) {
                    ForEach(model.madeForYouShelfItems) { item in
                        madeForYouCell(item)
                    }
                    Button { showsAddPlaylist = true } label: {
                        VStack(spacing: 5) {
                            Image(systemName: "plus.circle.fill").font(.title2)
                            Text("Add playlist").font(.caption2.weight(.semibold))
                            Text("Paste a link").font(.caption2).foregroundStyle(.white.opacity(0.45))
                        }
                        .foregroundStyle(.white.opacity(0.85))
                        .frame(width: 92, height: 92)
                        .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                                .foregroundStyle(.white.opacity(0.25))
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Add a Spotify playlist link")
                }
                .padding(.horizontal, 14)
            }
        }
    }

    private func madeForYouCell(_ item: LibraryItem) -> some View {
        let saved = model.isSavedSpotifyPlaylist(item)
        return Button { select(item) } label: {
            VStack(alignment: .leading, spacing: 5) {
                SidebarArtwork(item: item, palette: palette(for: item), size: 92)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                Text(item.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(saved ? "Saved from Spotify" : "From Spotify")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.45))
            }
            .frame(width: 92, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            if saved {
                Button(role: .destructive) { model.removeSavedSpotifyPlaylist(item) } label: {
                    Label("Remove from Made for You", systemImage: "trash")
                }
            } else {
                Button { model.togglePin(item) } label: {
                    Label(model.isPinned(item) ? "Unpin from Quick Picks" : "Pin to Quick Picks", systemImage: model.isPinned(item) ? "pin.slash" : "pin")
                }
            }
        }
        .accessibilityLabel("\(item.title), \(saved ? "saved from Spotify" : "from Spotify")")
    }

    private var libraryListSection: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                sectionHeader(model.librarySection.title)
                Spacer()
                if model.isRefreshingLibrary {
                    ProgressView().controlSize(.mini)
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 4)

            if model.librarySection == .likedSongs {
                LibraryRow(item: model.likedSongs, isSelected: model.selectedLibraryItem == model.likedSongs, palette: palette(for: model.likedSongs)) {
                    select(model.likedSongs)
                }
                .padding(.horizontal, 8)
            } else {
                let items = model.remainderLibraryItems
                if items.isEmpty {
                    Text(emptyListMessage)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.45))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                } else {
                    ForEach(items) { item in
                        LibraryRow(item: item, isSelected: model.selectedLibraryItem?.id == item.id, palette: palette(for: item)) {
                            select(item)
                        }
                        .padding(.horizontal, 8)
                        .contextMenu {
                            Button { model.togglePin(item) } label: {
                                Label(model.isPinned(item) ? "Unpin from Quick Picks" : "Pin to Quick Picks", systemImage: model.isPinned(item) ? "pin.slash" : "pin")
                            }
                        }
                    }
                }
            }
        }
    }

    private var emptyListMessage: String {
        if model.visibleLibraryItems.isEmpty {
            return model.isDemo ? "Nothing in this section." : "Nothing here yet. Refresh Spotify to check again."
        }
        return model.librarySection == .playlists
            ? "Everything here is in Quick Picks or Made for You."
            : "Everything here is pinned in Quick Picks."
    }

    private var searchResults: [LibraryItem] {
        guard !searchQuery.isEmpty else { return [] }
        var seen = Set<String>()
        var results: [LibraryItem] = []
        for item in model.allLibraryItems + model.savedSpotifyPlaylists.map(\.libraryItem) where !seen.contains(item.id) {
            if item.title.localizedStandardContains(searchQuery) || item.subtitle.localizedStandardContains(searchQuery) {
                seen.insert(item.id)
                results.append(item)
            }
        }
        return results
    }

    private var searchResultsSection: some View {
        VStack(alignment: .leading, spacing: 2) {
            sectionHeader("Search Results")
                .padding(.horizontal, 14)
                .padding(.bottom, 4)
            if searchResults.isEmpty {
                Text("No \(model.librarySection.title) match “\(searchQuery)”.")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.45))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
            } else {
                ForEach(searchResults) { item in
                    LibraryRow(item: item, isSelected: model.selectedLibraryItem?.id == item.id, palette: palette(for: item)) {
                        searchText = ""
                        select(item)
                    }
                    .padding(.horizontal, 8)
                }
            }
        }
    }

    private var sidebarFooter: some View {
        VStack(alignment: .leading, spacing: 6) {
            Divider().overlay(.white.opacity(0.08))
            HStack(spacing: 8) {
                Button {
                    Task { await model.reloadLibrary() }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(model.isDemo ? .white.opacity(0.4) : .white.opacity(0.8))
                .disabled(model.isRefreshingLibrary || model.isDemo)
                Spacer()
                SettingsLink {
                    Label("Settings", systemImage: "gearshape")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white.opacity(0.8))
            }
            .padding(.horizontal, 14)
            .padding(.top, 8)
            if let lastRefresh = model.lastLibraryRefresh, !model.isDemo {
                Text("Library updated \(lastRefresh.formatted(.relative(presentation: .named)))")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.4))
                    .padding(.horizontal, 14)
            } else if model.isDemo {
                Text("Demo library · Connect Spotify in Settings")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.4))
                    .padding(.horizontal, 14)
            }
            Color.clear.frame(height: 8)
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.caption2.weight(.bold))
            .tracking(1.2)
            .foregroundStyle(.white.opacity(0.45))
    }

    private var searchQuery: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func palette(for item: LibraryItem) -> ArtworkPalette {
        let all = ArtworkPalette.allCases
        let seed = item.id.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
        return all[seed % all.count]
    }

    private func select(_ item: LibraryItem) {
        model.select(item)
    }

    // MARK: - Detail

    private var playerDetail: some View {
        GeometryReader { proxy in
            ZStack {
                AnimatedArtworkBackground(
                    colours: model.vinylColourChoice.resolvedPalette(for: model.currentTrack),
                    reduceMotion: reduceMotion,
                    isAnimating: scenePhase == .active && model.isPlaying && !powerState.isLowPowerModeEnabled
                )
                .id(model.currentTrack.id)
                .transition(.opacity)
                .animation(.easeInOut(duration: 1.2), value: model.currentTrack.id)

                if model.isLoading {
                    ProgressView("Loading your library…")
                        .tint(.white)
                } else {
                    HStack(spacing: 0) {
                        turntableColumn
                            .frame(maxWidth: .infinity)
                        if model.showsLyrics {
                            LyricsPanelView(style: .window)
                                .frame(width: min(400, max(310, proxy.size.width * 0.33)))
                                .padding(.trailing, 22)
                                .padding(.vertical, 22)
                                .transition(.move(edge: .trailing).combined(with: .opacity))
                        }
                    }
                }

                if let next = model.nextUpPreview {
                    nextUpBar(next)
                        .padding(.horizontal, 20)
                        .padding(.bottom, 14)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .allowsHitTesting(false)
                }
            }
            .animation(.easeInOut(duration: reduceMotion ? 0 : 0.22), value: model.showsLyrics)
            .animation(.easeInOut(duration: reduceMotion ? 0 : 0.25), value: model.nextUpPreview)
        }
        .background(Color(red: 0.035, green: 0.035, blue: 0.055))
    }

    private var turntableColumn: some View {
        ScrollView {
            VStack(spacing: 0) {
                header
                    .padding(.bottom, 14)
                TurntableView(
                    track: model.currentTrack,
                    fallbackArtworkURL: model.selectedLibraryItem?.artworkURL,
                    labelOverrideURL: model.labelOverrideURL,
                    vinylStyle: model.vinylStyle,
                    vinylColourChoice: model.vinylColourChoice,
                    plinthFinish: model.plinthFinish,
                    isPlaying: model.isPlaying,
                    isArmOnRecord: model.isArmOnRecord,
                    rotationController: rotationController,
                    isVisible: scenePhase == .active,
                    tonearmGroovePosition: model.isArmOnRecord ? model.tonearmProgress : 0,
                    onTonearmLanding: { destination in
                        model.setTonearm(onRecord: destination == .record)
                    }
                )
                .frame(maxWidth: 450)
                .frame(maxWidth: .infinity)
                trackDetails
                    .padding(.top, 14)
                progressControl
                    .padding(.top, 16)
                playbackControls
                    .padding(.top, 14)
                playbackOptions
                    .padding(.top, 12)
                statusPill
                    .padding(.top, 18)
            }
            .padding(.horizontal, 24)
            .padding(.top, 16)
            // Leave room for the floating "Next up" bar so it never covers the status pill.
            .padding(.bottom, model.nextUpPreview == nil ? 40 : 82)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
    }

    private var header: some View {
        let modeSymbol = model.isDemo ? "sparkles" : "music.note"
        return HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text("VINYL")
                    .font(.system(.title3, design: .rounded, weight: .black))
                    .tracking(4)
                    .lineLimit(1)
                Text("NOW PLAYING")
                    .font(.caption2.weight(.semibold))
                    .tracking(2)
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1)
            }
            .fixedSize(horizontal: true, vertical: false)
            Spacer(minLength: 6)
            HStack(spacing: 6) {
                // On narrow columns the mode chip shrinks to just its icon so text never wraps.
                ViewThatFits(in: .horizontal) {
                    Label(model.modeLabel, systemImage: modeSymbol)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(.white.opacity(0.08), in: Capsule())
                        .foregroundStyle(.white.opacity(0.75))
                    Image(systemName: modeSymbol)
                        .font(.caption.weight(.semibold))
                        .frame(width: 30, height: 30)
                        .background(.white.opacity(0.08), in: Circle())
                        .foregroundStyle(.white.opacity(0.75))
                        .help(model.modeLabel)
                        .accessibilityLabel(model.modeLabel)
                }
                Button {
                    Task { await model.reloadLibrary() }
                } label: {
                    if model.isRefreshingLibrary {
                        ProgressView().controlSize(.mini).frame(width: 14, height: 14)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 12, weight: .semibold))
                            .frame(width: 14, height: 14)
                    }
                }
                .buttonStyle(.plain)
                .padding(8)
                .background(.white.opacity(0.08), in: Circle())
                .foregroundStyle(.white.opacity(0.8))
                .disabled(model.isRefreshingLibrary || model.isDemo)
                .help(model.isDemo ? "Connect Spotify in Settings to refresh your library" : "Refresh library")
                .accessibilityLabel("Refresh library")
                appearanceButton
            }
        }
        .frame(maxWidth: 760)
    }

    private var trackDetails: some View {
        VStack(spacing: 6) {
            Text(model.displayedTitle)
                .font(.system(.title, design: .rounded, weight: .bold))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
                .contentTransition(.numericText())
            Text(model.displayedSubtitle)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.white.opacity(0.6))
                .multilineTextAlignment(.center)
                .lineLimit(2)
        }
        .frame(maxWidth: 520)
        .accessibilityElement(children: .combine)
        .animation(.easeInOut(duration: 0.35), value: model.currentTrack.id)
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
            .foregroundStyle(.white.opacity(0.55))
        }
        .frame(maxWidth: 430)
    }

    private var playbackControls: some View {
        HStack(spacing: 36) {
            controlButton(symbol: "backward.fill", label: "Previous track", action: model.previous)
            Button(action: model.togglePlayback) {
                Image(systemName: model.isArmOnRecord ? "pause.fill" : "play.fill")
                    .font(.system(size: 25, weight: .bold))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 68, height: 68)
                    .background(accent, in: Circle())
                    .foregroundStyle(.white)
                    .shadow(color: accent.opacity(0.45), radius: 18, y: 7)
            }
            .buttonStyle(PressableButtonStyle())
            .accessibilityLabel(model.isArmOnRecord ? "Pause" : "Play")
            controlButton(symbol: "forward.fill", label: "Next track", action: model.next)
        }
    }

    private var playbackOptions: some View {
        HStack(spacing: 10) {
            optionButton(title: model.shuffleEnabled ? "Shuffle On" : "Shuffle Off", symbol: "shuffle", active: model.shuffleEnabled) {
                model.shuffleEnabled.toggle()
            }
            optionButton(title: model.repeatMode.title, symbol: model.repeatMode.symbol, active: model.repeatMode != .off) {
                model.cycleRepeatMode()
            }
            optionButton(title: "Up Next", symbol: "text.line.first.and.arrowtriangle.forward", active: false) {
                showsQueue = true
                Task { await model.loadQueue() }
            }
            optionButton(title: model.showsLyrics ? "Hide Lyrics" : "Show Lyrics", symbol: model.showsLyrics ? "text.bubble.fill" : "text.bubble", active: model.showsLyrics) {
                withAnimation(.easeInOut(duration: 0.2)) { model.showsLyrics.toggle() }
            }
        }
    }

    private var statusPill: some View {
        HStack(spacing: 9) {
            Image(systemName: model.isDemo ? "sparkles" : "desktopcomputer")
                .foregroundStyle(accent)
            Text(statusText)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.6))
                .lineLimit(1)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.white.opacity(0.055), in: Capsule())
        .frame(maxWidth: 540)
        .accessibilityElement(children: .combine)
    }

    private var statusText: String {
        if model.phase == .pendingCrackle { return "Vinyl crackle…" }
        if let item = model.selectedLibraryItem { return "Loaded: \(item.title) · Shuffle \(model.shuffleEnabled ? "on" : "off")" }
        if model.isDemo {
            if model.phase == .playing || model.phase == .paused {
                return "Playing from Up Next · Shuffle \(model.shuffleEnabled ? "on" : "off")"
            }
            return "Choose a demo collection from the Library"
        }
        if model.hasMedia {
            let source = model.currentContextName.map { "Playing from \($0)" } ?? "Playing from Spotify"
            return "\(source) · Shuffle \(model.shuffleEnabled ? "on" : "off")"
        }
        return "Choose a Spotify collection from the Library"
    }

    private func controlButton(symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 20, weight: .semibold))
                .frame(width: 48, height: 48)
                .background(.white.opacity(0.08), in: Circle())
                .foregroundStyle(.white)
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityLabel(label)
    }

    private func optionButton(title: String, symbol: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .frame(width: 44, height: 36)
                .foregroundStyle(active ? accent : .white.opacity(0.7))
                .background(.white.opacity(active ? 0.14 : 0.065), in: Capsule())
                .overlay(Capsule().stroke(active ? accent.opacity(0.55) : .white.opacity(0.08), lineWidth: 1))
        }
        .buttonStyle(PressableButtonStyle())
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private var appearanceButton: some View {
        Button { showsAppearance = true } label: {
            Image(systemName: "paintpalette.fill")
                .font(.system(size: 14, weight: .semibold))
                .frame(width: 36, height: 36)
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().stroke(.white.opacity(0.15), lineWidth: 1))
                .foregroundStyle(.white)
        }
        .buttonStyle(.plain)
        .help("Customize vinyl")
        .accessibilityLabel("Customize vinyl")
    }

    private func nextUpBar(_ next: QueueTrack) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "text.line.first.and.arrowtriangle.forward")
                .font(.caption.weight(.semibold))
                .foregroundStyle(accent)
            Text("Next up")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.white.opacity(0.55))
            Text("\(next.title) · \(next.artist)")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .frame(maxWidth: 520)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().stroke(.white.opacity(0.12), lineWidth: 1))
        .shadow(color: .black.opacity(0.3), radius: 12, y: 6)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Next up: \(next.title) by \(next.artist)")
    }
}

// MARK: - Sidebar subviews

private struct SidebarArtwork: View {
    @Environment(ArtworkImageStore.self) private var artworkStore
    @Environment(\.displayScale) private var displayScale
    let item: LibraryItem
    let palette: ArtworkPalette
    let size: CGFloat
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            LinearGradient(colors: palette.colors, startPoint: .topLeading, endPoint: .bottomTrailing)
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: item.kind == .likedSongs ? "heart.fill" : "record.circle")
                    .font(.system(size: size * 0.42, weight: item.kind == .likedSongs ? .regular : .thin))
                    .foregroundStyle(.white.opacity(item.artworkURL != nil ? 0.55 : 0.9))
            }
        }
        .frame(width: size, height: size)
        .clipped()
        .task(id: "\(item.artworkURL?.absoluteString ?? "fallback")#\(Int(size))") {
            guard let url = item.artworkURL else { image = nil; return }
            image = await artworkStore.image(for: url, targetSize: CGSize(width: size, height: size), scale: displayScale)
        }
        .accessibilityHidden(true)
    }
}

private struct LibraryRow: View {
    let item: LibraryItem
    let isSelected: Bool
    let palette: ArtworkPalette
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                SidebarArtwork(item: item, palette: palette, size: 40)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.5))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if item.isCollaborative {
                    Image(systemName: "person.2.fill")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.4))
                        .help("Collaborative playlist")
                } else if item.isPublic == false {
                    Image(systemName: "lock.fill")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.4))
                        .help("Private")
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(isSelected ? Color.white.opacity(0.11) : Color.clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(item.title), \(subtitle)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var subtitle: String {
        let count: String
        switch item.kind {
        case .album: count = "\(item.itemCount) \(item.itemCount == 1 ? "track" : "tracks")"
        case .playlist: count = "\(item.itemCount) \(item.itemCount == 1 ? "item" : "items")"
        case .likedSongs: count = "\(item.itemCount) saved \(item.itemCount == 1 ? "track" : "tracks")"
        }
        return item.subtitle.isEmpty ? count : "\(item.subtitle) · \(count)"
    }
}

// MARK: - Appearance popover

private struct VinylAppearancePopover: View {
    @Environment(MacAppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var previewRotation = VinylRotationController()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Vinyl Appearance")
                    .font(.headline)
                Spacer()
                Button("Reset") { reset() }
                    .buttonStyle(.plain)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(isDefault ? .white.opacity(0.3) : .pink)
                    .disabled(isDefault)
            }

            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(LinearGradient(colors: model.plinthFinish.colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(model.plinthFinish.trimColour, lineWidth: 1))
                    VinylRecordView(
                        track: model.currentTrack,
                        fallbackArtworkURL: model.selectedLibraryItem?.artworkURL,
                        style: model.vinylStyle,
                        colourChoice: model.vinylColourChoice,
                        rotationController: previewRotation,
                        isVisible: true,
                        reduceMotion: reduceMotion
                    )
                    .frame(width: 112, height: 112)
                    .shadow(color: .black.opacity(0.35), radius: 8, y: 4)
                }
                .frame(width: 148, height: 148)
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 4) {
                    Text("\(model.plinthFinish.title) · \(model.vinylStyle.title)")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                    Text(model.vinylColourChoice == .automatic ? "Colour follows the album art" : "\(model.vinylColourChoice.title) vinyl")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.55))
                }
                Spacer(minLength: 0)
            }

            sectionTitle("Style")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 70), spacing: 8)], spacing: 8) {
                ForEach(VinylStyle.allCases) { style in
                    Button { model.vinylStyle = style } label: {
                        VStack(spacing: 5) {
                            VinylRecordView(
                                track: model.currentTrack,
                                fallbackArtworkURL: model.selectedLibraryItem?.artworkURL,
                                style: style,
                                colourChoice: model.vinylColourChoice,
                                rotationController: previewRotation,
                                isVisible: false,
                                reduceMotion: true
                            )
                            .frame(width: 44, height: 44)
                            Text(style.title)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .padding(.horizontal, 4)
                        .background(.white.opacity(model.vinylStyle == style ? 0.16 : 0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(model.vinylStyle == style ? Color.pink : Color.clear, lineWidth: 1.5))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(style.title) vinyl")
                    .accessibilityAddTraits(model.vinylStyle == style ? .isSelected : [])
                }
            }

            sectionTitle("Colour")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 54), spacing: 8)], spacing: 8) {
                ForEach(VinylColourChoice.allCases) { choice in
                    Button { model.vinylColourChoice = choice } label: {
                        VStack(spacing: 4) {
                            ZStack {
                                VinylSurface(
                                    style: model.vinylStyle,
                                    colours: choice.resolvedSurfacePalette(for: model.currentTrack, style: model.vinylStyle),
                                    seed: StableVinylSeed.value(for: model.currentTrack.artworkIdentifier ?? model.currentTrack.id)
                                )
                                Circle().fill(.black.opacity(0.85)).frame(width: 7, height: 7)
                                Circle().fill(.white.opacity(0.85)).frame(width: 2, height: 2)
                            }
                            .frame(width: 36, height: 36)
                            .clipShape(Circle())
                            Text(choice.title)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .padding(.horizontal, 3)
                        .background(.white.opacity(model.vinylColourChoice == choice ? 0.16 : 0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(model.vinylColourChoice == choice ? Color.pink : Color.clear, lineWidth: 1.5))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(choice.title) vinyl colour")
                    .accessibilityAddTraits(model.vinylColourChoice == choice ? .isSelected : [])
                }
            }

            sectionTitle("Turntable finish")
            HStack(spacing: 8) {
                ForEach(PlinthFinish.allCases) { finish in
                    Button { model.plinthFinish = finish } label: {
                        VStack(spacing: 5) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(LinearGradient(colors: finish.colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                                Circle()
                                    .fill(.black.opacity(0.84))
                                    .padding(6)
                                Circle()
                                    .fill(model.vinylColourChoice.resolvedColor(for: model.currentTrack))
                                    .frame(width: 12, height: 12)
                            }
                            .frame(width: 42, height: 42)
                            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(finish.trimColour, lineWidth: 1))
                            Text(finish.title)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(.white.opacity(model.plinthFinish == finish ? 0.16 : 0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(model.plinthFinish == finish ? Color.pink : Color.clear, lineWidth: 1.5))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(finish.title) turntable finish")
                    .accessibilityAddTraits(model.plinthFinish == finish ? .isSelected : [])
                }
            }
        }
        .padding(18)
        .frame(width: 360)
        .background(Color(red: 0.10, green: 0.10, blue: 0.13))
        .preferredColorScheme(.dark)
        .onAppear { previewRotation.setPlaying(true) }
        .onDisappear { previewRotation.setPlaying(false) }
    }

    private var isDefault: Bool {
        model.vinylStyle == MacAppModel.defaultVinylStyle
            && model.vinylColourChoice == MacAppModel.defaultVinylColour
            && model.plinthFinish == MacAppModel.defaultPlinthFinish
    }

    private func reset() {
        model.vinylStyle = MacAppModel.defaultVinylStyle
        model.vinylColourChoice = MacAppModel.defaultVinylColour
        model.plinthFinish = MacAppModel.defaultPlinthFinish
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.caption2.weight(.bold))
            .tracking(1.2)
            .foregroundStyle(.white.opacity(0.5))
    }
}

// MARK: - Queue popup

/// The Up Next queue list. The main window shows it in a popover; the lock screen
/// shows it in a card above its own content.
struct QueuePopover: View {
    var onSelect: (() -> Void)? = nil
    var onClose: (() -> Void)? = nil
    @Environment(MacAppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Up Next")
                    .font(.headline)
                Spacer()
                Button {
                    Task { await model.loadQueue() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 12, weight: .semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white.opacity(0.7))
                .help("Reload queue")
                .accessibilityLabel("Reload queue")
                if let onClose {
                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .bold))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.white.opacity(0.7))
                    .help("Close Up Next")
                    .accessibilityLabel("Close Up Next")
                }
            }
            if model.isQueueLoading && model.queueTracks.isEmpty {
                ProgressView("Loading Up Next…")
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, minHeight: 150)
            } else if let message = model.queueErrorMessage, model.queueTracks.isEmpty {
                placeholder(symbol: "exclamationmark.triangle", title: "Couldn’t load the queue", text: message)
            } else if model.queueTracks.isEmpty {
                placeholder(symbol: "text.line.first.and.arrowtriangle.forward", title: "Nothing Up Next", text: "Spotify’s queue is empty.")
            } else {
                ScrollView {
                    LazyVStack(spacing: 3) {
                        ForEach(model.queueTracks) { track in
                            Button {
                                model.playQueueTrack(track)
                                onSelect?()
                            } label: {
                                HStack(spacing: 10) {
                                    QueueArtwork(url: track.artworkURL)
                                        .frame(width: 40, height: 40)
                                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(track.title)
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundStyle(.white)
                                            .lineLimit(1)
                                        Text("\(track.artist) · \(track.album)")
                                            .font(.caption2)
                                            .foregroundStyle(.white.opacity(0.5))
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 0)
                                    Text(track.duration.formattedDuration)
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.white.opacity(0.45))
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(track.title) by \(track.artist)")
                            .accessibilityHint("Starts this track now")
                        }
                    }
                }
                .frame(height: min(320, max(60, CGFloat(model.queueTracks.count) * 52 + 8)))
            }
        }
        .padding(16)
        .frame(width: 380)
        .background(Color(red: 0.10, green: 0.10, blue: 0.13))
        .preferredColorScheme(.dark)
        .task { await model.loadQueue() }
    }

    private func placeholder(symbol: String, title: String, text: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.title2)
                .foregroundStyle(.white.opacity(0.5))
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
            Text(text)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.55))
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, minHeight: 150)
        .padding(.horizontal, 12)
    }
}

private struct QueueArtwork: View {
    @Environment(ArtworkImageStore.self) private var artworkStore
    @Environment(\.displayScale) private var displayScale
    let url: URL?
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            LinearGradient(colors: [.indigo, .pink], startPoint: .topLeading, endPoint: .bottomTrailing)
            if let image {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "music.note").font(.caption).foregroundStyle(.white)
            }
        }
        .clipped()
        .task(id: url) {
            guard let url else { image = nil; return }
            image = await artworkStore.image(for: url, targetSize: CGSize(width: 40, height: 40), scale: displayScale)
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Add playlist sheet

private struct AddPlaylistSheet: View {
    let onAdd: (String, String) -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var link = ""
    @State private var name = ""
    @State private var showsError = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Add Spotify Playlist")
                .font(.headline)
            VStack(alignment: .leading, spacing: 10) {
                TextField("Playlist link", text: $link, prompt: Text("https://open.spotify.com/playlist/…"))
                    .textFieldStyle(.roundedBorder)
                    .onChange(of: link) { _, _ in showsError = false }
                TextField("Name (optional)", text: $name, prompt: Text("e.g. On Repeat"))
                    .textFieldStyle(.roundedBorder)
            }
            if showsError {
                Text("That is not a Spotify playlist link. In Spotify, open the playlist, click Share, then Copy Playlist Link and paste it here.")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("In Spotify, open the playlist, click Share, then Copy Playlist Link. This works for On Repeat, Discover Weekly, and other Spotify playlists.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Add") {
                    if onAdd(link, name) { dismiss() } else { showsError = true }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 430)
    }
}

// MARK: - Background and helpers

struct AnimatedArtworkBackground: View {
    let colours: [Color]
    let reduceMotion: Bool
    let isAnimating: Bool
    /// False when the caller puts its own background layers underneath the glow.
    var includesBase: Bool = true

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 10.0, paused: reduceMotion || !isAnimating)) { timeline in
            GeometryReader { proxy in
                let time = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate
                let extent = max(proxy.size.width, proxy.size.height)

                ZStack {
                    if includesBase {
                        Color(red: 0.035, green: 0.035, blue: 0.055)
                    }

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
                }
                .clipped()
            }
        }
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
