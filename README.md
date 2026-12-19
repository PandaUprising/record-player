# Record Player

A native SwiftUI turntable player for iPhone, designed as a free and ad-free Spotify remote.

## Run the Simulator demo

1. Open `RecordPlayer.xcodeproj` in Xcode.
2. Let Xcode resolve the Spotify iOS SDK package.
3. Select the **RecordPlayer** scheme and an iPhone simulator.
4. Press **Run** (Command-R).

The Simulator automatically uses the built-in demo library. You can test playlists, albums, Liked Songs, pinning, repeat, Up Next, tonearm gestures, seeking, animations, and the optional vinyl crackle without a Spotify account.

## Build and install on your own iPhone

This repository does not include an installable `.ipa`. Apple requires every iPhone app to be signed, and a shared `.ipa` is tied to the Apple account and devices that signed it. Follow one of these paths instead.

### Build from source with your own Apple ID (free)

1. On a Mac, open `RecordPlayer.xcodeproj` in Xcode.
2. Select the **RecordPlayer** target, then **Signing & Capabilities**.
3. Change the **Team** to your own Apple ID. If Xcode says the bundle ID is taken, change it to a unique ID such as `com.yourname.recordplayer`.
4. Connect your iPhone, trust the Mac on the phone, and enable **Developer Mode** in iPhone Settings > Privacy & Security if asked.
5. Choose your iPhone as the run destination and press **Run** (Command-R).
6. On first launch, open iPhone Settings > General > VPN & Device Management and trust your developer certificate.

A free Apple ID build expires after 7 days. Reconnect to the Mac and press Run again to renew it. A paid Apple Developer Program account extends this to 1 year and allows TestFlight or the App Store, where anyone can install the app.

If you change the bundle ID, also enter that new bundle ID in your own app on the [Spotify Developer Dashboard](https://developer.spotify.com/dashboard).

### Re-sign a released `.ipa` with your own Apple ID

A `.ipa` attached to a GitHub Release was signed with someone else's certificate. It only installs on the devices that certificate allows, so it will usually fail on your iPhone. You can re-sign it on a Windows PC or Mac with a free tool such as [AltStore](https://altstore.io) or [Sideloadly](https://sideloadly.io):

1. Download the `.ipa` from the GitHub Releases page.
2. Install the re-signing tool and connect your iPhone.
3. Sign in with your own Apple ID and select the `.ipa`.
4. Start the install, then trust your developer certificate in iPhone Settings > General > VPN & Device Management if prompted.

A re-signed build also expires after 7 days with a free Apple ID. Keep the same bundle ID (`com.zachery.recordplayer`) for the re-signed app; changing it means you must use the new bundle ID in your own Spotify developer app.

## Set up Spotify on a physical iPhone

Spotify playback requires the Spotify iPhone app and a Premium account. Record Player is only a remote; sound continues to come from Spotify.

1. Sign in to the [Spotify Developer Dashboard](https://developer.spotify.com/dashboard) and create an app.
2. Enable the **Web API** and **iOS SDK** APIs for that app.
3. Add this exact redirect URI: `record-player-login://spotify-callback`.
4. Use this exact iOS bundle ID: `com.zachery.recordplayer`.
5. While the app is in Spotify Development Mode, add the Spotify account you will use on your iPhone under the app's user-management section.
6. Copy the app's public **Client ID**. Do not use or embed the Client Secret.
7. In Xcode, choose your connected iPhone, select your Apple development team under **Signing & Capabilities**, and press **Run**.
8. In Record Player, open **Settings**, paste the Client ID, then tap **Connect Spotify**.

The login uses Authorization Code with PKCE and requests only:

- `app-remote-control`
- `playlist-read-private`
- `playlist-read-collaborative`
- `user-read-currently-playing`
- `user-read-playback-state`
- `user-library-read`
- `user-read-private`

Existing installations will ask you to connect Spotify once more after these permissions are added. They let Record Player keep its display synchronized when Spotify's local App Remote connection is temporarily unavailable and identify the current account's Liked Songs playback context.

The `user-library-read` and `user-read-private` permissions are read-only. They let Record Player display saved albums, count Liked Songs, and construct the account-specific Liked Songs playback context; they cannot edit Spotify content.

Tokens are kept in the iOS Keychain and refreshed automatically. The Client ID is public configuration and is stored in app preferences.

## How playback works

- Browse Playlists, saved Albums, and Liked Songs. Selecting any collection pauses Spotify, loads it without starting, returns the arm to its rest, and opens the Turntable.
- Long-press a playlist or album to add or remove it from Quick Picks. Quick Picks changes only when you pin or unpin something.
- Tap the arm, drag it onto the record, or press Play to start. Returning it to rest pauses.
- If **Start crackle** is enabled, the original 0.8-second effect plays before a user-initiated start. Pausing during it cancels the pending Spotify start.
- Skips, automatic track changes, playlist loading, and external Spotify actions do not play the crackle.
- Shuffle is remembered across launches and applied before a loaded playlist starts.
- Repeat cycles through Off, Repeat All, and Repeat One and stays synchronized with Spotify.
- Up Next displays Spotify's current queue. Tapping an upcoming track starts it immediately and may replace the current Spotify context.
- Settings includes non-sensitive connection diagnostics that can be copied for troubleshooting.

## Troubleshooting

- If login succeeds but playback does not connect, confirm Spotify is installed, open, and signed in with the same Premium account.
- A redirect error means the dashboard URI does not exactly match `record-player-login://spotify-callback`.
- A development-mode authorization error usually means the Spotify account has not been added to the app's allowed users.
- If Xcode cannot sign the app, choose your Apple ID team and allow Xcode to manage signing.

Spotify-wide search, Spotify Connect device selection, queue reordering, queue additions, and library editing are intentionally outside the current scope.
