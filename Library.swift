// Channels from the Apple Music library: one channel per playlist (smart ones too), grouped by the Music folder it
// sits in. Read through Apple's iTunesLibrary framework (read-only; no scripting of Music, no library XML needed).
import AVFoundation
import Foundation
import ImageIO
import iTunesLibrary

struct Track {
    let url: URL
    let seconds: Double
    let title: String, artist: String
    let gain: Float              // Sound Check level from Music, as a sample multiplier
    var added: Date? = nil       // when it was added to Music (recent songs come up more often)
    var album: String = ""       // only to keep songs from one album apart
    let art: () -> CGImage?      // embedded or library artwork, loaded only when the song comes up
}

struct Channel {
    let name: String, slug: String, group: String
    let tracks: [Track]          // each song once
    let order: [Track]           // what the radio plays, looped on the clock (recent songs more than once)
    init(name: String, slug: String, group: String, tracks: [Track], order: [Track]? = nil) {
        self.name = name; self.slug = slug; self.group = group; self.tracks = tracks; self.order = order ?? tracks
    }
}

let recentDays = 5.0, recentBoost = 4   // songs added in the last 5 days come up 4 times as often

/// The whole playlist shuffled afresh each day (same order on every Mac that day). Songs added to Music in the last
/// `recentDays` days are also mixed into each of the other `recentBoost - 1` stretches of the loop, so they play
/// `recentBoost` times per loop, spread out, until they are no longer new.
func radioOrder(_ tracks: [Track], seed: String, now: Date = Date()) -> [Track] {
    let day = "\(seed) \(Int(now.timeIntervalSince1970 / 86400))"
    let base = stableShuffle(tracks, seed: day)
    let new = tracks.filter { ($0.added ?? .distantPast) > now.addingTimeInterval(-recentDays * 86400) }
    guard !new.isEmpty, new.count < tracks.count else { return spread(base, seed: day) }  // nothing new, or everything is
    var out = Array(base[0..<base.count / recentBoost])
    for c in 1..<recentBoost {
        out += stableShuffle(Array(base[c * base.count / recentBoost..<(c + 1) * base.count / recentBoost]) + new, seed: "\(day) \(c)")
    }
    return spread(out, seed: day)
}

/// The names one song goes by, so covers count as one song: "Sleep in Heavenly Peace (Silent Night)" is also
/// "Silent Night", and "Silent Night, Holy Night" too. Brackets about the recording (live, remastered, mix) are not names.
func songNames(_ title: String) -> [String] {
    let t = title.lowercased()
    var names: Set<String> = [t]
    let main = t.components(separatedBy: CharacterSet(charactersIn: "([")).first!.components(separatedBy: " - ").first!
    names.insert(main)
    names.insert(main.components(separatedBy: ",").first!)
    let notName = ["live", "remaster", "version", "mix", "edit", "feat", "instrumental", "mono", "stereo", "from ", "demo", "acoustic", "bonus", "single"]
    for part in t.components(separatedBy: CharacterSet(charactersIn: "([")).dropFirst() {
        let inner = part.components(separatedBy: CharacterSet(charactersIn: ")]")).first!
        if !notName.contains(where: inner.contains) { names.insert(inner) }
    }
    return Set(names.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }).sorted()  // sorted: Set order changes per run, the shuffle must not
}

/// Smart shuffle: keeps songs by one artist, from one album, or with the same title (covers) apart. Each artist's
/// songs get evenly spaced slots over the loop (57 Handel songs in 614 = one in ~11) with a random start and a bit of
/// jitter, its albums taking turns; then, at every step, the song that breaks the artist/album/title gaps least is
/// taken from the next `window` songs, which mostly spreads the covers of one song.
func spread(_ list: [Track], seed: String, window: Int = 12) -> [Track] {
    func norm(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }
    func who(_ s: String) -> String {  // "Michael Bublé feat. X", "Meie Mees koos Y" -> the main artist
        var a = s.lowercased()
        for cut in [" feat", " ft.", " featuring ", " with ", " koos ", " & ", " and his ", " and the "] { if let r = a.range(of: cut) { a = String(a[..<r.lowerBound]) } }
        return norm(a)
    }
    let rnd = seededRandom(seed)
    func unit() -> Double { Double(rnd() >> 11) / Double(1 << 53) }
    /// evenly spaced slot in 0..<1 for each member of each group, groups keep the order they come in
    func slots(_ items: [Int], group: (Int) -> String) -> [Int: Double] {
        var groups: [String: [Int]] = [:], out: [Int: Double] = [:]
        for i in items { groups[group(i), default: []].append(i) }
        for key in groups.keys.sorted() {
            let g = groups[key]!, m = Double(g.count), start = unit()
            for (k, i) in g.enumerated() { out[i] = (Double(k) + start + (unit() - 0.5) * 0.4) / m }
        }
        return out
    }
    let artist = list.map { who($0.artist) }, album = list.map { norm($0.album) }
    var byArtist: [String: [Int]] = [:]
    for i in list.indices { byArtist[artist[i], default: []].append(i) }
    var pos: [Int: Double] = [:]
    for key in byArtist.keys.sorted() {  // sorted: dictionary order changes per run, the shuffle must not. Albums of one artist take turns, then the artist's songs spread over the loop
        let g = byArtist[key]!
        let inner = slots(g, group: { album[$0] }), ordered = g.sorted { inner[$0]! < inner[$1]! }
        for (k, i) in ordered.enumerated() { pos[i] = Double(k) }
    }
    let spot = slots(list.indices.sorted { pos[$0]! < pos[$1]! }, group: { artist[$0] })
    let first = list.indices.sorted { spot[$0]! < spot[$1]! }

    let keys = list.indices.map { i -> [String] in
        [artist[i].isEmpty ? "" : "artist " + artist[i], album[i].isEmpty ? "" : "album " + album[i] + " " + artist[i]]
            .filter { !$0.isEmpty } + songNames(list[i].title).map { "title " + norm($0) }.filter { $0 != "title " }
    }
    var count: [String: Int] = [:]
    for k in keys { for x in k { count[x, default: 0] += 1 } }
    let n = Double(list.count)
    var rest = first, last: [String: Int] = [:], out: [Track] = []
    out.reserveCapacity(list.count)
    for p in 0..<list.count {
        var best = 0, bestCost = Double.infinity
        for j in 0..<min(window, rest.count) {
            var cost = Double(j) * 0.01  // ties: keep the planned order
            for x in keys[rest[j]] {
                guard let l = last[x] else { continue }
                let want = 0.7 * n / Double(count[x]!), gap = Double(p - l)
                if gap < want { cost += (want - gap) / want }
            }
            if cost < bestCost { best = j; bestCost = cost }
        }
        let i = rest.remove(at: best)
        for x in keys[i] { last[x] = p }
        out.append(list[i])
    }
    return out
}

func slug(_ name: String) -> String {
    let s = name.lowercased().folding(options: .diacriticInsensitive, locale: nil)
        .replacingOccurrences(of: "[^a-z0-9]+", with: "-", options: .regularExpression)
        .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    return s.isEmpty ? "playlist" : s
}

/// Same order for the same playlist every time (and on every Mac), so the "radio" is where the clock says it is.
func stableShuffle<T>(_ a: [T], seed name: String) -> [T] {
    var out = a
    let next = seededRandom(name)
    if out.count > 1 { for i in stride(from: out.count - 1, to: 0, by: -1) { out.swapAt(i, Int(next() % UInt64(i + 1))) } }
    return out
}

/// Same numbers for the same seed on every run and every Mac: FNV-1a of the seed into SplitMix64.
func seededRandom(_ seed: String) -> () -> UInt64 {
    var h: UInt64 = 0xcbf29ce484222325
    for b in seed.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
    return {
        h &+= 0x9E3779B97F4A7C15
        var z = h
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9; z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

let radioEpoch = 1_700_000_000.0  // fixed start of "radio time"; position = seconds since this, looped over the playlist

/// (track index, seconds into it) where the radio is at this moment.
func position(_ tracks: [Track], now: Double) -> (Int, Double) {
    let total = tracks.reduce(0) { $0 + $1.seconds }
    guard total > 0 else { return (0, 0) }
    var pos = (now - radioEpoch).truncatingRemainder(dividingBy: total)
    for (i, t) in tracks.enumerated() {
        if pos < t.seconds { return (i, pos) }
        pos -= t.seconds
    }
    return (0, 0)
}

/// Music's Sound Check value (iTunNORM energy, 1000 = no change) to a gain, limited to -12...+6 dB
func soundCheckGain(_ energy: Int) -> Float {
    guard energy > 0 else { return 1 }
    let db = min(6, max(-12, -10 * log10(Double(energy) / 1000)))
    return Float(pow(10, db / 20))
}

func image(_ data: Data?) -> CGImage? {
    guard let d = data, let src = CGImageSourceCreateWithData(d as CFData, nil) else { return nil }
    return CGImageSourceCreateImageAtIndex(src, 0, nil)
}

/// a "cover.jpg", "folder.jpg", "... Front.jpg" next to the song, for files without embedded art
func folderCover(_ url: URL) -> CGImage? {
    let dir = url.deletingLastPathComponent()
    guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return nil }
    let pick = names.filter { n in
        let l = n.lowercased()
        return [".jpg", ".jpeg", ".png"].contains { l.hasSuffix($0) } && !n.hasPrefix("._") && !l.contains("back")
            && ["front", "cover", "folder"].contains { l.contains($0) }
    }.sorted().first
    guard let p = pick, let src = CGImageSourceCreateWithURL(dir.appendingPathComponent(p) as CFURL, nil) else { return nil }
    return CGImageSourceCreateImageAtIndex(src, 0, nil)
}

/// artwork stored in the file itself (for files Music has no artwork for)
func embeddedCover(_ url: URL) -> CGImage? {
    let items = AVURLAsset(url: url).commonMetadata
    return image(AVMetadataItem.metadataItems(from: items, filteredByIdentifier: .commonIdentifierArtwork).first?.dataValue)
}

/// Every playlist with songs that are files on this Mac. Skipped: built-in lists, folders, the whole library,
/// cloud-only songs and DRM songs (Apple Music subscription downloads can't be decoded by other apps).
func readLibrary() throws -> [Channel] {
    let lib = try ITLibrary(apiVersion: "1.0")
    let folders = Dictionary(lib.allPlaylists.filter { $0.kind == .folder }.map { ($0.persistentID, $0.name) }, uniquingKeysWith: { a, _ in a })
    var out: [Channel] = [], used = Set<String>()
    // sorted by persistentID so which of two same-named playlists gets "-2" never changes (settings are kept by slug)
    for p in lib.allPlaylists.sorted(by: { $0.persistentID.uint64Value < $1.persistentID.uint64Value }) where p.distinguishedKind == .kindNone && !p.isPrimary && p.kind != .folder && p.isVisible {
        let tracks: [Track] = p.items.compactMap { item in
            guard let url = item.location, url.isFileURL, !item.isDRMProtected, item.totalTime > 0,
                  [.kindSong, .kindMusicVideo].contains(item.mediaKind) else { return nil }
            return Track(url: url, seconds: Double(item.totalTime) / 1000, title: item.title, artist: item.artist?.name ?? "",
                         gain: soundCheckGain(item.volumeNormalizationEnergy), added: item.addedDate, album: item.album.title ?? "",
                         art: { image(item.hasArtworkAvailable ? item.artwork?.imageData : nil) ?? embeddedCover(url) ?? folderCover(url) })
        }
        guard !tracks.isEmpty else { continue }
        var s = slug(p.name), n = 2
        while used.contains(s) { s = slug(p.name) + "-\(n)"; n += 1 }  // two playlists with the same name both get a channel
        used.insert(s)
        out.append(Channel(name: p.name, slug: s, group: p.parentID.flatMap { folders[$0] } ?? "", tracks: tracks, order: radioOrder(tracks, seed: p.name)))
    }
    return out
}

/// Developer test without a Music library: TELLYFM_FOLDER=<dir>, each subfolder of audio files is one channel.
func readFolder(_ dir: String) -> [Channel] {
    let fm = FileManager.default, root = URL(fileURLWithPath: dir)
    let subs = ((try? fm.contentsOfDirectory(atPath: dir)) ?? []).sorted().map { root.appendingPathComponent($0) }
        .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
    return subs.compactMap { sub in
        let files = ((try? fm.contentsOfDirectory(atPath: sub.path)) ?? []).sorted()
            .filter { ["mp3", "m4a", "aac", "wav", "aiff", "flac"].contains(($0 as NSString).pathExtension.lowercased()) }
        let tracks = files.map { f -> Track in
            let url = sub.appendingPathComponent(f), asset = AVURLAsset(url: url)
            func meta(_ id: AVMetadataIdentifier) -> String? { AVMetadataItem.metadataItems(from: asset.commonMetadata, filteredByIdentifier: id).first?.stringValue }
            return Track(url: url, seconds: asset.duration.seconds, title: meta(.commonIdentifierTitle) ?? (f as NSString).deletingPathExtension,
                         artist: meta(.commonIdentifierArtist) ?? "", gain: 1,
                         added: try? url.resourceValues(forKeys: [.creationDateKey]).creationDate,
                         album: meta(.commonIdentifierAlbumName) ?? "", art: { embeddedCover(url) ?? folderCover(url) })
        }
        // dev: a folder named "Group - Name" stands for playlist Name inside Music folder Group
        let parts = sub.lastPathComponent.components(separatedBy: " - "), name = parts.last!, group = parts.count > 1 ? parts[0] : ""
        return tracks.isEmpty ? nil : Channel(name: name, slug: slug(name), group: group, tracks: tracks, order: radioOrder(tracks, seed: name))
    }
}
