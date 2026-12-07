# Notes for working on Telly FM

Public, downloadable successor of the private "Music Radio" (radio.py on the Mac mini, retired 2026-12-06). Telly FM must not depend on anything personal (paths, drives, hosts).

## Layout
- `main.swift` menu bar app, link row (click = copy), `--selftest`, `--previews <dir> [video]` (sample frames of each look; README screenshots come from it).
- `Library.swift` playlists via iTunesLibrary (read-only, no Music scripting): skips built-in lists, folders, DRM and cloud-only songs. Stable shuffle per playlist name, wall-clock position (epoch 1_700_000_000). `TELLYFM_FOLDER=<dir>` = dev channels from subfolders of audio files (the MacBook's Music library has no real songs).
- `Stream.swift` one channel live: AVAssetReader audio (48 kHz float, Sound Check gain) + a Screen per song -> one AVAssetWriter in HLS mode (fMP4, 1 s segments, kept in memory, 48 s window). One writer for the whole stream = gapless, no discontinuities to number. 16 s ahead of real time. Stops 90 s after the last request.
- `Screen.swift` Cover Stack (port of music-radio screen.swift) + shared drawing helpers. `Screens.swift` Centered / Side by Side (CardScreen) and Your Video (VideoScreen + VideoLoop on the wall clock).
- `Prefs.swift` settings in UserDefaults (default look + text switches, per-channel look/video). Read at every song start.
- `SettingsView.swift` settings window per HIG settings.md: NSTabViewController toolbar panes (Look, Channels, General), title = pane, last pane restored, no minimise/zoom. Previews are TVMock sketches (SwiftUI shapes). Channels detail = header (LogoTile, number, songs, TVMock) + Group_/FormRow groups On the TV (Show on TV, Channel name) and Appearance (Look = layouts only, Your video switch + separate Choose… button, Logo). Per-channel channel name = `ChannelPrefs.channelName` (nil = follow `Style.channelName`, applied in `Settings.style(for:)`; switching it to the default's value sets nil). Check the real window: `TELLYFM_FOLDER=<dir> TELLYFM_PORT=8177 TELLYFM_OPEN_SETTINGS=1 <binary>`; it shares the real app's UserDefaults, so `defaults export com.hertn.tellyfm` first and import after.
- `Prefs.swift` Settings/Style decode every key optionally: add new settings with a default there, old saved settings keep loading.
- `Radio.swift` channel list, streams, HTTP routes (/playlist.m3u, /epg.xml, /logo/<slug>.png, /ch/<slug>/index.m3u8|init.mp4|<n>.m4s), IOPM assertions while streaming. `Server.swift` NWListener HTTP on 8077+ (TELLYFM_PORT), Bonjour `_http._tcp` (wakes a sleeping Mac).

## Lessons
- The encode thread needs an autorelease pool per frame, or CI/CV objects pile up (2.4 GB in a minute).
- Never redraw a full-frame CG layer per frame for something that moves (the progress bar): GPU sprites instead. 40 ms -> 14 ms a frame on the 2012 MacBook.
- `assert` is compiled out with -O: the selftest uses `precondition`.

## Test
`./build.sh` (selftest). Live: `TELLYFM_FOLDER=<dir> TELLYFM_PORT=8177 <binary>`, then `ffmpeg -i http://localhost:8177/ch/<slug>/index.m3u8 -t 30 -c copy x.mp4` and `silencedetect` for gaps. `TELLYFM_DEBUG=1` logs render/append times.

## Added later (2026-12-06)
- `Band.swift` the Your Video strip (port of Music Radio's band.swift). `Composite.swift` Metal pass that lays the cached strip/tag overlay over decoded 1080p 4:2:0 video frames (Core Image fallback for other sizes). `Logos.swift` channel logos: Phosphor Fill font + `phosphor-icons.tsv` (all icons with Phosphor's tags) in Resources, automatic icon from the playlist name, per-channel icon/colour/own picture. `Updater.swift` GitHub releases check.
- CPU lessons: never feed Core Image a CGImage-backed image per frame (it re-uploads to the GPU every time): keep stills in IOSurface buffers (`gpuImage`, `Canvas`). Don't send unchanged frames to the encoder (Stream skips them, one per second kept). AAC encoder quality low: ~2.5 points less CPU, inaudible at 256 kbps.
- One instance only (a second launch shows the first one's Settings). Settings window height = General pane's fitting height.
- Screenshots: `--previews <dir> <video>` with the made-up songs in Previews.swift (sampleShows); video = Wikimedia "Fantastic fireplace" (CC BY 3.0), credited in README and site. Settings shots = window captures of a test copy run with `TELLYFM_FOLDER`.
