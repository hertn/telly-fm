// Channel logos: a see-through PNG like real TV channels use (the TV app draws its own box behind it): an icon from
// Phosphor (MIT, phosphoricons.com) in a warm colour over the channel name in the same colour. The icon is picked from
// the playlist name, or chosen in Settings; a channel can also use the user's own picture.
import AppKit
import CoreText
import UniformTypeIdentifiers

struct Icon: Identifiable { let id: String, title: String, glyph: Int, words: String }

/// the icons people can pick from (music notes first: the automatic pick when nothing matches)
let icons: [Icon] = [
    Icon(id: "music-notes", title: "Music", glyph: 0xe340, words: "music pop hits"),
    Icon(id: "music-note", title: "Note", glyph: 0xe33c, words: "song songs"),
    Icon(id: "vinyl-record", title: "Vinyl", glyph: 0xecac, words: "50s 60s 70s vinyl oldies retro"),
    Icon(id: "cassette-tape", title: "Cassette", glyph: 0xed2e, words: "80s tape mixtape"),
    Icon(id: "disc", title: "CD", glyph: 0xe564, words: "90s 2000s 00s cd"),
    Icon(id: "radio", title: "Radio", glyph: 0xe77e, words: "radio classics"),
    Icon(id: "guitar", title: "Guitar", glyph: 0xea8a, words: "rock acoustic folk indie country"),
    Icon(id: "lightning", title: "Lightning", glyph: 0xe2de, words: "metal punk energy hard"),
    Icon(id: "disco-ball", title: "Disco", glyph: 0xed98, words: "dance disco club edm eurodance"),
    Icon(id: "headphones", title: "Headphones", glyph: 0xe2a6, words: "house techno electronic trance lofi lo-fi"),
    Icon(id: "microphone-stage", title: "Microphone", glyph: 0xe75c, words: "hip_hop hiphop rap rnb r&b karaoke vocal"),
    Icon(id: "piano-keys", title: "Piano", glyph: 0xe9c8, words: "classical piano instrumental"),
    Icon(id: "martini", title: "Cocktail", glyph: 0xe31c, words: "jazz lounge cocktail soul blues swing"),
    Icon(id: "coffee", title: "Coffee", glyph: 0xe1c2, words: "coffee cafe morning breakfast"),
    Icon(id: "sun", title: "Sun", glyph: 0xe472, words: "summer sunny sunshine"),
    Icon(id: "moon", title: "Moon", glyph: 0xe330, words: "chill sleep relax calm evening"),
    Icon(id: "moon-stars", title: "Night", glyph: 0xe58e, words: "night late"),
    Icon(id: "cloud-rain", title: "Rain", glyph: 0xe1b4, words: "rain rainy sad"),
    Icon(id: "snowflake", title: "Snowflake", glyph: 0xe5aa, words: "winter snow"),
    Icon(id: "tree-evergreen", title: "Tree", glyph: 0xe6dc, words: "christmas xmas holiday holidays"),
    Icon(id: "ghost", title: "Ghost", glyph: 0xe62a, words: "halloween spooky"),
    Icon(id: "heart", title: "Heart", glyph: 0xe2a8, words: "love romantic valentine"),
    Icon(id: "star", title: "Star", glyph: 0xe46a, words: "favourite favorite favourites favorites best top"),
    Icon(id: "fire", title: "Fire", glyph: 0xe242, words: "hot fire trending"),
    Icon(id: "barbell", title: "Workout", glyph: 0xe0b6, words: "workout gym fitness training"),
    Icon(id: "person-simple-run", title: "Running", glyph: 0xe730, words: "run running jog"),
    Icon(id: "car-profile", title: "Car", glyph: 0xe8cc, words: "road drive driving car trip"),
    Icon(id: "airplane-tilt", title: "Travel", glyph: 0xe5d6, words: "travel holiday vacation"),
    Icon(id: "island", title: "Island", glyph: 0xee06, words: "reggae beach tropical island"),
    Icon(id: "baby", title: "Kids", glyph: 0xe774, words: "kids children lullaby baby"),
    Icon(id: "film-strip", title: "Film", glyph: 0xe792, words: "soundtrack ost movie movies film cinema"),
    Icon(id: "game-controller", title: "Games", glyph: 0xe26e, words: "game games gaming"),
    Icon(id: "globe-hemisphere-west", title: "World", glyph: 0xe28c, words: "world international"),
    Icon(id: "pepper", title: "Latin", glyph: 0xe94a, words: "latin salsa reggaeton mexican"),
    Icon(id: "flower-lotus", title: "Lotus", glyph: 0xe6cc, words: "yoga meditation spa ambient"),
    Icon(id: "leaf", title: "Leaf", glyph: 0xe2da, words: "autumn fall nature"),
    Icon(id: "confetti", title: "Party", glyph: 0xe81a, words: "party celebration birthday"),
    Icon(id: "champagne", title: "Champagne", glyph: 0xeaca, words: "new_year nye wedding"),
    Icon(id: "crown", title: "Crown", glyph: 0xe614, words: "legends greatest"),
    Icon(id: "waveform", title: "Waveform", glyph: 0xe802, words: "electronic synth"),
    Icon(id: "sparkle", title: "Sparkle", glyph: 0xe6a2, words: "new fresh discover"),
    Icon(id: "horse", title: "Horse", glyph: 0xe2b0, words: "western cowboy"),
    Icon(id: "church", title: "Church", glyph: 0xecea, words: "gospel worship"),
]
/// the order the automatic pick tries them: holidays and decades first, so "Christmas Rock" gets the tree
private let autoOrder = ["tree-evergreen", "ghost", "champagne", "vinyl-record", "cassette-tape", "disc"]

/// the icon for a playlist name: a keyword as a whole word ("rap" not in "trap"), or at the end of a longer word
/// ("eurodance"), or a two-word keyword ("hip_hop" = "hip hop"); otherwise music notes
func autoIcon(_ name: String) -> Icon {
    let low = name.lowercased()
    let words = low.split { !($0.isLetter || $0.isNumber || $0 == "&" || $0 == "-") }.map(String.init)
    func hit(_ k: String) -> Bool {
        if k.contains(" ") { return (" " + words.joined(separator: " ") + " ").contains(" " + k + " ") }
        return words.contains { $0 == k || (k.count >= 4 && $0.hasSuffix(k)) }
    }
    let tried = autoOrder.compactMap { id in icons.first { $0.id == id } } + icons.filter { !autoOrder.contains($0.id) }
    for ic in tried {
        if ic.words.split(separator: " ").contains(where: { hit($0.replacingOccurrences(of: "_", with: " ")) }) { return ic }
    }
    return icons[0]
}

/// warm, quiet colours (terracotta, amber, sage, teal, plum…): one per channel, from its name; Christmas is terracotta
private let palette: [UInt32] = [0xD9725F, 0xE0A458, 0xC9B26B, 0x8FAE83, 0x5E9C95, 0x6F8FB5, 0x9A7BB0, 0xC4808E]
/// a channel's logo colour: its chosen one, or the automatic one
func logoColour(_ c: Channel) -> CGColor {
    if let h = Prefs.shared.settings.channels[c.slug]?.colour, let cg = hexColour(h) { return cg }
    return logoColour(c.name)
}
func hexColour(_ h: String) -> CGColor? {
    guard h.count == 7, h.hasPrefix("#"), let x = UInt32(h.dropFirst(), radix: 16) else { return nil }
    return CGColor(srgbRed: CGFloat((x >> 16) & 255) / 255, green: CGFloat((x >> 8) & 255) / 255, blue: CGFloat(x & 255) / 255, alpha: 1)
}
func hexString(_ c: CGColor) -> String? {
    guard let s = c.converted(to: sRGB, intent: .defaultIntent, options: nil)?.components, s.count >= 3 else { return nil }
    return String(format: "#%02X%02X%02X", Int((s[0] * 255).rounded()), Int((s[1] * 255).rounded()), Int((s[2] * 255).rounded()))
}
func logoColour(_ name: String) -> CGColor {
    var h: UInt32 = 2166136261
    for b in name.utf8 { h = (h ^ UInt32(b)) &* 16777619 }
    let low = name.lowercased(), x = low.contains("christmas") || low.contains("xmas") ? palette[0] : palette[Int(h % UInt32(palette.count))]
    return CGColor(srgbRed: CGFloat((x >> 16) & 255) / 255, green: CGFloat((x >> 8) & 255) / 255, blue: CGFloat(x & 255) / 255, alpha: 1)
}

/// a file from the app's Resources (or next to the binary when run from a build folder)
private func resource(_ name: String) -> URL? {
    let exe = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
    let parts = name.split(separator: ".").map(String.init)
    return [Bundle.main.url(forResource: parts[0], withExtension: parts[1]), exe.appendingPathComponent(name)]
        .compactMap { $0 }.first { FileManager.default.fileExists(atPath: $0.path) }
}

/// every Phosphor icon (about 1,500), with Phosphor's own search tags, for the search in Settings
let allIcons: [Icon] = {
    guard let u = resource("phosphor-icons.tsv"), let text = try? String(contentsOf: u, encoding: .utf8) else { return icons }
    let mine = Dictionary(icons.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    return text.split(separator: "\n").compactMap { row in
        let f = row.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        guard f.count >= 2, let g = Int(f[1], radix: 16) else { return nil }
        let tags = f.count > 2 ? f[2] : ""
        if let m = mine[f[0]] { return Icon(id: m.id, title: m.title, glyph: m.glyph, words: m.words + " " + tags) }
        return Icon(id: f[0], title: f[0].replacingOccurrences(of: "-", with: " ").capitalized, glyph: g, words: tags)
    }
}()

/// icons whose name or tags hold every word of `query`; name matches first
func searchIcons(_ query: String) -> [Icon] {
    let q = query.lowercased().split(separator: " ").map(String.init)
    guard !q.isEmpty else { return icons }
    let hits = allIcons.filter { ic in
        let hay = ic.id + " " + ic.words.lowercased().replacingOccurrences(of: "_", with: " ")
        return q.allSatisfy { hay.contains($0) }
    }
    return hits.filter { ic in q.allSatisfy { ic.id.contains($0) } } + hits.filter { ic in !q.allSatisfy { ic.id.contains($0) } }
}

/// Phosphor Fill
private let iconFont: CTFont? = {
    guard let u = resource("Phosphor-Fill.ttf"), let ds = CTFontManagerCreateFontDescriptorsFromURL(u as CFURL) as? [CTFontDescriptor], let d = ds.first else { return nil }
    return CTFontCreateWithFontDescriptor(d, 100, nil)
}()

/// draws `icon` centred on `center`, `size` tall, in `colour`
func drawIcon(_ c: CGContext, _ icon: Icon, size: CGFloat, center: CGPoint, colour: CGColor) {
    guard let base = iconFont else { return }
    let f = CTFontCreateCopyWithAttributes(base, size, nil, nil)
    var ch = UniChar(icon.glyph), g = CGGlyph(0)
    guard CTFontGetGlyphsForCharacters(f, &ch, &g, 1) else { return }
    let r = CTFontGetBoundingRectsForGlyphs(f, .default, &g, nil, 1)
    var p = CGPoint(x: center.x - r.midX, y: center.y - r.midY)
    c.saveGState(); c.setFillColor(colour); c.textMatrix = .identity
    CTFontDrawGlyphs(f, &g, &p, 1, c); c.restoreGState()
}

/// where a channel's own logo picture is kept (copied in, so moving the original doesn't break it)
func logoFile(_ slug: String) -> URL {
    let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Telly FM/Logos")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir.appendingPathComponent(slug + ".png")
}

/// changes whenever the channel's logo does (for the logo link, so TVs fetch the new one, and for caches)
func logoVersion(_ c: Channel) -> String {
    let cp = Prefs.shared.settings.channels[c.slug]
    let p = (cp?.logo ?? "auto") + (cp?.colour ?? "")
    if cp?.logo == "file" {   // the picture's own date: a colour saved earlier must not freeze the version
        let t = (try? FileManager.default.attributesOfItem(atPath: logoFile(c.slug).path)[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        return "f\(Int(t))"
    }
    var h: UInt32 = 2166136261
    for b in (p + c.name).utf8 { h = (h ^ UInt32(b)) &* 16777619 }
    return String(h % 1_000_000, radix: 36)
}

/// the icon a channel shows: its chosen one, or the automatic pick
func iconFor(_ c: Channel) -> Icon {
    if let p = Prefs.shared.settings.channels[c.slug]?.logo, p.hasPrefix("icon:") {
        let id = String(p.dropFirst(5))
        if let i = icons.first(where: { $0.id == id }) ?? allIcons.first(where: { $0.id == id }) { return i }
    }
    return autoIcon(c.name)
}

/// Channel logo PNG, 512 x 512, see-through
func channelLogo(_ c: Channel) -> Data? {
    let S = 512, lc = bitmap(S, S)
    if Prefs.shared.settings.channels[c.slug]?.logo == "file", let src = CGImageSourceCreateWithURL(logoFile(c.slug) as CFURL, nil),
       let img = CGImageSourceCreateImageAtIndex(src, 0, nil) {
        let k = min(Double(S) / Double(img.width), Double(S) / Double(img.height)), w = Double(img.width) * k, h = Double(img.height) * k
        lc.interpolationQuality = .high
        lc.draw(img, in: CGRect(x: (Double(S) - w) / 2, y: (Double(S) - h) / 2, width: w, height: h))
    } else {
        let colour = logoColour(c)
        drawIcon(lc, iconFor(c), size: 250, center: CGPoint(x: 256, y: 318), colour: colour)
        let size: CGFloat = c.name.count <= 7 ? 92 : c.name.count <= 11 ? 72 : 56
        let l = line(c.name, font(size, 0.6), color: colour, maxWidth: 480)
        let w = CTLineGetTypographicBounds(l, nil, nil, nil)
        lc.textMatrix = .identity; lc.textPosition = CGPoint(x: (512 - w) / 2, y: 70); CTLineDraw(l, lc)
    }
    let data = NSMutableData()
    guard let img = lc.makeImage(), let dst = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
    CGImageDestinationAddImage(dst, img, nil)
    return CGImageDestinationFinalize(dst) ? data as Data : nil
}

/// an icon alone as an image `pt` points square (Settings: the channel list and the icon picker)
func iconImage(_ icon: Icon, _ colour: CGColor, _ pt: CGFloat) -> NSImage {
    NSImage(size: NSSize(width: pt, height: pt), flipped: false) { r in
        if let c = NSGraphicsContext.current?.cgContext { drawIcon(c, icon, size: r.height * 0.9, center: CGPoint(x: r.midX, y: r.midY), colour: colour) }
        return true
    }
}
