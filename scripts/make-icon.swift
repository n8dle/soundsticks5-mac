// Composes the app icon: a traced white line illustration (PDF) on a black macOS squircle, 1024×1024 PNG.
// Usage: swift scripts/make-icon.swift Resources/IconArt.pdf out.png
import AppKit

let args = CommandLine.arguments
let art = NSImage(contentsOfFile: args[1])!
let out = args[2]
let size: CGFloat = 1024

let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size), bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                           bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
NSGraphicsContext.current!.imageInterpolation = .high

// macOS icon grid: 824 pt body with 100 pt margin, soft drop shadow.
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

// Artwork, centred and fitted to 740 pt wide.
let width: CGFloat = 740
let height = width * art.size.height / art.size.width
art.draw(in: NSRect(x: (size - width) / 2, y: (size - height) / 2, width: width, height: height))

NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("Wrote \(out)")
