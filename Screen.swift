// The cover channel picture, drawn live (ported from Music Radio's screen.swift, user's layout pick 2026-12-02):
// channel tag top left; bottom left NOW PLAYING, title, artist, a bar with the song length and an UP NEXT line on the
// covers' floor; bottom right the cover standing on the floor with the next song's cover peeking out behind it.
// Background = a deep tone of the cover's own colour. Song change: the front cover topples toward the viewer while
// the next one steps forward. Every 30 s the cover turns a little sideways and back while a glint slides across.
// Rendering: Core Image composes each frame on the GPU and renders it once; the text layer is drawn with Core Text only
// when it changes; an unchanged frame reuses the last pixel buffer (low single-digit CPU per channel).
import CoreGraphics
import CoreImage
import CoreText
import CoreVideo
import Foundation
import ImageIO
import Metal

let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
let ciContext: CIContext = {
    if let dev = MTLCreateSystemDefaultDevice() { return CIContext(mtlDevice: dev, options: [.workingColorSpace: sRGB]) }
    return CIContext(options: [.workingColorSpace: sRGB])
}()
let videoW = 1920, videoH = 1080, fps = 25

struct SongCard { let title: String, artist: String, length: Double, cover: CGImage? }

func bitmap(_ w: Int, _ h: Int) -> CGContext {
    CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: sRGB,
              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
}
func font(_ size: CGFloat, _ weight: CGFloat) -> CTFont {
    let base = CTFontCreateUIFontForLanguage(.system, size, nil)!
    let d = CTFontDescriptorCreateCopyWithAttributes(CTFontCopyFontDescriptor(base),
        [kCTFontTraitsAttribute: [kCTFontWeightTrait: weight] as CFDictionary] as CFDictionary)
    return CTFontCreateWithFontDescriptor(d, size, nil)
}
func line(_ s: String, _ f: CTFont, color: CGColor, kern: CGFloat = 0, maxWidth: Double = 10000) -> CTLine {
    let attrs: [NSAttributedString.Key: Any] = [NSAttributedString.Key(kCTFontAttributeName as String): f,
        NSAttributedString.Key(kCTForegroundColorAttributeName as String): color, NSAttributedString.Key(kCTKernAttributeName as String): kern]
    let l = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: attrs))
    let dots = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: attrs))
    return CTLineCreateTruncatedLine(l, maxWidth, .end, dots) ?? l
}
func width(_ l: CTLine) -> Double { CTLineGetTypographicBounds(l, nil, nil, nil) }
func clamp(_ x: Double) -> Double { min(1, max(0, x)) }
func easeOut(_ t: Double, _ s: Double, _ d: Double) -> Double { 1 - pow(1 - clamp((t - s) / d), 4) }
func easeIn(_ p: Double) -> Double { let q = clamp(p); return q * q * q }
func easeInOut(_ p: Double) -> Double { let q = clamp(p); return q < 0.5 ? 4 * q * q * q : 1 - pow(-2 * q + 2, 3) / 2 }
func snap(_ v: Double) -> Double { abs(v) < 0.5 ? 0 : v }
func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }
func clock(_ s: Double) -> String { let v = max(0, Int(s.rounded())); return "\(v / 60):" + String(format: "%02d", v % 60) }

protocol Screen: AnyObject {
    /// the picture at `pos` seconds into the song; may return the previous buffer when nothing changed
    func render(pos: Double, pool: CVPixelBufferPool) -> CVPixelBuffer?
}

typealias Tones = (top: CGColor, bottom: CGColor, accent: CGColor)
/// background black instead of the cover's tone (accent stays the cover's)
func darkened(_ t: Tones, _ coverColour: Bool) -> Tones {
    coverColour ? t : (CGColor(srgbRed: 0.05, green: 0.05, blue: 0.055, alpha: 1), CGColor(srgbRed: 0.01, green: 0.01, blue: 0.012, alpha: 1), t.accent)
}
/// a new pixel buffer from the encoder's pool with the picture rendered into it (BT.709 tagged)
/// a still picture kept in memory the GPU reads directly (IOSurface): a CIImage made from a CGImage gets copied into
/// GPU memory again on every render, which cost the CPU ~40% for one video channel on an M4 (sampled 2026-12-06)
func gpuImage(_ cg: CGImage) -> CIImage {
    var pb: CVPixelBuffer?
    CVPixelBufferCreate(nil, cg.width, cg.height, kCVPixelFormatType_32BGRA,
                        [kCVPixelBufferIOSurfacePropertiesKey: [:], kCVPixelBufferMetalCompatibilityKey: true] as CFDictionary, &pb)
    guard let px = pb else { return CIImage(cgImage: cg) }
    CVPixelBufferLockBaseAddress(px, [])
    defer { CVPixelBufferUnlockBaseAddress(px, []) }
    guard let c = CGContext(data: CVPixelBufferGetBaseAddress(px), width: cg.width, height: cg.height, bitsPerComponent: 8,
                            bytesPerRow: CVPixelBufferGetBytesPerRow(px), space: sRGB,
                            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
    else { return CIImage(cgImage: cg) }
    c.clear(CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
    c.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
    return CIImage(cvPixelBuffer: px, options: [.colorSpace: sRGB])
}

/// a drawing surface the GPU reads directly, for layers that are redrawn now and then (text, the video strip):
/// draw into `ctx` after `begin()`, then take `image()`. Two surfaces take turns, so the picture the last frame used
/// is never drawn over while it may still be in use.
final class Canvas {
    private var bufs: [CVPixelBuffer] = [], ctxs: [CGContext] = [], cur = 0, locked = false
    init(_ w: Int, _ h: Int) {
        for _ in 0..<2 {
            var pb: CVPixelBuffer?
            CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA,
                                [kCVPixelBufferIOSurfacePropertiesKey: [:], kCVPixelBufferMetalCompatibilityKey: true] as CFDictionary, &pb)
            let px = pb!
            CVPixelBufferLockBaseAddress(px, [])
            let c = CGContext(data: CVPixelBufferGetBaseAddress(px), width: w, height: h, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(px),
                              space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
            c.interpolationQuality = .high
            CVPixelBufferUnlockBaseAddress(px, [])
            bufs.append(px); ctxs.append(c)
        }
    }
    var ctx: CGContext { ctxs[cur] }
    /// switch to the other surface and open it for drawing (its old content stays: clear it if needed)
    func begin() {
        if locked { CVPixelBufferUnlockBaseAddress(bufs[cur], []) }
        cur ^= 1; CVPixelBufferLockBaseAddress(bufs[cur], []); locked = true
    }
    /// what was drawn since `begin()`
    func image() -> CIImage {
        if locked { CVPixelBufferUnlockBaseAddress(bufs[cur], []); locked = false }
        return CIImage(cvPixelBuffer: bufs[cur], options: [.colorSpace: sRGB])
    }
    /// a copy that stays as it is (a cached still), from what was drawn since `begin()`
    func snapshot() -> CIImage { let cg = ctx.makeImage()!; _ = image(); return gpuImage(cg) }
}

/// an empty frame from the encoder's pool, tagged BT.709
func newFrame(_ pool: CVPixelBufferPool) -> CVPixelBuffer? {
    var pb: CVPixelBuffer?
    guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb) == kCVReturnSuccess, let px = pb else { return nil }
    CVBufferSetAttachment(px, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
    CVBufferSetAttachment(px, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
    CVBufferSetAttachment(px, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2, .shouldPropagate)
    return px
}
func renderFrame(_ img: CIImage, _ pool: CVPixelBufferPool) -> CVPixelBuffer? {
    guard let px = newFrame(pool) else { return nil }
    let r = CGRect(x: 0, y: 0, width: videoW, height: videoH)
    ciContext.render(img.cropped(to: r), to: px, bounds: r, colorSpace: sRGB)
    return px
}
let barSprite: CIImage = {  // white progress bar with a rounded left end
    let c = bitmap(1200, 6); c.setFillColor(CGColor(gray: 1, alpha: 1))
    c.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: 1200, height: 6), cornerWidth: 3, cornerHeight: 3, transform: nil)); c.fillPath()
    return gpuImage(c.makeImage()!)
}()
let capSprite: CIImage = {  // its rounded right end
    let c = bitmap(6, 6); c.setFillColor(CGColor(gray: 1, alpha: 1)); c.fillEllipse(in: CGRect(x: 0, y: 0, width: 6, height: 6))
    return gpuImage(c.makeImage()!)
}()
/// the played part of a progress bar at (x, y bottom-up), `done` px long: GPU sprites, so a moving bar doesn't make
/// the whole text layer redraw every frame
func barDone(_ done: Double, x: Double, y: Double) -> CIImage {
    guard done > 0 else { return .empty() }
    return capSprite.transformed(by: CGAffineTransform(translationX: x + max(0, done - 6), y: y))
        .composited(over: barSprite.cropped(to: CGRect(x: 0, y: 0, width: max(0, done - 3), height: 6)).transformed(by: CGAffineTransform(translationX: x, y: y)))
}

/// cover fitted in maxW x maxH keeping its shape, rounded corners; dark square with a note without art
func coverImage(_ art: CGImage?, maxW maxCW: Double, maxH maxCH: Double) -> CGImage {
    guard let art = art else {
        let s = maxCH, c = bitmap(Int(s), Int(s)), r = CGRect(x: 0, y: 0, width: s, height: s)
        c.addPath(CGPath(roundedRect: r, cornerWidth: 14, cornerHeight: 14, transform: nil)); c.clip()
        c.setFillColor(CGColor(red: 0.10, green: 0.10, blue: 0.14, alpha: 1)); c.fill(r)
        let n = line("♪", font(s * 0.31, 0), color: CGColor(gray: 1, alpha: 0.3))
        c.textPosition = CGPoint(x: s / 2 - width(n) / 2, y: s / 2 - s * 0.11); CTLineDraw(n, c)
        return c.makeImage()!
    }
    let k = min(maxCW / Double(art.width), maxCH / Double(art.height))
    let w = (Double(art.width) * k).rounded(), h = (Double(art.height) * k).rounded()
    let c = bitmap(Int(w), Int(h)), r = CGRect(x: 0, y: 0, width: w, height: h)
    c.addPath(CGPath(roundedRect: r, cornerWidth: 14, cornerHeight: 14, transform: nil)); c.clip()
    c.interpolationQuality = .high; c.draw(art, in: r)
    return c.makeImage()!
}
/// the cover's average colour as hue/saturation; background = deep tone of it, accent = light tone of it
func tones(_ art: CGImage?) -> (top: CGColor, bottom: CGColor, accent: CGColor) {
    var px = [UInt8](repeating: 0, count: 4)
    if let art = art, let c = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: sRGB,
                                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
        c.interpolationQuality = .medium; c.draw(art, in: CGRect(x: 0, y: 0, width: 1, height: 1))
    } else { px = [60, 60, 70, 255] }
    let r = Double(px[0]) / 255, g = Double(px[1]) / 255, b = Double(px[2]) / 255
    let mx = max(r, g, b), mn = min(r, g, b), l = (mx + mn) / 2
    var h = 0.0, s = 0.0
    if mx != mn {
        let d = mx - mn; s = l > 0.5 ? d / (2 - mx - mn) : d / (mx + mn)
        h = mx == r ? (g - b) / d + (g < b ? 6 : 0) : mx == g ? (b - r) / d + 2 : (r - g) / d + 4; h /= 6
    }
    func col(_ h: Double, _ s: Double, _ l: Double) -> CGColor {
        func f(_ n: Double) -> Double { let k = (n + h * 12).truncatingRemainder(dividingBy: 12); return l - s * min(l, 1 - l) * max(-1, min(k - 3, 9 - k, 1)) }
        return CGColor(srgbRed: f(0), green: f(8), blue: f(4), alpha: 1)
    }
    let sat = min(s, 0.55)
    return (col(h, sat, 0.13), col(h, sat, 0.06), sat < 0.12 ? CGColor(srgbRed: 0.95, green: 0.90, blue: 0.82, alpha: 1) : col(h, max(sat, 0.45), 0.74))
}
/// the soft shadow under a cover, blurred once: drawn every frame as a plain image (live CG shadow blur cost ~95% CPU)
func shadowSprite(_ img: CGImage, pad shadowPad: Double = 160) -> CGImage {
    let w = Double(img.width), h = Double(img.height)
    let ext = CGRect(x: 0, y: 0, width: w + 2 * shadowPad, height: h + 2 * shadowPad)
    let m = bitmap(Int(ext.width), Int(ext.height))
    m.setFillColor(CGColor(gray: 0, alpha: 0.55))
    m.fill(CGRect(x: shadowPad, y: shadowPad, width: w, height: h))
    let blurred = CIImage(cgImage: m.makeImage()!).clampedToExtent().applyingGaussianBlur(sigma: 40).cropped(to: ext)
    return ciContext.createCGImage(blurred, from: ext)!
}
func backdrop(_ t: (top: CGColor, bottom: CGColor, accent: CGColor)) -> CGImage {
    let c = bitmap(videoW, videoH)
    c.drawLinearGradient(CGGradient(colorsSpace: sRGB, colors: [t.top, t.bottom] as CFArray, locations: [0, 1])!,
                         start: CGPoint(x: 0, y: videoH), end: CGPoint(x: Double(videoW) * 0.36, y: 0), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    // fine grain (about ±2 of 255): a dark 8-bit gradient through H.264 shows bands; static noise breaks them up.
    // Own grain per channel: the same grain on R, G and B only dithers brightness, so colour (U/V) still stepped
    // (pink to grey staircase on dark tinted backgrounds, seen 2026-12-06)
    let p = c.data!.bindMemory(to: UInt8.self, capacity: videoW * videoH * 4)
    var seed: UInt32 = 0x9E3779B9
    for i in 0..<(videoW * videoH) {
        seed = seed &* 1664525 &+ 1013904223
        let r = seed >> 8  // LCG low bits repeat quickly: use the top 24
        for ch in 0..<3 {
            let b = r >> UInt32(ch * 8)
            let d = Int(b & 3) + Int((b >> 2) & 3) - 3  // triangular -3...3, mostly -1...1
            let v = Int(p[i * 4 + ch]) + d; p[i * 4 + ch] = UInt8(max(0, min(255, v)))
        }
    }
    return c.makeImage()!
}

final class CoverScreen: Screen {
    // layout, frame coords (top-down)
    let M = 120.0, FLOOR = 880.0, coverRight = 1720.0, maxCW = 760.0, maxCH = 640.0
    let peekDX = 80.0, peekDY = -42.0, peekScale = 0.82
    let baseLabel = 637.0, baseTitle = 703.0, baseArtist = 750.0, barTop = 804.0, baseUp = 879.0, barW = 700.0, textW = 900.0
    let shadowPad = 160.0, idleDur = 2.4, CHANGE = 1.4
    let H = Double(videoH)
    let white = CGColor(gray: 1, alpha: 1)
    let frameRect = CGRect(x: 0, y: 0, width: videoW, height: videoH)

    let style: Style
    let length: Double, offset: Double, carriedOver: Bool, inAt: Double, changeAt: Double
    var cw: [Double] = [], chh: [Double] = []
    var tone: [(top: CGColor, bottom: CGColor, accent: CGColor)] = []
    var coverCI: [CIImage] = [], shadowCI: [CIImage] = [], backCI: [CIImage] = []
    var titles: [CTLine] = [], artists: [CTLine] = [], nowLabel: [CTLine] = []
    var upLabel: CTLine!, upTitle: CTLine!, upArtist: CTLine!, total: CTLine!, tag: CTLine?
    var idleStarts: [Double] = []
    let glint: CIImage
    let canvas = Canvas(videoW, videoH)  // text layer (transparent), redrawn only when it changes
    var ctx: CGContext { canvas.ctx }
    var frame = CIImage.empty()
    var still = false, textKey: [Int] = [], textCI = CIImage.empty()
    var last: CVPixelBuffer?, lastDone = -1.0

    /// `offset`: where in the song the picture starts (tune-in mid-song builds the layout in; < 1 s = carried over
    /// from the previous song's change, already in place)
    init(now: SongCard, next: SongCard, offset: Double, channel: String, style: Style) {
        self.style = style
        length = now.length; self.offset = offset
        carriedOver = offset < 1
        inAt = offset + 0.3; changeAt = now.length - 1.6
        glint = {
            let w = 220, h = 1800, c = bitmap(w, h)
            c.drawLinearGradient(CGGradient(colorsSpace: sRGB, colors: [CGColor(gray: 1, alpha: 0), CGColor(gray: 1, alpha: 0.32), CGColor(gray: 1, alpha: 0)] as CFArray,
                                            locations: [0, 0.5, 1])!, start: .zero, end: CGPoint(x: w, y: 0), options: [])
            return gpuImage(c.makeImage()!).transformed(by: CGAffineTransform(rotationAngle: -0.35))
        }()
        let covers = [now.cover, next.cover].map { coverImage($0, maxW: maxCW, maxH: maxCH) }
        tone = [now.cover, next.cover].map { darkened(tones($0), style.coverColour) }
        cw = covers.map { Double($0.width) }; chh = covers.map { Double($0.height) }
        coverCI = covers.map { gpuImage($0) }
        shadowCI = covers.map { gpuImage(shadowSprite($0, pad: shadowPad)) }
        backCI = tone.map { gpuImage(backdrop($0)) }
        for s in [now, next] {
            titles.append(fitted(s.title, 52, 40, textW, 0.4))
            artists.append(line(s.artist, font(32, 0), color: CGColor(gray: 1, alpha: 0.7), maxWidth: textW))
        }
        nowLabel = tone.map { line("NOW PLAYING", font(24, 0.3), color: $0.accent, kern: 3) }
        upLabel = line("UP NEXT", font(22, 0.3), color: tone[0].accent, kern: 3)
        upTitle = line(next.title, font(28, 0.4), color: white, maxWidth: 520)
        upArtist = line(next.artist, font(28, 0), color: CGColor(gray: 1, alpha: 0.6), maxWidth: textW - 140 - min(520, width(upTitle)) - 16)
        total = line(clock(length), font(28, 0), color: CGColor(gray: 1, alpha: 0.75))
        let ch = channel.uppercased()
        tag = ch.isEmpty || !style.channelName ? nil : line(ch.count <= 12 ? ch + " RADIO" : ch, font(24, 0.4), color: tone[0].accent, kern: 3, maxWidth: 900)
        var s = 10.0
        while s + idleDur < changeAt - 8 { idleStarts.append(s); s += 30 }
    }

    func fy(_ y: Double) -> Double { H - y }

    func fitted(_ s: String, _ maxSize: CGFloat, _ minSize: CGFloat, _ w: Double, _ weight: CGFloat) -> CTLine {
        var size = maxSize
        while size > minSize && width(line(s, font(size, weight), color: white)) > w { size -= 2 }
        return line(s, font(size, weight), color: white, maxWidth: w)
    }

    func put(_ l: CTLine, x: Double, base: Double, alpha: Double, dy: Double = 0) {
        guard alpha > 0.001 else { return }
        ctx.saveGState(); ctx.setAlpha(CGFloat(alpha))
        ctx.textPosition = CGPoint(x: x, y: fy(base + dy)); CTLineDraw(l, ctx)
        ctx.restoreGState()
    }
    func faded(_ im: CIImage, _ alpha: Double) -> CIImage {
        alpha > 0.999 ? im : im.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: alpha)])
    }
    /// put `im` on top of the frame so far
    func over(_ im: CIImage, _ alpha: Double = 1) { if alpha > 0.001 { frame = faded(im, alpha).composited(over: frame) } }
    /// a cover through `place`, which maps a point of it (x right, y up, from its centre) to 3D (z toward the viewer
    /// negative) around frame point (cx, cy); perspective, shading, and its soft shadow following its on-screen box
    func drawCover(_ k: Int, cx: Double, cy: Double, alpha: Double = 1, shade: Double = 1, shadow: Double = 1, glintAt: Double? = nil,
                   place: (Double, Double) -> (Double, Double, Double)) {
        guard alpha > 0.001 else { return }
        let f = 2400.0, ccy = fy(cy), hw = cw[k] / 2, hh = chh[k] / 2
        func proj(_ px: Double, _ py: Double) -> CIVector {
            let (x, y, z) = place(px, py), s = f / (f + z)
            return CIVector(x: cx + x * s, y: ccy + y * s)
        }
        var im = coverCI[k]
        if shade < 0.999 { im = im.applyingFilter("CIExposureAdjust", parameters: ["inputEV": log2(max(0.05, shade))]) }
        let warped = im.applyingFilter("CIPerspectiveTransform", parameters: [
            "inputTopLeft": proj(-hw, hh), "inputTopRight": proj(hw, hh), "inputBottomLeft": proj(-hw, -hh), "inputBottomRight": proj(hw, -hh)])
        let e = warped.extent, sx = e.width / cw[k], sy = e.height / chh[k]
        if shadow > 0.01 {
            over(shadowCI[k].transformed(by: CGAffineTransform(translationX: e.minX - shadowPad * sx, y: e.minY - 24 - shadowPad * sy).scaledBy(x: sx, y: sy)),
                 alpha * shadow)
        }
        var lit = warped
        if let g = glintAt {  // the band crosses the cover from left to right as g goes 0...1
            let gx = e.minX - 500 + (e.width + 700) * g
            lit = glint.transformed(by: CGAffineTransform(translationX: gx, y: e.minY - 300)).applyingFilter("CISourceAtopCompositing", parameters: [kCIInputBackgroundImageKey: warped])
        }
        over(lit, alpha)
    }
    func flat(scale: Double = 1, yaw: Double = 0) -> (Double, Double) -> (Double, Double, Double) {
        { px0, py0 in
            let px = px0 * scale, py = py0 * scale
            return (px * cos(yaw), py, -px * sin(yaw))
        }
    }
    /// cover k in front (standing on the floor, right edge fixed) and peeking behind cover `front` (top-right corner out)
    func frontPose(_ k: Int) -> (x: Double, y: Double) { (coverRight - cw[k] / 2, FLOOR - chh[k] / 2) }
    func peekScaleOf(_ k: Int, behind f: Int) -> Double { min(peekScale * chh[f] / chh[k], 0.9 * cw[f] / cw[k], 1) }
    func peekPose(_ k: Int, behind f: Int) -> (x: Double, y: Double) {
        let s = peekScaleOf(k, behind: f)
        return (coverRight + peekDX - cw[k] * s / 2, FLOOR - chh[f] + peekDY + chh[k] * s / 2)
    }
    func idleT(_ pos: Double) -> Double? { idleStarts.first { pos >= $0 && pos < $0 + idleDur }.map { pos - $0 } }

    /// the picture at `pos` seconds into the song; returns the last buffer again when nothing changed
    func render(pos: Double, pool: CVPixelBufferPool) -> CVPixelBuffer? {
        let raw = clamp((pos - changeAt) / CHANGE), ch = easeInOut(raw)
        // between the build-in, the occasional move and the song change nothing moves but the bar: reuse the last frame
        let coversStill = raw == 0 && idleT(pos) == nil && pos > (carriedOver ? 2 : inAt + 2.5)
        frame = backCI[0]
        over(backCI[1], ch)

        func part(_ s0: Double, _ d: Double) -> (alpha: Double, e: Double) {
            if carriedOver { return (1, 1) }
            let s = inAt + s0
            return (clamp((pos - s) / (d * 0.8)), easeOut(pos, s, d))
        }
        let upIn = easeOut(pos, carriedOver ? 0.6 : inAt + 1.0, 0.8), upOut = 1 - clamp(ch / 0.4)
        let it = idleT(pos)
        let glintAt = it.map { easeInOut($0 / idleDur) }
        // the cover turns a little sideways and back, like a sleeve turned in the hand, and the light slides across
        let tiltYaw = 0.22 * (it.map { sin(.pi * easeInOut($0 / idleDur)) } ?? 0)
        let (ac, ec) = part(0.0, 0.7)
        let fp0 = frontPose(0), dy0 = snap(30 * (1 - ec))

        // next cover: slides out from behind as the song starts, steps forward in the change while the front one
        // topples toward the viewer, hinged on its bottom edge, darkening, gone when edge-on
        let leave = easeIn(clamp(raw / 0.75)), step = easeInOut(clamp((raw - 0.25) / 0.75))
        let peekOut = carriedOver ? easeOut(pos, 0.5, 1.0) : min(upIn, ac)
        let pk = peekPose(1, behind: 0), fp = frontPose(1), ps = peekScaleOf(1, behind: 0)
        let restX = lerp(fp0.x, pk.x, peekOut), restY = lerp(fp0.y, pk.y, peekOut)
        drawCover(1, cx: lerp(restX, fp.x, step), cy: lerp(restY, fp.y, step),
                  alpha: ch > 0 ? 1 : ac * peekOut, shade: lerp(0.5, 1, step), shadow: 0.6 + 0.4 * step,
                  place: flat(scale: lerp(ps, 1, step)))
        let ang = .pi / 2 * leave, h0 = chh[0] / 2
        if ang < .pi / 2 - 0.02 {
            drawCover(0, cx: fp0.x, cy: fp0.y + dy0, alpha: ac, shade: 1 - 0.6 * leave, shadow: 1 - leave, glintAt: glintAt) { px, py in
                let (x, y, z) = self.flat(yaw: tiltYaw)(px, py)
                let yb = y + h0
                return (x, -h0 + yb * cos(ang), z - yb * sin(ang))
            }
        }

        // text layer: everything below decides what it shows; it is redrawn only when one of those values changes
        let (tagA, _) = part(0.2, 0.6)
        let oldA = 1 - clamp(ch / 0.45), newA = clamp((ch - 0.55) / 0.45)
        let (al, e) = part(0.55, 0.55), (at, et) = part(0.45, 0.55), (aa, ea) = part(0.35, 0.55)
        let draw = carriedOver ? easeOut(pos, 0.2, 0.7) : easeOut(pos, inAt, 0.5)
        let fillPx = (barW * draw * 2).rounded() / 2, donePx = (min(barW * draw, barW * clamp(pos / length)) * 2).rounded() / 2
        let upA = style.upNext ? upIn * upOut : 0
        let key = [tagA, oldA, newA, al, e, at, et, aa, ea, draw, upA, upIn].map { Int(($0 * 1000).rounded()) } + [Int(fillPx * 2)]
        let textChanged = key != textKey
        if textChanged {
            textKey = key
            canvas.begin()
            ctx.clear(frameRect)
            if let tg = tag, tagA > 0.001 {
                let w = width(tg)
                ctx.saveGState(); ctx.setAlpha(CGFloat(0.8 * tagA))
                ctx.setStrokeColor(tone[0].accent); ctx.setLineWidth(2)
                ctx.addPath(CGPath(roundedRect: CGRect(x: M + 1, y: fy(64 + 44) + 1, width: w + 28 - 2, height: 44 - 2), cornerWidth: 8, cornerHeight: 8, transform: nil))
                ctx.strokePath()
                ctx.textPosition = CGPoint(x: M + 14, y: fy(64 + 31)); CTLineDraw(tg, ctx)
                ctx.restoreGState()
            }
            // this song's text lifts away in the change and the next one's rises in
            put(nowLabel[0], x: M, base: baseLabel, alpha: al * (1 - newA), dy: snap(30 * (1 - e)))
            put(nowLabel[1], x: M, base: baseLabel, alpha: newA)
            put(titles[0], x: M, base: baseTitle, alpha: at * oldA, dy: snap(30 * (1 - et)) - snap(14 * (1 - oldA)))
            put(artists[0], x: M, base: baseArtist, alpha: aa * oldA, dy: snap(30 * (1 - ea)) - snap(14 * (1 - oldA)))
            put(titles[1], x: M, base: baseTitle, alpha: newA, dy: snap(14 * (1 - newA)))
            put(artists[1], x: M, base: baseArtist, alpha: newA, dy: snap(14 * (1 - newA)))
            // bar: draws on at the start, fades out in the change
            if style.progress && draw > 0 && oldA > 0.001 {
                ctx.saveGState(); ctx.setAlpha(CGFloat(oldA))
                let y = fy(barTop + 6), w = fillPx
                ctx.setFillColor(CGColor(gray: 1, alpha: 0.22))
                ctx.addPath(CGPath(roundedRect: CGRect(x: M, y: y, width: w, height: 6), cornerWidth: min(3, w / 2), cornerHeight: 3, transform: nil)); ctx.fillPath()
                ctx.restoreGState()
                put(total, x: M + barW + 22, base: barTop + 13, alpha: oldA * clamp((draw - 0.6) / 0.4))
            }
            // UP NEXT on the floor line
            let ux = M + snap(30 * (1 - upIn))
            put(upLabel, x: ux, base: baseUp, alpha: upA)
            put(upTitle, x: ux + width(upLabel) + 18, base: baseUp, alpha: upA)
            put(upArtist, x: ux + width(upLabel) + 18 + width(upTitle) + 16, base: baseUp, alpha: upA)
            textCI = canvas.image()
        }
        over(textCI)
        if style.progress && draw > 0 && oldA > 0.001 { over(barDone(donePx, x: M, y: fy(barTop + 6)), oldA) }

        defer { still = coversStill; lastDone = donePx }
        if still && coversStill && !textChanged && donePx == lastDone, let l = last { return l }
        // a fresh buffer each render: the encoder may still be reading the last one
        last = renderFrame(frame, pool) ?? last
        return last
    }
}
