import SwiftUI
import UIKit

struct SettingsView: View {
    @Environment(PlayerViewModel.self) private var player
    @State private var connecting = false
    @State private var showsDiagnostics = false
    @State private var showsDeveloperValues = false

    var body: some View {
        @Bindable var player = player

        Form {
            Section {
                Toggle("Start crackle", isOn: $player.crackleEnabled)
                Toggle("Show Next Up", isOn: $player.showsNextUp)
            } header: {
                Text("Playback")
            } footer: {
                Text("Start crackle plays a randomly varied vinyl sound of about 0.8 seconds before playback you start. Skips and automatic song changes stay silent. Next Up shows the next song in the last 10 seconds of a song.")
            }

            Section {
                Toggle("Keep Screen Awake", isOn: $player.preventScreenSleep)
            } header: {
                Text("Display")
            } footer: {
                Text("Stops your iPhone from locking while Record Player is open. Turning the screen off manually still works.")
            }
            Section {
                LabeledContent("Style", value: player.vinylStyle.title)
                LabeledContent("Colour", value: player.vinylColourChoice.title)
            } header: {
                Text("Vinyl")
            } footer: {
                Text("Change the vinyl appearance from the palette button on the Turntable.")
            }

            Section {
                if player.connectionState == .demo {
                    Label("Simulator demo mode", systemImage: "iphone.gen3")
                        .foregroundStyle(.secondary)
                } else {
                    TextField("Spotify Client ID", text: $player.clientID)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .disabled(player.hasSpotifyAuthorization)
                    if player.hasSpotifyAuthorization {
                        Label(player.connectionTransport.rawValue, systemImage: player.connectionTransport == .offline ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                            .foregroundStyle(.green)
                        Button("Disconnect Spotify", role: .destructive) { player.disconnectSpotify() }
                    } else {
                        if player.authorizationNeedsUpgrade {
                            Label("Reconnect once for Albums and Liked Songs", systemImage: "arrow.triangle.2.circlepath")
                                .font(.subheadline)
                                .foregroundStyle(.orange)
                        }
                        Button {
                            connecting = true
                            Task { await player.connectSpotify(); connecting = false }
                        } label: {
                            HStack {
                                Text("Connect Spotify")
                                if connecting {
                                    Spacer()
                                    ProgressView()
                                }
                            }
                        }
                        .disabled(connecting || player.clientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            } header: {
                Text("Spotify")
            } footer: {
                Text(spotifyNote)
            }

            Section {
                DisclosureGroup("Diagnostics", isExpanded: $showsDiagnostics) {
                    LabeledContent("Method", value: player.connectionTransport.rawValue)
                    LabeledContent("Last successful sync", value: player.lastSuccessfulSync?.formatted(date: .abbreviated, time: .shortened) ?? "Not yet")
                    LabeledContent("Last error", value: player.errorMessage ?? "None")
                    Button {
                        UIPasteboard.general.string = player.diagnosticsText
                    } label: {
                        Label("Copy Diagnostics", systemImage: "doc.on.doc")
                    }
                }
            } footer: {
                Text("Diagnostics contain connection status and item counts only—never your Spotify token or Client ID.")
            }

            Section {
                DisclosureGroup("Developer App Values", isExpanded: $showsDeveloperValues) {
                    LabeledContent("Bundle ID", value: "com.pandauprising.recordplayer")
                    LabeledContent("Redirect URI", value: "record-player-login://spotify-callback")
                    Link("Spotify Developer Dashboard", destination: URL(string: "https://developer.spotify.com/dashboard")!)
                }
            } footer: {
                Text("Enable the iOS SDK and Web API in Spotify’s developer dashboard. Add your Spotify account under Development Mode users.")
            }

            Section("About") {
                Text("Record Player is an independent, ad-free remote. Spotify playback remains in the Spotify app.")
            }
        }
        .navigationTitle("Settings")
    }

    /// The short note under the Spotify section. It matches the current login state.
    private var spotifyNote: String {
        if player.connectionState == .demo {
            return "Use a physical iPhone for Spotify login and playback."
        }
        if player.hasSpotifyAuthorization {
            return "Disconnect Spotify to change the Client ID. The saved login is tied to this ID."
        }
        return "This is the public Client ID from your free Spotify developer app—not a secret."
    }
}
