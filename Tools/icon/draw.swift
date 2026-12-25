// Draws the app icon's layers:  swiftc Tools/icon/draw.swift -o build/draw-icon && build/draw-icon
// With a folder, it makes a whole icon there as an .iconset too, for when actool can’t.
// (Apps/MacCPC/Resources/AppIcon.icon/icon.json puts them together.)
import AppKit

let out = URL(fileURLWithPath: "Apps/MacCPC/Resources/AppIcon.icon/Assets")
let size = 1024.0
var layers: [String: CGImage] = [:]
func layer(_ name: String, _ draw: (CGContext) -> Void) {
    let c = CGContext(data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    draw(c)
    layers[name] = c.makeImage()!
    try! NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent(name + ".png"))
}
func colour(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: a) }
func box(_ c: CGContext, _ x: Double, _ y: Double, _ w: Double, _ h: Double, _ r: Double, _ k: CGColor) {
    c.addPath(CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: r, cornerHeight: r, transform: nil))
    c.setFillColor(k); c.fillPath()
}
func gradient(_ c: CGContext, _ x: Double, _ y: Double, _ w: Double, _ h: Double, _ r: Double, _ top: CGColor, _ bottom: CGColor) {
    c.saveGState()
    c.addPath(CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: r, cornerHeight: r, transform: nil)); c.clip()
    c.drawLinearGradient(CGGradient(colorsSpace: nil, colors: [top, bottom] as CFArray, locations: nil)!, start: CGPoint(x: 0, y: y + h), end: CGPoint(x: 0, y: y), options: [])
    c.restoreGState()
}

// The screen: blue, with BASIC's yellow, made of pixels.
layer("screen") { c in
    gradient(c, 132, 400, 760, 500, 64, colour(0.3, 0.3, 0.33), colour(0.16, 0.16, 0.18))
    box(c, 176, 444, 672, 412, 30, colour(0.02, 0.02, 0.5))
    let yellow = colour(1, 1, 0.1), p = 17.0
    // “464” in the CPC's sort of character, and the cursor.
    let four = ["00011100", "00111100", "01101100", "11001100", "11111110", "00001100", "00011110"], six = ["00111100", "01100110", "11000000", "11111100", "11000110", "11000110", "01111100"]
    for (n, g) in [four, six, four].enumerated() {
        for (y, row) in g.enumerated() { for (x, b) in row.enumerated() where b == "1" { box(c, 224 + (Double(n) * 9 + Double(x)) * p, 780 - Double(y) * p * 1.35, p + 0.5, p * 1.35 + 0.5, 0, yellow) } }
    }
    box(c, 224, 496, p * 7, p * 7 * 1.1, 0, yellow)
}

// Keys, in the keyboard's colours.
layer("keys") { c in
    gradient(c, 92, 130, 840, 316, 56, colour(0.27, 0.27, 0.3), colour(0.13, 0.13, 0.15))
    let red = (0.86, 0.13, 0.16), green = (0.07, 0.62, 0.29), blue = (0.1, 0.33, 0.86), grey = (0.44, 0.45, 0.49)
    func key(_ x: Double, _ y: Double, _ w: Double, _ k: (Double, Double, Double)) {
        box(c, x, y - 7, w, 74, 13, colour(k.0 * 0.5, k.1 * 0.5, k.2 * 0.5))
        gradient(c, x, y, w, 70, 13, colour(min(1, k.0 * 1.25 + 0.06), min(1, k.1 * 1.25 + 0.06), min(1, k.2 * 1.25 + 0.06)), colour(k.0, k.1, k.2))
    }
    key(130, 342, 76, red); for i in 0..<6 { key(218 + Double(i) * 88, 342, 76, grey) }; key(746, 342, 148, green)
    key(130, 252, 110, green); for i in 0..<5 { key(252 + Double(i) * 88, 252, 76, grey) }; key(692, 252, 202, blue)
    key(130, 162, 148, green); key(290, 162, 418, grey); key(720, 162, 174, blue)
}

if CommandLine.arguments.count > 1 {
    let set = URL(fileURLWithPath: CommandLine.arguments[1])
    try! FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
    for (points, scale) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
        let n = points * scale
        let c = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.interpolationQuality = .high
        c.scaleBy(x: Double(n) / size, y: Double(n) / size)
        // Apple's shape: 824 across, in the middle of 1024.
        let shape = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 186, cornerHeight: 186, transform: nil)
        c.saveGState()
        c.setShadow(offset: CGSize(width: 0, height: -10 * Double(n) / size), blur: 24 * Double(n) / size, color: colour(0, 0, 0, 0.35))
        c.addPath(shape); c.setFillColor(colour(0.8, 0.79, 0.76)); c.fillPath()
        c.restoreGState()
        c.saveGState()
        c.addPath(shape); c.clip()
        gradient(c, 100, 100, 824, 824, 0, colour(0.93, 0.92, 0.88), colour(0.7, 0.69, 0.66))
        c.setShadow(offset: CGSize(width: 0, height: -8 * Double(n) / size), blur: 20 * Double(n) / size, color: colour(0, 0, 0, 0.5))
        for l in ["screen", "keys"] { c.draw(layers[l]!, in: CGRect(x: 100, y: 100, width: 824, height: 824)) }
        c.restoreGState()
        try! NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!
            .write(to: set.appendingPathComponent("icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"))
    }
}
