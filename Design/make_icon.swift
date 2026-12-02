// Zeichnet das Aether-App-Logo (1024×1024): Schriftzug „Aether“ auf lila Kachel.
// Schreibt Design/AppIcon-1024.png und alle Größen nach Design/AppIcon.iconset.
//
// Aufruf (im Projektordner):  swift Design/make_icon.swift Design
// Danach:                     iconutil -c icns Design/AppIcon.iconset -o Support/AppIcon.icns
//
// Koordinaten: Ursprung oben links, y nach unten (wie im Entwurf).

import AppKit
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

let size = 1024
let space = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(
        srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
        green: CGFloat((hex >> 8) & 0xFF) / 255,
        blue: CGFloat(hex & 0xFF) / 255,
        alpha: alpha)
}

func gradient(_ stops: [(CGColor, CGFloat)]) -> CGGradient {
    CGGradient(colorsSpace: space, colors: stops.map(\.0) as CFArray, locations: stops.map(\.1))!
}

/// Fette, runde Systemschrift: SF Pro Rounded Heavy, sonst Avenir Next Heavy.
func wordmarkFont(size: CGFloat) -> CTFont {
    let base = NSFont.systemFont(ofSize: size, weight: .heavy)
    if let rounded = base.fontDescriptor.withDesign(.rounded),
       let font = NSFont(descriptor: rounded, size: size) {
        return font as CTFont
    }
    if let avenir = NSFont(name: "AvenirNext-Heavy", size: size) { return avenir as CTFont }
    return base as CTFont
}

func makeLine(_ text: String, size: CGFloat) -> CTLine {
    let attrs: [NSAttributedString.Key: Any] = [
        .font: wordmarkFont(size: size),
        .foregroundColor: color(0xFFFFFF),
        .kern: -size * 0.01,
    ]
    return CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attrs))
}

func drawIcon() -> CGImage {
    let ctx = CGContext(
        data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.translateBy(x: 0, y: CGFloat(size))
    ctx.scaleBy(x: 1, y: -1)

    // Kachel: abgerundetes Quadrat, diagonaler Verlauf oben links #8B5CF6 → unten rechts #4C1D95.
    let tile = CGPath(
        roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824),
        cornerWidth: 185, cornerHeight: 185, transform: nil)
    ctx.addPath(tile)
    ctx.clip()
    ctx.drawLinearGradient(
        gradient([(color(0x8B5CF6), 0), (color(0x4C1D95), 1)]),
        start: CGPoint(x: 100, y: 100), end: CGPoint(x: 924, y: 924), options: [])

    // Weicher heller Lichtschein oben Mitte.
    ctx.drawRadialGradient(
        gradient([(color(0xFFFFFF, 0.38), 0), (color(0xE9DDFF, 0.16), 0.45), (color(0xE9DDFF, 0), 1)]),
        startCenter: CGPoint(x: 512, y: 230), startRadius: 0,
        endCenter: CGPoint(x: 512, y: 230), endRadius: 480, options: [])

    // Schriftzug „Aether“: Breite ca. 640 px, zentriert, weiß, leichter weißer Schein.
    var fontSize: CGFloat = 200
    var line = makeLine("Aether", size: fontSize)
    let measured = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds).width
    fontSize *= 640 / measured
    line = makeLine("Aether", size: fontSize)
    let glyphs = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
    // Text in Bildmitte setzen (Glyphen-Rahmen zentrieren, leicht unter die Mitte wegen Lichtschein/Stern).
    let originX = 512 - glyphs.width / 2 - glyphs.minX
    let baselineY = 540 + glyphs.height / 2 + glyphs.minY   // y nach unten: Grundlinie
    ctx.saveGState()
    // CoreText zeichnet mit y nach oben: lokal zurückspiegeln.
    ctx.translateBy(x: originX, y: baselineY)
    ctx.scaleBy(x: 1, y: -1)
    ctx.setShadow(offset: .zero, blur: 34, color: color(0xFFFFFF, 0.55))
    ctx.textPosition = .zero
    CTLineDraw(line, ctx)
    ctx.restoreGState()

    // Kleiner vierzackiger Stern rechts oben über dem „r“.
    let textRight = 512 + glyphs.width / 2
    let textTop = baselineY - glyphs.height - glyphs.minY
    let center = CGPoint(x: textRight - 18, y: textTop - 48)
    let outer: CGFloat = 46, inner: CGFloat = 11
    let star = CGMutablePath()
    for i in 0..<8 {
        let angle = CGFloat(i) * .pi / 4 - .pi / 2
        let r = i % 2 == 0 ? outer : inner
        let p = CGPoint(x: center.x + cos(angle) * r, y: center.y + sin(angle) * r)
        i == 0 ? star.move(to: p) : star.addLine(to: p)
    }
    star.closeSubpath()
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: 18, color: color(0xFFFFFF, 0.7))
    ctx.addPath(star)
    ctx.setFillColor(color(0xFFFFFF))
    ctx.fillPath()
    ctx.restoreGState()

    return ctx.makeImage()!
}

func scaled(_ image: CGImage, to pixels: Int) -> CGImage {
    let ctx = CGContext(
        data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.interpolationQuality = .high
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
    return ctx.makeImage()!
}

func writePNG(_ image: CGImage, to url: URL) {
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else { fatalError("Konnte \(url.path) nicht schreiben") }
}

let design = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Design")
let iconset = design.appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

let icon = drawIcon()
writePNG(icon, to: design.appendingPathComponent("AppIcon-1024.png"))
for base in [16, 32, 128, 256, 512] {
    writePNG(scaled(icon, to: base), to: iconset.appendingPathComponent("icon_\(base)x\(base).png"))
    writePNG(scaled(icon, to: base * 2), to: iconset.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
writePNG(scaled(icon, to: 64), to: design.appendingPathComponent("AppIcon-64.png"))
print("✓ Icon geschrieben: \(design.path)/AppIcon-1024.png und \(iconset.path)")
