// Draws the icon, a record with an equalizer for its label, into Resources/AppIcon.icns and docs/icon.png. Usage: swift Tools/make-icon.swift
import SwiftUI

let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

typealias P = CGPath
func rr(_ x: CGFloat,_ y: CGFloat,_ w: CGFloat,_ h: CGFloat,_ r: CGFloat) -> P { P(roundedRect: CGRect(x:x,y:y,width:w,height:h), cornerWidth: min(r,w/2,h/2), cornerHeight: min(r,w/2,h/2), transform: nil) }
func bar(_ cx: CGFloat,_ y0: CGFloat,_ y1: CGFloat,_ w: CGFloat) -> P { rr(cx-w/2,y0,w,y1-y0,w/2) }
func dot(_ x: CGFloat,_ y: CGFloat,_ r: CGFloat) -> P { P(ellipseIn: CGRect(x:x-r,y:y-r,width:2*r,height:2*r), transform: nil) }
func pt(_ x: CGFloat,_ y: CGFloat) -> CGPoint { CGPoint(x:x,y:y) }
enum M { case silver, vinyl }
typealias Art = [(P, M)]

/// The symbol on a square of 700, from the top left corner.
func symbol(label: CGFloat) -> Art {
    var plate = dot(350, 350, label)
    for (x, height) in [(-62, 84), (0, 150), (62, 108)] as [(CGFloat, CGFloat)] {
        let share = label / 128
        plate = plate.subtracting(bar(350 + x * share, 350 - height * share / 2, 350 + height * share / 2, 34 * share))
    }
    return [(dot(350, 350, 272).subtracting(dot(350, 350, label + 12)), .vinyl), (plate, .silver)]
}

let sp = CGColorSpace(name: CGColorSpace.sRGB)!
func col(_ h: UInt32,_ a: CGFloat = 1) -> CGColor { CGColor(srgbRed: CGFloat(h>>16&255)/255, green: CGFloat(h>>8&255)/255, blue: CGFloat(h&255)/255, alpha: a) }
func grad(_ s: [(CGFloat, CGColor)]) -> CGGradient { CGGradient(colorsSpace: sp, colors: s.map(\.1) as CFArray, locations: s.map(\.0))! }
func ctx(_ w: Int,_ h: Int) -> CGContext { let c = CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:0,space:sp,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!; c.interpolationQuality = .high; return c }
let all: CGGradientDrawingOptions = [.drawsBeforeStartLocation,.drawsAfterEndLocation]
/// The slab and the symbol: every part has a side, a polished edge and a shadow.
func icon(_ art: Art,_ px: Int) -> CGImage {
    let c = ctx(px,px), u = CGFloat(px)/1024; c.scaleBy(x:u,y:u)
    let plate = CGRect(x:100,y:100,width:824,height:824)
    func o(_ i: CGFloat) -> P { Path(roundedRect: plate.insetBy(dx:i,dy:i), cornerRadius:186-i, style:.continuous).cgPath }
    c.saveGState(); c.setShadow(offset: CGSize(width:0,height:-12*u), blur:24*u, color: CGColor(gray:0,alpha:0.4)); c.addPath(o(0)); c.setFillColor(col(0)); c.fillPath(); c.restoreGState()
    c.addPath(o(0)); c.clip()
    // The slab: matte, lit from above, a soft gleam low on the right, darker where it bends away.
    c.drawLinearGradient(grad([(0,col(0x5E5957)),(0.28,col(0x403D3D)),(0.62,col(0x1A191A)),(1,col(0x020202))]), start: pt(0,924), end: pt(0,100), options: all)
    c.drawRadialGradient(grad([(0,col(0x8A8684,0.20)),(1,col(0x8A8684,0))]), startCenter: pt(700,330), startRadius: 0, endCenter: pt(700,330), endRadius: 330, options: [])
    for k in 0..<26 { c.addPath(o(CGFloat(k)*1.6).copy(strokingWithWidth: 5, lineCap:.round, lineJoin:.round, miterLimit:10)); c.setFillColor(col(0,0.085*(1-CGFloat(k)/26))); c.fillPath() }
    c.saveGState(); c.addPath(o(1.5).copy(strokingWithWidth: 5, lineCap:.round, lineJoin:.round, miterLimit:10)); c.clip()
    c.drawLinearGradient(grad([(0,col(0xFFFFFF,0.50)),(0.14,col(0xFFFFFF,0.18)),(0.5,col(0xFFFFFF,0.10)),(0.85,col(0xFFFFFF,0.12)),(1,col(0xFFFFFF,0.34))]), start: pt(0,924), end: pt(0,100), options: all); c.restoreGState()
    let z: CGFloat = (px <= 32 ? 1.16 : 0.97) * 824/700
    c.translateBy(x:512,y:512); c.scaleBy(x:z,y:-z); c.translateBy(x:-350,y:-350)
    let deep: CGFloat = 15
    for (p,m) in art {
        let (t,b,s1,s2): (UInt32,UInt32,UInt32,UInt32) = switch m {
        case .silver: (0xFFFFFF,0x9C9C9E,0x8C8C8E,0x3C3C3E)
        case .vinyl: (0x2A2A2C,0x141415,0x3A3A3C,0x0C0C0D) }
        let q = p.boundingBox, y0: CGFloat = 110, y1: CGFloat = 600
        // The shadows on the slab: a wide soft one and a short dark one.
        for (dy,bl,al) in [(CGFloat(34),CGFloat(46),CGFloat(0.55)),(20,14,0.8)] { c.saveGState(); c.setShadow(offset: CGSize(width:0,height:-dy*u*z), blur:bl*u*z, color: CGColor(gray:0,alpha:al)); c.addPath(p); c.setFillColor(col(s2)); c.fillPath(); c.restoreGState() }
        // The side: seen from slightly below, so it shows under every lower edge.
        for k in stride(from: deep, through: 0, by: -0.5) { var mv = CGAffineTransform(translationX: -k*0.16, y: k); let w = k/deep
            c.addPath(p.copy(using:&mv)!); let v = col(s1).components!, d = col(s2).components!, e = w > 0.82 ? 1.55 : 1.0; c.setFillColor(CGColor(srgbRed: min(1,(v[0]*(1-w)+d[0]*w)*e), green: min(1,(v[1]*(1-w)+d[1]*w)*e), blue: min(1,(v[2]*(1-w)+d[2]*w)*e), alpha:1)); c.fillPath() }
        // The dark seam, the face and its polished edge.
        c.addPath(p); c.setFillColor(col(s2)); c.fillPath()
        c.saveGState(); c.addPath(p); c.clip()
        c.drawLinearGradient(grad([(0,col(t)),(1,col(b))]), start: pt(0,y0), end: pt(0,y1), options: all)
        c.drawLinearGradient(grad([(0,col(0xFFFFFF,0)),(1,col(0xFFFFFF,0.16))]), start: pt(150,0), end: pt(560,0), options: all)
        if m == .vinyl {
            // Two pairs of gleams that meet in the middle, as light on grooves does, and the grooves.
            let o = pt(q.midX,q.midY), R = q.width/2, d = col(0x131314), l = col(0xA8A6A8), k = col(0x3A393B)
let stops: [(CGFloat, CGColor)] = [(0,d),(0.06,k),(0.125,l),(0.19,k),(0.27,d),(0.42,d),(0.55,k),(0.625,l),(0.70,k),(0.78,d),(1,d)]
            for i in 0..<480 { let f = CGFloat(i)/480, j = stops.lastIndex { $0.0 <= f }!, A = stops[j], B = stops[min(j+1,stops.count-1)], w = B.0 > A.0 ? (f-A.0)/(B.0-A.0) : 0
                let v = zip(A.1.components!, B.1.components!).map { $0*(1-w)+$1*w }, t = 2 * .pi * f + .pi*0.98
                let e = CGMutablePath(); e.move(to:o); e.addLine(to: pt(o.x+R*1.1*cos(t),o.y+R*1.1*sin(t))); e.addLine(to: pt(o.x+R*1.1*cos(t+0.03),o.y+R*1.1*sin(t+0.03))); e.closeSubpath(); c.addPath(e); c.setFillColor(CGColor(srgbRed:v[0],green:v[1],blue:v[2],alpha:1)); c.fillPath() }
            var r = R*0.93; while r > R*0.30 { c.addEllipse(in: CGRect(x:o.x-r,y:o.y-r,width:2*r,height:2*r)); c.setStrokeColor(col(0,0.5)); c.setLineWidth(max(2.2,R*0.014)); c.strokePath()
                let e = r-max(2.2,R*0.014); c.addEllipse(in: CGRect(x:o.x-e,y:o.y-e,width:2*e,height:2*e)); c.setStrokeColor(col(0xFFFFFF,0.10)); c.setLineWidth(1.6); c.strokePath(); r -= R*0.105 }
        }
        c.addPath(p.copy(strokingWithWidth: 13, lineCap:.round, lineJoin:.round, miterLimit:10)); c.setFillColor(col(s2,0.30)); c.fillPath()
        c.addPath(p.copy(strokingWithWidth: 9, lineCap:.round, lineJoin:.round, miterLimit:10)); c.setFillColor(col(0xFFFFFF, m == .vinyl ? 0.62 : 0.92)); c.fillPath()
        c.restoreGState()
    }
    return c.makeImage()!
}
// In the smallest sizes the label is larger, otherwise its bars run together.
func png(_ size: Int) -> Data { NSBitmapImageRep(cgImage: icon(symbol(label: size <= 32 ? 150 : 112), size)).representation(using: .png, properties: [:])! }

let set = FileManager.default.temporaryDirectory.appending(path: "Lad-\(UUID().uuidString).iconset")
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    try png(size).write(to: set.appending(path: "icon_\(size)x\(size).png"))
    try png(size * 2).write(to: set.appending(path: "icon_\(size)x\(size)@2x.png"))
}
let pack = Process()
pack.executableURL = URL(filePath: "/usr/bin/iconutil")
pack.arguments = ["-c", "icns", set.path, "-o", root.appending(path: "Resources/AppIcon.icns").path]
try pack.run()
pack.waitUntilExit()
try png(256).write(to: root.appending(path: "docs/icon.png"))
try FileManager.default.removeItem(at: set)
