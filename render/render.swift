import Foundation
import CoreGraphics
import CoreText
import AppKit

struct Row {
    let name: String
    let timeLabel: String
    let timeMs: Double
    let badgeText: String
    let badgeBg: (CGFloat, CGFloat, CGFloat)
    let badgeFg: (CGFloat, CGFloat, CGFloat)
    let pillBg: (CGFloat, CGFloat, CGFloat)
    let ballColor: (CGFloat, CGFloat, CGFloat)
}

let rows: [Row] = [
    Row(name: "FPGA",        timeLabel: "(89.6µs)",  timeMs: 0.0896,  badgeText: "RTL", badgeBg: (0.48, 0.25, 0.90), badgeFg: (1, 1, 1),          pillBg: (0.14, 0.08, 0.22), ballColor: (0.58, 0.30, 0.96)),
    Row(name: "Zig + Metal", timeLabel: "(894µs)",   timeMs: 0.8940,  badgeText: "Z+M", badgeBg: (0.95, 0.62, 0.14), badgeFg: (1, 1, 1),          pillBg: (0.20, 0.16, 0.12), ballColor: (0.96, 0.64, 0.16)),
    Row(name: "C++ vectors", timeLabel: "(3.13ms)",  timeMs: 3.1332,  badgeText: "C++", badgeBg: (0.10, 0.38, 0.72), badgeFg: (1, 1, 1),          pillBg: (0.15, 0.20, 0.28), ballColor: (0.14, 0.50, 0.92)),
    Row(name: "Mk SIMD",     timeLabel: "(3.23ms)",  timeMs: 3.2278,  badgeText: "Mk",  badgeBg: (0.12, 0.12, 0.14), badgeFg: (1, 1, 1),          pillBg: (0.22, 0.22, 0.24), ballColor: (0.04, 0.72, 0.58)),
    Row(name: "C",           timeLabel: "(38.62ms)", timeMs: 38.6180, badgeText: "C",   badgeBg: (0.22, 0.46, 0.80), badgeFg: (1, 1, 1),          pillBg: (0.26, 0.26, 0.28), ballColor: (0.28, 0.58, 0.90)),
    Row(name: "Rust",        timeLabel: "(39.31ms)", timeMs: 39.3133, badgeText: "Rs",  badgeBg: (0.20, 0.10, 0.08), badgeFg: (1, 1, 1),          pillBg: (0.26, 0.26, 0.28), ballColor: (0.24, 0.09, 0.06)),
    Row(name: "Zig",         timeLabel: "(39.35ms)", timeMs: 39.3510, badgeText: "Z",   badgeBg: (0.95, 0.62, 0.14), badgeFg: (1, 1, 1),          pillBg: (0.26, 0.26, 0.28), ballColor: (0.95, 0.62, 0.14)),
    Row(name: "Mk scalar",   timeLabel: "(39.85ms)", timeMs: 39.8451, badgeText: "Mk",  badgeBg: (0.12, 0.12, 0.14), badgeFg: (1, 1, 1),          pillBg: (0.26, 0.26, 0.28), ballColor: (0.26, 0.44, 0.94)),
]

let width = 1280
let height = 960
let fps = 60
let duration = 16.0
let totalFrames = Int(Double(fps) * duration)

// Layout (CoreGraphics has y=0 at bottom, so we'll flip the coordinate system)
let marginX: CGFloat = 48
let panelTop: CGFloat = 132
let panelHeight: CGFloat = 736
let panelWidth: CGFloat = CGFloat(width) - 2 * marginX
let rowCount = rows.count
let rowSpacing: CGFloat = panelHeight / CGFloat(rowCount)

let badgeSize: CGFloat = 58
let badgeX: CGFloat = marginX + 22
let pillX: CGFloat = badgeX + badgeSize + 14
let pillW: CGFloat = 408
let pillH: CGFloat = 58

let ballRadius: CGFloat = 29
let trackStartX: CGFloat = pillX + pillW + 22 + ballRadius
let trackEndX: CGFloat = marginX + panelWidth - 26 - ballRadius
let trackSpan: CGFloat = trackEndX - trackStartX

// Reference speed: Mk scalar (39.85ms) does 1 one-way traverse in 4.37 seconds
let refTimeMs: Double = 39.8451
let refTraverseSec: Double = 4.37

func ballX(timeSec: Double, rowTimeMs: Double) -> CGFloat {
    let traversesPerSec = (refTimeMs / rowTimeMs) / refTraverseSec
    let phase = (timeSec * traversesPerSec).truncatingRemainder(dividingBy: 2.0)
    let u = phase <= 1.0 ? phase : (2.0 - phase)
    return trackStartX + CGFloat(u) * trackSpan
}

func makeRGB(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1.0) -> CGColor {
    return CGColor(colorSpace: CGColorSpaceCreateDeviceRGB(), components: [r, g, b, a])!
}

func drawRoundedRect(_ ctx: CGContext, _ rect: CGRect, radius: CGFloat, fill: CGColor) {
    let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    ctx.setFillColor(fill)
    ctx.addPath(path)
    ctx.fillPath()
}

func drawText(_ ctx: CGContext, _ text: String, x: CGFloat, y: CGFloat, font: CTFont, color: CGColor, alignRight: Bool = false, alignCenter: Bool = false) {
    let attrs: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: color
    ]
    let attrStr = NSAttributedString(string: text, attributes: attrs)
    let line = CTLineCreateWithAttributedString(attrStr)
    let bounds = CTLineGetBoundsWithOptions(line, .useOpticalBounds)
    var drawX = x
    if alignRight {
        drawX = x - bounds.width
    } else if alignCenter {
        drawX = x - bounds.width / 2.0
    }
    ctx.saveGState()
    ctx.textMatrix = CGAffineTransform(scaleX: 1.0, y: -1.0)
    ctx.textPosition = CGPoint(x: drawX, y: y)
    CTLineDraw(line, ctx)
    ctx.restoreGState()
}

let titleFont = CTFontCreateWithName("Menlo-Bold" as CFString, 42, nil)
let labelFont = CTFontCreateWithName("Menlo-Bold" as CFString, 22, nil)
let timeFont  = CTFontCreateWithName("Menlo-Regular" as CFString, 21, nil)
let badgeFont = CTFontCreateWithName("Menlo-Bold" as CFString, 20, nil)
let footFont  = CTFontCreateWithName("Menlo-Regular" as CFString, 18, nil)

let colorSpace = CGColorSpaceCreateDeviceRGB()
let bytesPerRow = width * 4
var buffer = [UInt8](repeating: 0, count: height * bytesPerRow)

// Pre-render static background layer once for speed!
var bgBuffer = [UInt8](repeating: 0, count: height * bytesPerRow)
bgBuffer.withUnsafeMutableBytes { rawPtr in
    let ctx = CGContext(
        data: rawPtr.baseAddress,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: bytesPerRow,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    ctx.translateBy(x: 0, y: CGFloat(height))
    ctx.scaleBy(x: 1, y: -1)
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    // Page background
    ctx.setFillColor(makeRGB(0.985, 0.985, 0.988))
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

    // Title
    drawText(ctx, "BLAKE3 (64 MiB)", x: CGFloat(width) / 2.0, y: 84, font: titleFont, color: makeRGB(0.10, 0.10, 0.12), alignCenter: true)

    // Main light-gray card
    let cardRect = CGRect(x: marginX, y: panelTop, width: panelWidth, height: panelHeight)
    drawRoundedRect(ctx, cardRect, radius: 18, fill: makeRGB(0.935, 0.937, 0.945))

    // Subtle track guide lines & static left labels
    for (i, row) in rows.enumerated() {
        let cy = panelTop + (CGFloat(i) + 0.5) * rowSpacing

        // Subtle horizontal divider between rows
        if i > 0 {
            ctx.setFillColor(makeRGB(0.88, 0.885, 0.895, 0.6))
            ctx.fill(CGRect(x: trackStartX - ballRadius, y: panelTop + CGFloat(i) * rowSpacing, width: trackSpan + 2 * ballRadius, height: 1))
        }

        // Badge
        let badgeRect = CGRect(x: badgeX, y: cy - badgeSize / 2.0, width: badgeSize, height: badgeSize)
        drawRoundedRect(ctx, badgeRect, radius: 12, fill: makeRGB(row.badgeBg.0, row.badgeBg.1, row.badgeBg.2))
        drawText(ctx, row.badgeText, x: badgeX + badgeSize / 2.0, y: cy + 7, font: badgeFont, color: makeRGB(row.badgeFg.0, row.badgeFg.1, row.badgeFg.2), alignCenter: true)

        // Label pill
        let pillRect = CGRect(x: pillX, y: cy - pillH / 2.0, width: pillW, height: pillH)
        drawRoundedRect(ctx, pillRect, radius: 10, fill: makeRGB(row.pillBg.0, row.pillBg.1, row.pillBg.2))
        drawText(ctx, row.name, x: pillX + 18, y: cy + 8, font: labelFont, color: makeRGB(0.96, 0.96, 0.98))
        drawText(ctx, row.timeLabel, x: pillX + pillW - 16, y: cy + 8, font: timeFont, color: makeRGB(0.82, 0.84, 0.88), alignRight: true)
    }

    // Footnote
    drawText(ctx, "Apple M4 (10c NEON, 1c scalar)  ·  FPGA: Versal V80 @ 400 MHz (64-core HBM2E RTL)", x: CGFloat(width) / 2.0, y: CGFloat(height) - 34, font: footFont, color: makeRGB(0.42, 0.44, 0.48), alignCenter: true)
}

let stdout = FileHandle.standardOutput

for frame in 0..<totalFrames {
    buffer = bgBuffer
    let t0 = Double(frame) / Double(fps)
    let dtFrame = 1.0 / Double(fps)

    buffer.withUnsafeMutableBytes { rawPtr in
        let ctx = CGContext(
            data: rawPtr.baseAddress,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 1, y: -1)
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)

        for (i, row) in rows.enumerated() {
            let cy = panelTop + (CGFloat(i) + 0.5) * rowSpacing
            let traversesPerFrame = ((refTimeMs / row.timeMs) / refTraverseSec) * dtFrame

            if traversesPerFrame > 1.2 {
                // Ultra-fast (FPGA): solid translucent motion-blur streak across the full track + bright ball sample
                let streakRect = CGRect(x: trackStartX - ballRadius, y: cy - ballRadius, width: trackSpan + 2 * ballRadius, height: 2 * ballRadius)
                drawRoundedRect(ctx, streakRect, radius: ballRadius, fill: makeRGB(row.ballColor.0, row.ballColor.1, row.ballColor.2, 0.30))

                // Subtle inner glow streak
                let innerRect = CGRect(x: trackStartX - ballRadius * 0.8, y: cy - ballRadius * 0.72, width: trackSpan + 1.6 * ballRadius, height: 1.44 * ballRadius)
                drawRoundedRect(ctx, innerRect, radius: ballRadius * 0.72, fill: makeRGB(row.ballColor.0, row.ballColor.1, row.ballColor.2, 0.22))

                // Sampled current position with soft halo
                let cx = ballX(timeSec: t0, rowTimeMs: row.timeMs)
                ctx.setFillColor(makeRGB(row.ballColor.0, row.ballColor.1, row.ballColor.2, 0.78))
                ctx.fillEllipse(in: CGRect(x: cx - ballRadius, y: cy - ballRadius, width: 2 * ballRadius, height: 2 * ballRadius))
            } else if traversesPerFrame > 0.08 {
                // Fast (Zig + Metal): multi-sample shutter motion blur over the frame interval
                let samples = 24
                for s in 0..<samples {
                    let ts = t0 + (Double(s) / Double(samples)) * dtFrame * 1.4
                    let cx = ballX(timeSec: ts, rowTimeMs: row.timeMs)
                    let alpha = CGFloat(0.10 + 0.22 * (Double(s) / Double(samples)))
                    ctx.setFillColor(makeRGB(row.ballColor.0, row.ballColor.1, row.ballColor.2, alpha))
                    ctx.fillEllipse(in: CGRect(x: cx - ballRadius, y: cy - ballRadius, width: 2 * ballRadius, height: 2 * ballRadius))
                }
                let cxNow = ballX(timeSec: t0 + dtFrame * 1.4, rowTimeMs: row.timeMs)
                ctx.setFillColor(makeRGB(row.ballColor.0, row.ballColor.1, row.ballColor.2, 0.92))
                ctx.fillEllipse(in: CGRect(x: cxNow - ballRadius, y: cy - ballRadius, width: 2 * ballRadius, height: 2 * ballRadius))
            } else {
                // Smooth crisp ball with subtle drop shadow
                let cx = ballX(timeSec: t0, rowTimeMs: row.timeMs)
                ctx.saveGState()
                ctx.setShadow(offset: CGSize(width: 0, height: 3), blur: 6, color: makeRGB(0, 0, 0, 0.18))
                ctx.setFillColor(makeRGB(row.ballColor.0, row.ballColor.1, row.ballColor.2, 1.0))
                ctx.fillEllipse(in: CGRect(x: cx - ballRadius, y: cy - ballRadius, width: 2 * ballRadius, height: 2 * ballRadius))
                ctx.restoreGState()
            }
        }
    }

    buffer.withUnsafeBytes { rawPtr in
        let data = Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: rawPtr.baseAddress!), count: rawPtr.count, deallocator: .none)
        stdout.write(data)
    }
}
