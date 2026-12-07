// User settings: the default look of every channel, the text shown on it, and per-channel overrides (another layout,
// or a video file of the user's own playing behind the song). Saved in UserDefaults; read by the streams at each song.
import Foundation

enum Look: String, Codable, CaseIterable, Identifiable {
    case stack, centered, side, video
    var id: String { rawValue }
    var title: String {
        switch self {
        case .stack: return "Cover Stack"
        case .centered: return "Centered"
        case .side: return "Side by Side"
        case .video: return "Your Video"
        }
    }
}

struct Style: Codable, Equatable {
    var look: Look = .stack
    var channelName = true      // "80S RADIO" tag top left
    var progress = true         // bar with the song length
    var upNext = true
    var coverColour = true      // background tinted from the cover; false = black

    init() {}
    init(from d: Decoder) throws {  // every key optional: settings saved by an older version still load
        let c = try d.container(keyedBy: CodingKeys.self), z = Style()
        look = try c.decodeIfPresent(Look.self, forKey: .look) ?? z.look
        channelName = try c.decodeIfPresent(Bool.self, forKey: .channelName) ?? z.channelName
        progress = try c.decodeIfPresent(Bool.self, forKey: .progress) ?? z.progress
        upNext = try c.decodeIfPresent(Bool.self, forKey: .upNext) ?? z.upNext
        coverColour = try c.decodeIfPresent(Bool.self, forKey: .coverColour) ?? z.coverColour
    }
}

struct ChannelPrefs: Codable, Equatable {
    var look: Look?             // nil = the default look
    var video: String?          // file path, for .video
    var logo: String?           // nil = automatic, "icon:<id>" = a chosen icon, "file" = the user's picture (logoFile)
    var colour: String?         // logo colour "#RRGGBB", nil = automatic
    var channelName: Bool?      // show the channel name on this channel; nil = the default (Style.channelName)
}

struct Settings: Codable, Equatable {
    var style = Style()
    var channels: [String: ChannelPrefs] = [:]   // by channel slug
    var hidden: Set<String> = []                 // channel slugs left off the TV's list
    var order: [String] = []                     // the Custom order: channel slugs (kept while another sort is chosen)
    var sort = ChannelSort.custom
    var byFolder = true                          // keep each Music folder's playlists together
    var folderOrder: [String] = []               // folder names in the user's order ("" = playlists in no folder)
    var soundCheck = true                        // even out song volumes with Music's Sound Check levels
    var keepAwake = true                         // keep the Mac awake while someone is watching
    var audioKbps = 256                          // AAC bitrate of the TV sound: 192, 256 or 320
    var checkUpdates = true                      // look for a new version on GitHub at launch and daily
    var port = 8077

    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self), z = Settings()
        style = try c.decodeIfPresent(Style.self, forKey: .style) ?? z.style
        channels = try c.decodeIfPresent([String: ChannelPrefs].self, forKey: .channels) ?? z.channels
        hidden = try c.decodeIfPresent(Set<String>.self, forKey: .hidden) ?? z.hidden
        order = try c.decodeIfPresent([String].self, forKey: .order) ?? z.order
        byFolder = try c.decodeIfPresent(Bool.self, forKey: .byFolder) ?? z.byFolder
        sort = (try? c.decodeIfPresent(ChannelSort.self, forKey: .sort)) ?? z.sort
        folderOrder = try c.decodeIfPresent([String].self, forKey: .folderOrder) ?? z.folderOrder
        soundCheck = try c.decodeIfPresent(Bool.self, forKey: .soundCheck) ?? z.soundCheck
        keepAwake = try c.decodeIfPresent(Bool.self, forKey: .keepAwake) ?? z.keepAwake
        audioKbps = try c.decodeIfPresent(Int.self, forKey: .audioKbps).flatMap { [192, 256, 320].contains($0) ? $0 : nil } ?? z.audioKbps
        checkUpdates = try c.decodeIfPresent(Bool.self, forKey: .checkUpdates) ?? z.checkUpdates
        port = try c.decodeIfPresent(Int.self, forKey: .port) ?? z.port
    }
}

extension Settings {
    /// the shared text options, with channel `slug`'s own channel-name choice applied
    func style(for slug: String) -> Style {
        var st = style
        if let n = channels[slug]?.channelName { st.channelName = n }
        return st
    }
}

final class Prefs {
    static let shared = Prefs()
    private let lock = NSLock(), key = "settings"
    private var value: Settings

    init() {
        value = UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(Settings.self, from: $0) } ?? Settings()
    }
    var settings: Settings {
        get { lock.lock(); defer { lock.unlock() }; return value }
        set {
            lock.lock(); value = newValue; lock.unlock()
            if let d = try? JSONEncoder().encode(newValue) { UserDefaults.standard.set(d, forKey: key) }
        }
    }

    /// what channel `slug` shows: its layout (video only with a readable file) and the shared text options
    func look(for slug: String) -> (look: Look, video: URL?, style: Style) {
        let s = settings, c = s.channels[slug], style = s.style(for: slug)
        let look = c?.look ?? s.style.look
        if look == .video {
            if let p = c?.video, FileManager.default.isReadableFile(atPath: p) { return (.video, URL(fileURLWithPath: p), style) }
            return (s.style.look == .video ? .stack : s.style.look, nil, style)  // no video picked (yet): fall back
        }
        return (look, nil, style)
    }
}

/// how the TV's channel list is sorted; dragging a channel switches to Custom
enum ChannelSort: String, Codable, CaseIterable, Identifiable {
    case custom, az, za, most, fewest
    var id: String { rawValue }
    var title: String {
        switch self {
        case .custom: return "Custom"
        case .az: return "Name A to Z"
        case .za: return "Name Z to A"
        case .most: return "Most Songs"
        case .fewest: return "Fewest Songs"
        }
    }
}
