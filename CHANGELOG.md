# Changelog

## 1.2.1 (2026-12-19)

- **Updates install themselves.** When a new version is out, Telly FM shows what's new, downloads it with a progress bar and offers Install and Relaunch. No more dragging the app into Applications.

## 1.2 (2026-12-19)

- **Skip Song.** The menu has a Skip Song item for each channel someone is watching. The TV moves to the next song within a few seconds, with no drop, and the skip lasts through restarts.
- **Smarter shuffle.** Each channel reshuffles once a day. Songs added in the last five days come up more often. Songs by one artist, from one album, or covers of one song are spread apart, so the same singer or the same carol no longer comes round back to back.
- **TV stays in step.** A TV that fell behind could stay a song or more late without anyone noticing. The stream now keeps a shorter window and smaller buffer, so the TV stays close to live and Skip never cuts a song you haven't heard yet.

## 1.1.1 (2026-12-08)

- **No more lag after an hour.** The stream told the TV each second of audio was slightly longer than it really was. Over an hour or more the TV fell out of step and kept stalling until you changed channel. Long listening now stays smooth.
- About shows just the version number.

## 1.1 (2026-12-07)

- **Channel name per channel.** Each channel has its own Channel name switch, so you can hide the name on some channels and keep it on others. A channel whose switch matches the main one keeps following the main switch.
- **Tidier Channels settings.** The channel's logo, number and song count sit at the top with a small sketch of its TV screen. Below are two groups in the System Settings style: On the TV (Show on TV, Channel name) and Appearance (Look, Your video, Logo).
- **Your video is its own switch.** Look now lists only the layouts. Turn on Your video, then pick the file with Choose…. Turning it off goes back to the default look and keeps the file for next time.

## 1.0.2 (2026-12-06)

- Smoother backgrounds: the cover-coloured gradient no longer shows colour bands or steps on dark, tinted covers.

## 1.0.1 (2026-12-06)

- While Settings is open, Telly FM is a normal app: its own menu bar (Telly FM, Edit, Window) and a Dock icon. Copy, paste and select all now work in the logo search and port fields, and ⌘W, ⌘Q and ⌘H work. It goes back to the menu bar only when Settings closes.

## 1.0 (2026-12-06)

First release.

- **Every Apple Music playlist is a live TV channel.** One M3U link for any IPTV app, with channel numbers, logos and a TV guide. Playlists in a Music folder become one category. Smart playlists work too.
- **Live like radio.** Each channel runs on the clock: tune in and it's mid-song, the same song for everyone in the house. Gapless, at Sound Check levels.
- **Four looks:** Cover Stack, Centered, Side by Side, and Your Video (a video of your own loops behind the songs, with a now-playing strip that flips to the next song). Channel name, progress bar, up next and cover-coloured background can each be turned off. Set a look for all channels or per channel.
- **Settings with a live sketch of the TV screen** for every option.
- **Channels:** drag them into your own order, or sort by name or by number of songs, grouped by Music folder or not. Move folders too, fold them open and shut, hide channels from the TV.
- **Logos like real channels:** a see-through logo with an icon in a warm colour over the channel name, picked from the playlist name. Pick another icon from 1,500 (with search), change its colour, or use your own PNG or SVG.
- **Sound quality:** 320, 256 (default) or 192 kbps AAC.
- **Light on the Mac:** about 3 to 6% of one CPU core per watched channel on a Mac mini M4, about 8% with a video. Nothing runs while nobody watches.
- **Keeps the Mac awake** while someone watches (the screen can still turn off), and a TV tuning in wakes a sleeping Mac.
- **Checks for updates** on GitHub at launch and once a day, or by hand.
- Universal app for Apple Silicon and Intel, macOS 12 or later.
