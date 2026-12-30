// Draws the icon, a violet plate with three faders, into Resources/AppIcon.icns. Usage: swift Tools/make-icon.swift
import SwiftUI

let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

func picture(_ pixels: Int) -> Data {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
    func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor { CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha) }
    // The plate and margins of the macOS icon grid.
    let plate = CGRect(x: 100, y: 100, width: 824, height: 824), outline = Path(roundedRect: plate, cornerRadius: 186, style: .continuous).cgPath
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -10 * CGFloat(pixels) / 1024), blur: 20 * CGFloat(pixels) / 1024, color: CGColor(gray: 0, alpha: 0.3))
    context.addPath(outline)
    context.setFillColor(color(0x5B50D6))
    context.fillPath()
    context.restoreGState()
    context.addPath(outline)
    context.clip()
    let sky = CGGradient(colorsSpace: space, colors: [color(0x8B7DFF), color(0x3D2FA8)] as CFArray, locations: [0, 1])!
    context.drawLinearGradient(sky, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
    // In the smallest sizes everything is a little thicker, otherwise it is hard to make out.
    let width: CGFloat = pixels <= 32 ? 136 : 116
    for (x, share) in [(300, 0.38), (512, 0.8), (724, 0.56)] as [(CGFloat, CGFloat)] {
        let line = CGRect(x: x - width / 2, y: 262, width: width, height: 500), top = 262 + width / 2 + (500 - width) * share
        func fill(_ rect: CGRect, _ color: CGColor) {
            context.addPath(CGPath(roundedRect: rect, cornerWidth: width / 2, cornerHeight: width / 2, transform: nil))
            context.setFillColor(color)
            context.fillPath()
        }
        fill(line, color(0x1C1260, 0.38))
        fill(CGRect(x: line.minX, y: line.minY, width: width, height: top + width / 2 - line.minY), color(0xFFFFFF, 0.42))
        fill(CGRect(x: line.minX, y: top - width / 2, width: width, height: width).insetBy(dx: 5, dy: 5), color(0xFFFFFF))
    }
    return NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
}

let set = FileManager.default.temporaryDirectory.appending(path: "Lad-\(UUID().uuidString).iconset")
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    try picture(size).write(to: set.appending(path: "icon_\(size)x\(size).png"))
    try picture(size * 2).write(to: set.appending(path: "icon_\(size)x\(size)@2x.png"))
}
let pack = Process()
pack.executableURL = URL(filePath: "/usr/bin/iconutil")
pack.arguments = ["-c", "icns", set.path, "-o", root.appending(path: "Resources/AppIcon.icns").path]
try pack.run()
pack.waitUntilExit()
try FileManager.default.removeItem(at: set)
