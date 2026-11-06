// Draws the layers for Resources/AppIcon.icon (strands with over/under gaps, rungs).
// Usage: swiftc -O scripts/make_icon_layers.swift -o /tmp/mk && /tmp/mk Resources/AppIcon.icon/Assets

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let N = 1024, W = CGFloat(N)
let cs = CGColorSpace(name: CGColorSpace.displayP3)!
struct RGB { var r, g, b: CGFloat
    func mix(_ o: RGB, _ t: CGFloat) -> RGB { RGB(r: r + (o.r - r) * t, g: g + (o.g - g) * t, b: b + (o.b - b) * t) }
    func cg(_ a: CGFloat = 1) -> CGColor { CGColor(colorSpace: cs, components: [r, g, b, a])! } }
func hex(_ h: Int) -> RGB { RGB(r: CGFloat((h >> 16) & 255) / 255, g: CGFloat((h >> 8) & 255) / 255, b: CGFloat(h & 255) / 255) }
let c0 = hex(0xFFB55A), c1 = hex(0xFF6F8E), c2 = hex(0xA680FF)
func col(_ t: CGFloat) -> RGB { t < 0.5 ? c0.mix(c1, t * 2) : c1.mix(c2, (t - 0.5) * 2) }

func newCtx() -> CGContext {
    let c = CGContext(data: nil, width: N, height: N, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.translateBy(x: 0, y: W); c.scaleBy(x: 1, y: -1); c.setLineCap(.round); return c
}
func save(_ c: CGContext, _ path: String) {
    let d = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(d, c.makeImage()!, nil); CGImageDestinationFinalize(d)
}
let top: CGFloat = 150, bottom: CGFloat = 874, amp: CGFloat = 200, cx: CGFloat = 512, half: CGFloat = 724.0 / 3
let width: CGFloat = 66, steps = 1200
let front = newCtx(), back = newCtx(), rungs = newCtx()
let phase: CGFloat = 0.28 * .pi
func pt(_ s: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: cx + s * amp * sin(.pi * (y - top) / half + phase), y: y) }
// Crossings sit at top + k*half; the strand passing over alternates. The one underneath gets a gap.
let gap: CGFloat = 30
let crossings: [(y: CGFloat, over: CGFloat)] = (1...3).map { k in (top + (CGFloat(k) - phase / .pi) * half, k % 2 == 1 ? 1 : -1) }
func hidden(_ s: CGFloat, _ p: CGPoint) -> Bool {
    for c in crossings where c.over != s && abs(p.y - c.y) < 120 {
        var yy = c.y - 120
        while yy <= c.y + 120 {
            let o = pt(c.over, yy)
            if hypot(o.x - p.x, o.y - p.y) < width / 2 + gap { return true }
            yy += 2
        }
    }
    return false
}
for s in [1.0, -1.0] as [CGFloat] {
    // One path per visible run, round-capped, coloured by height via a clipped gradient.
    var runs: [[CGPoint]] = [[]]
    for i in 0...steps {
        let y = top + (bottom - top) * CGFloat(i) / CGFloat(steps), p = pt(s, y)
        if hidden(s, p) { if !(runs.last!.isEmpty) { runs.append([]) } } else { runs[runs.count - 1].append(p) }
    }
    for r in runs where r.count > 1 {
        front.saveGState()
        let path = CGMutablePath(); path.addLines(between: r)
        front.addPath(path.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 10))
        front.clip()
        let g = CGGradient(colorsSpace: cs, colors: [c0.cg(), c1.cg(), c2.cg()] as CFArray, locations: [0, 0.5, 1])!
        front.drawLinearGradient(g, start: CGPoint(x: 0, y: top), end: CGPoint(x: 0, y: bottom), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        front.restoreGState()
    }
}
var y = top + 30
while y < bottom - 24 {
    let th = .pi * (y - top) / half + phase, dx = abs(amp * sin(th))
    if dx > 40 {
        rungs.setStrokeColor(hex(0xFFF1DE).cg(1)); rungs.setLineWidth(14)
        rungs.move(to: CGPoint(x: cx - dx + 30, y: y)); rungs.addLine(to: CGPoint(x: cx + dx - 30, y: y)); rungs.strokePath()
    }
    y += 44
}
let dir = CommandLine.arguments[1]
save(front, dir + "/strands.png"); save(rungs, dir + "/rungs.png")
