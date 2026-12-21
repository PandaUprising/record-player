# Record Player

**A native SwiftUI turntable player for iPhone. A free, ad-free Spotify remote with a vinyl feel.**

![Mac library window and iPhone library side by side](LaunchVideo/photos/hero.jpg)

![Platform](https://img.shields.io/badge/platform-iOS%2017%2B-black)
![Framework](https://img.shields.io/badge/UI-SwiftUI-blue)
![Language](https://img.shields.io/badge/Swift-6.0-orange)
![Spotify](https://img.shields.io/badge/Spotify-Premium-1DB954?logo=spotify&logoColor=white)

Record Player is a remote control for Spotify, not a music player. Sound keeps coming from the Spotify app. The app adds a turntable: drop the tonearm to play, lift it to pause, and watch the record spin with cover colours.

> **Download:** grab the latest unsigned `.ipa` from the [Releases page](../../releases/latest), then sideload it with Sideloadly or AltStore. See [Install on your iPhone](#install-on-your-iphone).

## Contents

- [Features](#features)
- [Launch video and photos](#launch-video-and-photos)
- [Requirements](#requirements)
- [Run the Simulator demo](#run-the-simulator-demo)
- [Install on your iPhone](#install-on-your-iphone)
- [Set up Spotify](#set-up-spotify)
- [How playback works](#how-playback-works)
- [Troubleshooting](#troubleshooting)
- [Out of scope](#out-of-scope)

## Features

- **Playlists, Albums, and Liked Songs** in one library view.
- **Quick Picks** for the playlists and albums you pin.
- **A real tonearm.** Tap it, drag it onto the record, or press Play. Return it to rest to pause.
- **Vinyl looks.** Change the record style and colour, with colours taken from the album art.
- **Optional crackle.** A short 0.8-second vinyl crackle plays before a start you trigger.
- **Shuffle and Repeat** stay in sync with Spotify. Repeat cycles through Off, Repeat All, and Repeat One.
- **Up Next** shows Spotify's queue. Tap a track to start it now.
- **Demo mode** in the Simulator, with no Spotify account needed.
- **Privacy first.** No ads, no tracking. Tokens stay in the iOS Keychain.

## Launch video and photos

**Launch film** — 18 seconds, 1920 × 1080, 60 fps, with sound. It shows the library on iPhone and Mac, the iPhone landscape player, and the Mac lock screen player.

https://github.com/user-attachments/assets/9cf516db-bf46-4041-b1af-15ff122f84dc

The full-quality file ([`LaunchVideo/RecordPlayer-Launch.mp4`](LaunchVideo/RecordPlayer-Launch.mp4), 19 MB) is in the repository.

| iPhone library | iPhone landscape player |
| :---: | :---: |
| ![iPhone library: Your Records](LaunchVideo/photos/iphone-library.jpg) | ![iPhone landscape player: Mirage in violet](LaunchVideo/photos/iphone-landscape.jpg?v=2) |

| Mac library window | Mac lock screen player |
| :---: | :---: |
| ![Mac library window: Blue Hours in teal](LaunchVideo/photos/mac-library.jpg) | ![Mac lock screen player: Afterglow in coral, unlock box open](LaunchVideo/photos/mac-lockscreen.jpg) |

The film and the photos are drawn from code to match the app's layouts, with the demo library. They are not screen recordings. The video, the photos and the scripts that make them live in [`LaunchVideo/`](LaunchVideo/).

## Requirements

| Use | What you need |
| --- | --- |
| Simulator demo | A Mac with Xcode. No Spotify account. |
| Spotify playback | An iPhone on iOS 17 or later, the Spotify app, a Spotify Premium account, and your own Spotify developer Client ID. |
| Installing a release | A Mac or Windows PC with [Sideloadly](https://sideloadly.io) or [AltStore](https://altstore.io), and your own Apple ID. |
| Building from source | A Mac with Xcode. A free Apple ID works. |

## Run the Simulator demo

1. Open `RecordPlayer.xcodeproj` in Xcode.
2. Let Xcode resolve the Spotify iOS SDK package.
3. Select the **RecordPlayer** scheme and an iPhone simulator.
4. Press **Run** (Command-R).

The Simulator automatically uses the built-in demo library. You can test playlists, albums, Liked Songs, pinning, repeat, Up Next, tonearm gestures, seeking, animations, and the optional vinyl crackle without a Spotify account.

## Install on your iPhone

An unsigned `.ipa` is attached to the [latest GitHub Release](../../releases/latest). It has no signature, so it does not install by itself. Apple requires every iPhone app to be signed with an Apple ID. Pick one of the two paths below.

### Option A: Sideload the released `.ipa` (free)

The release `.ipa` is unsigned on purpose. A `.ipa` signed with someone else's certificate only works on the devices that certificate allows. Tools such as [Sideloadly](https://sideloadly.io) and [AltStore](https://altstore.io) replace that missing signature with your own Apple ID. This works on a Windows PC or a Mac.

1. Download `RecordPlayer-1.0.0-unsigned.ipa` from the [latest release](../../releases/latest).
2. Install Sideloadly and connect your iPhone to the computer.
3. Open the `.ipa` in Sideloadly and enter your own Apple ID.
4. Start the install. If Sideloadly asks for your Apple ID password, it uses it only to sign the app.
5. On the iPhone, open **Settings > General > VPN & Device Management** and trust your developer certificate if prompted.

A sideloaded build with a free Apple ID expires after 7 days. Connect to the computer and install again to renew it. A paid Apple Developer Program account extends this to 1 year.

Sideloading keeps the bundle ID `com.pandauprising.recordplayer`. Your own Spotify developer app must therefore use that same bundle ID, or you must change the bundle ID before signing and use the new one in Spotify.

### Option B: Build from source (free)

1. On a Mac, open `RecordPlayer.xcodeproj` in Xcode.
2. Select the **RecordPlayer** target, then **Signing & Capabilities**.
3. Change the **Team** to your own Apple ID. If Xcode says the bundle ID is taken, change it to a unique ID such as `com.yourname.recordplayer`.
4. Connect your iPhone, trust the Mac on the phone, and enable **Developer Mode** in **iPhone Settings > Privacy & Security** if asked.
5. Choose your iPhone as the run destination and press **Run** (Command-R).
6. On first launch, open **iPhone Settings > General > VPN & Device Management** and trust your developer certificate.

A free Apple ID build expires after 7 days. Reconnect to the Mac and press Run again to renew it. A paid Apple Developer Program account extends this to 1 year and allows TestFlight or the App Store, where anyone can install the app.

If you change the bundle ID, also enter that new bundle ID in your own app on the [Spotify Developer Dashboard](https://developer.spotify.com/dashboard).

## Set up Spotify

Spotify playback requires the Spotify iPhone app and a Premium account. Record Player is only a remote; sound continues to come from Spotify.

1. Sign in to the [Spotify Developer Dashboard](https://developer.spotify.com/dashboard) and create an app.
2. Enable the **Web API** and **iOS SDK** APIs for that app.
3. Add this exact redirect URI: `record-player-login://spotify-callback`.
4. Use this exact iOS bundle ID: `com.pandauprising.recordplayer`.
5. While the app is in Spotify Development Mode, add the Spotify account you will use on your iPhone under the app's user-management section.
6. Copy the app's public **Client ID**. Do not use or embed the Client Secret.
7. In Xcode, choose your connected iPhone, select your Apple development team under **Signing & Capabilities**, and press **Run**.
8. In Record Player, open **Settings**, paste the Client ID, then tap **Connect Spotify**.

<details>
<summary><strong>Spotify permissions requested</strong></summary>

The login uses Authorization Code with PKCE and requests only:

| Permission | Why |
| --- | --- |
| `app-remote-control` | Control playback in the Spotify app. |
| `playlist-read-private` | Show your private playlists. |
| `playlist-read-collaborative` | Show your collaborative playlists. |
| `user-read-currently-playing` | Keep the display in sync with the current track. |
| `user-read-playback-state` | Show play state, shuffle, repeat, and the queue. |
| `user-library-read` | Show saved albums, count Liked Songs, and build the Liked Songs context. |
| `user-read-private` | Identify the current account. |

`user-library-read` and `user-read-private` are read-only. They cannot edit Spotify content.

Existing installations will ask you to connect Spotify once more after these permissions are added. They let Record Player keep its display synchronized when Spotify's local App Remote connection is temporarily unavailable and identify the current account's Liked Songs playback context.

Tokens are kept in the iOS Keychain and refreshed automatically. The Client ID is public configuration and is stored in app preferences.

</details>

## How playback works

- **Browse.** Playlists, saved Albums, and Liked Songs share one path. Selecting a collection pauses Spotify, loads it without starting, returns the arm to its rest, and opens the Turntable.
- **Pin.** Long-press a playlist or album to add or remove it from Quick Picks. Quick Picks changes only when you pin or unpin something.
- **Start.** Tap the arm, drag it onto the record, or press Play. Returning it to rest pauses.
- **Crackle.** If **Start crackle** is enabled, the original 0.8-second effect plays before a user-initiated start. Pausing during it cancels the pending Spotify start. Skips, automatic track changes, playlist loading, and external Spotify actions do not play the crackle.
- **Shuffle.** Remembered across launches and applied before a loaded playlist starts.
- **Repeat.** Cycles through Off, Repeat All, and Repeat One and stays synchronized with Spotify.
- **Up Next.** Shows Spotify's current queue. Tapping an upcoming track starts it immediately and may replace the current Spotify context.
- **Diagnostics.** Settings includes non-sensitive connection diagnostics that can be copied for troubleshooting.

## Troubleshooting

| Problem | Fix |
| --- | --- |
| Login works, but playback does not connect | Confirm Spotify is installed, open, and signed in with the same Premium account. |
| Redirect error | The dashboard redirect URI must exactly match `record-player-login://spotify-callback`. |
| Development-mode authorization error | Add the Spotify account to the app's allowed users in the dashboard. |
| Xcode cannot sign the app | Choose your Apple ID team and allow Xcode to manage signing. |
| Sideloadly Apple ID error | Sign in at [appleid.apple.com](https://appleid.apple.com) once, then try again. |

## Out of scope

Spotify-wide search, Spotify Connect device selection, queue reordering, queue additions, and library editing are intentionally outside the current scope.
