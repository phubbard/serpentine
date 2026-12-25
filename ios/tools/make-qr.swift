// Generate a QR PNG with CoreImage — no dependencies, same approach as make_icon.swift.
//   swift ios/tools/make-qr.swift <text> <out.png> [pixel-size]
// Correction level H (30%), so the code still scans with a logo over it, a crease, or a thumb.
import Foundation
import CoreImage
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

let args = CommandLine.arguments
guard args.count >= 3 else {
    FileHandle.standardError.write("usage: make-qr.swift <text> <out.png> [pixels]\n".data(using: .utf8)!)
    exit(2)
}
let text = args[1], outPath = args[2]
let target = args.count > 3 ? (Double(args[3]) ?? 2048) : 2048

guard let filter = CIFilter(name: "CIQRCodeGenerator") else { exit(1) }
filter.setValue(text.data(using: .utf8), forKey: "inputMessage")
filter.setValue("H", forKey: "inputCorrectionLevel")
guard let small = filter.outputImage else { exit(1) }

// Nearest-neighbour upscale: QR modules must stay hard-edged or scanners struggle.
let scale = max(1, (target / small.extent.width).rounded(.down))
let big = small.transformed(by: CGAffineTransform(scaleX: scale, y: scale))

let ctx = CIContext()
guard let cg = ctx.createCGImage(big, from: big.extent) else { exit(1) }
let url = URL(fileURLWithPath: outPath)
guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { exit(1) }
CGImageDestinationAddImage(dest, cg, nil)
guard CGImageDestinationFinalize(dest) else { exit(1) }
print("wrote \(outPath) — \(Int(big.extent.width))x\(Int(big.extent.height)), \(Int(small.extent.width)) modules, level H")
