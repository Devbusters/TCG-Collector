// Draws the app icon and saves it as Resources/AppIcon.icns.
// Usage: swift scripts/make-icon.swift
import AppKit

func color(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

func rounded(_ rect: CGRect, _ radius: CGFloat) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

func fill(_ context: CGContext, _ path: CGPath, from top: CGColor, to bottom: CGColor) {
    let box = path.boundingBox
    let gradient = CGGradient(colorsSpace: nil, colors: [top, bottom] as CFArray, locations: nil)!
    context.saveGState()
    context.addPath(path)
    context.clip()
    context.drawLinearGradient(gradient, start: CGPoint(x: box.midX, y: box.maxY),
                               end: CGPoint(x: box.midX, y: box.minY), options: [])
    context.restoreGState()
}

/// Draws on a 1024-point canvas, whatever the size in pixels.
func draw(_ context: CGContext, pixels: Int) {
    context.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
    let isSmall = pixels <= 32

    // The standard macOS icon shape: 824 points wide, centred, with room for its shadow.
    let table = rounded(CGRect(x: 100, y: 100, width: 824, height: 824), 185)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -10 * CGFloat(pixels) / 1024),
                      blur: 24 * CGFloat(pixels) / 1024, color: color(0x000000, 0.35))
    context.addPath(table)
    context.setFillColor(color(0x0E4A40))
    context.fillPath()
    context.restoreGState()
    fill(context, table, from: color(0x1F8A70), to: color(0x0B3B36))
    context.addPath(table)
    context.clip()

    // Three cards fanned around a point below them.
    let cards: [(angle: CGFloat, top: Int, bottom: Int)] = [
        (20, 0xF2785C, 0xD9503A), (0, 0xF9C64F, 0xEFA52B), (-20, 0xFFFBF0, 0xF1E6CF),
    ]
    for (index, card) in cards.enumerated() {
        context.saveGState()
        // Slightly smaller than drawn, to leave space around the fan.
        context.translateBy(x: 512, y: 159)
        context.scaleBy(x: 0.9, y: 0.9)
        context.rotate(by: card.angle * .pi / 180)
        let shape = CGRect(x: -165, y: 185, width: 330, height: 462)
        let path = rounded(shape, 36)
        context.saveGState()
        context.setShadow(offset: CGSize(width: -8 * CGFloat(pixels) / 1024, height: -8 * CGFloat(pixels) / 1024),
                          blur: 30 * CGFloat(pixels) / 1024, color: color(0x000000, 0.4))
        context.addPath(path)
        context.setFillColor(color(card.bottom))
        context.fillPath()
        context.restoreGState()
        fill(context, path, from: color(card.top), to: color(card.bottom))

        // Only the front card has a face: a picture above lines of text, or just a gem when small.
        if index == cards.count - 1 {
            let gem = CGMutablePath()
            let centre = CGPoint(x: 0, y: isSmall ? shape.midY : shape.midY + 58)
            let (w, h): (CGFloat, CGFloat) = isSmall ? (105, 140) : (78, 104)
            gem.addLines(between: [
                CGPoint(x: centre.x, y: centre.y + h), CGPoint(x: centre.x + w, y: centre.y),
                CGPoint(x: centre.x, y: centre.y - h), CGPoint(x: centre.x - w, y: centre.y),
            ])
            gem.closeSubpath()
            if !isSmall {
                fill(context, rounded(CGRect(x: -129, y: shape.maxY - 300, width: 258, height: 264), 18),
                     from: color(0xBFE3D3), to: color(0x8CCBB5))
                context.setFillColor(color(0xCDBF9F))
                context.addPath(rounded(CGRect(x: -129, y: shape.minY + 98, width: 258, height: 24), 12))
                context.addPath(rounded(CGRect(x: -129, y: shape.minY + 50, width: 170, height: 24), 12))
                context.fillPath()
            }
            fill(context, gem, from: color(0x1F8A70), to: color(0x0E4A40))
            if !isSmall {
                // A lighter facet, so the gem has some depth.
                context.addLines(between: [
                    CGPoint(x: centre.x, y: centre.y + h), CGPoint(x: centre.x, y: centre.y - h),
                    CGPoint(x: centre.x - w, y: centre.y),
                ])
                context.setFillColor(color(0xFFFFFF, 0.18))
                context.fillPath()
            }
        }
        context.restoreGState()
    }
}

func png(pixels: Int) -> Data {
    let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    draw(context, pixels: pixels)
    return NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
}

let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let iconset = FileManager.default.temporaryDirectory.appending(path: "AppIcon-\(UUID()).iconset")
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    try png(pixels: size).write(to: iconset.appending(path: "icon_\(size)x\(size).png"))
    try png(pixels: size * 2).write(to: iconset.appending(path: "icon_\(size)x\(size)@2x.png"))
}
let iconutil = Process()
iconutil.executableURL = URL(filePath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset.path, "-o", root.appending(path: "Resources/AppIcon.icns").path]
try iconutil.run()
iconutil.waitUntilExit()
try FileManager.default.removeItem(at: iconset)
exit(iconutil.terminationStatus)
