// Telly FM: your Apple Music playlists as live radio channels for your TV. Menu bar app; the TV (LiteTV, VLC, any
// IPTV player) opens http://<this Mac>:<port>/playlist.m3u.
//   TellyFM --selftest   checks the pure parts (playlist position, shuffle, playlists, guide, logo)
import AppKit
import SwiftUI

final class App: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let radio = Radio()
    lazy var server = Server { [radio] path, host, client in radio.handle(path, host: host, client: client) }
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let menu = NSMenu()

    var link: String { "http://\(localIP() ?? "localhost"):\(server.port)/playlist.m3u" }

    func applicationDidFinishLaunching(_ n: Notification) {
        item.button?.image = menuBarMark()
        menu.delegate = self
        item.menu = menu
        radio.changed = { [weak self] in DispatchQueue.main.async { self?.update() } }
        server.onReady = { [weak self] in DispatchQueue.main.async { self?.update() } }
        server.start(first: UInt16(clamping: ProcessInfo.processInfo.environment["TELLYFM_PORT"].flatMap(Int.init) ?? Prefs.shared.settings.port))
        updater.start()
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(settings), name: showNote, object: nil)
        // same skip from outside the menu (scripts, Shortcuts): object = channel slug
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.hertn.tellyfm.skip"), object: nil, queue: nil) { [radio] n in
            if let slug = n.object as? String { radio.skip(slug) }
        }
        DispatchQueue.global().async { [radio] in
            while true { radio.reload(); Thread.sleep(forTimeInterval: 3600) }  // pick up playlist changes made in Music
        }
        if ProcessInfo.processInfo.environment["TELLYFM_OPEN_SETTINGS"] != nil {  // dev: design checks of the real window
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.settings() }
        }
    }

    func menuNeedsUpdate(_ m: NSMenu) { build() }
    func update() { item.button?.appearsDisabled = radio.channelList.isEmpty; if menu.highlightedItem == nil { build() } }

    func build() {
        menu.removeAllItems()
        let chans = radio.channelList
        let head = radio.reloading && chans.isEmpty ? "Reading your Music library…"
            : radio.lastError.map { "Can't read Music: \($0)" } ?? "\(chans.count) channel\(chans.count == 1 ? "" : "s")"
        menu.addItem(disabled("Telly FM — " + head))
        if server.port > 0 {
            let i = NSMenuItem(); i.view = LinkItemView(link) { [weak self] in self?.copyLink() }
            menu.addItem(i)
        } else { menu.addItem(disabled("Starting…")) }
        menu.addItem(.separator())
        let playing = radio.playing
        if playing.isEmpty { menu.addItem(disabled("Nobody tuned in")) }
        for p in playing {
            let song = p.track.map { $0.artist.isEmpty ? $0.title : "\($0.title) — \($0.artist)" } ?? "starting"
            menu.addItem(disabled("▶︎ \(p.channel): \(song)"))
            let k = menu.addItem(withTitle: playing.count == 1 ? "Skip Song" : "Skip Song on \(p.channel)", action: #selector(skip(_:)), keyEquivalent: "")
            k.target = self; k.representedObject = p.slug
            k.image = NSImage(systemSymbolName: "forward.fill", accessibilityDescription: nil)
        }
        menu.addItem(.separator())
        let r = menu.addItem(withTitle: radio.reloading ? "Reading Playlists…" : "Reload Playlists", action: radio.reloading ? nil : #selector(reload), keyEquivalent: "r")
        r.target = self
        menu.addItem(withTitle: "Settings…", action: #selector(settings), keyEquivalent: ",").target = self
        menu.addItem(withTitle: "Check for Updates…", action: #selector(Updater.check(_:)), keyEquivalent: "").target = updater
        menu.addItem(withTitle: "Quit Telly FM", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }
    func disabled(_ s: String) -> NSMenuItem { let i = NSMenuItem(title: s, action: nil, keyEquivalent: ""); i.isEnabled = false; return i }

    @objc func copyLink() { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(link, forType: .string) }
    lazy var settingsModel: SettingsModel = {
        let m = SettingsModel(radio: radio)
        m.link = { [weak self] in self?.link ?? "" }
        m.onPort = { [weak self] p in self?.server.stop(); self?.server.start(first: UInt16(clamping: p)) }
        // the window shows the link (port known only once the server is ready) and the channel list (changes on reload)
        let ready = server.onReady, changed = radio.changed
        server.onReady = { [weak m] in ready(); DispatchQueue.main.async { m?.objectWillChange.send() } }
        radio.changed = { [weak m] in changed(); DispatchQueue.main.async { m?.refreshChannels() } }
        return m
    }()
    @objc func settings() { SettingsWindow.show(settingsModel) }
    @objc func skip(_ sender: NSMenuItem) { if let slug = sender.representedObject as? String { radio.skip(slug) } }
    @objc func reload() { DispatchQueue.global().async { [radio] in radio.reload() } }
}

/// The playlist link as a menu row: click it to copy; a copy icon sits where a shortcut would.
final class LinkItemView: NSView {
    let label: NSTextField, icon: NSImageView, onClick: () -> Void

    init(_ link: String, onClick: @escaping () -> Void) {
        self.onClick = onClick
        label = NSTextField(labelWithString: link); label.font = .menuFont(ofSize: 0)
        icon = NSImageView(image: NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: "Copy")!)
        icon.symbolConfiguration = .init(pointSize: 12, weight: .regular)
        let w = max(260, label.intrinsicContentSize.width + 14 + 36 + 22)
        super.init(frame: NSRect(x: 0, y: 0, width: w, height: 22))
        label.frame = NSRect(x: 14, y: 3, width: label.intrinsicContentSize.width, height: 16)
        icon.frame = NSRect(x: w - 34, y: 3, width: 16, height: 16)
        icon.autoresizingMask = [.minXMargin]
        addSubview(label); addSubview(icon)
        setAccessibilityRole(.menuItem); setAccessibilityLabel("Copy playlist link \(link)")
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let on = enclosingMenuItem?.isHighlighted == true
        if on {
            NSColor.selectedContentBackgroundColor.setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 5, dy: 0), xRadius: 4, yRadius: 4).fill()
        }
        label.textColor = on ? .selectedMenuItemTextColor : .labelColor
        icon.contentTintColor = on ? .selectedMenuItemTextColor : .secondaryLabelColor
    }
    override func mouseUp(with event: NSEvent) {
        onClick()
        enclosingMenuItem?.menu?.cancelTracking()
    }
}

func selftest() {
    func t(_ s: String, _ sec: Double) -> Track { Track(url: URL(fileURLWithPath: "/x/\(s)"), seconds: sec, title: s, artist: "", gain: 1, art: { nil }) }
    let tracks = [t("a", 10), t("b", 5), t("c", 20)]
    precondition(position(tracks, now: radioEpoch) == (0, 0))
    precondition(position(tracks, now: radioEpoch + 12) == (1, 2))
    precondition(position(tracks, now: radioEpoch + 35 + 16) == (2, 1))
    let s1 = stableShuffle(Array(0..<50), seed: "80s"), s2 = stableShuffle(Array(0..<50), seed: "80s")
    precondition(s1 == s2 && s1 != Array(0..<50) && s1.sorted() == Array(0..<50))
    precondition(slug("Rock & Roll!") == "rock-roll" && slug("Pühi") == "puhi" && slug("★") == "playlist")
    precondition(abs(soundCheckGain(1000) - 1) < 0.001 && soundCheckGain(0) == 1 && soundCheckGain(10) < 2.01)
    let now = Date(), songs = (0..<100).map { n -> Track in var x = t("\(n)", 1); x.added = now.addingTimeInterval(n < 5 ? -86400 : -30 * 86400); return x }
    let o = radioOrder(songs, seed: "xmas", now: now)
    precondition(o.count == 100 + 5 * (recentBoost - 1) && Set(o.map(\.url)).count == 100)
    precondition(o.filter { $0.title == "2" }.count == recentBoost && o.filter { $0.title == "50" }.count == 1)
    precondition(radioOrder(songs, seed: "xmas", now: now).map(\.url) == o.map(\.url))
    precondition(radioOrder(songs, seed: "xmas", now: now.addingTimeInterval(86400)).map(\.url) != o.map(\.url))
    precondition(radioOrder(songs, seed: "xmas", now: now.addingTimeInterval(10 * 86400)).count == 100)
    // smart shuffle: 10 songs by one artist in 100 never sit closer than 5 apart, nothing lost
    let mix = (0..<100).map { n -> Track in var x = t("\(n)", 1); x = Track(url: x.url, seconds: 1, title: "\(n)", artist: n < 10 ? "Handel" : "a\(n)", gain: 1, art: { nil }); return x }
    let sp = spread(stableShuffle(mix, seed: "s"), seed: "s"), hp = sp.indices.filter { sp[$0].artist == "Handel" }
    precondition(Set(sp.map(\.url)).count == 100 && zip(hp.dropFirst(), hp).allSatisfy { $0 - $1 >= 5 })
    // covers under other titles count as one song; recording notes in brackets do not
    precondition(songNames("Sleep in Heavenly Peace (Silent Night)").contains("silent night")
        && songNames("Silent Night, Holy Night").contains("silent night")
        && !songNames("Silent Night (live) (remastered 2024)").contains("live")
        && songNames("Silent Night (live) (remastered 2024)").contains("silent night"))
    let ch = Channel(name: "X & Y", slug: "x-y", group: "", tracks: tracks)
    let g = epg([ch])
    precondition(g.components(separatedBy: "<programme").count == 33 && g.contains("X &amp; Y Radio"))
    let p = mediaPlaylist([(5, 2.0), (6, 2.04)])
    precondition(p.contains("#EXT-X-MEDIA-SEQUENCE:5") && p.contains("#EXTINF:2.040,\n6.m4s") && p.contains("TARGETDURATION:2"))
    precondition((channelLogo(Channel(name: "80s", slug: "80s", group: "", tracks: []))?.count ?? 0) > 1000)
    for (n, want) in [("80s Hits", "cassette-tape"), ("Christmas Rock", "tree-evergreen"), ("Eurodance", "disco-ball"), ("Hip Hop", "microphone-stage"),
                      ("Trap", "music-notes"), ("Carols", "music-notes"), ("New Year's Eve", "champagne"), ("Lo-Fi Beats", "headphones"), ("Eesti Pop", "music-notes")] {
        precondition(autoIcon(n).id == want, "autoIcon(\(n)) = \(autoIcon(n).id)")
    }
    precondition(allIcons.count > 1000 && searchIcons("guitar").first?.id == "guitar" && searchIcons("christmas").first?.id == "tree-evergreen")
    precondition(hexString(hexColour("#D9725F")!) == "#D9725F" && hexColour("red") == nil)
    // per-channel channel name: nil follows the default, true/false overrides it; old settings without the key still load
    var st = Settings(); st.channels["a"] = ChannelPrefs(channelName: false); st.channels["b"] = ChannelPrefs(channelName: true)
    precondition(st.style(for: "a").channelName == false && st.style(for: "c").channelName == true)
    st.style.channelName = false
    precondition(st.style(for: "b").channelName == true && st.style(for: "c").channelName == false)
    precondition((try? JSONDecoder().decode(ChannelPrefs.self, from: Data(#"{"look":"side"}"#.utf8)))?.channelName == nil)
    // channel order: the user's order first, new channels after in the default order
    let mk = { (n: String, g: String) in Channel(name: n, slug: slug(n), group: g, tracks: []) }
    let list = [mk("Rock", ""), mk("80s", ""), mk("Xmas", "Holidays"), mk("Jazz", "")]
    precondition(ordered(list, []).map(\.name) == ["80s", "Jazz", "Rock", "Xmas"])
    precondition(ordered(list, [slug("Xmas"), slug("Rock"), "gone"]).map(\.name) == ["Xmas", "Rock", "80s", "Jazz"])
    precondition(ordered(list, [slug("Xmas"), slug("Rock")], byFolder: true).map(\.name) == ["Rock", "80s", "Jazz", "Xmas"])
    precondition(ordered(list, [slug("Xmas")], sort: .za).map(\.name) == ["Xmas", "Rock", "Jazz", "80s"])
    precondition(ordered(list, [], sort: .za, byFolder: true).map(\.name) == ["Rock", "Jazz", "80s", "Xmas"])
    precondition(ordered(list, [], byFolder: true, folders: ["Holidays"]).map(\.name) == ["Xmas", "80s", "Jazz", "Rock"])
    precondition(Updater.newer("0.10", than: "0.9") && Updater.newer("1.0", than: "0.9.9") && !Updater.newer("0.1", than: "0.1.0"))
    print("selftest ok")
}

if CommandLine.arguments.contains("--selftest") { selftest(); exit(0) }
// TellyFM --previews <dir> [video]: sample frames of every look as PNGs (checks, README pictures)
if let k = CommandLine.arguments.firstIndex(of: "--previews"), CommandLine.arguments.count > k + 1 {
    let dir = URL(fileURLWithPath: CommandLine.arguments[k + 1])
    let video = CommandLine.arguments.count > k + 2 ? URL(fileURLWithPath: CommandLine.arguments[k + 2]) : nil
    for look in Look.allCases {
        let show = sampleShows[look]!
        if let img = previewImage(look, Style(), show.now, show.next, channel: show.channel, video: video, width: 1920),
           let tiff = img.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            try? png.write(to: dir.appendingPathComponent("\(look.rawValue).png"))
        }
    }
    exit(0)
}

// one Telly FM at a time (two would fight over the port and the menu bar): opening it again shows the running
// one's Settings instead
let showNote = Notification.Name("com.hertn.tellyfm.show")
if let id = Bundle.main.bundleIdentifier,
   NSRunningApplication.runningApplications(withBundleIdentifier: id).contains(where: { $0.processIdentifier != getpid() }) {
    DistributedNotificationCenter.default().postNotificationName(showNote, object: nil, userInfo: nil, deliverImmediately: true)
    exit(0)
}

let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()

/// the app icon's mark as a menu bar template image: drawn as vectors, so it is sharp at any screen scale
func menuBarMark() -> NSImage {
    let img = NSImage(size: NSSize(width: 20, height: 17), flipped: false) { _ in
        guard let c = NSGraphicsContext.current?.cgContext else { return false }
        let k: CGFloat = 17 / 75                     // the mark's 75-unit height fills the 17 pt
        c.scaleBy(x: k, y: k); c.translateBy(x: -6 + (20 / k - 88) / 2, y: -5)
        c.setFillColor(.black); drawMark(c)
        return true
    }
    img.isTemplate = true
    img.accessibilityDescription = "Telly FM"
    return img
}
