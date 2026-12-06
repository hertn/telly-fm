// Draws icon.iconset: the Telly FM mark (Mark.swift) in white on a warm orange tile, the same mark the menu bar shows.
// One simple filled shape, no thin lines, no text (HIG app-icons.md). Drawn as vectors at every size, never scaled.
// Legacy macOS icon: rounded tile drawn in (824 px on the 1024 grid) with a soft drop shadow.
// Run: cat make-icon.swift Mark.swift | swift - && iconutil -c icns icon.iconset -o icon.icns && rm -rf icon.iconset
import AppKit

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: a)
}

func draw(_ px: Int) -> Data {
    let k = CGFloat(px) / 1024
    let c = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.scaleBy(x: k, y: k)  // a 1024 canvas from here on, origin bottom-left
    let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
    let tilePath = CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -10), blur: 22, color: CGColor(gray: 0, alpha: 0.32))
    c.addPath(tilePath); c.setFillColor(.black); c.fillPath()
    c.restoreGState()
    c.saveGState(); c.addPath(tilePath); c.clip()
    c.drawLinearGradient(CGGradient(colorsSpace: nil, colors: [rgb(0xF2A33A), rgb(0xD9480F)] as CFArray, locations: [0, 1])!,
                         start: CGPoint(x: tile.minX, y: tile.maxY), end: CGPoint(x: tile.maxX, y: tile.minY), options: [])
    c.restoreGState()
    // the mark: 100 units = 500 px, its drawing (x 6...94, y 5...80) centred on the tile
    let k2: CGFloat = 5
    c.translateBy(x: tile.midX - 50 * k2, y: tile.midY - 42.5 * k2); c.scaleBy(x: k2, y: k2)
    c.setFillColor(.white); drawMark(c)
    return NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!
}

let dir = "icon.iconset"
try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try! draw(base).write(to: URL(fileURLWithPath: "\(dir)/icon_\(base)x\(base).png"))
    try! draw(base * 2).write(to: URL(fileURLWithPath: "\(dir)/icon_\(base)x\(base)@2x.png"))
}
