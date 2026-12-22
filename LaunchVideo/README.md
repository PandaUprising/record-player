# Record Player — Launch Film

An 18-second launch film for Record Player, directed with
[Cinetic Studio](https://github.com/Leonxlnx/cinetic) (v3, MIT).

**Watch:** 1920 × 1080, 60 fps, stereo, 18.0 s. The file is `RecordPlayer-Launch.mp4` in this folder (18 MB).

https://github.com/user-attachments/assets/9cf516db-bf46-4041-b1af-15ff122f84dc

## Photos

Six stills for READMEs and store pages, all 1920 × 1080 JPG, in `photos/`.

![Mac window and iPhone library side by side, with the line "Your library, on Mac and iPhone."](photos/hero.jpg?v=3)

| iPhone library | iPhone landscape player |
| :---: | :---: |
| ![iPhone library: Your Records](photos/iphone-library.jpg) | ![iPhone landscape player: Mirage in violet](photos/iphone-landscape.jpg?v=2) |

| Mac library window | Mac lock screen player |
| :---: | :---: |
| ![Mac library window: Blue Hours in teal](photos/mac-library.jpg?v=3) | ![Mac lock screen player: Afterglow in coral, unlock box open](photos/mac-lockscreen.jpg?v=3) |

![End card: app icon, name and tagline](photos/endcard.jpg)

All six are drawn from the same scene as the film. They are reconstructions,
not screen captures. `python film.py photos` rebuilds them. Embedded copy is
hidden in the photo versions except in `hero.jpg`, and the mouse cursor is
hidden in all six. They use the demo library, not live Spotify data.

## What it shows

| Time | Shot | Copy |
| --- | --- | --- |
| 0.0–2.4 s | The record spins up, the tonearm drops, the room glows in the app's colours | **Record Player** — Your Spotify library, on a turntable. |
| 2.4–5.1 s | Mac library window: click *Low Tide* in the sidebar; track, record label and room change from coral to teal | Browse your whole library. |
| 5.1–7.8 s | The Mac window steps aside for the iPhone library (*Your Records*); a tap, then the phone turns | Your library, on Mac and iPhone. |
| 7.8–11.4 s | iPhone landscape player: sleeve, spinning record, tonearm and the control bar; tap next and the room turns violet | Turn the phone. → The record fills the screen. |
| 11.4–15.6 s | Mac lock screen player: press Next (*Afterglow* — the room turns coral), then hover “Hover here to unlock” and the password cutout opens | It even takes over your lock screen. |
| 15.6–18.0 s | End card with the real app icon | **Record Player** — For Mac + iPhone |

**Visual rule:** the record's colour is pulled from the cover, and that colour
becomes the light of the whole frame. Every cut changes one thing in that
system — album, device, orientation, or screen.

**Cuts and music:** 100 BPM; cuts sit on beats (2.4, 7.8, 11.4, 15.6 s).
Sound: original synthesized score (warm electric keys, pad, bass, soft drums,
lead, vinyl crackle, needle drops, UI ticks, whooshes). Each colour change has
a bell chime and a whoosh: 3.3 s (coral → teal), 9.86 s (teal → violet),
12.86 s (violet → coral).

## What is real and what is drawn

- **Reconstruction, not screen capture.** The Mac window, iPhone library,
  iPhone landscape player and Mac lock screen player are drawn from code. They
  follow the layouts, copy and proportions in the app source
  (`RecordPlayer/Views/*`, `RecordPlayerMac/Views/MainWindowView.swift`,
  `RecordPlayerMac/Views/TurntableViews.swift`,
  `RecordPlayerMac/LockScreen/LockScreenView.swift`). That includes the plinth
  screws and speed label, the four option buttons (Shuffle, Repeat, Up Next,
  Lyrics), and the stacked "Hover here to unlock" pill. Buttons, cursor, taps
  and progress are staged for the film.
- **Demo content** (tracks, artists, playlists) comes from the app's
  `DemoCatalog`: *Afterglow* — The Night Lines (*Last Light*), *Blue Hours* —
  Mara Vale (*Low Tide*), *Half Awake* — Common Places (*Mirage*), plus
  *Night Drive*, *Slow Sunday*, *Friends on Aux*, *New Discoveries*. The lock
  screen shot switches from *Mirage* to *Last Light* so the colour rule plays
  once more on the third surface.
- The **app icon** in the end card is the real icon from the Xcode asset catalog.
- **Album covers and vinyl texture** are original artwork drawn by `covers.py`.
- **Score and sound effects** are original, synthesized by `score.py`. No
  third-party recordings. The music catalog in Cinetic was not used.

## Rebuild

Needs Python 3.10+, FFmpeg with libx264 and ffprobe on `PATH`, and:

```sh
python -m pip install numpy scipy skia-python uharfbuzz opencv-python-headless
```

Fonts: SF Pro and SF Pro Rounded from macOS (`/System/Library/Fonts/SFNS.ttf`,
`SFNSRounded.ttf`). They are used locally for the lettering and are not bundled.

`assets/` (covers, icon cut-out, vinyl, backdrops) and `audio/score.wav` are
build outputs and are not committed; the two scripts below make them.

```sh
python covers.py          # draws assets/ (covers, icon cut-out, vinyl, backdrops)
python score.py           # writes audio/score.wav
python film.py render     # composes out/picture.mp4 from film.py (H.264, CRF 15)
python film.py final      # muxes audio with measured loudness -> RecordPlayer-Launch.mp4
python film.py photos     # writes the six README stills to photos/
```

`tools/cinetic-studio/scripts/stage.py` is Cinetic Studio's render/mix
toolkit (MIT, from the Cinetic repository). `film.py` uses it for H.264
encoding and two-pass loudness normalization; everything else is local code.

Stills: `python film.py still 1.6 6.3 9.2`, contact sheet:
`python film.py sheet 0.5 3.0 8.6 12.5 17.0`.

## Credits

- Direction, render and mix workflow: **Cinetic Studio v3** by Leon Lin
  (MIT) — https://github.com/Leonxlnx/cinetic
- Record Player design and copy: the Record Player project
- Artwork, lettering, score and sound: original, generated by this folder

## Limits

- The reconstruction cannot show live Spotify data, artwork loading or real
  taps. No real account content appears in frame.
- The lyrics column and Settings are not shown. Demo songs have no lyrics
  lookup, so the film leaves the lyrics panel out.
- The film was reviewed as stills and contact sheets; no human listening check
  was possible here. Run the mix past your own ears before sharing.
