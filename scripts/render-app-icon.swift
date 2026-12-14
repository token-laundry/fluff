// Renders the Fluff app icon. The drawing below is the master: nothing is edited by hand.
//
//   swift scripts/render-app-icon.swift
//
// Writes every macOS AppIcon size into Sources/FluffApp/Assets.xcassets/AppIcon.appiconset
// with its Contents.json, and the vector master to assets/app-icon.svg.
//
// The mark is the front of a dryer drum: the door ring is a disk usage gauge, the dark circle
// inside is the drum with its perforations. Geometry is in a 1024 unit canvas and follows the
// macOS icon grid, an 824 unit tile with a soft shadow.

import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// MARK: Geometry and colours

let canvas: CGFloat = 1024
let tileSide: CGFloat = 824
let tileRadius: CGFloat = 185
let center = CGPoint(x: canvas / 2, y: canvas / 2)
/// Used share shown by the door ring. A fixed, pleasant value, not a measurement.
let gaugeFraction: CGFloat = 0.68

struct RGB {
    let r: CGFloat, g: CGFloat, b: CGFloat
    init(_ hex: UInt32) {
        r = CGFloat((hex >> 16) & 0xFF) / 255
        g = CGFloat((hex >> 8) & 0xFF) / 255
        b = CGFloat(hex & 0xFF) / 255
    }
    func cg(_ alpha: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: r, green: g, blue: b, alpha: alpha)
    }
    var hex: String {
        String(format: "#%02X%02X%02X", Int((r * 255).rounded()), Int((g * 255).rounded()), Int((b * 255).rounded()))
    }
}

let tileTop = RGB(0x2A9DA6)
let tileBottom = RGB(0x176F7E)
let ringColor = RGB(0xF3FBFA)
let trackAlpha: CGFloat = 0.3
let drumColor = RGB(0x0C3F4C)
let holeColor = RGB(0x23828E)

/// The parts that change with the pixel size. Small sizes get a heavier ring and fewer,
/// larger perforations so the mark stays readable.
struct Detail {
    let ringRadius: CGFloat  // centre line of the door ring
    let ringWidth: CGFloat
    let drumRadius: CGFloat
    let holes: [(center: CGPoint, radius: CGFloat)]

    static func forPixels(_ pixels: Int) -> Detail {
        if pixels <= 16 {
            return Detail(ringRadius: 262, ringWidth: 116, drumRadius: 132, holes: [])
        }
        if pixels <= 64 {
            return Detail(
                ringRadius: 264, ringWidth: 96, drumRadius: 172,
                holes: ring(count: 3, distance: 84, radius: 34, startDegrees: 90))
        }
        return Detail(ringRadius: 272, ringWidth: 72, drumRadius: 196, holes: grid(spacing: 74, radius: 15, within: 150))
    }

    /// Perforations on a hexagonal grid, kept inside `within` units of the centre.
    static func grid(spacing: CGFloat, radius: CGFloat, within: CGFloat) -> [(center: CGPoint, radius: CGFloat)] {
        var holes: [(center: CGPoint, radius: CGFloat)] = []
        for row in -4...4 {
            for column in -4...4 {
                let x = (CGFloat(column) + (row % 2 == 0 ? 0 : 0.5)) * spacing
                let y = CGFloat(row) * spacing * 0.866
                if (x * x + y * y).squareRoot() <= within {
                    holes.append((CGPoint(x: center.x + x, y: center.y + y), radius))
                }
            }
        }
        return holes
    }

    static func ring(count: Int, distance: CGFloat, radius: CGFloat, startDegrees: CGFloat) -> [(center: CGPoint, radius: CGFloat)] {
        (0..<count).map { index in
            let angle = (startDegrees + 360 * CGFloat(index) / CGFloat(count)) * .pi / 180
            return (CGPoint(x: center.x + distance * cos(angle), y: center.y + distance * sin(angle)), radius)
        }
    }
}

// MARK: Bitmap

func render(pixels: Int) -> CGImage {
    let detail = Detail.forPixels(pixels)
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let context = CGContext(
        data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: space,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let scale = CGFloat(pixels) / canvas
    context.scaleBy(x: scale, y: scale)
    context.interpolationQuality = .high

    let tileRect = CGRect(x: (canvas - tileSide) / 2, y: (canvas - tileSide) / 2, width: tileSide, height: tileSide)
    let tile = CGPath(roundedRect: tileRect, cornerWidth: tileRadius, cornerHeight: tileRadius, transform: nil)

    // Shadow under the tile. Offsets and blur are in pixels, so they are scaled by hand.
    context.saveGState()
    context.setShadow(
        offset: CGSize(width: 0, height: -10 * scale), blur: 22 * scale,
        color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.3))
    context.addPath(tile)
    context.setFillColor(tileBottom.cg())
    context.fillPath()
    context.restoreGState()

    // Tile.
    context.saveGState()
    context.addPath(tile)
    context.clip()
    let gradient = CGGradient(
        colorsSpace: space, colors: [tileTop.cg(), tileBottom.cg()] as CFArray, locations: [0, 1])!
    context.drawLinearGradient(
        gradient, start: CGPoint(x: center.x, y: tileRect.maxY), end: CGPoint(x: center.x, y: tileRect.minY),
        options: [])
    context.restoreGState()

    // Door ring: the track, then the used share from twelve o'clock clockwise.
    context.setLineWidth(detail.ringWidth)
    context.setStrokeColor(ringColor.cg(trackAlpha))
    context.addArc(center: center, radius: detail.ringRadius, startAngle: 0, endAngle: 2 * .pi, clockwise: false)
    context.strokePath()

    context.setLineCap(.round)
    context.setStrokeColor(ringColor.cg())
    context.addArc(
        center: center, radius: detail.ringRadius, startAngle: .pi / 2,
        endAngle: .pi / 2 - 2 * .pi * gaugeFraction, clockwise: true)
    context.strokePath()

    // Drum and perforations.
    context.setFillColor(drumColor.cg())
    context.fillEllipse(in: circleRect(center, detail.drumRadius))
    context.setFillColor(holeColor.cg())
    for hole in detail.holes {
        context.fillEllipse(in: circleRect(hole.center, hole.radius))
    }
    return context.makeImage()!
}

func circleRect(_ point: CGPoint, _ radius: CGFloat) -> CGRect {
    CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)
}

func writePNG(_ image: CGImage, to url: URL) throws {
    guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { throw CocoaError(.fileWriteUnknown) }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
}

// MARK: Vector master

/// The full size drawing as SVG. SVG has y pointing down, the canvas above has y pointing up.
func svg() -> String {
    let detail = Detail.forPixels(Int(canvas))
    func n(_ value: CGFloat) -> String { String(format: "%.2f", Double(value)) }
    let origin = (canvas - tileSide) / 2
    let endAngle = CGFloat.pi / 2 - 2 * .pi * gaugeFraction
    let end = CGPoint(
        x: center.x + detail.ringRadius * cos(endAngle), y: center.y - detail.ringRadius * sin(endAngle))
    let largeArc = gaugeFraction > 0.5 ? 1 : 0
    let holes = detail.holes.map { hole in
        "  <circle cx=\"\(n(hole.center.x))\" cy=\"\(n(canvas - hole.center.y))\" r=\"\(n(hole.radius))\" fill=\"\(holeColor.hex)\"/>"
    }.joined(separator: "\n")
    return """
        <?xml version="1.0" encoding="UTF-8"?>
        <!-- Written by scripts/render-app-icon.swift. Do not edit by hand. -->
        <svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">
          <defs>
            <linearGradient id="tile" x1="0" y1="0" x2="0" y2="1">
              <stop offset="0" stop-color="\(tileTop.hex)"/>
              <stop offset="1" stop-color="\(tileBottom.hex)"/>
            </linearGradient>
            <filter id="shadow" x="-10%" y="-10%" width="120%" height="120%">
              <feDropShadow dx="0" dy="10" stdDeviation="11" flood-color="#000000" flood-opacity="0.3"/>
            </filter>
          </defs>
          <rect x="\(n(origin))" y="\(n(origin))" width="\(n(tileSide))" height="\(n(tileSide))" rx="\(n(tileRadius))" fill="url(#tile)" filter="url(#shadow)"/>
          <circle cx="\(n(center.x))" cy="\(n(center.y))" r="\(n(detail.ringRadius))" fill="none" stroke="\(ringColor.hex)" stroke-opacity="\(n(trackAlpha))" stroke-width="\(n(detail.ringWidth))"/>
          <path d="M \(n(center.x)) \(n(center.y - detail.ringRadius)) A \(n(detail.ringRadius)) \(n(detail.ringRadius)) 0 \(largeArc) 1 \(n(end.x)) \(n(end.y))" fill="none" stroke="\(ringColor.hex)" stroke-width="\(n(detail.ringWidth))" stroke-linecap="round"/>
          <circle cx="\(n(center.x))" cy="\(n(center.y))" r="\(n(detail.drumRadius))" fill="\(drumColor.hex)"/>
        \(holes)
        </svg>

        """
}

// MARK: Output

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let catalog = root.appendingPathComponent("Sources/FluffApp/Assets.xcassets")
let iconSet = catalog.appendingPathComponent("AppIcon.appiconset")
let assets = root.appendingPathComponent("assets")
let files = FileManager.default
try files.createDirectory(at: iconSet, withIntermediateDirectories: true)
try files.createDirectory(at: assets, withIntermediateDirectories: true)

let info: [String: Any] = ["author": "xcode", "version": 1]
func writeJSON(_ object: [String: Any], to url: URL) throws {
    var data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
    data.append(0x0A)
    try data.write(to: url)
}

var images: [[String: String]] = []
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = scale == 1 ? "icon_\(points)x\(points).png" : "icon_\(points)x\(points)@2x.png"
        try writePNG(render(pixels: points * scale), to: iconSet.appendingPathComponent(name))
        images.append([
            "filename": name, "idiom": "mac", "scale": "\(scale)x", "size": "\(points)x\(points)",
        ])
    }
}
try writeJSON(["images": images, "info": info], to: iconSet.appendingPathComponent("Contents.json"))
try writeJSON(["info": info], to: catalog.appendingPathComponent("Contents.json"))
try svg().write(to: assets.appendingPathComponent("app-icon.svg"), atomically: true, encoding: .utf8)
print("Wrote \(images.count) icons to Sources/FluffApp/Assets.xcassets/AppIcon.appiconset and assets/app-icon.svg")
