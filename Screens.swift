// The other channel pictures. CardScreen: two still layouts (Centered: cover in the middle, text under it; Side by
// Side: cover left, text right) that fade between songs, no other motion. VideoScreen: the user's own video file
// looping behind a now-playing strip at the bottom (it shows UP NEXT for the last 20 s of a song).
import AVFoundation
import CoreImage
import CoreText
import Foundation

let fullRect = CGRect(x: 0, y: 0, width: videoW, height: videoH)
func fy(_ y: Double) -> Double { Double(videoH) - y }   // top-down layout coordinate to bottom-up drawing

/// text line at (x, baseline y top-down); `center` puts x in the middle of it
func draw(_ c: CGContext, _ l: CTLine, x: Double, y: Double, center: Bool = false, alpha: Double = 1) {
    c.saveGState(); c.setAlpha(CGFloat(alpha))
    c.textPosition = CGPoint(x: center ? x - width(l) / 2 : x, y: fy(y)); CTLineDraw(l, c)
    c.restoreGState()
}
/// a title shrunk from `maxSize` toward `minSize` until it fits `w`, then cut with "…"
func fittedLine(_ s: String, _ maxSize: CGFloat, _ minSize: CGFloat, _ w: Double, _ weight: CGFloat, color: CGColor = CGColor(gray: 1, alpha: 1)) -> CTLine {
    var size = maxSize
    while size > minSize && width(line(s, font(size, weight), color: color)) > w { size -= 2 }
    return line(s, font(size, weight), color: color, maxWidth: w)
}
/// the outlined channel tag top left ("80S RADIO")
func drawTag(_ c: CGContext, _ channel: String, accent: CGColor) {
    let ch = channel.uppercased()
    guard !ch.isEmpty else { return }
    let tg = line(ch.count <= 12 ? ch + " RADIO" : ch, font(24, 0.4), color: accent, kern: 3, maxWidth: 900), w = width(tg)
    c.saveGState(); c.setAlpha(0.8)
    c.setStrokeColor(accent); c.setLineWidth(2)
    c.addPath(CGPath(roundedRect: CGRect(x: 121, y: fy(108) + 1, width: w + 26, height: 42), cornerWidth: 8, cornerHeight: 8, transform: nil))
    c.strokePath()
    c.textPosition = CGPoint(x: 134, y: fy(95)); CTLineDraw(tg, c)
    c.restoreGState()
}
/// the unplayed bar (faint), its length text to the right
func drawBarTrack(_ c: CGContext, x: Double, top: Double, w: Double, length: Double) {
    c.setFillColor(CGColor(gray: 1, alpha: 0.22))
    c.addPath(CGPath(roundedRect: CGRect(x: x, y: fy(top + 6), width: w, height: 6), cornerWidth: 3, cornerHeight: 3, transform: nil)); c.fillPath()
    draw(c, line(clock(length), font(28, 0), color: CGColor(gray: 1, alpha: 0.75)), x: x + w + 22, y: top + 13)
}

final class CardScreen: Screen {
    let length: Double, offset: Double, style: Style, carriedOver: Bool
    let back: [CIImage], content: CIImage
    let barX: Double, barTop: Double, barW: Double
    var last: CVPixelBuffer?, lastKey: [Int] = []

    init(now: SongCard, next: SongCard, offset: Double, channel: String, style: Style, side: Bool) {
        length = now.length; self.offset = offset; self.style = style; carriedOver = offset < 1
        let tone = [now.cover, next.cover].map { darkened(tones($0), style.coverColour) }
        back = tone.map { gpuImage(backdrop($0)) }
        let white = CGColor(gray: 1, alpha: 1), dim = CGColor(gray: 1, alpha: 0.7), accent = tone[0].accent
        let c = bitmap(videoW, videoH)
        // cover with its soft shadow
        let cover = coverImage(now.cover, maxW: side ? 720 : 600, maxH: side ? 720 : 560)
        let cw = Double(cover.width), ch = Double(cover.height)
        let cx = side ? 150 + (720 - cw) / 2 : (Double(videoW) - cw) / 2
        let cyTop = side ? (Double(videoH) - ch) / 2 : 680 - ch
        let shadow = shadowSprite(cover, pad: 160)
        c.draw(shadow, in: CGRect(x: cx - 160, y: fy(cyTop + ch) - 160 - 24, width: Double(shadow.width), height: Double(shadow.height)))
        c.draw(cover, in: CGRect(x: cx, y: fy(cyTop + ch), width: cw, height: ch))
        if style.channelName { drawTag(c, channel, accent: accent) }
        let label = line("NOW PLAYING", font(24, 0.3), color: accent, kern: 3)
        if side {
            let x = 960.0, w = 840.0
            draw(c, label, x: x, y: 438)
            draw(c, fittedLine(now.title, 64, 44, w, 0.4), x: x, y: 512)
            draw(c, line(now.artist, font(36, 0), color: dim, maxWidth: w), x: x, y: 566)
            barX = x; barTop = 616; barW = 640
            if style.upNext {
                let up = line("UP NEXT", font(22, 0.3), color: accent, kern: 3)
                draw(c, up, x: x, y: 712)
                draw(c, line(next.title + (next.artist.isEmpty ? "" : "  ·  " + next.artist), font(28, 0.3), color: dim, maxWidth: w - width(up) - 18),
                     x: x + width(up) + 18, y: 712)
            }
        } else {
            let mid = Double(videoW) / 2
            draw(c, label, x: mid, y: 748, center: true)
            draw(c, fittedLine(now.title, 52, 38, 1500, 0.4), x: mid, y: 808, center: true)
            draw(c, line(now.artist, font(32, 0), color: dim, maxWidth: 1400), x: mid, y: 852, center: true)
            barW = 600; barX = mid - barW / 2; barTop = 888
            if style.upNext {
                let up = line("UP NEXT", font(22, 0.3), color: accent, kern: 3)
                let rest = line(next.title + (next.artist.isEmpty ? "" : "  ·  " + next.artist), font(26, 0.3), color: dim, maxWidth: 1100)
                let total = width(up) + 16 + width(rest)
                draw(c, up, x: mid - total / 2, y: 990); draw(c, rest, x: mid - total / 2 + width(up) + 16, y: 990)
            }
        }
        if style.progress { drawBarTrack(c, x: barX, top: barTop, w: barW, length: length) }
        _ = white
        content = gpuImage(c.makeImage()!)
    }

    func render(pos: Double, pool: CVPixelBufferPool) -> CVPixelBuffer? {
        // fade in at the start (or tune-in), out through the next song's background over the last 1.2 s
        let fadeIn = clamp((pos - offset - (carriedOver ? 0 : 0.3)) / 0.8), out = clamp((pos - (length - 1.2)) / 1.0)
        let a = min(easeInOut(fadeIn), 1 - easeInOut(out))
        let done = style.progress ? (barW * clamp(pos / length)).rounded() : 0
        let key = [Int(a * 1000), Int(out * 1000), Int(done)]
        if key == lastKey, let l = last { return l }
        lastKey = key
        var f = back[1].applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: easeInOut(out))]).composited(over: back[0])
        f = content.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: a)]).composited(over: f)
        if style.progress && a > 0 {
            f = barDone(done, x: barX, y: fy(barTop + 6)).applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: a)]).composited(over: f)
        }
        last = renderFrame(f, pool) ?? last
        return last
    }
}

/// A video file playing in a loop on the wall clock (so it keeps going across songs and channel restarts),
/// scaled to fill 1920x1080. Frames are pulled in order; call `frame(at:)` with increasing times.
final class VideoLoop {
    let url: URL
    private let asset: AVURLAsset, track: AVAssetTrack, duration: Double, fill: CGAffineTransform
    private var reader: AVAssetReader?, output: AVAssetReaderTrackOutput?
    private var base = 0.0                                  // wall time at which the current pass started
    private var cur: CIImage?, next: (t: Double, img: CIImage)?
    private(set) var curPB: CVPixelBuffer?; private var nextPB: CVPixelBuffer?   // the decoded pictures behind cur/next

    init?(_ url: URL) {
        self.url = url
        asset = AVURLAsset(url: url)
        guard let t = asset.tracks(withMediaType: .video).first, asset.duration.seconds > 0.5 else { return nil }
        track = t; duration = asset.duration.seconds
        let size = t.naturalSize.applying(t.preferredTransform)
        let w = abs(size.width), h = abs(size.height), k = max(Double(videoW) / w, Double(videoH) / h)
        fill = CGAffineTransform(scaleX: k, y: k).concatenating(CGAffineTransform(translationX: (Double(videoW) - w * k) / 2, y: (Double(videoH) - h * k) / 2))
    }

    private func open(from start: Double) -> Bool {
        reader?.cancelReading()
        guard let r = try? AVAssetReader(asset: asset) else { return false }
        r.timeRange = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600), duration: .positiveInfinity)
        let o = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                                                                        kCVPixelBufferIOSurfacePropertiesKey as String: [:]])
        o.alwaysCopiesSampleData = false
        r.add(o)
        guard r.startReading() else { return false }
        reader = r; output = o
        return true
    }

    /// the picture at wall time `t` (seconds since 1970)
    func frame(at t: Double) -> CIImage? {
        if reader == nil {
            let start = t.truncatingRemainder(dividingBy: duration)
            base = t - start
            guard open(from: start) else { return nil }
        }
        var guardLoops = 0
        while true {
            if let n = next {
                if base + n.t > t { break }
                cur = n.img; next = nil; curPB = nextPB
            }
            if let sb = output?.copyNextSampleBuffer() {
                if let pb = CMSampleBufferGetImageBuffer(sb) {
                    next = (CMSampleBufferGetPresentationTimeStamp(sb).seconds, CIImage(cvPixelBuffer: pb).transformed(by: fill)); nextPB = pb
                }
            } else {  // end of the file: start the next pass
                guardLoops += 1
                if guardLoops > 2 { break }
                base += duration
                guard open(from: 0) else { break }
            }
        }
        return cur
    }
}

final class VideoScreen: Screen {
    let length: Double, style: Style, wallStart: Double, offset: Double
    let loop: VideoLoop?
    let band: BandStrip, tag: CIImage?
    /// stands in for a video not chosen yet (settings preview): a dusky gradient with a soft glow
    static let placeholder: CIImage = {
        let c = bitmap(videoW, videoH)
        c.drawLinearGradient(CGGradient(colorsSpace: sRGB, colors: [CGColor(srgbRed: 0.20, green: 0.24, blue: 0.40, alpha: 1),
                                                                    CGColor(srgbRed: 0.55, green: 0.30, blue: 0.35, alpha: 1)] as CFArray, locations: [0, 1])!,
                             start: CGPoint(x: 0, y: videoH), end: CGPoint(x: 0, y: 0), options: [])
        c.drawRadialGradient(CGGradient(colorsSpace: sRGB, colors: [CGColor(srgbRed: 1, green: 0.8, blue: 0.5, alpha: 0.55), CGColor(srgbRed: 1, green: 0.8, blue: 0.5, alpha: 0)] as CFArray, locations: [0, 1])!,
                             startCenter: CGPoint(x: 1300, y: 420), startRadius: 0, endCenter: CGPoint(x: 1300, y: 420), endRadius: 520, options: [])
        return gpuImage(c.makeImage()!)
    }()
    var last: CVPixelBuffer?
    // the GPU path: strip and tag drawn into `overlay` only when they change, laid over each video frame by Compositor
    private var overlay: CVPixelBuffer?, overlayKey: [Int]?, lastVideo: CVPixelBuffer?

    /// redraws `overlay` if the strip changed since last time; true if it did
    private func drawOverlay(pos: Double, outA: Double) -> Bool {
        // with Up next off the strip has no NEXT UP to hand over: it fades out as the song ends
        let key = band.stillKey(pos).map { $0 + [Int(outA * 1000)] }
        if let k = key, k == overlayKey, overlay != nil { return false }
        overlayKey = key
        if overlay == nil {
            CVPixelBufferCreate(nil, videoW, videoH, kCVPixelFormatType_32BGRA,
                                [kCVPixelBufferIOSurfacePropertiesKey: [:], kCVPixelBufferMetalCompatibilityKey: true] as CFDictionary, &overlay)
        }
        guard let ov = overlay else { return true }
        var img = band.image(pos: pos)
        if outA < 0.999 { img = img.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: outA)]) }
        if let t = tag { img = img.composited(over: t) }
        img = img.composited(over: CIImage(color: .clear).cropped(to: fullRect))
        let d = CIRenderDestination(pixelBuffer: ov); d.colorSpace = sRGB
        _ = try? ciContext.startTask(toRender: img, to: d).waitUntilCompleted()   // done before Metal reads it
        return true
    }

    /// `wallStart`: wall time of this song's first frame (the video's clock). The strip is Music Radio's Christmas
    /// strip (BandStrip); the channel tag stays put across song changes.
    init(now: SongCard, next: SongCard, offset: Double, channel: String, style: Style, loop: VideoLoop?, wallStart: Double) {
        length = now.length; self.offset = offset; self.style = style; self.loop = loop; self.wallStart = wallStart
        band = BandStrip(now: now, next: next, offset: offset, style: style)
        if style.channelName {
            let c = bitmap(videoW, videoH); drawTag(c, channel, accent: BandStrip.gold)
            tag = gpuImage(c.makeImage()!.cropping(to: CGRect(x: 0, y: 0, width: videoW, height: 200))!)   // top rows only (CG rows run top-down)
                .transformed(by: CGAffineTransform(translationX: 0, y: Double(videoH - 200)))
        } else { tag = nil }
    }

    func render(pos: Double, pool: CVPixelBufferPool) -> CVPixelBuffer? {
        var f = loop?.frame(at: wallStart + pos - offset) ?? VideoScreen.placeholder
        let outA = style.upNext ? 1 : 1 - easeInOut(clamp((pos - (length - 0.8)) / 0.6))
        if let comp = Compositor.shared, let v = loop?.curPB, Compositor.fits(v) {
            let changed = drawOverlay(pos: pos, outA: outA)
            if !changed && v === lastVideo, let l = last { return l }
            if let ov = overlay, let px = newFrame(pool), comp.compose(video: v, overlay: ov, into: px) {
                lastVideo = v; last = px; return px
            }
        }
        f = f.cropped(to: fullRect).composited(over: CIImage(color: .black).cropped(to: fullRect))
        if let t = tag { f = t.composited(over: f) }
        var b = band.image(pos: pos)
        if outA < 0.999 { b = b.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: outA)]) }
        f = b.composited(over: f)
        last = renderFrame(f, pool) ?? last
        return last
    }
}
