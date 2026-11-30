// Renders the dPlay app icon to a 1024x1024 PNG.
//
// Run on macOS:  swift tools/make-icon.swift Sources/Assets.xcassets/AppIcon.appiconset/icon-1024.png
//
// The mark is a lowercase "d" whose bowl doubles as a play button: a white disc
// with a triangle knocked out of it, plus the ascender stem on the right.

import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon-1024.png"
let S: CGFloat = 1024

let space = CGColorSpaceCreateDeviceRGB()
guard let ctx = CGContext(data: nil, width: Int(S), height: Int(S),
                          bitsPerComponent: 8, bytesPerRow: 0, space: space,
                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
    FileHandle.standardError.write("failed to create context\n".data(using: .utf8)!)
    exit(1)
}

// Background: the app's accent gradient, corner to corner. Opaque — iOS masks
// the rounded corners itself and rejects alpha in app icons.
let c1 = CGColor(red: 0.25, green: 0.56, blue: 1.00, alpha: 1)
let c2 = CGColor(red: 0.55, green: 0.35, blue: 1.00, alpha: 1)
if let grad = CGGradient(colorsSpace: space, colors: [c1, c2] as CFArray, locations: [0, 1]) {
    ctx.drawLinearGradient(grad,
                           start: CGPoint(x: 0, y: S),
                           end: CGPoint(x: S, y: 0),
                           options: [])
}

// Geometry of the "d".
// In a real lowercase "d" the bowl merges into the stem rather than merely
// touching it, so the stem sits well inside the bowl's right edge and the two
// read as one glyph. Mark bounds: x 0.2625–0.7375, y 0.19–0.81 — centred.
let bowlRadius = 0.2375 * S
let bowlCenter = CGPoint(x: 0.500 * S, y: 0.4275 * S)
let stemRect = CGRect(x: 0.6495 * S, y: 0.190 * S, width: 0.088 * S, height: 0.620 * S)

// The triangle belongs in the disc area left of the stem, not the bowl's
// geometric centre, which the stem partly covers.
let triangleCenter = CGPoint(x: 0.450 * S, y: bowlCenter.y)

// Draw the white glyph into a transparency layer so the triangle can be
// knocked straight out of it, letting the gradient show through.
ctx.beginTransparencyLayer(auxiliaryInfo: nil)

ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
ctx.fillEllipse(in: CGRect(x: bowlCenter.x - bowlRadius,
                           y: bowlCenter.y - bowlRadius,
                           width: bowlRadius * 2,
                           height: bowlRadius * 2))

let stem = CGPath(roundedRect: stemRect,
                  cornerWidth: stemRect.width / 2,
                  cornerHeight: stemRect.width / 2,
                  transform: nil)
ctx.addPath(stem)
ctx.fillPath()

// Play triangle, nudged right of centre so it reads as optically centred.
ctx.setBlendMode(.destinationOut)
let tw = 0.175 * S
let th = 0.195 * S
let tx = triangleCenter.x - tw * 0.40
let triangle = CGMutablePath()
triangle.move(to: CGPoint(x: tx, y: triangleCenter.y + th / 2))
triangle.addLine(to: CGPoint(x: tx, y: triangleCenter.y - th / 2))
triangle.addLine(to: CGPoint(x: tx + tw, y: triangleCenter.y))
triangle.closeSubpath()
ctx.addPath(triangle)
ctx.fillPath()
ctx.setBlendMode(.normal)

ctx.endTransparencyLayer()

guard let image = ctx.makeImage() else { exit(1) }
let url = URL(fileURLWithPath: out)
try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                         withIntermediateDirectories: true)
guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
    exit(1)
}
CGImageDestinationAddImage(dest, image, nil)
if CGImageDestinationFinalize(dest) {
    print("wrote \(out)")
} else {
    exit(1)
}
