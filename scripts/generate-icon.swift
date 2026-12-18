import AppKit
import CoreGraphics
import Foundation
import ImageIO

// Generates an original vector AppIcon.icns for Peel directly via ImageIO (zero external assets or daemons).
// Usage: generate-icon <output-icns-path> [unused-work-dir]

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate-icon <output.icns>\n", stderr)
    exit(1)
}

let outputICNS = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(
    at: outputICNS.deletingLastPathComponent(),
    withIntermediateDirectories: true
)

func renderIconCGImage(size: Int) -> CGImage? {
    let s = CGFloat(size)
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    guard let cg = CGContext(
        data: nil,
        width: size,
        height: size,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }

    cg.setAllowsAntialiasing(true)
    cg.setShouldAntialias(true)

    let pad = s * 0.095
    let box = CGRect(x: pad, y: pad, width: s - pad * 2, height: s - pad * 2)
    let radius = box.width * 0.225

    // Subtle drop shadow
    cg.saveGState()
    cg.setShadow(
        offset: CGSize(width: 0, height: -s * 0.02),
        blur: s * 0.045,
        color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.28)
    )
    let bgPath = CGPath(roundedRect: box, cornerWidth: radius, cornerHeight: radius, transform: nil)
    cg.addPath(bgPath)
    cg.setFillColor(CGColor(red: 0.96, green: 0.49, blue: 0.12, alpha: 1.0))
    cg.fillPath()
    cg.restoreGState()

    // Warm citrus gradient body
    cg.saveGState()
    cg.addPath(bgPath)
    cg.clip()

    let gradColors = [
        CGColor(red: 1.00, green: 0.72, blue: 0.22, alpha: 1.0),
        CGColor(red: 0.95, green: 0.42, blue: 0.11, alpha: 1.0)
    ] as CFArray
    if let grad = CGGradient(colorsSpace: colorSpace, colors: gradColors, locations: [0.0, 1.0]) {
        cg.drawLinearGradient(
            grad,
            start: CGPoint(x: box.minX, y: box.maxY),
            end: CGPoint(x: box.maxX, y: box.minY),
            options: []
        )
    }

    // Inner parcel card
    let cardInset = box.width * 0.17
    let cardRect = box.insetBy(dx: cardInset, dy: cardInset)
    let cardRadius = cardRect.width * 0.16
    let cardPath = CGPath(roundedRect: cardRect, cornerWidth: cardRadius, cornerHeight: cardRadius, transform: nil)
    cg.addPath(cardPath)
    cg.setFillColor(CGColor(red: 1.0, green: 0.98, blue: 0.94, alpha: 0.96))
    cg.fillPath()

    // Archive zipper teeth
    let zipX = cardRect.minX + cardRect.width * 0.34
    let toothW = max(1.5, s * 0.045)
    let toothH = max(1.5, s * 0.032)
    let stepY = s * 0.058
    var y = cardRect.minY + cardRect.height * 0.16
    var toggle = false
    cg.setFillColor(CGColor(red: 0.85, green: 0.40, blue: 0.12, alpha: 0.85))
    while y < cardRect.maxY - cardRect.height * 0.22 {
        let offset = toggle ? toothW * 0.38 : -toothW * 0.38
        let toothRect = CGRect(x: zipX + offset - toothW / 2, y: y, width: toothW, height: toothH)
        let tp = CGPath(roundedRect: toothRect, cornerWidth: toothH * 0.35, cornerHeight: toothH * 0.35, transform: nil)
        cg.addPath(tp)
        cg.fillPath()
        y += stepY
        toggle.toggle()
    }

    // Peeled top-right corner fold
    let peelSize = cardRect.width * 0.36
    let foldOriginX = cardRect.maxX - peelSize
    let foldOriginY = cardRect.maxY - peelSize

    let underPath = CGMutablePath()
    underPath.move(to: CGPoint(x: foldOriginX, y: cardRect.maxY))
    underPath.addLine(to: CGPoint(x: cardRect.maxX, y: cardRect.maxY))
    underPath.addLine(to: CGPoint(x: cardRect.maxX, y: foldOriginY))
    underPath.closeSubpath()
    cg.addPath(underPath)
    cg.setFillColor(CGColor(red: 0.93, green: 0.45, blue: 0.12, alpha: 1.0))
    cg.fillPath()

    let flapPath = CGMutablePath()
    flapPath.move(to: CGPoint(x: foldOriginX, y: cardRect.maxY))
    flapPath.addLine(to: CGPoint(x: cardRect.maxX, y: foldOriginY))
    flapPath.addQuadCurve(
        to: CGPoint(x: foldOriginX + peelSize * 0.12, y: foldOriginY + peelSize * 0.12),
        control: CGPoint(x: foldOriginX + peelSize * 0.05, y: foldOriginY + peelSize * 0.05)
    )
    flapPath.closeSubpath()

    cg.saveGState()
    cg.setShadow(
        offset: CGSize(width: -s * 0.012, height: -s * 0.015),
        blur: s * 0.025,
        color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.22)
    )
    cg.addPath(flapPath)
    cg.setFillColor(CGColor(red: 1.0, green: 0.87, blue: 0.62, alpha: 1.0))
    cg.fillPath()
    cg.restoreGState()

    cg.addPath(bgPath)
    cg.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.28))
    cg.setLineWidth(max(1.0, s * 0.01))
    cg.strokePath()

    cg.restoreGState()
    return cg.makeImage()
}

let sizes: [(px: Int, dpi: Int)] = [
    (16, 72),
    (32, 144),
    (32, 72),
    (64, 144),
    (128, 72),
    (256, 144),
    (256, 72),
    (512, 144),
    (512, 72),
    (1024, 144)
]

guard let dest = CGImageDestinationCreateWithURL(
    outputICNS as CFURL,
    "com.apple.icns" as CFString,
    sizes.count,
    nil
) else {
    fputs("Failed to create ICNS destination\n", stderr)
    exit(1)
}

for entry in sizes {
    guard let img = renderIconCGImage(size: entry.px) else {
        fputs("Failed to render \(entry.px)px icon\n", stderr)
        exit(1)
    }
    let props: [CFString: Any] = [
        kCGImagePropertyDPIWidth: entry.dpi,
        kCGImagePropertyDPIHeight: entry.dpi
    ]
    CGImageDestinationAddImage(dest, img, props as CFDictionary)
}

guard CGImageDestinationFinalize(dest) else {
    fputs("Failed to finalize AppIcon.icns\n", stderr)
    exit(1)
}
