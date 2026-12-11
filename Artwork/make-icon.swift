// Draws the Graviboard icon in iOS 18+ dark-tile style: four rounded app
// squares on a near-black superellipse tile where the lower tiles tilt and
// tumble under gravity, accented in warm gravity-orange (#FF8A3D).
//
// Usage: swift Artwork/make-icon.swift <output directory>
// Writes icon-master.png (1024 px), icon.png, icon@2x.png, and icon@3x.png.

import AppKit
import CoreGraphics
import Foundation

let outputDirectory = URL(fileURLWithPath: CommandLine.arguments.count > 1
    ? CommandLine.arguments[1] : FileManager.default.currentDirectoryPath)

let tileTop: UInt32 = 0x2C2C2E
let tileBottom: UInt32 = 0x1C1C1E
let accentOrange: UInt32 = 0xFF8A3D
let accentOrangeLight: UInt32 = 0xFFB066
let coolBlue: UInt32 = 0x4A93FF
let mintGreen: UInt32 = 0x3CD070
let softWhite: UInt32 = 0xF2F2F7

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha)
}

func continuousRect(_ rect: CGRect, radius: CGFloat, exponent: CGFloat = 5) -> CGPath {
    let path = CGMutablePath()
    let steps = 60
    let corners: [(CGPoint, CGFloat)] = [
        (CGPoint(x: rect.maxX - radius, y: rect.minY + radius), -.pi / 2),
        (CGPoint(x: rect.maxX - radius, y: rect.maxY - radius), 0),
        (CGPoint(x: rect.minX + radius, y: rect.maxY - radius), .pi / 2),
        (CGPoint(x: rect.minX + radius, y: rect.minY + radius), .pi),
    ]
    for (index, (center, start)) in corners.enumerated() {
        for step in 0...steps {
            let angle = start + CGFloat(step) / CGFloat(steps) * (.pi / 2)
            let c = cos(angle), s = sin(angle)
            let point = CGPoint(x: center.x + radius * copysign(pow(abs(c), 2 / exponent), c),
                                y: center.y + radius * copysign(pow(abs(s), 2 / exponent), s))
            if index == 0 && step == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
    }
    path.closeSubpath()
    return path
}

func drawRoundedTile(in context: CGContext,
                     center: CGPoint,
                     size: CGFloat,
                     angle: CGFloat,
                     topHex: UInt32,
                     bottomHex: UInt32) {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    context.saveGState()
    context.translateBy(x: center.x, y: center.y)
    context.rotate(by: angle)
    let rect = CGRect(x: -size / 2, y: -size / 2, width: size, height: size)
    let path = continuousRect(rect, radius: size * 0.42)
    context.addPath(path)
    context.clip()
    let gradient = CGGradient(colorsSpace: space,
                              colors: [color(topHex), color(bottomHex)] as CFArray,
                              locations: [0, 1])!
    context.drawLinearGradient(gradient,
                               start: CGPoint(x: 0, y: size / 2),
                               end: CGPoint(x: 0, y: -size / 2),
                               options: [])
    context.restoreGState()
}

func render(pixels: Int) -> CGImage {
    let size = CGFloat(pixels)
    let u = size / 100.0
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let context = CGContext(data: nil,
                            width: pixels,
                            height: pixels,
                            bitsPerComponent: 8,
                            bytesPerRow: 0,
                            space: space,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!

    // Outer continuous-corner dark tile
    context.addPath(continuousRect(CGRect(x: 0, y: 0, width: size, height: size), radius: size / 2))
    context.clip()
    let bgGradient = CGGradient(colorsSpace: space,
                                colors: [color(tileTop), color(tileBottom)] as CFArray,
                                locations: [0, 1])!
    context.drawLinearGradient(bgGradient, start: CGPoint(x: 0, y: size), end: .zero, options: [])

    // Subtle orange ambient glow at bottom where icons fall
    let glow = CGGradient(colorsSpace: space,
                          colors: [color(accentOrange, 0.22), color(accentOrange, 0.0)] as CFArray,
                          locations: [0, 1])!
    context.drawRadialGradient(glow,
                               startCenter: CGPoint(x: 52 * u, y: 26 * u),
                               startRadius: 2 * u,
                               endCenter: CGPoint(x: 52 * u, y: 26 * u),
                               endRadius: 54 * u,
                               options: [])

    // Subtle gravity drop guide dashed arc behind falling tiles
    context.saveGState()
    context.setStrokeColor(color(softWhite, 0.16))
    context.setLineWidth(max(1.0, 2.2 * u))
    context.setLineCap(.round)
    context.setLineDash(phase: 0, lengths: [3.2 * u, 4.2 * u])
    context.move(to: CGPoint(x: 31 * u, y: 69 * u))
    context.addQuadCurve(to: CGPoint(x: 36 * u, y: 31 * u), control: CGPoint(x: 22 * u, y: 50 * u))
    context.strokePath()
    context.restoreGState()

    // Top-left resting anchor tile (slightly tilted as it unhinges)
    drawRoundedTile(in: context,
                    center: CGPoint(x: 32 * u, y: 69 * u),
                    size: 23 * u,
                    angle: 0.05,
                    topHex: coolBlue,
                    bottomHex: 0x2F74E0)

    // Top-right tile mid-tumble
    drawRoundedTile(in: context,
                    center: CGPoint(x: 67 * u, y: 64 * u),
                    size: 23 * u,
                    angle: -0.22,
                    topHex: mintGreen,
                    bottomHex: 0x24A854)

    // Bottom-left hero gravity-orange tile resting at floor angle
    drawRoundedTile(in: context,
                    center: CGPoint(x: 34 * u, y: 31 * u),
                    size: 25 * u,
                    angle: -0.28,
                    topHex: accentOrangeLight,
                    bottomHex: accentOrange)

    // Bottom-right tile resting against bottom-right corner
    drawRoundedTile(in: context,
                    center: CGPoint(x: 68 * u, y: 32 * u),
                    size: 24 * u,
                    angle: 0.34,
                    topHex: softWhite,
                    bottomHex: 0xC7C7CC)

    return context.makeImage()!
}

func write(_ image: CGImage, to name: String) throws {
    guard let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
        throw NSError(domain: "make-icon", code: 1)
    }
    try data.write(to: outputDirectory.appendingPathComponent(name))
}

try write(render(pixels: 1024), to: "icon-master.png")
try write(render(pixels: 29), to: "icon.png")
try write(render(pixels: 58), to: "icon@2x.png")
try write(render(pixels: 87), to: "icon@3x.png")
