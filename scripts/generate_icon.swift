import AppKit
import CoreGraphics
import Foundation

/// Renders the SalvAge quantum security app icon (`1024x1024` PNG) using CoreGraphics.
/// Reproducible from source with zero third-party dependencies.
let size: CGFloat = 1024
let outPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Resources/AppIcon.png"

let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: Int(size),
    pixelsHigh: Int(size),
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
)!

NSGraphicsContext.saveGraphicsState()
let nsCtx = NSGraphicsContext(bitmapImageRep: rep)!
NSGraphicsContext.current = nsCtx
let ctx = nsCtx.cgContext

let cs = CGColorSpaceCreateDeviceRGB()

// 1. macOS Sequoia-proportioned rounded squircle backdrop (full-bleed safe inset)
let inset: CGFloat = 46
let cardRect = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
let squirclePath = CGPath(roundedRect: cardRect, cornerWidth: 212, cornerHeight: 212, transform: nil)

ctx.saveGState()
ctx.addPath(squirclePath)
ctx.clip()

// Deep Midnight Navy radial gradient backdrop
let bgColors = [
    CGColor(colorSpace: cs, components: [0.118, 0.184, 0.325, 1.0])!, // #1E2F53 center glow
    CGColor(colorSpace: cs, components: [0.075, 0.110, 0.180, 1.0])!, // #131C2E mid
    CGColor(colorSpace: cs, components: [0.043, 0.067, 0.118, 1.0])!  // #0B111E edge
] as CFArray
let bgGrad = CGGradient(colorsSpace: cs, colors: bgColors, locations: [0.0, 0.58, 1.0])!
ctx.drawRadialGradient(
    bgGrad,
    startCenter: CGPoint(x: size * 0.5, y: size * 0.56),
    startRadius: 30,
    endCenter: CGPoint(x: size * 0.5, y: size * 0.5),
    endRadius: size * 0.58,
    options: [.drawsAfterEndLocation]
)

// Subtle top-edge specular sheen
let sheenColors = [
    CGColor(colorSpace: cs, components: [1.0, 1.0, 1.0, 0.10])!,
    CGColor(colorSpace: cs, components: [1.0, 1.0, 1.0, 0.0])!
] as CFArray
let sheenGrad = CGGradient(colorsSpace: cs, colors: sheenColors, locations: [0.0, 1.0])!
ctx.drawLinearGradient(
    sheenGrad,
    start: CGPoint(x: size * 0.5, y: size - inset),
    end: CGPoint(x: size * 0.5, y: size * 0.62),
    options: []
)

// 2. Subtle outer quantum lattice circle
let center = CGPoint(x: size * 0.5, y: size * 0.5)
ctx.setStrokeColor(CGColor(colorSpace: cs, components: [0.376, 0.647, 0.980, 0.14])!)
ctx.setLineWidth(4)
ctx.addEllipse(in: CGRect(x: center.x - 335, y: center.y - 335, width: 670, height: 670))
ctx.strokePath()

// 3. Three intersecting quantum orbital rings (0°, 60°, 120°)
let orbitRX: CGFloat = 318
let orbitRY: CGFloat = 128
let angles: [CGFloat] = [0, .pi / 3, 2 * .pi / 3]

for angle in angles {
    ctx.saveGState()
    ctx.translateBy(x: center.x, y: center.y)
    ctx.rotate(by: angle)

    // Soft cobalt glow
    ctx.setShadow(
        offset: .zero,
        blur: 28,
        color: CGColor(colorSpace: cs, components: [0.231, 0.510, 0.965, 0.55])!
    )
    ctx.setStrokeColor(CGColor(colorSpace: cs, components: [0.345, 0.635, 0.996, 0.90])!)
    ctx.setLineWidth(14)
    ctx.addEllipse(in: CGRect(x: -orbitRX, y: -orbitRY, width: orbitRX * 2, height: orbitRY * 2))
    ctx.strokePath()

    // Crisp bright inner core stroke
    ctx.setShadow(offset: .zero, blur: 0, color: nil)
    ctx.setStrokeColor(CGColor(colorSpace: cs, components: [0.750, 0.880, 1.0, 0.65])!)
    ctx.setLineWidth(3.5)
    ctx.addEllipse(in: CGRect(x: -orbitRX, y: -orbitRY, width: orbitRX * 2, height: orbitRY * 2))
    ctx.strokePath()

    ctx.restoreGState()
}

// 4. Three luminous Emerald quantum nodes on the orbitals
let nodeAngles: [(orbit: CGFloat, t: CGFloat)] = [
    (0, 0.22),
    (.pi / 3, 2.55),
    (2 * .pi / 3, 4.42)
]
for item in nodeAngles {
    let lx = orbitRX * cos(item.t)
    let ly = orbitRY * sin(item.t)
    let wx = center.x + lx * cos(item.orbit) - ly * sin(item.orbit)
    let wy = center.y + lx * sin(item.orbit) + ly * cos(item.orbit)

    ctx.saveGState()
    ctx.setShadow(
        offset: .zero,
        blur: 26,
        color: CGColor(colorSpace: cs, components: [0.204, 0.827, 0.600, 0.95])!
    )
    ctx.setFillColor(CGColor(colorSpace: cs, components: [0.204, 0.827, 0.600, 1.0])!) // #34D399
    ctx.fillEllipse(in: CGRect(x: wx - 22, y: wy - 22, width: 44, height: 44))
    ctx.setShadow(offset: .zero, blur: 0, color: nil)
    ctx.setFillColor(CGColor(colorSpace: cs, components: [0.85, 1.0, 0.94, 1.0])!)
    ctx.fillEllipse(in: CGRect(x: wx - 9, y: wy - 9, width: 18, height: 18))
    ctx.restoreGState()
}

// 5. Central crystalline Cobalt-White Padlock Core
ctx.saveGState()
// Dark halo behind lock so orbitals cleanly pass behind it
ctx.setFillColor(CGColor(colorSpace: cs, components: [0.067, 0.102, 0.173, 0.92])!)
ctx.fillEllipse(in: CGRect(x: center.x - 122, y: center.y - 122, width: 244, height: 244))

// Crisp cobalt ring around core
ctx.setStrokeColor(CGColor(colorSpace: cs, components: [0.231, 0.510, 0.965, 0.65])!)
ctx.setLineWidth(5)
ctx.addEllipse(in: CGRect(x: center.x - 122, y: center.y - 122, width: 244, height: 244))
ctx.strokePath()

// Padlock shackle
ctx.setShadow(
    offset: CGSize(width: 0, height: -6),
    blur: 18,
    color: CGColor(colorSpace: cs, components: [0.145, 0.388, 0.922, 0.55])!
)
ctx.setStrokeColor(CGColor(colorSpace: cs, components: [0.92, 0.96, 1.0, 1.0])!)
ctx.setLineWidth(20)
ctx.setLineCap(.round)
let shackleRadius: CGFloat = 38
ctx.beginPath()
ctx.move(to: CGPoint(x: center.x - shackleRadius, y: center.y + 8))
ctx.addLine(to: CGPoint(x: center.x - shackleRadius, y: center.y + 38))
ctx.addArc(center: CGPoint(x: center.x, y: center.y + 38), radius: shackleRadius, startAngle: .pi, endAngle: 0, clockwise: true)
ctx.addLine(to: CGPoint(x: center.x + shackleRadius, y: center.y + 8))
ctx.strokePath()

// Padlock body (rounded rectangle with Royal Cobalt -> Sky gradient)
let lockBodyRect = CGRect(x: center.x - 66, y: center.y - 76, width: 132, height: 102)
let lockPath = CGPath(roundedRect: lockBodyRect, cornerWidth: 24, cornerHeight: 24, transform: nil)
ctx.saveGState()
ctx.addPath(lockPath)
ctx.clip()
let lockColors = [
    CGColor(colorSpace: cs, components: [0.376, 0.647, 0.980, 1.0])!, // #60A5FA
    CGColor(colorSpace: cs, components: [0.145, 0.388, 0.922, 1.0])!  // #2563EB
] as CFArray
let lockGrad = CGGradient(colorsSpace: cs, colors: lockColors, locations: [0.0, 1.0])!
ctx.drawLinearGradient(
    lockGrad,
    start: CGPoint(x: center.x, y: lockBodyRect.maxY),
    end: CGPoint(x: center.x, y: lockBodyRect.minY),
    options: []
)
ctx.restoreGState()

// Keyhole (crisp white + emerald spark)
ctx.setShadow(offset: .zero, blur: 0, color: nil)
ctx.setFillColor(CGColor(colorSpace: cs, components: [0.97, 0.99, 1.0, 1.0])!)
ctx.fillEllipse(in: CGRect(x: center.x - 13, y: center.y - 28, width: 26, height: 26))
let slotPath = CGPath(roundedRect: CGRect(x: center.x - 6.5, y: center.y - 52, width: 13, height: 32), cornerWidth: 6, cornerHeight: 6, transform: nil)
ctx.addPath(slotPath)
ctx.fillPath()
ctx.restoreGState()

// 6. Subtle glass border around outer squircle
ctx.restoreGState()
ctx.addPath(squirclePath)
ctx.setStrokeColor(CGColor(colorSpace: cs, components: [1.0, 1.0, 1.0, 0.16])!)
ctx.setLineWidth(4)
ctx.strokePath()

NSGraphicsContext.restoreGraphicsState()

let url = URL(fileURLWithPath: outPath)
try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
let pngData = rep.representation(using: .png, properties: [:])!
try pngData.write(to: url)
print("Generated \(outPath)")
