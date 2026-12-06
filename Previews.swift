// Real rendered frames of each look, for --previews (README pictures). Settings uses drawn sketches instead (TVMock).
import AppKit
/// a made-up album cover: a soft two-colour gradient with a sun (no real artwork in public pictures)
func sampleCover(_ a: (Double, Double, Double), _ b: (Double, Double, Double), sun: (Double, Double, Double)) -> CGImage {
    let c = bitmap(600, 600)
    c.drawLinearGradient(CGGradient(colorsSpace: sRGB, colors: [CGColor(srgbRed: a.0, green: a.1, blue: a.2, alpha: 1),
                                                                CGColor(srgbRed: b.0, green: b.1, blue: b.2, alpha: 1)] as CFArray, locations: [0, 1])!,
                         start: CGPoint(x: 0, y: 600), end: CGPoint(x: 600, y: 0), options: [])
    c.setFillColor(CGColor(srgbRed: sun.0, green: sun.1, blue: sun.2, alpha: 0.9)); c.fillEllipse(in: CGRect(x: 170, y: 250, width: 260, height: 260))
    return c.makeImage()!
}
/// the made-up channel and songs each look is shown with in --previews (README and website pictures)
let sampleShows: [Look: (channel: String, now: SongCard, next: SongCard)] = [
    .stack: ("80s", SongCard(title: "Neon Skyline", artist: "The Midnight Arcade", length: 214, cover: sampleCover((0.95, 0.35, 0.55), (0.25, 0.15, 0.55), sun: (1, 0.8, 0.4))),
             SongCard(title: "Cassette Hearts", artist: "Silver Static", length: 201, cover: sampleCover((0.3, 0.75, 0.85), (0.2, 0.2, 0.5), sun: (1, 0.9, 0.7)))),
    .centered: ("Chill", SongCard(title: "Paper Boats", artist: "Mira Vale", length: 236, cover: sampleCover((0.55, 0.8, 0.75), (0.2, 0.4, 0.55), sun: (1, 0.95, 0.85))),
                SongCard(title: "Slow Tide", artist: "Harbour Lights", length: 190, cover: sampleCover((0.9, 0.7, 0.5), (0.5, 0.3, 0.35), sun: (1, 0.9, 0.7)))),
    .side: ("Summer", SongCard(title: "Golden Hour", artist: "The Lanterns", length: 214, cover: sampleCover((0.95, 0.45, 0.25), (0.55, 0.15, 0.45), sun: (1, 0.85, 0.55))),
            SongCard(title: "Lemonade Days", artist: "Sunny Avenue", length: 190, cover: sampleCover((0.98, 0.8, 0.3), (0.85, 0.4, 0.3), sun: (1, 1, 0.85)))),
    .video: ("Christmas", SongCard(title: "Snow on the Rooftops", artist: "The Evergreens", length: 214, cover: sampleCover((0.75, 0.2, 0.2), (0.25, 0.08, 0.1), sun: (1, 0.95, 0.9))),
             SongCard(title: "Candlelight Waltz", artist: "Holly Lane", length: 190, cover: sampleCover((0.2, 0.45, 0.3), (0.08, 0.2, 0.15), sun: (1, 0.85, 0.5)))),
]

/// one frame of `look` as the TV would show it, `width` px wide
func previewImage(_ look: Look, _ style: Style, _ now: SongCard, _ next: SongCard, channel: String, video: URL?, width: Int) -> NSImage? {
    var pool: CVPixelBufferPool?
    CVPixelBufferPoolCreate(nil, nil, [kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey: videoW,
                                       kCVPixelBufferHeightKey: videoH, kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pool)
    guard let p = pool else { return nil }
    // TELLYFM_PREVIEW_AT=<song second>: frame at that moment (checks of the video strip's flips)
    let pos = ProcessInfo.processInfo.environment["TELLYFM_PREVIEW_AT"].flatMap(Double.init) ?? min(75, now.length * 0.4)
    let screen: Screen
    switch look {
    case .stack: screen = CoverScreen(now: now, next: next, offset: 0, channel: channel, style: style)
    case .centered, .side: screen = CardScreen(now: now, next: next, offset: 0, channel: channel, style: style, side: look == .side)
    case .video: screen = VideoScreen(now: now, next: next, offset: 0, channel: channel, style: style, loop: video.flatMap(VideoLoop.init), wallStart: 1000)
    }
    guard let px = screen.render(pos: pos, pool: p) else { return nil }
    let k = Double(width) / Double(videoW)
    let small = CIImage(cvPixelBuffer: px).transformed(by: CGAffineTransform(scaleX: k, y: k))
    guard let cg = ciContext.createCGImage(small, from: CGRect(x: 0, y: 0, width: width, height: width * 9 / 16)) else { return nil }
    return NSImage(cgImage: cg, size: NSSize(width: width / 2, height: width * 9 / 32))
}

