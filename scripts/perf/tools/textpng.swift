import AppKit
import Foundation

// usage: textpng <out.png> <pixel-size> <weight> <#rrggbb[aa]> <text>
//   weight: regular | medium | semibold | bold
// Draws one line of text in the system font (SF Pro, with the real weight — ImageMagick only
// reaches the regular one of the variable font) onto a transparent PNG cut to the text's bounds.
// The pictures of the demo video use it for captions and keycaps.

let args = CommandLine.arguments
guard args.count == 6, let size = Double(args[2]) else {
    fputs("usage: textpng <out.png> <pixel-size> <weight> <#rrggbb[aa]> <text>\n", stderr)
    exit(2)
}

func color(_ hex: String) -> NSColor {
    var value: UInt64 = 0
    let digits = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
    Scanner(string: digits).scanHexInt64(&value)
    let hasAlpha = digits.count == 8
    let r = CGFloat((value >> (hasAlpha ? 24 : 16)) & 0xff) / 255
    let g = CGFloat((value >> (hasAlpha ? 16 : 8)) & 0xff) / 255
    let b = CGFloat((value >> (hasAlpha ? 8 : 0)) & 0xff) / 255
    let a = hasAlpha ? CGFloat(value & 0xff) / 255 : 1
    return NSColor(srgbRed: r, green: g, blue: b, alpha: a)
}

let weights: [String: NSFont.Weight] = ["regular": .regular, "medium": .medium, "semibold": .semibold, "bold": .bold]
let font = NSFont.systemFont(ofSize: CGFloat(size), weight: weights[args[3]] ?? .regular)
let text = NSAttributedString(string: args[5], attributes: [.font: font, .foregroundColor: color(args[4])])

let bounds = text.boundingRect(with: NSSize(width: 100_000, height: 100_000), options: [.usesLineFragmentOrigin])
// Room for the ascender and the descender of every glyph, whatever this line holds.
let width = Int(ceil(bounds.width)) + 2
let height = Int(ceil(font.ascender - font.descender)) + 2

guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
                                 bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                 colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
      let context = NSGraphicsContext(bitmapImageRep: rep)
else { exit(1) }
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = context
text.draw(at: NSPoint(x: 1, y: 1 - font.descender))
NSGraphicsContext.restoreGraphicsState()

guard let png = rep.representation(using: .png, properties: [:]) else { exit(1) }
try png.write(to: URL(fileURLWithPath: args[1]))
