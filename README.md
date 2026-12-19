# Record Player

A native SwiftUI turntable player for iPhone, designed as a free and ad-free Spotify remote.

## Run the Simulator demo

1. Open `RecordPlayer.xcodeproj` in Xcode.
2. Let Xcode resolve the Spotify iOS SDK package.
3. Select the **RecordPlayer** scheme and an iPhone simulator.
4. Press **Run** (Command-R).

The Simulator automatically uses the built-in demo library. You can test playlists, albums, Liked Songs, pinning, repeat, Up Next, tonearm gestures, seeking, animations, and the optional vinyl crackle without a Spotify account.

## Build and install on your own iPhone

An unsigned `.ipa` is attached to the [latest GitHub Release](../../releases/latest). It has no signature, so it does not install by itself. Apple requires every iPhone app to be signed with an Apple ID. Follow one of the paths below to sign or build it yourself.

### Build from source with your own Apple ID (free)

1. On a Mac, open `RecordPlayer.xcodeproj` in Xcode.
2. Select the **RecordPlayer** target, then **Signing & Capabilities**.
3. Change the **Team** to your own Apple ID. If Xcode says the bundle ID is taken, change it to a unique ID such as `com.yourname.recordplayer`.
4. Connect your iPhone, trust the Mac on the phone, and enable **Developer Mode** in iPhone Settings > Privacy & Security if asked.
5. Choose your iPhone as the run destination and press **Run** (Command-R).
6. On first launch, open iPhone Settings > General > VPN & Device Management and trust your developer certificate.

A free Apple ID build expires after 7 days. Reconnect to the Mac and press Run again to renew it. A paid Apple Developer Program account extends this to 1 year and allows TestFlight or the App Store, where anyone can install the app.

If you change the bundle ID, also enter that new bundle ID in your own app on the [Spotify Developer Dashboard](https://developer.spotify.com/dashboard).

### Sideload the released `.ipa` with your own Apple ID

The release `.ipa` is unsigned on purpose. A `.ipa` signed with someone else's certificate only works on the devices that certificate allows. Tools such as [Sideloadly](https://sideloadly.io) and [AltStore](https://altstore.io) replace that missing signature with your own Apple ID. This works on a Windows PC or a Mac:

1. Download `RecordPlayer-1.0.0-unsigned.ipa` from the [latest release](../../releases/latest).
2. Install Sideloadly and connect your iPhone to the computer.
3. Open the `.ipa` in Sideloadly and enter your own Apple ID.
4. Start the install. If Sideloadly asks for your Apple ID password, it uses it only to sign the app.
5. On the iPhone, open Settings > General > VPN & Device Management and trust your developer certificate if prompted.

A sideloaded build with a free Apple ID expires after 7 days. Connect to the computer and install again to renew it. A paid Apple Developer Program account extends this to 1 year.

Sideloading keeps the bundle ID `com.pandauprising.recordplayer`. Your own Spotify developer app must therefore use that same bundle ID, or you must change the bundle ID before signing and use the new one in Spotify.

## Set up Spotify on a physical iPhone

Spotify playback requires the Spotify iPhone app and a Premium account. Record Player is only a remote; sound continues to come from Spotify.

1. Sign in to the [Spotify Developer Dashboard](https://developer.spotify.com/dashboard) and create an app.
2. Enable the **Web API** and **iOS SDK** APIs for that app.
3. Add this exact redirect URI: `record-player-login://spotify-callback`.
4. Use this exact iOS bundle ID: `com.pandauprising.recordplayer`.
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
- If Sideloadly fails with an Apple ID error, sign in to your Apple account at [appleid.apple.com](https://appleid.apple.com) once, then try again.

Spotify-wide search, Spotify Connect device selection, queue reordering, queue additions, and library editing are intentionally outside the current scope.
