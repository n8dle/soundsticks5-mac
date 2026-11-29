// Upscales a light-lines-on-colour illustration and thresholds it to a PBM bitmap for potrace.
// Usage: swift scripts/trace-prep.swift in.png out.pbm [scale] [threshold] [x,y,w,h ...masks in source px]
import AppKit

let args = CommandLine.arguments
let input = args[1], output = args[2]
let scale = args.count > 3 ? Int(args[3])! : 4
let threshold = args.count > 4 ? Double(args[4])! : 0.72
let masks: [CGRect] = args.dropFirst(5).map {
    let v = $0.split(separator: ",").map { CGFloat(Double($0)!) }
    return CGRect(x: v[0], y: v[1], width: v[2], height: v[3])
}

let src = NSImage(contentsOfFile: input)!.cgImage(forProposedRect: nil, context: nil, hints: nil)!
let w = src.width * scale, h = src.height * scale
var pixels = [UInt8](repeating: 0, count: w * h)
let ctx = CGContext(data: &pixels, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
ctx.interpolationQuality = .high
ctx.draw(src, in: CGRect(x: 0, y: 0, width: w, height: h))

// Separable box blur (two passes ≈ gaussian) to smooth the jagged low-res edges before thresholding.
func boxBlur(_ radius: Int) {
    var tmp = [UInt8](repeating: 0, count: w * h)
    for y in 0..<h {
        var sum = 0
        for x in -radius...radius { sum += Int(pixels[y * w + min(max(x, 0), w - 1)]) }
        for x in 0..<w {
            tmp[y * w + x] = UInt8(sum / (2 * radius + 1))
            sum += Int(pixels[y * w + min(x + radius + 1, w - 1)]) - Int(pixels[y * w + max(x - radius, 0)])
        }
    }
    for x in 0..<w {
        var sum = 0
        for y in -radius...radius { sum += Int(tmp[min(max(y, 0), h - 1) * w + x]) }
        for y in 0..<h {
            pixels[y * w + x] = UInt8(sum / (2 * radius + 1))
            sum += Int(tmp[min(y + radius + 1, h - 1) * w + x]) - Int(tmp[max(y - radius, 0) * w + x])
        }
    }
}
boxBlur(scale)
boxBlur(scale)

var bits = [UInt8](repeating: 0, count: ((w + 7) / 8) * h)
let rowBytes = (w + 7) / 8
for y in 0..<h {
    for x in 0..<w {
        let sx = CGFloat(x) / CGFloat(scale), sy = CGFloat(y) / CGFloat(scale)  // top-left origin (buffer rows go top→bottom)
        if masks.contains(where: { $0.contains(CGPoint(x: sx, y: sy)) }) { continue }
        if Double(pixels[y * w + x]) / 255 >= threshold {
            bits[y * rowBytes + x / 8] |= 0x80 >> UInt8(x % 8)  // 1 = black in PBM = traced line
        }
    }
}
var data = Data("P4\n\(w) \(h)\n".utf8)
data.append(contentsOf: bits)
try! data.write(to: URL(fileURLWithPath: output))
print("Wrote \(output) \(w)x\(h)")
