// The Telly FM mark: a solid telly on a stand with a music note cut out of its screen. One drawing for the app icon
// (make-icon.swift) and the menu bar (template image), so both always match. Drawn as vectors at every size.
import CoreGraphics

/// draws the mark in the current fill colour, in a box from (6, 5) to (94, 80): call with the context scaled so that
/// 1 unit = 1/100 of the drawing
func drawMark(_ c: CGContext) {
    c.beginTransparencyLayer(auxiliaryInfo: nil)   // own layer: the note punches through the telly, not what's behind it
    c.addPath(CGPath(roundedRect: CGRect(x: 6, y: 16, width: 88, height: 64), cornerWidth: 17, cornerHeight: 17, transform: nil))
    c.addPath(CGPath(roundedRect: CGRect(x: 38, y: 5, width: 24, height: 7), cornerWidth: 3.5, cornerHeight: 3.5, transform: nil))
    c.fillPath()
    // the note: head, stem and flag composited as one shape first, then punched out in a single pass, so the edges
    // are smooth and the parts show no seams where they meet
    c.saveGState()
    c.setBlendMode(.destinationOut)   // applied when the layer is merged
    c.beginTransparencyLayer(auxiliaryInfo: nil)
    c.setBlendMode(.normal)
    let ctr = CGPoint(x: 43, y: 33), a: CGFloat = 11, b: CGFloat = 8, tilt: CGFloat = 0.38
    c.saveGState(); c.translateBy(x: ctr.x, y: ctr.y); c.rotate(by: tilt)
    c.fillEllipse(in: CGRect(x: -a, y: -b, width: 2 * a, height: 2 * b)); c.restoreGState()
    // the stem's right edge sits on the head's rightmost point: x = sqrt(a²cos² + b²sin²), found at y below
    let ext = (a * a * cos(tilt) * cos(tilt) + b * b * sin(tilt) * sin(tilt)).squareRoot()
    let sR = ctr.x + ext, joinY = ctr.y + (a * a - b * b) * sin(tilt) * cos(tilt) / ext
    let w: CGFloat = 6, sL = sR - w, top: CGFloat = 68
    let p = CGMutablePath()
    p.move(to: CGPoint(x: sL, y: joinY))        // the stem stops where the head is widest, so no corner pokes out
    p.addLine(to: CGPoint(x: sL, y: top))
    p.addLine(to: CGPoint(x: sR, y: top))
    // flag: sweeps out and down to a fine tip, then back up into the stem
    p.addCurve(to: CGPoint(x: sR + 10, y: top - 26), control1: CGPoint(x: sR + 1, y: top - 7), control2: CGPoint(x: sR + 14, y: top - 13))
    p.addCurve(to: CGPoint(x: sR, y: top - 12), control1: CGPoint(x: sR + 11.5, y: top - 18), control2: CGPoint(x: sR + 6, y: top - 12.5))
    p.addLine(to: CGPoint(x: sR, y: joinY))
    p.closeSubpath()
    c.addPath(p); c.fillPath()
    c.endTransparencyLayer()
    c.restoreGState()
    c.endTransparencyLayer()
}
