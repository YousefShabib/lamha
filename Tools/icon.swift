// Draws the app icon: swift Tools/icon.swift <folder.iconset>
import AppKit
let out = CommandLine.arguments[1]
try! FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
let apricot = NSColor(srgbRed: 1, green: 0.70, blue: 0.42, alpha: 1), coral = NSColor(srgbRed: 0.98, green: 0.45, blue: 0.42, alpha: 1)
func draw(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let t = NSAffineTransform(); t.scale(by: CGFloat(px) / 1024); t.concat()
    let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
    NSGradient(starting: coral, ending: apricot)!.draw(in: tile, angle: 90)
    tile.addClip()
    // The notch, hanging from the top edge.
    NSColor.black.setFill()
    NSBezierPath(roundedRect: NSRect(x: 212, y: 500, width: 600, height: 560), xRadius: 120, yRadius: 120).fill()
    // Progress ring on the left, sound waves on the right.
    let c = NSPoint(x: 372, y: 690)
    let track = NSBezierPath(); track.appendArc(withCenter: c, radius: 78, startAngle: 0, endAngle: 360); track.lineWidth = 32
    NSColor(white: 1, alpha: 0.2).setStroke(); track.stroke()
    let ring = NSBezierPath(); ring.appendArc(withCenter: c, radius: 78, startAngle: 90, endAngle: -160, clockwise: true); ring.lineWidth = 32; ring.lineCapStyle = .round
    apricot.setStroke(); ring.stroke()
    for (i, h) in [70, 150, 210, 110].enumerated() {
        (NSColor.white).setFill()
        NSBezierPath(roundedRect: NSRect(x: 560 + i * 50, y: 690 - h / 2, width: 28, height: h), xRadius: 14, yRadius: 14).fill()
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}
for s in [16, 32, 128, 256, 512] {
    try! draw(s).write(to: URL(fileURLWithPath: "\(out)/icon_\(s)x\(s).png"))
    try! draw(s * 2).write(to: URL(fileURLWithPath: "\(out)/icon_\(s)x\(s)@2x.png"))
}
