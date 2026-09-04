#!/usr/bin/env swift
import AppKit
import Foundation

let repoRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
let resources = repoRoot.appendingPathComponent("Resources")
let iconset = resources.appendingPathComponent("AppIcon.iconset")

try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

private func color(
    _ red: CGFloat,
    _ green: CGFloat,
    _ blue: CGFloat,
    alpha: CGFloat = 1
) -> NSColor {
    NSColor(calibratedRed: red, green: green, blue: blue, alpha: alpha)
}

private func mixed(_ from: NSColor, _ to: NSColor, amount: CGFloat) -> NSColor {
    let t = min(max(amount, 0), 1)
    let lhs = from.usingColorSpace(.deviceRGB) ?? from
    let rhs = to.usingColorSpace(.deviceRGB) ?? to
    return color(
        lhs.redComponent + (rhs.redComponent - lhs.redComponent) * t,
        lhs.greenComponent + (rhs.greenComponent - lhs.greenComponent) * t,
        lhs.blueComponent + (rhs.blueComponent - lhs.blueComponent) * t,
        alpha: lhs.alphaComponent + (rhs.alphaComponent - lhs.alphaComponent) * t
    )
}

private func waveHeight(at x: CGFloat, in rect: NSRect) -> CGFloat {
    let progress = (x - rect.minX) / rect.width
    let phase = progress * CGFloat.pi * 1.7 - CGFloat.pi * 0.70
    return rect.minY + rect.height * (0.50 + 0.18 * sin(phase))
}

private func waveColor(at progress: CGFloat) -> NSColor {
    let ivory = color(1.00, 0.95, 0.84)
    let violet = color(0.64, 0.57, 0.98)
    let cyan = color(0.48, 0.91, 0.96)

    if progress < 0.42 {
        let local = progress / 0.42
        return mixed(mixed(ivory, violet, amount: 0.34), ivory, amount: local)
    }
    if progress > 0.58 {
        let local = (progress - 0.58) / 0.42
        return mixed(ivory, mixed(ivory, cyan, amount: 0.38), amount: local)
    }
    return ivory
}

private func drawTile(in rect: NSRect) {
    let unit = rect.width
    let tileRect = rect.insetBy(dx: unit * 0.045, dy: unit * 0.045)
    let tile = NSBezierPath(
        roundedRect: tileRect,
        xRadius: tileRect.width * 0.225,
        yRadius: tileRect.height * 0.225
    )

    NSGraphicsContext.saveGraphicsState()
    let outerShadow = NSShadow()
    outerShadow.shadowColor = NSColor.black.withAlphaComponent(0.48)
    outerShadow.shadowBlurRadius = unit * 0.040
    outerShadow.shadowOffset = NSSize(width: 0, height: -unit * 0.018)
    outerShadow.set()
    color(0.035, 0.040, 0.052).setFill()
    tile.fill()
    NSGraphicsContext.restoreGraphicsState()

    let graphiteTop = color(0.125, 0.132, 0.158)
    let graphiteBottom = color(0.040, 0.045, 0.058)
    NSGradient(starting: graphiteTop, ending: graphiteBottom)?.draw(in: tile, angle: 90)

    NSGradient(colors: [
        color(0.44, 0.38, 0.84, alpha: 0.055),
        color(0.08, 0.09, 0.12, alpha: 0),
        color(0.34, 0.80, 0.88, alpha: 0.045),
    ])?.draw(in: tile, angle: 0)
    NSGradient(
        starting: NSColor.white.withAlphaComponent(0.050),
        ending: NSColor.white.withAlphaComponent(0)
    )?.draw(in: tile, angle: 90)

    NSColor.white.withAlphaComponent(0.12).setStroke()
    tile.lineWidth = max(1, unit * 0.0015)
    tile.stroke()
}

private func drawKeyboard(in rect: NSRect) {
    let unit = rect.width
    let keyboardRect = NSRect(
        x: rect.minX + unit * 0.145,
        y: rect.minY + unit * 0.285,
        width: unit * 0.710,
        height: unit * 0.405
    )
    let plate = NSBezierPath(
        roundedRect: keyboardRect,
        xRadius: keyboardRect.height * 0.155,
        yRadius: keyboardRect.height * 0.155
    )

    NSGraphicsContext.saveGraphicsState()
    let plateShadow = NSShadow()
    plateShadow.shadowColor = NSColor.black.withAlphaComponent(0.50)
    plateShadow.shadowBlurRadius = unit * 0.030
    plateShadow.shadowOffset = NSSize(width: 0, height: -unit * 0.013)
    plateShadow.set()
    color(0.025, 0.030, 0.040, alpha: 0.96).setFill()
    plate.fill()
    NSGraphicsContext.restoreGraphicsState()

    let plateTop = color(0.155, 0.165, 0.195, alpha: 0.93)
    let plateBottom = color(0.065, 0.072, 0.091, alpha: 0.98)
    NSGradient(starting: plateTop, ending: plateBottom)?.draw(in: plate, angle: 90)

    NSColor.white.withAlphaComponent(0.17).setStroke()
    plate.lineWidth = max(1, unit * 0.0017)
    plate.stroke()

    let insetX = keyboardRect.width * 0.075
    let insetY = keyboardRect.height * 0.125
    let gapX = keyboardRect.width * 0.030
    let gapY = keyboardRect.height * 0.075
    let keyHeight = (keyboardRect.height - insetY * 2 - gapY * 2) / 3
    let usableWidth = keyboardRect.width - insetX * 2
    let standardWidth = (usableWidth - gapX * 4) / 5

    func drawKey(_ keyRect: NSRect) {
        let progress = (keyRect.midX - keyboardRect.minX) / keyboardRect.width
        let targetY = waveHeight(at: keyRect.midX, in: keyboardRect)
        let distance = abs(keyRect.midY - targetY)
        let falloff = max(unit * 0.012, keyHeight * 0.82)
        let glow = exp(-pow(distance / falloff, 2))
        let accent = waveColor(at: progress)
        let resting = color(0.175, 0.188, 0.218)
        let fill = mixed(resting, accent, amount: 0.10 + glow * 0.88)
        let key = NSBezierPath(
            roundedRect: keyRect,
            xRadius: keyHeight * 0.22,
            yRadius: keyHeight * 0.22
        )

        NSGraphicsContext.saveGraphicsState()
        if glow > 0.28 {
            let shadow = NSShadow()
            shadow.shadowColor = accent.withAlphaComponent(0.34 * glow)
            shadow.shadowBlurRadius = unit * (0.008 + glow * 0.017)
            shadow.shadowOffset = .zero
            shadow.set()
        }
        fill.setFill()
        key.fill()
        NSGraphicsContext.restoreGraphicsState()

        mixed(NSColor.white, accent, amount: 0.20)
            .withAlphaComponent(0.12 + glow * 0.34)
            .setStroke()
        key.lineWidth = max(0.75, unit * 0.0012)
        key.stroke()
    }

    for row in 0..<2 {
        let y = keyboardRect.maxY - insetY - keyHeight - CGFloat(row) * (keyHeight + gapY)
        for column in 0..<5 {
            let x = keyboardRect.minX + insetX + CGFloat(column) * (standardWidth + gapX)
            drawKey(NSRect(x: x, y: y, width: standardWidth, height: keyHeight))
        }
    }

    let bottomY = keyboardRect.minY + insetY
    let bottomUnits: [CGFloat] = [0.78, 0.78, 2.66, 0.78]
    let totalUnits = bottomUnits.reduce(0, +)
    let bottomUnitWidth = (usableWidth - gapX * CGFloat(bottomUnits.count - 1)) / totalUnits
    var bottomX = keyboardRect.minX + insetX
    for widthUnits in bottomUnits {
        let width = bottomUnitWidth * widthUnits
        drawKey(NSRect(x: bottomX, y: bottomY, width: width, height: keyHeight))
        bottomX += width + gapX
    }

    let waveRect = keyboardRect.insetBy(dx: keyboardRect.width * 0.045, dy: keyboardRect.height * 0.075)
    let wave = NSBezierPath()
    wave.move(to: NSPoint(x: waveRect.minX, y: waveHeight(at: waveRect.minX, in: waveRect)))
    let steps = 48
    for index in 1...steps {
        let x = waveRect.minX + waveRect.width * CGFloat(index) / CGFloat(steps)
        wave.line(to: NSPoint(x: x, y: waveHeight(at: x, in: waveRect)))
    }

    wave.lineWidth = max(1.2, unit * 0.006)
    wave.lineCapStyle = .round
    wave.lineJoinStyle = .round

    NSGraphicsContext.saveGraphicsState()
    let lineGlow = NSShadow()
    lineGlow.shadowColor = color(0.78, 0.86, 1.0, alpha: 0.40)
    lineGlow.shadowBlurRadius = unit * 0.020
    lineGlow.shadowOffset = .zero
    lineGlow.set()
    color(1.0, 0.96, 0.88, alpha: 0.48).setStroke()
    wave.stroke()
    NSGraphicsContext.restoreGraphicsState()

    let ivory = color(1.0, 0.96, 0.88)
    let segments: [(ClosedRange<CGFloat>, NSColor)] = [
        (0.0...0.38, mixed(ivory, color(0.64, 0.57, 0.98), amount: 0.28)),
        (0.38...0.64, ivory),
        (0.64...1.0, mixed(ivory, color(0.48, 0.91, 0.96), amount: 0.32)),
    ]
    for (range, segmentColor) in segments {
        NSGraphicsContext.saveGraphicsState()
        let clipRect = NSRect(
            x: waveRect.minX + waveRect.width * range.lowerBound - unit * 0.004,
            y: keyboardRect.minY,
            width: waveRect.width * (range.upperBound - range.lowerBound) + unit * 0.008,
            height: keyboardRect.height
        )
        NSBezierPath(rect: clipRect).addClip()
        segmentColor.withAlphaComponent(0.82).setStroke()
        wave.stroke()
        NSGraphicsContext.restoreGraphicsState()
    }
}

private func drawIcon(in rect: NSRect) {
    NSGraphicsContext.current?.imageInterpolation = .high
    NSGraphicsContext.current?.shouldAntialias = true
    NSColor.clear.setFill()
    rect.fill()
    drawTile(in: rect)
    drawKeyboard(in: rect)
}

private func writePNG(pixelSize: Int, name: String) throws {
    guard let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixelSize,
        pixelsHigh: pixelSize,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        throw NSError(domain: "CodexWave.Icon", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to create bitmap"])
    }
    bitmap.size = NSSize(width: pixelSize, height: pixelSize)
    NSGraphicsContext.saveGraphicsState()
    guard let context = NSGraphicsContext(bitmapImageRep: bitmap) else {
        NSGraphicsContext.restoreGraphicsState()
        throw NSError(domain: "CodexWave.Icon", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to create graphics context"])
    }
    NSGraphicsContext.current = context
    drawIcon(in: NSRect(x: 0, y: 0, width: pixelSize, height: pixelSize))
    context.flushGraphics()
    NSGraphicsContext.restoreGraphicsState()

    guard let data = bitmap.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "CodexWave.Icon", code: 3, userInfo: [NSLocalizedDescriptionKey: "Failed to encode PNG"])
    }
    try data.write(to: iconset.appendingPathComponent(name))
}

let outputs: [(Int, String)] = [
    (16, "icon_16x16.png"),
    (32, "icon_16x16@2x.png"),
    (32, "icon_32x32.png"),
    (64, "icon_32x32@2x.png"),
    (128, "icon_128x128.png"),
    (256, "icon_128x128@2x.png"),
    (256, "icon_256x256.png"),
    (512, "icon_256x256@2x.png"),
    (512, "icon_512x512.png"),
    (1024, "icon_512x512@2x.png"),
]

for (size, name) in outputs {
    try writePNG(pixelSize: size, name: name)
}

let icns = resources.appendingPathComponent("AppIcon.icns")
let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
process.arguments = ["-c", "icns", "-o", icns.path, iconset.path]
try process.run()
process.waitUntilExit()
if process.terminationStatus != 0 {
    fputs("iconutil failed with status \(process.terminationStatus)\n", stderr)
    exit(process.terminationStatus)
}

print("Wrote \(icns.path)")
