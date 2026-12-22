# Record Player

**A native SwiftUI turntable player for Mac and iPhone. A free, ad-free Spotify remote with a vinyl feel.**

![Mac library window and iPhone library side by side](LaunchVideo/photos/hero.jpg?v=3)

[![Build](https://github.com/PandaUprising/record-player/actions/workflows/build.yml/badge.svg)](https://github.com/PandaUprising/record-player/actions/workflows/build.yml)
[![Release](https://img.shields.io/github/v/release/PandaUprising/record-player?display_name=tag&label=release)](https://github.com/PandaUprising/record-player/releases)
[![Downloads](https://img.shields.io/github/downloads/PandaUprising/record-player/total?label=downloads)](https://github.com/PandaUprising/record-player/releases)
![Platform](https://img.shields.io/badge/platform-macOS%2014%2B%20%7C%20iOS%2017%2B-black)
![Framework](https://img.shields.io/badge/UI-SwiftUI-blue)
![Language](https://img.shields.io/badge/Swift-6.0-orange)
![Spotify](https://img.shields.io/badge/Spotify-Premium-1DB954?logo=spotify&logoColor=white)

Record Player is a remote control for Spotify, not a music player. Sound keeps coming from the Spotify app. The apps add a turntable: drop the tonearm to play, lift it to pause, and watch the record spin with cover colours.

> **Download:** grab the latest Mac `.dmg` or unsigned iPhone `.ipa` from the [Releases page](../../releases/latest). See [Install on your Mac](#install-on-your-mac) and [Install on your iPhone](#install-on-your-iphone).

## Contents

- [Features](#features)
- [Launch video and photos](#launch-video-and-photos)
- [Requirements](#requirements)
- [Run the demos](#run-the-demos)
- [Install on your Mac](#install-on-your-mac)
- [Install on your iPhone](#install-on-your-iphone)
- [Set up Spotify](#set-up-spotify)
- [How playback works](#how-playback-works)
- [Releases](#releases)
- [Troubleshooting](#troubleshooting)
- [Out of scope](#out-of-scope)

## Features

- **Mac app and iPhone app.** Two native SwiftUI apps with the same turntable, demo library and vinyl controls.
- **Playlists, Albums, and Liked Songs** in one library view. **Made for You** shows Spotify's own playlists and the Spotify playlist links you save.
- **Quick Picks** for the playlists and albums you pin.
- **A real tonearm.** Tap it, drag it onto the record, or press Play. Return it to rest to pause.
- **Vinyl looks.** Change the record style, colour, and plinth finish, with colours taken from the album art.
- **Lyrics.** Timed lyrics from LRCLIB follow the song. Click a line to jump to it. On Mac they sit beside the turntable and on the lock screen. Demo songs do not load lyrics.
- **Mac lock screen player.** Show the turntable, track, controls, Up Next and lyrics above the lock screen. Pick the display, preview it on the Desktop, and hover the bottom of the main display to reach the password field. It uses a private macOS window level; see [How playback works](#how-playback-works).
- **Mac menu bar controls.** Play, pause, skip, and toggle lyrics or the lock screen player from the menu bar. Start at login and keep the display awake are in Settings.
- **Up Next** shows the queue. Tap a track to start it now. On Mac, Up Next also has a lock screen popup and a "Next up" bar near the end of a song.
- **Shuffle and Repeat** stay in sync with Spotify. Repeat cycles through Off, Repeat All, and Repeat One.
- **Optional crackle.** A short vinyl crackle plays before a start you trigger.
- **Demo mode** on Mac and in the Simulator, with no Spotify account needed.
- **Privacy first.** No ads, no tracking. Tokens stay in the Keychain.

## Launch video and photos

**Launch film** — 18 seconds, 1920 × 1080, 60 fps, with sound. It shows the library on iPhone and Mac, the iPhone landscape player, and the Mac lock screen player.

https://github.com/user-attachments/assets/c600b839-8136-42ed-9975-d02aadc3bbc8

The full-quality file ([`LaunchVideo/RecordPlayer-Launch.mp4`](LaunchVideo/RecordPlayer-Launch.mp4), 18 MB) is in the repository.

| iPhone library | iPhone landscape player |
| :---: | :---: |
| ![iPhone library: Your Records](LaunchVideo/photos/iphone-library.jpg) | ![iPhone landscape player: Mirage in violet](LaunchVideo/photos/iphone-landscape.jpg?v=2) |

| Mac library window | Mac lock screen player |
| :---: | :---: |
| ![Mac library window: Blue Hours in teal](LaunchVideo/photos/mac-library.jpg?v=3) | ![Mac lock screen player: Afterglow in coral, unlock box open](LaunchVideo/photos/mac-lockscreen.jpg?v=3) |

The film and the photos are drawn from code to match the app's layouts, with the demo library. They are not screen recordings. The video, the photos and the scripts that make them live in [`LaunchVideo/`](LaunchVideo/).

## Requirements

| Use | What you need |
| --- | --- |
| Mac playback | A Mac on macOS 14 Sonoma or later, the Spotify app, a Spotify Premium account, and your own Spotify developer Client ID. |
| iPhone playback | An iPhone on iOS 17 or later, the Spotify app, a Spotify Premium account, and your own Spotify developer Client ID. |
| Demo mode | A Mac with Xcode. No Spotify account. Runs the Mac app on macOS 14 or later, or the iPhone app in the iOS Simulator. |
| Installing a release | A Mac for the Mac `.dmg`; a Mac or Windows PC with [Sideloadly](https://sideloadly.io) or [AltStore](https://altstore.io) and your own Apple ID for the unsigned `.ipa`. |
| Building from source | A Mac with Xcode. A free Apple ID works for the iPhone app; the Mac app builds ad-hoc with no account. |

## Run the demos

1. Open `RecordPlayer.xcodeproj` in Xcode.
2. Let Xcode resolve the Spotify iOS SDK package.
3. For the Mac app, select the **RecordPlayerMac** scheme, choose **My Mac**, and press **Run** (Command-R).
4. For the iPhone app, select the **RecordPlayer** scheme and an iPhone simulator, then press **Run**.

Both apps start in Demo mode until you connect Spotify in Settings. You can test playlists, albums, Liked Songs, Made for You links, pinning, repeat, Up Next, tonearm gestures, seeking, vinyl styles, plinth finishes, and the optional vinyl crackle without a Spotify account. On Mac, **Settings > Lock Screen > Preview on Desktop** opens the lock screen player without locking your Mac. Demo songs do not load lyrics.

## Install on your Mac

An ad-hoc signed `RecordPlayer-Mac-<version>.dmg` is attached to the [latest GitHub Release](../../releases/latest). It is not notarized by Apple, so Gatekeeper asks you to confirm the first launch.

1. Download `RecordPlayer-Mac-<version>.dmg` from the [latest release](../../releases/latest).
2. Open the `.dmg` and drag `RecordPlayer.app` to your Applications folder.
3. Open the app. If Gatekeeper blocks it, right-click the app and choose **Open**, or run `xattr -dr com.apple.quarantine /Applications/RecordPlayer.app` in Terminal.
4. The first time Record Player controls Spotify, macOS asks to let it control the Spotify app. Choose **OK**. If you said no, turn it on in **System Settings > Privacy & Security > Automation**.

Record Player needs macOS 14 Sonoma or later on any Mac that runs the Spotify app. It is ad-hoc signed and needs no Apple ID or developer account. Sound keeps coming from the Spotify app.

To build the Mac app from source, open `RecordPlayer.xcodeproj` in Xcode, select the **RecordPlayerMac** scheme and **My Mac**, and press **Run**. You can also run `./scripts/build_mac.sh` to build a Release app and package it as `dist/RecordPlayer-Mac-<version>.dmg`.

## Install on your iPhone

An unsigned `.ipa` — `RecordPlayer-<version>-unsigned.ipa` — is attached to the [latest GitHub Release](../../releases/latest). It has no signature, so it does not install by itself. Apple requires every iPhone app to be signed with an Apple ID. Pick one of the two paths below.

### Option A: Sideload the released `.ipa` (free)

The release `.ipa` is unsigned on purpose. A `.ipa` signed with someone else's certificate only works on the devices that certificate allows. Tools such as [Sideloadly](https://sideloadly.io) and [AltStore](https://altstore.io) replace that missing signature with your own Apple ID. This works on a Windows PC or a Mac.

1. Download `RecordPlayer-<version>-unsigned.ipa` from the [latest release](../../releases/latest).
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

Spotify playback requires the Spotify app and a Premium account. Record Player is only a remote; sound continues to come from Spotify. One Spotify developer app works for both the Mac and iPhone apps.

1. Sign in to the [Spotify Developer Dashboard](https://developer.spotify.com/dashboard) and create an app.
2. Enable the **Web API** and **iOS SDK** APIs for that app. The Mac app uses the Web API; the iPhone app uses the iOS SDK and the Web API.
3. Add this exact redirect URI: `record-player-login://spotify-callback`.
4. Use this exact iOS bundle ID: `com.pandauprising.recordplayer`. The Mac app uses the Web API only, so it needs no bundle ID in the dashboard.
5. While the app is in Spotify Development Mode, add the Spotify account you will use under the app's user-management section.
6. Copy the app's public **Client ID**. Do not use or embed the Client Secret.
7. Open Record Player settings: **Settings > Spotify** on Mac, or **Settings** on iPhone. Paste the Client ID, then choose **Connect Spotify**.
8. Keep the Spotify app open and signed in with the same Premium account. On Mac, Record Player controls the Spotify for Mac app directly when it is open.

<details>
<summary><strong>Spotify permissions requested</strong></summary>

The login uses Authorization Code with PKCE and requests only:

| Permission | Why |
| --- | --- |
| `app-remote-control` | Control playback in the Spotify iPhone app. |
| `playlist-read-private` | Show your private playlists. |
| `playlist-read-collaborative` | Show your collaborative playlists. |
| `user-read-currently-playing` | Keep the display in sync with the current track. |
| `user-read-playback-state` | Show play state, shuffle, repeat, and the queue. |
| `user-library-read` | Show saved albums, count Liked Songs, and build the Liked Songs context. |
| `user-read-private` | Identify the current account. |
| `user-modify-playback-state` | Mac only: play, pause, skip, seek, and change shuffle or repeat through the Spotify Web API. |

`user-library-read` and `user-read-private` are read-only. They cannot edit Spotify content.

Existing installations will ask you to connect Spotify once more after these permissions are added. They let Record Player keep its display synchronized when Spotify's local App Remote connection is temporarily unavailable and identify the current account's Liked Songs playback context.

Tokens are kept in the Keychain (iOS Keychain on iPhone, macOS Keychain on Mac) and refreshed automatically. The Client ID is public configuration and is stored in app preferences.

</details>

## How playback works

- **Browse.** Playlists, saved Albums, and Liked Songs share one path. Selecting a collection pauses Spotify, loads it without starting, returns the arm to its rest, and opens the Turntable.
- **Pin.** Long-press or right-click a playlist or album to add or remove it from Quick Picks. Quick Picks changes only when you pin or unpin something.
- **Made for You.** In Playlists, the Made for You shelf collects Spotify's own playlists and the playlist links you save. Choose **Add link** to save a Spotify playlist link; remove it from the shelf's menu.
- **Start.** Tap the arm, drag it onto the record, or press Play. Returning it to rest pauses.
- **Crackle.** If **Start crackle** is enabled, the original 0.8-second effect plays before a user-initiated start. Pausing during it cancels the pending Spotify start. Skips, automatic track changes, playlist loading, and external Spotify actions do not play the crackle.
- **Shuffle and Repeat.** Shuffle is remembered across launches. Repeat cycles through Off, Repeat All, and Repeat One and stays synchronized with Spotify.
- **Up Next.** Shows Spotify's current queue. Tapping an upcoming track starts it immediately and may replace the current Spotify context. On Mac, **Show Next Up** in Settings shows a "Next up" bar in the last 10 seconds of a song, and the lock screen player has an Up Next popup.
- **Lyrics.** Lyrics come from LRCLIB. Timed lines follow the song; click a line to jump to it. On Mac they show beside the turntable and on the lock screen when **Show lyrics** is on. Demo songs do not load lyrics.
- **Mac playback.** When the Spotify for Mac app is open, Record Player reads and controls it directly. Without it, Record Player uses the Spotify Web API. If another device holds the Spotify session (for example, an iPhone sending audio over AirPlay), Record Player asks Spotify to resume there instead of starting playback on the Mac. A playback problem shows a message; it does not move playback to the Mac without asking.
- **Mac lock screen player.** In **Settings > Lock Screen**, turn **Show player on lock screen** on or off, choose the display, or choose **Preview on Desktop**. The player shows the turntable, track details, controls, Up Next, and lyrics above the lock screen. On the main display, hover the bottom centre of the screen to show the "Hover here to unlock" pill; hovering it opens the password field through a cutout. Move the pointer away to hide the cutout so the player works again. Other displays show the player without the unlock prompt. This uses a private macOS window level (SkyLight) that macOS updates can change; turn the setting off if an update breaks it.
- **Menu bar.** The Mac app's menu bar item has play, pause, previous, next, Show Lyrics, Lock Screen Player, Open Record Player, Settings, and Quit.
- **Keep awake and login.** On iPhone, **Keep Screen Awake** stops the screen from sleeping while Record Player is open. On Mac, **Keep display awake** stops the display from sleeping while Record Player is open, including on the lock screen; you can still put the Mac to sleep from the Apple menu. **Start at login** opens Record Player when you log in.
- **Diagnostics.** Settings includes non-sensitive connection diagnostics that can be copied for troubleshooting.

## Releases

Releases are manual — nothing builds on a plain commit:

```bash
gh workflow run build.yml -f publish_release=false                          # build and test only, no release
gh workflow run build.yml -f publish_release=true -f release_type=patch    # bug fixes:      x.x.1
gh workflow run build.yml -f publish_release=true -f release_type=minor    # small features: x.1.x
gh workflow run build.yml -f publish_release=true -f release_type=major    # large features: 1.x.x
```

Or open the **Actions** tab, choose *build* → **Run workflow**, and pick the release type. Pushing a tag that starts with `v` (`git tag v1.1.0 && git push --tags`) runs the same workflow and publishes that exact version.

The **Run workflow** button and `gh workflow run build.yml` need the workflow file on the default branch (`main`).

| `release_type` | Use it for | From `v1.0.0` |
|---|---|---|
| `patch` (default) | Bug fixes and other small changes | `v1.0.1` |
| `minor` | Slightly larger updates: UI work, new small features | `v1.1.0` |
| `major` | Large features, overhauls | `v2.0.0` |
| `auto` | Use the `VERSION` file when it is higher than a patch bump, else patch | `VERSION=1.1.0` → `v1.1.0` |

The workflow runs on `macos-latest` and:

1. plans the version from the latest release and `release_type`, or from the pushed tag, and writes it to `VERSION`;
2. prints the Xcode, Swift, and SDK versions;
3. runs the Mac tests (`RecordPlayerMac` scheme);
4. builds the unsigned iPhone IPA (`./scripts/build_ios.sh`) and the Mac app and DMG (`./scripts/build_mac.sh`);
5. uploads both files as build artifacts;
6. when publishing, creates or updates a release with both files, their checksums, and a changelog generated from the commits since the last release.

The iPhone tests (`RecordPlayer` scheme) are not run in CI because the Simulator on the GitHub runner kept stopping them mid-run. Run them locally in Xcode on an iPhone or Simulator (**Product > Test**) before a release.

When a release will be published, the chosen version is written to `VERSION` before the build and passed to both apps, so the app version, the file names, and the release tag all match. A build-only run uses the `VERSION` already in the repo.

Release assets are `RecordPlayer-Mac-<version>.dmg` and `RecordPlayer-<version>-unsigned.ipa`. Preview a release without publishing it:

```bash
python3 scripts/make_release.py --bump minor --dry-run
python3 scripts/make_release.py --tag v1.1.0 --dry-run
```

Without `--bump` or `--tag`, the script uses `auto`: the higher of a patch bump on the last tag and the `VERSION` file. Edit `VERSION` to skip ahead.

## Troubleshooting

| Problem | Fix |
| --- | --- |
| Login works, but playback does not connect | Confirm Spotify is installed, open, and signed in with the same Premium account. |
| Redirect error | The dashboard redirect URI must exactly match `record-player-login://spotify-callback`. |
| Development-mode authorization error | Add the Spotify account to the app's allowed users in the dashboard. |
| Xcode cannot sign the iPhone app | Choose your Apple ID team and allow Xcode to manage signing. |
| Sideloadly Apple ID error | Sign in at [appleid.apple.com](https://appleid.apple.com) once, then try again. |
| Mac: Gatekeeper will not open the app | Right-click the app and choose **Open**, or run `xattr -dr com.apple.quarantine /Applications/RecordPlayer.app`. |
| Mac: Record Player cannot control Spotify | Allow Record Player in **System Settings > Privacy & Security > Automation**. In **Settings > Spotify**, use **Open Automation Settings** or **Try Again**. |
| Mac: Lock screen player does not show | Check **Settings > Lock Screen** and try **Preview on Desktop**. The player uses a private macOS window level that macOS updates can change. |
| Mac: The unlock pill is missing | The "Hover here to unlock" pill shows only on the main display. Other displays show the player without it. |

## Out of scope

Spotify-wide search, Spotify Connect device selection, queue reordering, queue additions, and library editing are intentionally outside the current scope.
