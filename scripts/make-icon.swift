// Renders the app icon (glass subwoofer dome + two satellite sticks) to a 1024×1024 PNG.
// Usage: swift scripts/make-icon.swift out.png
import AppKit

let size: CGFloat = 1024
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon.png"

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size), bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                           bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let ctx = NSGraphicsContext.current!.cgContext

// Background squircle (macOS icon grid: 824 pt body, 100 pt margin).
let body = NSRect(x: 100, y: 100, width: 824, height: 824)
let bg = NSBezierPath(roundedRect: body, xRadius: 185, yRadius: 185)
NSGraphicsContext.saveGraphicsState()
let shadow = NSShadow()
shadow.shadowColor = color(0x000000, 0.35)
shadow.shadowOffset = NSSize(width: 0, height: -12)
shadow.shadowBlurRadius = 24
shadow.set()
color(0x0E1124).setFill()
bg.fill()
NSGraphicsContext.restoreGraphicsState()
NSGradient(colors: [color(0x232848), color(0x0B0D1C)])!.draw(in: bg, angle: -90)

bg.addClip()

// Ambient glow behind the dome.
NSGradient(colors: [color(0xF47C2C, 0.45), color(0xF47C2C, 0)])!
    .draw(fromCenter: NSPoint(x: 512, y: 400), radius: 0, toCenter: NSPoint(x: 512, y: 400), radius: 380, options: [])

// Surface line.
color(0xFFFFFF, 0.06).setFill()
NSBezierPath(rect: NSRect(x: 100, y: 100, width: 824, height: 200)).fill()

// Satellites.
func satellite(x: CGFloat) {
    let stick = NSRect(x: x - 34, y: 330, width: 68, height: 400)
    let path = NSBezierPath(roundedRect: stick, xRadius: 34, yRadius: 34)
    NSGradient(colors: [color(0xFFFFFF, 0.30), color(0xFFFFFF, 0.10)])!.draw(in: path, angle: 0)
    color(0xFFFFFF, 0.55).setStroke()
    path.lineWidth = 5
    path.stroke()
    for i in 0..<4 {
        let cy = 400 + CGFloat(i) * 82
        let driver = NSBezierPath(ovalIn: NSRect(x: x - 20, y: cy, width: 40, height: 40))
        color(0x0B0D1C, 0.75).setFill()
        driver.fill()
        color(0xFFFFFF, 0.45).setStroke()
        driver.lineWidth = 3
        driver.stroke()
    }
    // Stand.
    color(0xFFFFFF, 0.45).setFill()
    NSBezierPath(rect: NSRect(x: x - 4, y: 278, width: 8, height: 54)).fill()
    NSBezierPath(ovalIn: NSRect(x: x - 52, y: 266, width: 104, height: 22)).fill()
}
satellite(x: 252)
satellite(x: 772)

// Subwoofer dome.
let dome = NSBezierPath()
dome.move(to: NSPoint(x: 350, y: 280))
dome.line(to: NSPoint(x: 674, y: 280))
dome.curve(to: NSPoint(x: 724, y: 450), controlPoint1: NSPoint(x: 714, y: 300), controlPoint2: NSPoint(x: 724, y: 380))
dome.curve(to: NSPoint(x: 512, y: 650), controlPoint1: NSPoint(x: 724, y: 580), controlPoint2: NSPoint(x: 640, y: 650))
dome.curve(to: NSPoint(x: 300, y: 450), controlPoint1: NSPoint(x: 384, y: 650), controlPoint2: NSPoint(x: 300, y: 580))
dome.curve(to: NSPoint(x: 350, y: 280), controlPoint1: NSPoint(x: 300, y: 380), controlPoint2: NSPoint(x: 310, y: 300))
dome.close()

NSGraphicsContext.saveGraphicsState()
dome.addClip()
NSGradient(colors: [color(0xFFFFFF, 0.22), color(0xFFFFFF, 0.06)])!.draw(in: dome, angle: -90)
// Warm light inside the dome (the "fireplace" theme).
NSGradient(colors: [color(0xFFD27A), color(0xF47C2C, 0.95), color(0x9D301F, 0.55), color(0x9D301F, 0)],
           atLocations: [0, 0.35, 0.7, 1], colorSpace: .sRGB)!
    .draw(fromCenter: NSPoint(x: 512, y: 330), radius: 0, toCenter: NSPoint(x: 512, y: 350), radius: 250, options: [])
// Inner woofer silhouette.
color(0x0B0D1C, 0.35).setFill()
NSBezierPath(ovalIn: NSRect(x: 452, y: 500, width: 120, height: 70)).fill()
// Glass highlight.
let highlight = NSBezierPath()
highlight.move(to: NSPoint(x: 346, y: 500))
highlight.curve(to: NSPoint(x: 470, y: 620), controlPoint1: NSPoint(x: 352, y: 570), controlPoint2: NSPoint(x: 400, y: 612))
highlight.lineWidth = 14
highlight.lineCapStyle = .round
color(0xFFFFFF, 0.45).setStroke()
highlight.stroke()
NSGraphicsContext.restoreGraphicsState()

color(0xFFFFFF, 0.6).setStroke()
dome.lineWidth = 6
dome.stroke()

// Base ring.
color(0x05060D, 0.9).setFill()
NSBezierPath(roundedRect: NSRect(x: 340, y: 264, width: 344, height: 26), xRadius: 13, yRadius: 13).fill()

NSGraphicsContext.restoreGraphicsState()
_ = ctx
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("Wrote \(out)")
