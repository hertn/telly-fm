<p align="center"><img src="docs/icon.png" alt="Telly FM icon" width="96" height="96"></p>

<h1 align="center">Telly FM</h1>

<p align="center"><b>A Mac app that turns your Apple Music playlists into radio stations on any TV.</b><br>Local song files only: Apple Music subscription songs can't play.</p>

<p align="center">
  <a href="https://github.com/hertn/telly-fm/releases/latest"><img src="https://img.shields.io/github/v/release/hertn/telly-fm?style=flat&amp;labelColor=15181e" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/macOS-12%2B%20·%20Intel%20%26%20Apple%20Silicon-blue?style=flat&amp;labelColor=15181e" alt="macOS 12 or later, Intel and Apple Silicon">
  <a href="https://github.com/hertn/telly-fm/blob/main/LICENSE"><img src="https://img.shields.io/github/license/hertn/telly-fm?style=flat&amp;labelColor=15181e&amp;color=blue" alt="License"></a>
  <a href="https://ko-fi.com/hertn"><img src="https://img.shields.io/badge/support-%E2%9D%A4%20Ko--fi-ff5e5b?style=flat&amp;labelColor=15181e&amp;logo=kofi&amp;logoColor=white" alt="Support on Ko-fi"></a>
</p>

Telly FM sits in your Mac's menu bar and turns every playlist in the Music app into a TV channel. Add one link to any IPTV player on your TV (LiteTV, VLC, TiviMate, …) and flip between your 80s, your Rock and your Christmas playlists like radio stations. Each channel is always "on air": tune in and it's mid-song, wherever the clock says the station is. The TV shows the album cover, the song and what's up next.

> **Local song files only.** Telly FM plays songs that are files on your Mac: MP3, AAC and Apple Lossless, imported CDs and iTunes Store purchases. Apple Music subscription songs can't play, because Apple only lets its own apps play them.

<p align="center"><img src="docs/screenshots/stack.jpg" alt="Cover Stack look on the TV: 80s Radio tag top left; now playing Neon Skyline by The Midnight Arcade with a progress bar and up next Cassette Hearts on the left; the pink album cover standing on the right with the next cover peeking out behind it" width="820"></p>

<table>
  <tr>
    <td><img src="docs/screenshots/centered.jpg" alt="Centered look: Chill Radio, the teal album cover in the middle with Paper Boats by Mira Vale, a progress bar and the up next line under it"></td>
    <td><img src="docs/screenshots/side.jpg" alt="Side by Side look: Summer Radio, the orange album cover on the left, Golden Hour by The Lanterns with progress bar and up next on the right"></td>
  </tr>
  <tr>
    <td align="center">Centered</td>
    <td align="center">Side by Side</td>
  </tr>
  <tr>
    <td><img src="docs/screenshots/video.jpg" alt="Your Video look: a crackling fireplace fills the screen, Christmas Radio tag top left, and a strip along the bottom with a small cover, Now Playing, Snow on the Rooftops by The Evergreens and a progress bar"></td>
    <td valign="middle">
      <b>Your Video</b><br>Pick any video file for a channel (a fireplace for Christmas, a beach for Summer) and it loops behind the songs, with the now-playing strip along the bottom.
    </td>
  </tr>
  <tr>
    <td><img src="docs/screenshots/settings-look.jpg" alt="Settings, Look tab on the Mac desktop: layout cards for Cover Stack, Centered and Side by Side, switches for channel name, progress bar and up next, background colour choice, and a sketch of the TV screen"></td>
    <td><img src="docs/screenshots/settings-logos.jpg" alt="Settings, Channels tab on the Mac desktop: channels grouped in folders with numbers, coloured icons and grab handles, and the logo picker open with a search field for 1,500 icons, a grid of suggested icons, Automatic and Choose Image"></td>
  </tr>
  <tr>
    <td align="center">Settings: the look</td>
    <td align="center">Settings: channels, order and logos</td>
  </tr>
</table>

<sub>Songs and covers in these pictures are made up. Fireplace video: "Fantastic fireplace" by free video library, <a href="https://commons.wikimedia.org/wiki/File:Fantastic-fireplace-fire-chimney-hearth-_background_-_texture_-_motion_graphics_-_free_video_library.webm">Wikimedia Commons</a>, CC BY 3.0.</sub>

## Features

- **Every playlist is a channel.** Smart playlists too. Playlists in a Music folder show up as one category on the TV.
- **Live, like radio.** A channel only runs while someone watches. It starts within a few seconds, from the spot the clock says it is at, so everyone in the house hears the same song.
- **Shuffles like a good DJ.** Each channel reshuffles once a day, new songs come up more often, and one artist, one album or covers of one song are kept apart. Skip a song from the menu.
- **Gapless.** Songs follow each other with no pause, at an even volume (Music's Sound Check levels).
- **Four looks.** Cover Stack, Centered, Side by Side, or your own video, set for all channels or channel by channel. Turn the channel name, progress bar, up next and the cover-coloured background on or off, and show or hide the channel name per channel.
- **See it before the TV does.** Settings shows a sketch of the TV screen that follows every change.
- **Your channels, your list.** Drag channels into the order you like or sort them by name or size (the TV numbers them that way), hide playlists you don't want on the TV, even out song volumes, pick the sound quality (320, 256 or 192 kbps), and choose whether the Mac stays awake while someone watches.
- **Logos and a TV guide.** Each channel gets a logo like a real channel's (an icon picked from the playlist name, in a warm colour, over the name) and fills the TV guide, so it looks at home next to regular channels. Search all 1,500 Phosphor icons, change the colour, or use your own PNG (or SVG on macOS 13 and later) in **Settings › Channels**.
- **Follows your library.** Change a playlist in Music and the channel picks it up within the hour (or click **Reload Playlists**).
- **Keeps itself current.** Telly FM checks GitHub for a new version once a day. One click downloads and installs the update, then Telly FM restarts by itself. Turn that off, or check by hand, in **Settings › General**.
- **Your Mac stays put.** It stays awake while someone listens and may sleep again when nobody does. A TV tuning in wakes a sleeping Mac.

## Install

1. Download `TellyFM-x.y.dmg` from [Releases](https://github.com/hertn/telly-fm/releases/latest) and open it.
2. Drag `Telly FM` onto the Applications folder in the window that opens.
3. The app is not notarized by Apple, so the first launch needs one extra step: right-click the app and choose **Open**. On macOS 15 and later, open it once, then go to **System Settings › Privacy & Security** and click **Open Anyway**.

If macOS still refuses, run this once in Terminal:

```sh
xattr -dr com.apple.quarantine "/Applications/Telly FM.app"
```

## Watch on your TV

1. Open Telly FM. A telly icon with a music note appears in the menu bar. Allow access to your media library when macOS asks.
2. Click the icon, then click the link (`http://…/playlist.m3u`) to copy it.
3. In your TV's IPTV app, add a playlist (M3U) and paste the link. The TV guide is found automatically.

The TV and the Mac need to be on the same home network.

## Good to know

- **Songs must be files on your Mac.** Your own MP3s, Apple Lossless and AAC files, CDs you imported and iTunes Store purchases all play. (Music itself can't add FLAC files: convert them to Apple Lossless first.) Apple Music subscription songs don't: they are locked to Apple's own apps, so Telly FM skips them, and songs that are only in the cloud too.
- **Music on an external or network drive?** The first time a channel plays a song from it, macOS asks whether Telly FM may access files on that drive. Click **Allow**, or the channel stays silent. Changed your mind? Turn it back on in **System Settings › Privacy & Security › Files & Folders › Telly FM**.
- **Change the look in Settings.** Click the icon › **Settings…** (⌘,). A change shows on the TV at the channel's next song.
- **Runs natively on Apple Silicon** (M1 to M4 and later) and on Intel Macs: one universal app, no Rosetta needed.
- **Light on the Mac.** Pictures are put together on the graphics chip and encoded by the Mac's video encoder: a watched channel uses about 3 to 6% of one CPU core on a Mac mini M4 (about 8% with a video behind it), and nothing at all while nobody watches.

## Build from source

Needs the Xcode command line tools.

```sh
./build.sh           # runs the selftest, builds a universal "Telly FM.app" into ~/Applications
./build.sh release   # also writes dist/TellyFM-<version>.dmg
```

## Support

Telly FM is free, with no ads. If you enjoy it, you can [buy me a coffee on Ko-fi](https://ko-fi.com/hertn).

## License

Telly FM is released under the [MIT License](LICENSE). Channel logo icons are from [Phosphor Icons](https://phosphoricons.com) (MIT).
