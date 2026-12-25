// App Store product-page Header asset (the "Header and Search Results" tab in ASC).
//
//   swift ios/tools/make-header-asset.swift <screenshot.png> <out-dir>
//
// Writes both sizes ASC accepts: 5244x2950 and 3840x1646. Same composition, laid
// out proportionally, because Apple crops the header differently per device and
// orientation — so everything that has to survive stays inside a centred safe
// box rather than drifting to an edge that may be cut.
//
// CoreGraphics only, like make_icon.swift and make-qr.swift: no dependencies.
// Opaque output, because the store rejects alpha.
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import CoreText

let args = CommandLine.arguments
guard args.count >= 3 else {
    FileHandle.standardError.write("usage: make-header-asset.swift <screenshot.png> <out-dir>\n".data(using: .utf8)!)
    exit(2)
}
let srcPath = args[1], outDir = args[2]

guard let srcData = CFURLCreateWithFileSystemPath(nil, srcPath as CFString, .cfurlposixPathStyle, false),
      let srcImgSrc = CGImageSourceCreateWithURL(srcData, nil),
      let shot = CGImageSourceCreateImageAtIndex(srcImgSrc, 0, nil) else {
    FileHandle.standardError.write("cannot read \(srcPath)\n".data(using: .utf8)!); exit(1)
}

let ink   = CGColor(srgbRed: 0.93, green: 0.93, blue: 0.94, alpha: 1)
let muted = CGColor(srgbRed: 0.62, green: 0.63, blue: 0.67, alpha: 1)
let teal  = CGColor(srgbRed: 0.25, green: 0.71, blue: 0.61, alpha: 1)

func draw(width: Int, height: Int, to path: String) {
    let cs = CGColorSpace(name: CGColorSpace.sRGB)!
    guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                              bytesPerRow: 0, space: cs,
                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return }
    let W = CGFloat(width), H = CGFloat(height)

    // Background: the app's own dark, lifted slightly towards the right so the
    // screenshot does not sit on a flat field.
    ctx.setFillColor(CGColor(srgbRed: 0.07, green: 0.07, blue: 0.08, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
    if let grad = CGGradient(colorsSpace: cs, colors: [
        CGColor(srgbRed: 0.05, green: 0.13, blue: 0.12, alpha: 1),
        CGColor(srgbRed: 0.07, green: 0.07, blue: 0.08, alpha: 1)] as CFArray, locations: [0, 1]) {
        ctx.drawLinearGradient(grad, start: CGPoint(x: W, y: H), end: CGPoint(x: W * 0.15, y: 0), options: [])
    }

    // A thin brand rule along the top, the same gradient the dealer card uses.
    if let rule = CGGradient(colorsSpace: cs, colors: [
        CGColor(srgbRed: 0.91, green: 0.45, blue: 0.17, alpha: 1), teal] as CFArray, locations: [0, 1]) {
        ctx.saveGState()
        ctx.clip(to: CGRect(x: 0, y: H - H * 0.009, width: W, height: H * 0.009))
        ctx.drawLinearGradient(rule, start: CGPoint(x: 0, y: 0), end: CGPoint(x: W, y: 0), options: [])
        ctx.restoreGState()
    }

    // Layout: text column left, app window right. Fractions, not pixels, so the
    // two very different aspect ratios get the same picture.
    let pad = W * 0.055
    let textW = W * 0.34
    let availW = W - textW - pad * 2.2
    let aspect = CGFloat(shot.width) / CGFloat(shot.height)
    // Scale to HEIGHT, not width. A 16:10 window shrunk to fit beside a text
    // column leaves the taller canvas (5244x2950) a third empty, so instead the
    // window is sized to fill vertically and the overflow is cropped off its
    // LEFT edge — the plan sidebar — keeping the map, the stats and the handoff
    // buttons, which are the parts worth showing. On the wide canvas
    // (3840x1646) nothing overflows and this is an ordinary fit.
    let shotH = H * 0.86
    let shotW = shotH * aspect
    let frameW = min(availW, shotW)
    let frameRect = CGRect(x: W - pad - frameW, y: (H - shotH) / 2, width: frameW, height: shotH)
    let shotRect = CGRect(x: frameRect.maxX - shotW, y: frameRect.minY, width: shotW, height: shotH)

    // Soft shadow, then the screenshot with rounded corners.
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -H * 0.012), blur: H * 0.035,
                  color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.65))
    let radius = min(frameW, shotH) * 0.028
    let rounded = CGPath(roundedRect: frameRect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    ctx.addPath(rounded); ctx.setFillColor(CGColor(srgbRed: 0.1, green: 0.1, blue: 0.11, alpha: 1)); ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addPath(rounded); ctx.clip()
    ctx.draw(shot, in: shotRect)
    ctx.restoreGState()
    // Hairline edge so the dark screenshot separates from the dark background.
    ctx.addPath(rounded)
    ctx.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.10))
    ctx.setLineWidth(max(1, H * 0.0016)); ctx.strokePath()

    // Text column, vertically centred on the screenshot.
    func line(_ s: String, _ size: CGFloat, _ color: CGColor, _ weight: CGFloat, y: CGFloat) -> CGFloat {
        let font = CTFontCreateUIFontForLanguage(.system, size, nil)!
        let desc = CTFontDescriptorCreateCopyWithAttributes(CTFontCopyFontDescriptor(font), [
            kCTFontTraitsAttribute: [kCTFontWeightTrait: weight]] as CFDictionary)
        let f = CTFontCreateWithFontDescriptor(desc, size, nil)
        // CoreText attribute names, not AppKit's: this tool imports neither
        // AppKit nor UIKit, so .font / .foregroundColor do not exist here.
        let attr = NSAttributedString(string: s, attributes: [
            kCTFontAttributeName as NSAttributedString.Key: f,
            kCTForegroundColorAttributeName as NSAttributedString.Key: color,
            kCTKernAttributeName as NSAttributedString.Key: -size * 0.015])
        let setter = CTFramesetterCreateWithAttributedString(attr)
        let bounds = CGSize(width: textW, height: H)
        let fit = CTFramesetterSuggestFrameSizeWithConstraints(setter, CFRange(location: 0, length: 0), nil, bounds, nil)
        let rect = CGRect(x: pad, y: y - fit.height, width: textW, height: fit.height)
        let frame = CTFramesetterCreateFrame(setter, CFRange(location: 0, length: 0),
                                             CGPath(rect: rect, transform: nil), nil)
        CTFrameDraw(frame, ctx)
        return fit.height
    }

    // line() returns the height it used and draws upward from `y`, so the stack
    // is just a running cursor down the column.
    let titleSize = H * 0.098
    let bodySize  = H * 0.040
    let tagSize   = H * 0.030
    var y = H * 0.76
    y -= line("Rides worth\nriding.", titleSize, ink, 0.58, y: y)
    y -= H * 0.035
    y -= line("Curvy roads, moderate limits, light traffic — and the charge stops planned for an electric bike.",
              bodySize, muted, 0.36, y: y)
    y -= H * 0.040
    _ = line("No subscription · No accounts · No tracking", tagSize, teal, 0.52, y: y)

    guard let img = ctx.makeImage(),
          let url = CFURLCreateWithFileSystemPath(nil, path as CFString, .cfurlposixPathStyle, false),
          let dest = CGImageDestinationCreateWithURL(url, UTType.png.identifier as CFString, 1, nil) else { return }
    CGImageDestinationAddImage(dest, img, nil)
    CGImageDestinationFinalize(dest)
    print("  wrote \(path) (\(width)x\(height))")
}

draw(width: 5244, height: 2950, to: "\(outDir)/header-5244x2950.png")
draw(width: 3840, height: 1646, to: "\(outDir)/header-3840x1646.png")
