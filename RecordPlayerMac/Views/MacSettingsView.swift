import AppKit
import Combine
import SwiftUI

struct MacSettingsView: View {
    @Environment(MacAppModel.self) private var model
    @Environment(LockScreenController.self) private var lockController
    @State private var connecting = false
    @State private var lockScreenDisplays = LockScreenDisplays.connected()
    @State private var showsDiagnostics = false
    @State private var showsDeveloperValues = false

    var body: some View {
        TabView {
            playbackTab
                .tabItem { Label("Playback", systemImage: "play.circle") }
            appearanceTab
                .tabItem { Label("Appearance", systemImage: "paintpalette") }
            lockScreenTab
                .tabItem { Label("Lock Screen", systemImage: "lock.display") }
            spotifyTab
                .tabItem { Label("Spotify", systemImage: "music.note") }
            generalTab
                .tabItem { Label("General", systemImage: "gearshape") }
        }
        .frame(width: 580, height: 460)
        .onAppear { refreshLockScreenDisplays() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            refreshLockScreenDisplays()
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

    // MARK: - Playback

    private var playbackTab: some View {
        @Bindable var model = model
        return Form {
            Section {
                Toggle("Shuffle", isOn: $model.shuffleEnabled)
                Toggle("Show Next Up", isOn: $model.showsNextUp)
                Toggle("Start crackle", isOn: $model.crackleEnabled)
            } header: {
                Text("Playback")
            } footer: {
                Text("Shuffle applies to new playback. Next Up shows the next song in the last 10 seconds of a song. Start crackle plays a short vinyl sound on this Mac before playback you start; skips and automatic song changes stay silent.")
            }

            Section {
                Toggle("Show lyrics", isOn: $model.showsLyrics)
            } header: {
                Text("Lyrics")
            } footer: {
                Text("Shows lyrics beside the turntable and on the lock screen. Lyrics come from LRCLIB. Timed lyrics follow the song; click a line to jump to it. You can also hide or show lyrics from the buttons in the player.")
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Appearance

    private var appearanceTab: some View {
        @Bindable var model = model
        return Form {
            Section {
                Picker("Style", selection: $model.vinylStyle) {
                    ForEach(VinylStyle.allCases) { style in
                        Text(style.title).tag(style)
                    }
                }
                Picker("Colour", selection: $model.vinylColourChoice) {
                    ForEach(VinylColourChoice.allCases) { choice in
                        Text(choice.title).tag(choice)
                    }
                }
                Picker("Turntable finish", selection: $model.plinthFinish) {
                    ForEach(PlinthFinish.allCases) { finish in
                        Text(finish.title).tag(finish)
                    }
                }
            } header: {
                Text("Vinyl")
            } footer: {
                Text("You can also change these from the palette button on the turntable.")
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Lock Screen

    private var lockScreenTab: some View {
        @Bindable var model = model
        return Form {
            Section {
                Toggle("Show player on lock screen", isOn: $model.lockScreenEnabled)
                Picker("Lock screen display", selection: $model.lockScreenDisplayID) {
                    ForEach(lockScreenDisplays) { display in
                        Text(display.name).tag(display.id)
                    }
                }
                Text(lockScreenDisplayNote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    Button("Preview on Desktop") { lockController.previewOnDesktop() }
                        .disabled(!model.hasLockScreenContent || lockController.isLocked)
                    if lockController.isPreviewing {
                        Button("Close Preview") { lockController.stopPreview() }
                    }
                }
                Text(lockController.isLocked
                     ? "Unlock your Mac to preview the lock screen player."
                     : "Preview opens the player in a window without locking your Mac.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } header: {
                Text("Lock Screen Player")
            } footer: {
                Text("Shows the player above the lock screen with the turntable, track details, controls and lyrics. On the main display, hover the bottom centre of the screen to show the password field; move the pointer away to hide it so the player works again. Other displays show the player without the unlock prompt. This uses a private system window level that macOS updates can change.")
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Spotify

    private var spotifyTab: some View {
        @Bindable var model = model
        return Form {
            Section {
                if model.isDemo {
                    Label("Demo mode", systemImage: "sparkles")
                        .foregroundStyle(.secondary)
                }
                TextField("Spotify Client ID", text: $model.clientID)
                    .textFieldStyle(.roundedBorder)
                    .disabled(model.hasSpotifyAuthorization || connecting)
                if model.hasSpotifyAuthorization {
                    HStack {
                        Label("Spotify account connected", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                        Spacer()
                        Button("Disconnect Spotify", role: .destructive) { model.disconnectSpotify() }
                    }
                } else {
                    HStack {
                        Button {
                            connecting = true
                            Task {
                                await model.connectSpotify()
                                connecting = false
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Text("Connect Spotify")
                                if connecting { ProgressView().controlSize(.small) }
                            }
                        }
                        .disabled(connecting || model.clientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        Spacer()
                        Button("Open Spotify") { model.openSpotify() }
                    }
                }
                if model.authorizationNeedsUpgrade {
                    Label("Reconnect once to allow playback control", systemImage: "arrow.triangle.2.circlepath")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            } header: {
                Text("Spotify Account")
            } footer: {
                Text(spotifyAccountNote)
            }

            if !model.isDemo && model.hasSpotifyAuthorization {
                Section {
                    HStack(spacing: 8) {
                        Image(systemName: model.spotifyAppRunning ? "checkmark.circle.fill" : "info.circle")
                            .foregroundStyle(model.spotifyAppRunning ? .green : .secondary)
                        Text(model.spotifyAppRunning
                             ? "Spotify for Mac is open. Record Player reads and controls playback in the Spotify app."
                             : "Open the Spotify for Mac app to show the live track and control it directly. Without it, Record Player uses the Spotify Web API.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        if !model.spotifyAppRunning {
                            Button("Open Spotify") { model.openSpotify() }
                        }
                    }
                    if model.automationDenied {
                        VStack(alignment: .leading, spacing: 6) {
                            Label("Automation permission is off", systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                            Text("Record Player is not allowed to control Spotify. Turn it on in System Settings > Privacy & Security > Automation, then try again.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            HStack {
                                Button("Open Automation Settings") { model.revealAutomationSettings() }
                                Button("Try Again") { model.retryAutomation() }
                            }
                        }
                    }
                } header: {
                    Text("Spotify for Mac")
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - General

    private var generalTab: some View {
        @Bindable var model = model
        return Form {
            Section {
                Toggle("Start at login", isOn: Binding(
                    get: {
                        _ = model.loginItemRefresh
                        return model.launchesAtLogin
                    },
                    set: { model.setLaunchAtLogin($0) }
                ))
                Toggle("Keep display awake", isOn: $model.preventDisplaySleep)
            } header: {
                Text("General")
            } footer: {
                Text("Start at login opens Record Player when you log in; macOS can ask you to allow it in System Settings > General > Login Items. Keep display awake stops the display from sleeping while Record Player is open, including on the lock screen. You can still put the Mac to sleep from the Apple menu.")
            }

            Section {
                DisclosureGroup("Diagnostics", isExpanded: $showsDiagnostics) {
                    LabeledContent("Method", value: model.modeLabel)
                    LabeledContent("Playback source", value: model.sourceDescription)
                    LabeledContent("Last successful sync", value: model.lastSuccessfulSync?.formatted(date: .abbreviated, time: .standard) ?? "Not yet")
                    LabeledContent("Last error", value: model.errorMessage ?? "None")
                    Button {
                        model.copyDiagnostics()
                    } label: {
                        Label("Copy Diagnostics", systemImage: "doc.on.doc")
                    }
                    Text("Diagnostics contain connection status and item counts only. They never include your Spotify token or Client ID.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                DisclosureGroup("Developer app values", isExpanded: $showsDeveloperValues) {
                    LabeledContent("Bundle ID", value: "com.pandauprising.recordplayer.mac")
                    LabeledContent("Redirect URI", value: "record-player-login://spotify-callback")
                    Text("Use the same Spotify developer app as the iPhone app. Enable Web API access. The Mac app asks for these scopes: playlist-read-private, playlist-read-collaborative, user-read-currently-playing, user-read-playback-state, user-library-read, user-read-private, user-modify-playback-state.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } header: {
                Text("Advanced")
            }

            Section("About") {
                Text("Record Player is an independent, ad-free remote. Spotify playback stays in Spotify. The Mac app plays no music itself.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Link("Spotify Developer Dashboard", destination: URL(string: "https://developer.spotify.com/dashboard")!)
            }
        }
        .formStyle(.grouped)
    }

    /// The short note under the Spotify account fields. It matches the current login state.
    private var spotifyAccountNote: String {
        if model.isDemo {
            return "Demo mode uses sample playlists and songs. Connect Spotify to load your library and control playback."
        }
        if model.hasSpotifyAuthorization {
            return "Disconnect Spotify to change the Client ID. The saved login is tied to this ID."
        }
        return "This is the public Client ID from your free Spotify developer app, not a secret. Add record-player-login://spotify-callback as a Redirect URI in the Spotify developer dashboard."
    }

    /// Explains where the unlock pill shows for the chosen display.
    private var lockScreenDisplayNote: String {
        let mainName = LockScreenDisplays.mainDisplayName()
        let mainText = mainName.map { "“\($0)”" } ?? "the main display"
        if model.lockScreenDisplayID == LockScreenDisplays.mainID {
            return "Your main display is \(mainText). macOS puts the password field there, so the “Hover here to unlock” pill shows on it."
        }
        return "This display is not the main display, so the player shows without the “Hover here to unlock” pill. The password field stays on your main display, \(mainText)."
    }

    private func refreshLockScreenDisplays() {
        lockScreenDisplays = LockScreenDisplays.connected()
        let normalized = LockScreenDisplays.normalized(choiceID: model.lockScreenDisplayID)
        if normalized != model.lockScreenDisplayID {
            model.lockScreenDisplayID = normalized
        }
    }
}
