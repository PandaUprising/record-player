import SwiftUI
import UIKit

struct SettingsView: View {
    @Environment(PlayerViewModel.self) private var player
    @State private var connecting = false

    var body: some View {
        @Bindable var player = player

        Form {
            Section("Vinyl") {
                Toggle("Start crackle", isOn: $player.crackleEnabled)
                Text("Plays a randomly varied, approximately 0.8-second vinyl sound before user-initiated playback. Skips and automatic track changes stay silent.")
                    .font(.caption).foregroundStyle(.secondary)
                LabeledContent("Style", value: player.vinylStyle.title)
                LabeledContent("Colour", value: player.vinylColourChoice.title)
                Text("Change the vinyl appearance from the palette button on the Turntable.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Display") {
                Toggle("Keep Screen Awake", isOn: $player.preventScreenSleep)
                Text("Prevents your iPhone from automatically locking while Record Player is open. Turning the screen off manually still works.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Spotify Setup") {
                if player.connectionState == .demo {
                    Label("Simulator demo mode", systemImage: "iphone.gen3").foregroundStyle(.secondary)
                    Text("Use a physical iPhone for Spotify login and playback.")
                } else {
                    TextField("Spotify Client ID", text: $player.clientID)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .disabled(player.hasSpotifyAuthorization)
                    Text(player.hasSpotifyAuthorization ? "Disconnect Spotify to change the Client ID. The saved login is tied to this ID." : "This is the public Client ID from your free Spotify developer app—not a secret.")
                        .font(.caption).foregroundStyle(.secondary)

                    if player.hasSpotifyAuthorization {
                        Label(player.connectionTransport.rawValue, systemImage: player.connectionTransport == .offline ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                            .foregroundStyle(.green)
                        Button("Disconnect Spotify", role: .destructive) { player.disconnectSpotify() }
                    } else {
                        if player.authorizationNeedsUpgrade {
                            Label("Reconnect once for Albums and Liked Songs", systemImage: "arrow.triangle.2.circlepath")
                                .font(.subheadline).foregroundStyle(.orange)
                        }
                        Button {
                            connecting = true
                            Task { await player.connectSpotify(); connecting = false }
                        } label: {
                            HStack { Text("Connect Spotify"); if connecting { Spacer(); ProgressView() } }
                        }
                        .disabled(connecting || player.clientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }

            Section("Connection Diagnostics") {
                LabeledContent("Method", value: player.connectionTransport.rawValue)
                LabeledContent("Last successful sync", value: player.lastSuccessfulSync?.formatted(date: .abbreviated, time: .shortened) ?? "Not yet")
                LabeledContent("Last error", value: player.errorMessage ?? "None")
                Button {
                    UIPasteboard.general.string = player.diagnosticsText
                } label: {
                    Label("Copy Diagnostics", systemImage: "doc.on.doc")
                }
                Text("Diagnostics contain connection status and item counts only—never your Spotify token or Client ID.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Developer App Values") {
                LabeledContent("Bundle ID", value: "com.pandauprising.recordplayer")
                LabeledContent("Redirect URI", value: "record-player-login://spotify-callback")
                Text("Enable the iOS SDK and Web API in Spotify’s developer dashboard. Add your Spotify account under Development Mode users.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("About") {
                Text("Record Player is an independent, ad-free remote. Spotify playback remains in the Spotify app.")
                Link("Spotify Developer Dashboard", destination: URL(string: "https://developer.spotify.com/dashboard")!)
            }
        }
        .navigationTitle("Settings")
    }
}
