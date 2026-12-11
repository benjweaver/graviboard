// Generates Sileo depiction header (1290x806) and Featured banner (789x444)
// matching apt.benjweaver.dev's art style: dark tile gradient (#2C2C2E -> #1C1C1E),
// radial accent glow (#FF8A3D), soft drop shadow behind the icon, and fine grain.
//
// Usage: swift Artwork/make-package-art.swift <icon-master.png> <output-dir>

import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count >= 3 else {
    fputs("Usage: swift make-package-art.swift <icon-master.png> <output-dir>\n", stderr)
    exit(2)
}

let iconURL = URL(fileURLWithPath: CommandLine.arguments[1])
let outDir = URL(fileURLWithPath: CommandLine.arguments[2])
try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

guard let iconData = try? Data(contentsOf: iconURL),
      let iconProvider = CGDataProvider(data: iconData as CFData),
      let iconImage = CGImage(pngDataProviderSource: iconProvider,
                              decode: nil,
                              shouldInterpolate: true,
                              intent: .defaultIntent) else {
    fputs("Failed to load icon PNG at \(iconURL.path)\n", stderr)
    exit(1)
}

func color(_ hex: UInt32, _ alpha: CGFloat = 1.0) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255.0,
            green: CGFloat((hex >> 8) & 0xFF) / 255.0,
            blue: CGFloat(hex & 0xFF) / 255.0,
            alpha: alpha)
}

func drawArt(filename: String, width: Int, height: Int, cx: CGFloat, cy: CGFloat, iconSize: CGFloat, glowRadiusFrac: CGFloat) throws {
    let w = CGFloat(width)
    let h = CGFloat(height)
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(data: nil,
                        width: width,
                        height: height,
                        bitsPerComponent: 8,
                        bytesPerRow: 0,
                        space: space,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!

    // Background gradient (#2C2C2E top -> #1C1C1E bottom; CG y=0 is bottom)
    let bg = CGGradient(colorsSpace: space,
                        colors: [color(0x2C2C2E), color(0x1C1C1E)] as CFArray,
                        locations: [0.0, 1.0])!
    ctx.drawLinearGradient(bg, start: CGPoint(x: 0, y: h), end: CGPoint(x: 0, y: 0), options: [])

    // Radial accent glow centered behind icon (cy in top-down coords -> h * (1 - cy))
    let center = CGPoint(x: w * cx, y: h * (1.0 - cy))
    let glow = CGGradient(colorsSpace: space,
                          colors: [
                              color(0xFF8A3D, 0.34),
                              color(0xFF8A3D, 0.22),
                              color(0xFF8A3D, 0.11),
                              color(0xFF8A3D, 0.04),
                              color(0xFF8A3D, 0.0),
                          ] as CFArray,
                          locations: [0.0, 0.22, 0.48, 0.72, 1.0])!
    ctx.drawRadialGradient(glow,
                           startCenter: center,
                           startRadius: 0,
                           endCenter: center,
                           endRadius: max(w, h) * glowRadiusFrac,
                           options: [])

    // Subtle deterministic noise grain to prevent gradient banding
    var state: UInt64 = 0x5EED1234CAFEBABE
    var pixels = [UInt8](repeating: 0, count: width * height * 4)
    for idx in 0..<(width * height) {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        let val = UInt8((state >> 56) & 0xFF)
        let base = idx * 4
        pixels[base] = val
        pixels[base + 1] = val
        pixels[base + 2] = val
        pixels[base + 3] = 9
    }
    let grainData = Data(pixels) as CFData
    if let provider = CGDataProvider(data: grainData),
       let grainImg = CGImage(width: width,
                              height: height,
                              bitsPerComponent: 8,
                              bitsPerPixel: 32,
                              bytesPerRow: width * 4,
                              space: space,
                              bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                              provider: provider,
                              decode: nil,
                              shouldInterpolate: false,
                              intent: .defaultIntent) {
        ctx.draw(grainImg, in: CGRect(x: 0, y: 0, width: w, height: h))
    }

    // Soft drop shadow + icon
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -iconSize * 0.04),
                  blur: iconSize * 0.14,
                  color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.55))
    let iconRect = CGRect(x: center.x - iconSize / 2.0,
                          y: center.y - iconSize / 2.0,
                          width: iconSize,
                          height: iconSize)
    ctx.draw(iconImage, in: iconRect)
    ctx.restoreGState()

    guard let outImage = ctx.makeImage(),
          let png = NSBitmapImageRep(cgImage: outImage).representation(using: .png, properties: [:]) else {
        throw NSError(domain: "make-package-art", code: 1)
    }
    try png.write(to: outDir.appendingPathComponent(filename))
    print("Wrote \(outDir.appendingPathComponent(filename).path) (\(width)x\(height))")
}

try drawArt(filename: "header.png", width: 1290, height: 806, cx: 0.5, cy: 0.56, iconSize: 300, glowRadiusFrac: 0.55)
try drawArt(filename: "banner.png", width: 789, height: 444, cx: 0.72, cy: 0.42, iconSize: 220, glowRadiusFrac: 0.60)
