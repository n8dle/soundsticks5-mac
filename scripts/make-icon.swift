// Renders the app icon — white line drawing of a 2.1 speaker set on black — to a 1024×1024 PNG.
// Usage: swift scripts/make-icon.swift out.png
import AppKit

let size: CGFloat = 1024
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon.png"

let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size), bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                           bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

// Background squircle (macOS icon grid: 824 pt body, 100 pt margin) with a soft drop shadow.
let bg = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
NSGraphicsContext.saveGraphicsState()
let shadow = NSShadow()
shadow.shadowColor = NSColor(white: 0, alpha: 0.35)
shadow.shadowOffset = NSSize(width: 0, height: -12)
shadow.shadowBlurRadius = 24
shadow.set()
NSColor.black.setFill()
bg.fill()
NSGraphicsContext.restoreGraphicsState()
NSGradient(colors: [NSColor(white: 0.10, alpha: 1), NSColor(white: 0.0, alpha: 1)])!.draw(in: bg, angle: -90)
bg.addClip()

// Drawing space: 660 × 400 units, y pointing down, centred in the icon.
let scale: CGFloat = 1.15
let transform = NSAffineTransform()
transform.translateX(by: (size - 660 * scale) / 2, yBy: size / 2 + 200 * scale)
transform.scaleX(by: scale, yBy: -scale)
transform.concat()

NSColor.white.setStroke()
let lineWidth: CGFloat = 8.5

func stroke(_ path: NSBezierPath, width: CGFloat = lineWidth) {
    path.lineWidth = width
    path.lineCapStyle = .round
    path.lineJoinStyle = .round
    path.stroke()
}

func ellipse(_ cx: CGFloat, _ cy: CGFloat, _ rx: CGFloat, _ ry: CGFloat) -> NSBezierPath {
    NSBezierPath(ovalIn: NSRect(x: cx - rx, y: cy - ry, width: rx * 2, height: ry * 2))
}

/// Half of an ellipse: lower half (y down → larger y) when `lower` is true.
func halfEllipse(_ cx: CGFloat, _ cy: CGFloat, _ rx: CGFloat, _ ry: CGFloat, lower: Bool) -> NSBezierPath {
    let p = NSBezierPath()
    p.appendArc(withCenter: .zero, radius: 1, startAngle: 180, endAngle: 0, clockwise: lower)
    let t = AffineTransform(scaleByX: rx, byY: ry)
    p.transform(using: t)
    p.transform(using: AffineTransform(translationByX: cx, byY: cy))
    return p
}

// MARK: Satellites

func satellite(_ cx: CGFloat) {
    // Base puck.
    stroke(ellipse(cx, 350, 56, 13))
    let side = NSBezierPath()
    side.move(to: NSPoint(x: cx - 56, y: 350))
    side.line(to: NSPoint(x: cx - 56, y: 360))
    side.append(halfEllipse(cx, 360, 56, 13, lower: true))
    side.line(to: NSPoint(x: cx + 56, y: 350))
    stroke(side)
    // Column (filled so it hides the back edge of the puck).
    let column = NSBezierPath(roundedRect: NSRect(x: cx - 40, y: 26, width: 80, height: 316), xRadius: 40, yRadius: 40)
    NSColor.black.setFill()
    column.fill()
    stroke(column)
    // Drivers (double rings).
    for cy: CGFloat in [96, 166, 236, 304] {
        stroke(ellipse(cx, cy, 27, 27))
        stroke(ellipse(cx, cy, 19, 19), width: lineWidth * 0.8)
    }
}

satellite(70)
satellite(590)

// MARK: Subwoofer

// Glass dome.
let dome = NSBezierPath()
dome.move(to: NSPoint(x: 228, y: 366))
dome.curve(to: NSPoint(x: 160, y: 236), controlPoint1: NSPoint(x: 186, y: 340), controlPoint2: NSPoint(x: 160, y: 296))
dome.curve(to: NSPoint(x: 330, y: 20), controlPoint1: NSPoint(x: 160, y: 110), controlPoint2: NSPoint(x: 222, y: 20))
dome.curve(to: NSPoint(x: 500, y: 236), controlPoint1: NSPoint(x: 438, y: 20), controlPoint2: NSPoint(x: 500, y: 110))
dome.curve(to: NSPoint(x: 432, y: 366), controlPoint1: NSPoint(x: 500, y: 296), controlPoint2: NSPoint(x: 474, y: 340))
stroke(dome)

// Top button.
stroke(ellipse(330, 24, 15, 4), width: lineWidth * 0.8)

// Woofer bowl: rim (double line) and body.
stroke(ellipse(330, 244, 158, 30))
stroke(halfEllipse(330, 258, 158, 30, lower: true))
stroke(halfEllipse(330, 262, 150, 98, lower: true))

// Inner dome and cap.
stroke(halfEllipse(330, 221, 100, 62, lower: false))
stroke(ellipse(330, 168, 40, 11))
let capSides = NSBezierPath()
capSides.move(to: NSPoint(x: 290, y: 168))
capSides.line(to: NSPoint(x: 296, y: 182))
capSides.move(to: NSPoint(x: 370, y: 168))
capSides.line(to: NSPoint(x: 364, y: 182))
stroke(capSides)

// Foot.
stroke(ellipse(330, 372, 100, 14))

// MARK: Cables

for (start, end, c1, c2) in [
    (NSPoint(x: 110, y: 318), NSPoint(x: 174, y: 290), NSPoint(x: 140, y: 318), NSPoint(x: 150, y: 290)),
    (NSPoint(x: 550, y: 318), NSPoint(x: 486, y: 290), NSPoint(x: 520, y: 318), NSPoint(x: 510, y: 290)),
] {
    let cable = NSBezierPath()
    cable.move(to: start)
    cable.curve(to: end, controlPoint1: c1, controlPoint2: c2)
    stroke(cable, width: lineWidth * 0.7)
}

NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("Wrote \(out)")
