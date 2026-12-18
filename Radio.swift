// The station: channel list (reloaded from Music hourly or on demand), running streams, and everything the TV asks for
// over HTTP: /playlist.m3u (channels, grouped by Music folder), /epg.xml, /logo/<slug>.png, /ch/<slug>/... (HLS).
import CoreText
import Foundation
import IOKit.pwr_mgt
import ImageIO
import UniformTypeIdentifiers

final class Radio {
    private let lock = NSLock()
    private var channels: [String: Channel] = [:]
    private var streams: [String: Stream] = [:]
    private var logos: [String: (version: String, png: Data?)] = [:]   // one per channel, the current version
    private var awake: [IOPMAssertionID] = []
    private(set) var lastError: String?
    private(set) var reloading = false
    var changed: () -> Void = {}   // called (any thread) when channels or playing streams change

    /// the channels the TV sees (hidden ones left out)
    var channelList: [Channel] { let h = Prefs.shared.settings.hidden; return allChannels.filter { !h.contains($0.slug) } }
    /// every playlist channel, hidden ones too (for Settings)
    var allChannels: [Channel] {
        lock.lock(); defer { lock.unlock() }
        let s = Prefs.shared.settings
        return ordered(Array(channels.values), s.order, sort: s.sort, byFolder: s.byFolder, folders: s.folderOrder)
    }
    var playing: [(slug: String, channel: String, track: Track?)] {
        lock.lock(); defer { lock.unlock() }
        return streams.values.filter(\.watched).map { ($0.slug, $0.channelName, $0.nowPlaying) }.sorted { $0.channel < $1.channel }
    }
    func skip(_ slug: String) { lock.lock(); let s = streams[slug]; lock.unlock(); s?.skip() }

    func reload() {
        lock.lock()
        if reloading { lock.unlock(); return }
        reloading = true; lock.unlock(); changed()
        let result: Result<[Channel], Error>
        if let dir = ProcessInfo.processInfo.environment["TELLYFM_FOLDER"] { result = .success(readFolder(dir)) }
        else { result = Result { try readLibrary() } }
        lock.lock()
        switch result {
        case .success(let list): channels = Dictionary(list.map { ($0.slug, $0) }, uniquingKeysWith: { a, _ in a }); lastError = nil
        case .failure(let e): lastError = e.localizedDescription
        }
        reloading = false
        lock.unlock()
        if case .failure(let e) = result { log("library: \(e.localizedDescription)") } else { log("\(channels.count) channels") }
        changed()
    }

    private func stream(_ slug: String, start: Bool) -> Stream? {
        lock.lock(); defer { lock.unlock() }
        if let s = streams[slug], s.touch() { return s }   // a stopping stream is replaced, not reused
        guard start, let ch = channels[slug], !Prefs.shared.settings.hidden.contains(slug) else { return nil }
        let s = Stream(ch) { [weak self] in self?.lock.lock(); defer { self?.lock.unlock() }; return self?.channels[slug] }
        s.onStop = { [weak self, weak s] in
            guard let self = self else { return }
            self.lock.lock()
            if self.streams[slug] === s { self.streams[slug] = nil }
            self.lock.unlock()
            self.updateAwake(); self.changed()
        }
        streams[slug] = s
        s.start()
        DispatchQueue.global().async { self.updateAwake(); self.changed() }
        return s
    }

    /// Keeps the Mac from sleeping while anyone listens (also through a "dark wake" when the TV's request woke it);
    /// it may sleep again once every channel has stopped.
    func updateAwake() {
        lock.lock(); defer { lock.unlock() }
        if streams.isEmpty || !Prefs.shared.settings.keepAwake {
            awake.forEach { IOPMAssertionRelease($0) }; awake = []
        } else if awake.isEmpty {
            for type in [kIOPMAssertionTypePreventSystemSleep, kIOPMAssertionTypePreventUserIdleSystemSleep] {
                var id = IOPMAssertionID(0)
                if IOPMAssertionCreateWithName(type as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), "Telly FM is streaming" as CFString, &id) == kIOReturnSuccess { awake.append(id) }
            }
            var u = IOPMAssertionID(0)  // turns a dark wake into a full one; expires by itself
            IOPMAssertionDeclareUserActivity("Telly FM tuned in" as CFString, kIOPMUserActiveLocal, &u)
        }
    }

    // MARK: HTTP

    func handle(_ path: String, host: String, client: String = "?") -> HTTPResponse {
        if path == "/" || path == "/playlist.m3u" {
            var out = ["#EXTM3U url-tvg=\"http://\(host)/epg.xml\""]
            for (n, c) in channelList.enumerated() {
                out.append("#EXTINF:-1 tvg-id=\"tellyfm-\(c.slug)\" tvg-chno=\"\(n + 1)\" tvg-logo=\"http://\(host)/logo/\(c.slug).png?v=\(logoVersion(c))\" group-title=\"\(attr(c.group.isEmpty ? c.name : c.group))\",\(c.name)")
                out.append("http://\(host)/ch/\(c.slug)/index.m3u8")
            }
            return HTTPResponse(body: (out.joined(separator: "\n") + "\n").data(using: .utf8)!, type: "audio/x-mpegurl")
        }
        if path == "/epg.xml" {
            return HTTPResponse(body: epg(channelList).data(using: .utf8)!, type: "application/xml", cache: "max-age=3600")
        }
        let parts = path.split(separator: "/").map(String.init)
        if parts.count == 2, parts[0] == "logo", parts[1].hasSuffix(".png") {
            let s = String(parts[1].dropLast(4))
            lock.lock(); let ch = channels[s]; lock.unlock()
            guard let c = ch else { return .notFound }
            let v = logoVersion(c)
            lock.lock(); let hit = logos[s]; lock.unlock()
            var png = hit?.version == v ? hit?.png : nil
            if png == nil { png = channelLogo(c); lock.lock(); logos[s] = (v, png); lock.unlock() }
            return HTTPResponse(body: png ?? Data(), type: "image/png", cache: "max-age=86400")
        }
        if parts.count == 3, parts[0] == "ch" {
            guard let s = stream(parts[1], start: parts[2] == "index.m3u8") else { return .notFound }
            if parts[2] == "index.m3u8" {
                guard let p = s.ready() else {
                    return s.hasStopped ? HTTPResponse(status: "404 Not Found", body: Data("channel can't play\n".utf8), type: "text/plain")
                                        : HTTPResponse(status: "503 Service Unavailable", body: Data("starting\n".utf8), type: "text/plain")
                }
                return HTTPResponse(body: p.data(using: .utf8)!, type: "application/vnd.apple.mpegurl")
            }
            if parts[2] == "init.mp4", let d = s.initData() { return HTTPResponse(body: d, type: "video/mp4", cache: "max-age=3600") }
            if parts[2].hasSuffix(".m4s"), let n = Int(parts[2].dropLast(4)), let d = s.segment(n, client: client) {
                return HTTPResponse(body: d, type: "video/iso.segment", cache: "max-age=60")
            }
            return HTTPResponse(status: "404 Not Found", body: Data("gone\n".utf8), type: "text/plain")
        }
        return .notFound
    }
}

func attr(_ s: String) -> String { s.replacingOccurrences(of: "\"", with: "'").replacingOccurrences(of: ",", with: " ") }
func xml(_ s: String) -> String {
    s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
}

/// XMLTV guide: one 3-hour block per channel named after it, so the TV's guide is not empty
func epg(_ chans: [Channel], now: Date = Date()) -> String {
    var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
    let hour = cal.dateInterval(of: .hour, for: now)!.start
    let start = hour.addingTimeInterval(-Double(cal.component(.hour, from: hour) % 3 + 24) * 3600)
    let f = DateFormatter(); f.dateFormat = "yyyyMMddHHmmss '+0000'"; f.timeZone = cal.timeZone; f.locale = Locale(identifier: "en_US_POSIX")
    var out = ["<?xml version=\"1.0\" encoding=\"UTF-8\"?>", "<tv generator-info-name=\"Telly FM\">"]
    for c in chans { out.append("<channel id=\"tellyfm-\(c.slug)\"><display-name>\(xml(c.name))</display-name></channel>") }
    for c in chans {
        let title = xml("\(c.name) Radio"), desc = xml("Non-stop music from your \(c.name) playlist, \(c.tracks.count) songs.")
        for k in 0..<32 {  // yesterday to three days ahead
            let a = start.addingTimeInterval(Double(k) * 3 * 3600)
            out.append("<programme start=\"\(f.string(from: a))\" stop=\"\(f.string(from: a.addingTimeInterval(3 * 3600)))\" channel=\"tellyfm-\(c.slug)\">"
                       + "<title>\(title)</title><desc>\(desc)</desc><category>Music</category></programme>")
        }
    }
    out.append("</tv>")
    return out.joined(separator: "\n") + "\n"
}

/// channels sorted for the TV. Custom = the user's order, channels not in it yet (new playlists) after it by name.
/// `byFolder` keeps each folder's playlists together, folders in the user's `folders` order, then playlists outside
/// any folder, then the other folders by name; the chosen sort inside each
func ordered(_ chans: [Channel], _ order: [String], sort: ChannelSort = .custom, byFolder: Bool = false, folders: [String] = []) -> [Channel] {
    let rank = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
    let frank = Dictionary(folders.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
    func folder(_ c: Channel) -> (Int, String) { (frank[c.group] ?? (c.group.isEmpty ? Int.max - 1 : Int.max), c.group.lowercased()) }
    func byName(_ a: Channel, _ b: Channel) -> Bool { a.name.localizedStandardCompare(b.name) == .orderedAscending }
    return chans.sorted { x, y in
        if byFolder && folder(x) != folder(y) { return folder(x) < folder(y) }
        switch sort {
        case .custom:
            let a = rank[x.slug] ?? Int.max, b = rank[y.slug] ?? Int.max
            if a != b { return a < b }
            if folder(x) != folder(y) { return folder(x) < folder(y) }
        case .az: break
        case .za: return byName(y, x)
        case .most: if x.tracks.count != y.tracks.count { return x.tracks.count > y.tracks.count }
        case .fewest: if x.tracks.count != y.tracks.count { return x.tracks.count < y.tracks.count }
        }
        return byName(x, y)
    }
}
