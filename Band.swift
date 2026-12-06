// The strip along the bottom of the Your Video look, ported from Music Radio's band.swift (the Christmas fireplace
// channel; user's design, 2026-12-02). Drawn live as a 1920 x 260 picture each frame, laid over the video's bottom rows.
//   layout: rounded cover as tall as the text block | NOW PLAYING / title / artist / bar with the song length at its end
//   build-in (tuning in): bar draws first, then the text rises out of it. Moving parts snap to whole pixels as they land.
//   flip: the cover spins 1.5 turns like a coin and lands on its back (the next song's cover) while the label rolls like
//   a box tipped toward the viewer (NOW PLAYING tips forward and down, NEXT UP comes over the top), the title and artist
//   swap to the next song's (old sinks and fades, new rises) and the bar fades; 5 s later all of it goes back.
//   schedule: first flip 7 s into the song, then every 30 s; none that would end within 30 s of the final NEXT UP;
//   songs under 100 s skip those. The last 10 s flip to NEXT UP and stay, so when the next song starts its cover and
//   title are already up: only the label changes back and the bar draws in.
// Settings: Up next off = no flips (the strip fades out at the song's end instead); Progress bar off = no bar.
import CoreGraphics
import CoreImage
import CoreText
import Foundation

final class BandStrip {
    static let W = 1920, H = 260, bandTop = 820.0   // strip = frame rows 820...1079
    // text block (frame y, top-down): label baseline 919, title 963, artist 1002, bar 1023-1027; the cover spans it.
    static let MARGIN = 52.0, P = 18.0, S = 122.0
    static let coverTop = 1080 - MARGIN - S, tx = MARGIN + S + 24
    static let baseLabel = 919.0, baseTitle = 963.0, baseArtist = 1002.0, barTop = 1023.0
    static let gold = CGColor(srgbRed: 0.95, green: 0.78, blue: 0.5, alpha: 0.95)
    static let FLIP = 1.2, HOLD = 5.0, FINAL = 10.0
    static let faceTop = 889.0, FH = 44
    static let gradient = CGGradient(colorsSpace: sRGB, colors: [CGColor(gray: 0, alpha: 0.5), CGColor(gray: 0, alpha: 0)] as CFArray, locations: [0, 1])!
    /// the dark shade behind the strip, drawn once and kept in GPU memory (drawing it per frame was half the strip's CPU time)
    static let shade: CIImage = {
        let c = bitmap(W, H); c.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: H), options: [])
        return gpuImage(c.makeImage()!)
    }()

    struct Face { let label: CTLine, title: CTLine, artist: CTLine }

    let length: Double, offset: Double, carriedOver: Bool, showBar: Bool, inAt: Double
    let tiles: [CGImage], faces: [Face], total: CTLine, barW: Double
    /// GPU copies of the cover tiles and of each label side (for the coin spin and the label roll)
    lazy var tileCI: [CIImage] = tiles.map(gpuImage)
    lazy var labelCI: [CIImage] = faces.indices.map { k in
        faceCtx.clear(CGRect(x: 0, y: 0, width: BandStrip.W, height: BandStrip.FH))
        put(faceCtx, Double(BandStrip.FH), BandStrip.faceTop, faces[k].label, base: BandStrip.baseLabel, alpha: 1, dy: 0)
        return gpuImage(faceCtx.makeImage()!)
    }
    private var overlays: [CIImage] = []   // GPU layers of this frame (spinning cover, rolling label), over the drawn strip
    var flips: [(Double, Double?)] = []
    let canvas = Canvas(BandStrip.W, BandStrip.H), faceCtx = bitmap(BandStrip.W, BandStrip.FH)
    var ctx: CGContext { canvas.ctx }
    /// the strip while nothing on it moves (0 = NOW PLAYING, 1 = NEXT UP), drawn once without the bar's played part
    private var still: [Int: CIImage] = [:]

    init(now: SongCard, next: SongCard, offset: Double, style: Style) {
        length = now.length; self.offset = offset; showBar = style.progress
        carriedOver = offset < 1 && style.upNext   // the song just started: the last song's NEXT UP already shows this one
        inAt = offset + 0.3                         // build-in start when tuning in mid-song
        tiles = [BandStrip.coverTile(now.cover), BandStrip.coverTile(next.cover)]   // 0 = this song, 1 = next song
        func face(_ label: String, _ s: SongCard) -> Face {
            Face(label: line(label, font(18, 0.3), color: BandStrip.gold, kern: 2.6),
                 title: line(s.title, font(38, 0.4), color: CGColor(gray: 1, alpha: 1), maxWidth: 1200),
                 artist: line(s.artist, font(28, 0.0), color: CGColor(gray: 1, alpha: 0.85), maxWidth: 1200))
        }
        faces = [face("NOW PLAYING", now), face("NEXT UP", next), face("NEXT UP", now)]  // 2: this song, as the last one announced it
        total = line(clock(now.length), font(20, 0.1), color: CGColor(gray: 1, alpha: 0.75))
        barW = min(1000, max(width(faces[0].title), width(faces[0].artist), 380))
        if style.upNext {
            if length >= 100 {
                var s = 7.0
                while s + BandStrip.FLIP + BandStrip.HOLD + BandStrip.FLIP <= length - BandStrip.FINAL - 30 {
                    flips.append((s, s + BandStrip.FLIP + BandStrip.HOLD)); s += 30
                }
            }
            flips.append((length - BandStrip.FINAL, nil))
            flips = flips.filter { $0.0 > offset + 3 || ($0.1 == nil && $0.0 <= offset) }  // tuned in later: skip flips already past
        }
    }

    /// rounded cover with its shadow, (S + 2P) square; a dark tile with a note when the song has no art
    static func coverTile(_ art: CGImage?) -> CGImage {
        let c = bitmap(Int(S + 2 * P), Int(S + 2 * P)), r = CGRect(x: P, y: P, width: S, height: S)
        let round = CGPath(roundedRect: r, cornerWidth: 11, cornerHeight: 11, transform: nil)
        c.saveGState(); c.setShadow(offset: CGSize(width: 0, height: -6), blur: 18, color: CGColor(gray: 0, alpha: 0.6))
        c.addPath(round); c.setFillColor(CGColor(gray: 0, alpha: 1)); c.fillPath(); c.restoreGState()
        c.addPath(round); c.clip()
        if let art = art {
            let k = max(S / Double(art.width), S / Double(art.height))  // fill the square, centred
            let w = Double(art.width) * k, h = Double(art.height) * k
            c.interpolationQuality = .high
            c.draw(art, in: CGRect(x: r.midX - w / 2, y: r.midY - h / 2, width: w, height: h))
        } else {
            c.setFillColor(CGColor(red: 0.25, green: 0.08, blue: 0.08, alpha: 1)); c.fill(r)
            let n = line("♪", font(60, 0), color: CGColor(gray: 1, alpha: 0.5))
            c.textPosition = CGPoint(x: r.midX - width(n) / 2, y: r.midY - 20); CTLineDraw(n, c)
        }
        return c.makeImage()!
    }

    /// text drawn into context `c` whose height is `refH` and whose top row is frame row `refTop`
    func put(_ c: CGContext, _ refH: Double, _ refTop: Double, _ l: CTLine, base: Double, x: Double = BandStrip.tx, alpha: Double, dy: Double) {
        guard alpha > 0.001 else { return }
        c.saveGState(); c.setAlpha(CGFloat(alpha))
        c.setShadow(offset: CGSize(width: 0, height: -2), blur: 12, color: CGColor(gray: 0, alpha: 0.85))
        c.textPosition = CGPoint(x: x, y: refH - (base + dy - refTop)); CTLineDraw(l, c)
        c.restoreGState()
    }
    /// progress bar (drawn on to `draw` of its width) and the song length at its end
    func drawBar(_ c: CGContext, draw: Double, pos: Double, fill showFill: Bool = true) {
        guard draw > 0 else { return }
        let refH = Double(BandStrip.H), tx = BandStrip.tx
        let y = refH - (BandStrip.barTop + 4 - BandStrip.bandTop), w = barW * draw
        c.setFillColor(CGColor(gray: 1, alpha: 0.25))
        c.addPath(CGPath(roundedRect: CGRect(x: tx, y: y, width: w, height: 4), cornerWidth: min(2, w / 2), cornerHeight: 2, transform: nil))
        c.fillPath()
        let fill = showFill ? min(w, barW * clamp(pos / length)) : 0
        if fill > 0 {
            c.setFillColor(CGColor(gray: 1, alpha: 1))
            c.addPath(CGPath(roundedRect: CGRect(x: tx, y: y, width: fill, height: 4), cornerWidth: min(2, fill / 2), cornerHeight: 2, transform: nil))
            c.fillPath()
        }
        put(c, refH, BandStrip.bandTop, total, base: BandStrip.barTop + 9, x: tx + barW + 16, alpha: clamp((draw - 0.6) / 0.4), dy: 0)
    }
    /// cover tile spun by `yaw` around its vertical axis, with perspective; back face = the next song's cover
    func drawSpun(yaw: Double, x: Double, yTop: Double) {
        let isBack = cos(yaw) < 0
        let front = tiles[0], cw = Double(front.width), ch = Double(front.height)
        var img = tileCI[isBack ? 1 : 0]
        if isBack { img = img.transformed(by: CGAffineTransform(scaleX: -1, y: 1).translatedBy(x: -cw, y: 0)) }  // reads right way round
        let wobble = 0.12 * sin(yaw)  // a coin tips a little as it turns
        img = img.applyingFilter("CIExposureAdjust", parameters: ["inputEV": log2(0.55 + 0.45 * abs(cos(yaw)))])
        let cx = x + cw / 2, cy = Double(BandStrip.H) - (yTop - BandStrip.bandTop) - ch / 2, f = 650.0
        func proj(_ px: Double, _ py: Double) -> CIVector {
            let y1 = py * cos(wobble), z1 = py * sin(wobble)
            let x2 = px * cos(yaw) + z1 * sin(yaw), z2 = -px * sin(yaw) + z1 * cos(yaw), s = f / (f + z2)
            return CIVector(x: cx + x2 * s, y: cy + y1 * s)
        }
        let hw = cw / 2, hh = ch / 2  // past 90 degrees the corners swap sides on screen, un-mirroring the back face
        let warped = img.applyingFilter("CIPerspectiveTransform", parameters: [
            "inputTopLeft": proj(-hw, hh), "inputTopRight": proj(hw, hh), "inputBottomLeft": proj(-hw, -hh), "inputBottomRight": proj(hw, -hh)])
        overlays.append(warped)
    }
    /// roll the label from side `from` to side `to` (p 0...1): like a box tipped toward the viewer, the old side
    /// tips forward and down while the new side comes over the top, with perspective and shading
    func drawRoll(from: Int, to: Int, p: Double) {
        let W = BandStrip.W, H = BandStrip.H, FH = BandStrip.FH
        let theta = .pi / 2 * easeInOut(p), r = Double(FH) / 2, f = 1200.0
        let cx = BandStrip.tx + 90, cy = Double(H) - (BandStrip.faceTop - BandStrip.bandTop) - r   // box axis, band coordinates
        for (k, ang) in [(from, theta), (to, theta - .pi / 2)] where cos(ang) > 0.02 {
            let img = labelCI[k].applyingFilter("CIExposureAdjust", parameters: ["inputEV": log2(0.45 + 0.55 * cos(ang))])
            func proj(_ x: Double, _ y: Double) -> CIVector {  // y: up from the side's middle; the side sits r in front of the axis
                let y2 = y * cos(ang) - r * sin(ang), z2 = -y * sin(ang) - r * cos(ang), s = f / (f + z2 + r)
                return CIVector(x: cx + (x - cx) * s, y: cy + y2 * s)
            }
            let warped = img.applyingFilter("CIPerspectiveTransform", parameters: [
                "inputTopLeft": proj(0, r), "inputTopRight": proj(Double(W), r),
                "inputBottomLeft": proj(0, -r), "inputBottomRight": proj(Double(W), -r)])
            overlays.append(warped.cropped(to: CGRect(x: 0, y: 0, width: W, height: H)))
        }
    }

    /// the strip at song second `pos`, as a picture for the frame's bottom 260 rows. Most of the time nothing on it
    /// moves but the bar: then it is the cached still strip plus the bar's played part as a GPU sprite, and the CPU
    /// only draws during the build-in, the flips and the label rolls (a few seconds in every 30)
    func image(pos: Double) -> CIImage {
        guard let side = stillSide(pos) else { return draw(pos: pos, fill: true) }
        if still[side] == nil { still[side] = draw(pos: pos, fill: false, keep: true) }
        guard side == 0 && showBar else { return still[side]! }
        let y = Double(BandStrip.H) - (BandStrip.barTop + 4 - BandStrip.bandTop)
        let done = (barW * clamp(pos / length)).rounded()
        let bar = barDone(done, x: BandStrip.tx, y: 0).transformed(by: CGAffineTransform(scaleX: 1, y: 4.0 / 6).translatedBy(x: 0, y: y * 6 / 4))
        return bar.composited(over: still[side]!)
    }
    /// equal for two positions that look the same, nil while something animates
    func stillKey(_ pos: Double) -> [Int]? {
        stillSide(pos).map { [$0, showBar && $0 == 0 ? Int((barW * clamp(pos / length)).rounded()) : -1] }
    }
    /// which side shows if nothing moves at `pos`, nil while something animates
    func stillSide(_ pos: Double) -> Int? {
        if pos < (carriedOver ? BandStrip.FLIP + 0.05 : inAt + 1.2) { return nil }   // build-in or the song-start roll
        var side = 0
        for (s, back) in flips where pos >= s - 0.05 {
            if pos < s + BandStrip.FLIP + 0.05 { return nil }
            side = 1
            if let b = back, pos >= b - 0.05 { if pos < b + BandStrip.FLIP + 0.05 { return nil }; side = 0 }
        }
        return side
    }

    /// `keep`: a copy that stays (the cached still), else the live surface
    private func draw(pos: Double, fill: Bool, keep: Bool = false) -> CIImage {
        canvas.begin()
        overlays = []
        let H = Double(BandStrip.H), FLIP = BandStrip.FLIP
        ctx.clear(CGRect(x: 0, y: 0, width: BandStrip.W, height: BandStrip.H))

        // which face shows and how far through a flip we are: yaw counts half-turns (3pi = landed on the back)
        var yaw = 0.0, nextness = 0.0, spinning = false  // nextness 0 = NOW PLAYING text, 1 = NEXT UP text
        var roll: (from: Int, to: Int, p: Double)? = nil   // label mid-roll
        if carriedOver && pos < FLIP { roll = (2, 0, clamp(pos / FLIP)) }  // song start: its NEXT UP side rolls to NOW PLAYING
        for (s, back) in flips where pos >= s {
            let p1 = clamp((pos - s) / FLIP)
            yaw = 3 * .pi * easeInOut(p1); nextness = p1; spinning = p1 < 1
            roll = p1 < 1 ? (0, 1, p1) : nil
            if let b = back, pos >= b {
                let p2 = clamp((pos - b) / FLIP)
                yaw = 3 * .pi + 3 * .pi * easeInOut(p2); nextness = 1 - p2; spinning = p2 < 1
                roll = p2 < 1 ? (1, 0, p2) : nil
            }
        }
        let shown = nextness < 0.5 ? 0 : 1

        // build-in: tuned in mid-song = everything rises out of the bar; song just started = only label and bar change
        func part(_ s0: Double, _ d: Double) -> (alpha: Double, e: Double) {
            if carriedOver { return (1, 1) }
            let s = inAt + s0
            return (clamp((pos - s) / (d * 0.8)), easeOut(pos, s, d))
        }
        // title and artist ride the flip: old sinks and fades in the first 40%, new rises in the last 40%
        let fadeOld = clamp((0.4 - nextness) / 0.4), fadeNew = clamp((nextness - 0.6) / 0.4)
        let textAlpha = shown == 0 ? (nextness == 0 ? 1 : fadeOld) : (nextness == 1 ? 1 : fadeNew)
        let textDy = snap(10 * (1 - (shown == 0 ? fadeOld : fadeNew)))
        let face = faces[shown]
        let (al, e) = part(0.55, 0.55), (at, et) = part(0.45, 0.55), (aa, ea) = part(0.35, 0.55)
        if let r = roll {
            drawRoll(from: r.from, to: r.to, p: r.p)
        } else {  // rises out of the bar when tuning in, else simply there
            put(ctx, H, BandStrip.bandTop, face.label, base: BandStrip.baseLabel, alpha: al, dy: snap(22 * (1 - e)))
        }
        put(ctx, H, BandStrip.bandTop, face.title, base: BandStrip.baseTitle, alpha: at * textAlpha, dy: snap(22 * (1 - et)) + textDy)
        put(ctx, H, BandStrip.bandTop, face.artist, base: BandStrip.baseArtist, alpha: aa * textAlpha, dy: snap(22 * (1 - ea)) + textDy)
        // bar: draws on (tuning in, or every song start), fades while NEXT UP shows
        let barAlpha = 1 - clamp(nextness / 0.4)
        if showBar && barAlpha > 0.001 {
            ctx.saveGState(); ctx.setAlpha(CGFloat(barAlpha))
            drawBar(ctx, draw: carriedOver ? easeOut(pos, 0.2, 0.7) : easeOut(pos, inAt, 0.5), pos: pos, fill: fill)
            ctx.restoreGState()
        }
        // cover
        let (ac, ec) = part(0.25, 0.6)
        if ac > 0.001 {
            let x = BandStrip.MARGIN - BandStrip.P + snap(-40 * (1 - ec)), yTop = BandStrip.coverTop - BandStrip.P
            ctx.saveGState(); ctx.setAlpha(CGFloat(ac))
            if spinning {
                let n = overlays.count
                drawSpun(yaw: yaw, x: x, yTop: yTop)
                if ac < 0.999, overlays.count > n {
                    overlays[n] = overlays[n].applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: ac)])
                }
            } else {
                let tile = tiles[nextness == 1 ? 1 : 0]
                ctx.draw(tile, in: CGRect(x: x, y: H - (yTop - BandStrip.bandTop) - Double(tile.height), width: Double(tile.width), height: Double(tile.height)))
            }
            ctx.restoreGState()
        }
        if keep { return canvas.snapshot().composited(over: BandStrip.shade) }
        return overlays.reduce(canvas.image().composited(over: BandStrip.shade)) { $1.composited(over: $0) }
    }
}
