import AppKit
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: swift generate_icon.swift <output.iconset>\n", stderr)
    exit(1)
}

let iconsetPath = CommandLine.arguments[1]
let fm = FileManager.default
try? fm.removeItem(atPath: iconsetPath)
try fm.createDirectory(atPath: iconsetPath, withIntermediateDirectories: true)

func renderIcon(size: Int) -> NSBitmapImageRep {
    let s = CGFloat(size)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    rep.size = NSSize(width: s, height: s)

    NSGraphicsContext.saveGraphicsState()
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = ctx
    let cg = ctx.cgContext

    cg.clear(CGRect(x: 0, y: 0, width: s, height: s))

    // macOS Big Sur+ squircle proportions (~82% canvas inset)
    let inset = s * 0.095
    let cardRect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let cornerRadius = cardRect.width * 0.225
    let squirclePath = CGPath(roundedRect: cardRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

    // Drop shadow behind icon body
    cg.saveGState()
    cg.setShadow(offset: CGSize(width: 0, height: -s * 0.02), blur: s * 0.04, color: NSColor.black.withAlphaComponent(0.32).cgColor)
    cg.addPath(squirclePath)
    cg.setFillColor(NSColor(calibratedRed: 0.11, green: 0.16, blue: 0.34, alpha: 1.0).cgColor)
    cg.fillPath()
    cg.restoreGState()

    // Clip to squircle and paint rich gradient background
    cg.saveGState()
    cg.addPath(squirclePath)
    cg.clip()

    let colors = [
        NSColor(calibratedRed: 0.18, green: 0.34, blue: 0.85, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.11, green: 0.19, blue: 0.56, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.08, green: 0.11, blue: 0.30, alpha: 1.0).cgColor
    ] as CFArray
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: [0.0, 0.55, 1.0])!
    cg.drawLinearGradient(
        gradient,
        start: CGPoint(x: cardRect.minX, y: cardRect.maxY),
        end: CGPoint(x: cardRect.maxX, y: cardRect.minY),
        options: []
    )

    // Subtle top highlight rim
    cg.setStrokeColor(NSColor.white.withAlphaComponent(0.22).cgColor)
    cg.setLineWidth(max(1.0, s * 0.014))
    cg.addPath(squirclePath)
    cg.strokePath()
    cg.restoreGState()

    // Back stacked window card
    let backRect = CGRect(
        x: cardRect.minX + cardRect.width * 0.17,
        y: cardRect.minY + cardRect.height * 0.19,
        width: cardRect.width * 0.66,
        height: cardRect.height * 0.52
    )
    let backPath = CGPath(
        roundedRect: backRect,
        cornerWidth: s * 0.045,
        cornerHeight: s * 0.045,
        transform: nil
    )
    cg.saveGState()
    cg.addPath(backPath)
    cg.setFillColor(NSColor.white.withAlphaComponent(0.18).cgColor)
    cg.fillPath()
    cg.restoreGState()

    // Front main tabbed window card
    let frontRect = CGRect(
        x: cardRect.minX + cardRect.width * 0.13,
        y: cardRect.minY + cardRect.height * 0.14,
        width: cardRect.width * 0.74,
        height: cardRect.height * 0.54
    )
    let frontPath = CGPath(
        roundedRect: frontRect,
        cornerWidth: s * 0.055,
        cornerHeight: s * 0.055,
        transform: nil
    )
    cg.saveGState()
    cg.setShadow(offset: CGSize(width: 0, height: -s * 0.015), blur: s * 0.03, color: NSColor.black.withAlphaComponent(0.28).cgColor)
    cg.addPath(frontPath)
    cg.setFillColor(NSColor(calibratedWhite: 0.98, alpha: 0.96).cgColor)
    cg.fillPath()
    cg.restoreGState()

    // Tab bar strip at top of front window
    let barHeight = frontRect.height * 0.25
    let barY = frontRect.maxY - barHeight - frontRect.height * 0.07
    let tabWidth = frontRect.width * 0.26
    let tabSpacing = frontRect.width * 0.04
    let startX = frontRect.minX + frontRect.width * 0.07

    // Active tab pill (cyan/blue accent)
    let tab1Rect = CGRect(x: startX, y: barY, width: tabWidth, height: barHeight)
    let tab1Path = CGPath(roundedRect: tab1Rect, cornerWidth: barHeight * 0.35, cornerHeight: barHeight * 0.35, transform: nil)
    cg.addPath(tab1Path)
    cg.setFillColor(NSColor(calibratedRed: 0.18, green: 0.46, blue: 0.98, alpha: 1.0).cgColor)
    cg.fillPath()

    // Inactive tab pill 2
    let tab2Rect = CGRect(x: tab1Rect.maxX + tabSpacing, y: barY, width: tabWidth, height: barHeight)
    let tab2Path = CGPath(roundedRect: tab2Rect, cornerWidth: barHeight * 0.35, cornerHeight: barHeight * 0.35, transform: nil)
    cg.addPath(tab2Path)
    cg.setFillColor(NSColor(calibratedWhite: 0.85, alpha: 1.0).cgColor)
    cg.fillPath()

    // Inactive tab pill 3
    let tab3Rect = CGRect(x: tab2Rect.maxX + tabSpacing, y: barY, width: tabWidth, height: barHeight)
    let tab3Path = CGPath(roundedRect: tab3Rect, cornerWidth: barHeight * 0.35, cornerHeight: barHeight * 0.35, transform: nil)
    cg.addPath(tab3Path)
    cg.setFillColor(NSColor(calibratedWhite: 0.89, alpha: 1.0).cgColor)
    cg.fillPath()

    // Subtle content area divider and blocks inside front card
    let bodyRect = CGRect(
        x: frontRect.minX + frontRect.width * 0.07,
        y: frontRect.minY + frontRect.height * 0.12,
        width: frontRect.width * 0.86,
        height: frontRect.height * 0.46
    )
    let bodyPath = CGPath(roundedRect: bodyRect, cornerWidth: s * 0.03, cornerHeight: s * 0.03, transform: nil)
    cg.addPath(bodyPath)
    cg.setFillColor(NSColor(calibratedRed: 0.91, green: 0.94, blue: 0.99, alpha: 1.0).cgColor)
    cg.fillPath()

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let specs: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

for (filename, px) in specs {
    let rep = renderIcon(size: px)
    let pngData = rep.representation(using: .png, properties: [:])!
    let url = URL(fileURLWithPath: iconsetPath).appendingPathComponent(filename)
    try pngData.write(to: url)
}

print("Generated iconset at \(iconsetPath)")
