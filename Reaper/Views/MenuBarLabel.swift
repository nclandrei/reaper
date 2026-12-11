import SwiftUI
import AppKit

// MARK: - Renderer

enum MenuBarRenderer {
    /// Pixels to a point. A preview build raises it to draw the icons large.
    static var scale: CGFloat = 2

    private static func makeContext(w: CGFloat, h: CGFloat) -> (CGContext, CGFloat, CGFloat)? {
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil, width: Int(w * scale), height: Int(h * scale),
            bitsPerComponent: 8, bytesPerRow: 0, space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        return (ctx, w, h)
    }

    private static func finish(_ ctx: CGContext, w: CGFloat, h: CGFloat, isTemplate: Bool = true) -> NSImage {
        guard let cg = ctx.makeImage() else {
            let fb = NSImage(size: .zero); fb.isTemplate = true; return fb
        }
        let img = NSImage(cgImage: cg, size: NSSize(width: w, height: h))
        img.isTemplate = isTemplate
        return img
    }

    /// 0 up to `from`, 1 from `to`, and an easy curve between them.
    private static func ease(from: Double, to: Double, _ value: Double) -> CGFloat {
        let t = min(1, max(0, (value - from) / (to - from)))
        return CGFloat(t * t * (3 - 2 * t))
    }

    private static let dim: CGFloat = 0.25
    private static let bright: CGFloat = 1.0

    // Skull with colored eyes
    static func skull(fill: Double) -> NSImage {
        let size: CGFloat = 18
        guard let (ctx, w, h) = makeContext(w: size, h: size) else { return NSImage() }

        // Eye color: green (<40%), yellow (40-70%), red (>70%)
        let eyeColor: CGColor
        if fill > 0.7 {
            eyeColor = CGColor(red: 0.90, green: 0.22, blue: 0.27, alpha: 1.0)
        } else if fill > 0.4 {
            eyeColor = CGColor(red: 0.90, green: 0.75, blue: 0.10, alpha: 1.0)
        } else {
            eyeColor = CGColor(red: 0.30, green: 0.78, blue: 0.40, alpha: 1.0)
        }

        // Skull outline - cranium (top rounded part)
        let craniumRect = CGRect(x: 2, y: 5, width: 14, height: 11)
        ctx.setFillColor(CGColor(gray: 1, alpha: 0.9))
        ctx.addEllipse(in: craniumRect)
        ctx.fillPath()

        // Jaw (narrower bottom rectangle with rounded bottom)
        let jawPath = CGMutablePath()
        jawPath.addRoundedRect(in: CGRect(x: 4.5, y: 1, width: 9, height: 6), cornerWidth: 2, cornerHeight: 2)
        ctx.addPath(jawPath)
        ctx.fillPath()

        // Left eye socket
        ctx.setFillColor(eyeColor)
        ctx.addEllipse(in: CGRect(x: 5, y: 9, width: 3.5, height: 3.5))
        ctx.fillPath()

        // Right eye socket
        ctx.addEllipse(in: CGRect(x: 9.5, y: 9, width: 3.5, height: 3.5))
        ctx.fillPath()

        // Nose (small inverted triangle)
        ctx.setFillColor(CGColor(srgbRed: 0.12, green: 0.12, blue: 0.20, alpha: 1.0))
        ctx.move(to: CGPoint(x: 8, y: 7))
        ctx.addLine(to: CGPoint(x: 9.5, y: 7))
        ctx.addLine(to: CGPoint(x: 8.75, y: 8.2))
        ctx.closePath()
        ctx.fillPath()

        // Teeth lines
        ctx.setStrokeColor(CGColor(srgbRed: 0.12, green: 0.12, blue: 0.20, alpha: 0.6))
        ctx.setLineWidth(0.6)
        for x in stride(from: 6.0, through: 12.0, by: 1.5) {
            ctx.move(to: CGPoint(x: x, y: 1.5))
            ctx.addLine(to: CGPoint(x: x, y: 5.5))
        }
        ctx.strokePath()

        // Eye glow for red/yellow states
        if fill > 0.4 {
            ctx.setFillColor(CGColor(
                red: fill > 0.7 ? 0.90 : 0.90,
                green: fill > 0.7 ? 0.22 : 0.75,
                blue: fill > 0.7 ? 0.27 : 0.10,
                alpha: 0.3
            ))
            ctx.addEllipse(in: CGRect(x: 3.5, y: 7.5, width: 6, height: 6))
            ctx.fillPath()
            ctx.addEllipse(in: CGRect(x: 8, y: 7.5, width: 6, height: 6))
            ctx.fillPath()
        }

        guard let cg = ctx.makeImage() else { return NSImage() }
        let img = NSImage(cgImage: cg, size: NSSize(width: w, height: h))
        img.isTemplate = false
        return img
    }

    /// A body like the ones in the Orbit field. With little going on it rests on a flat
    /// base, as an outline. With the Mac at work it is round, lit in the middle, and its
    /// ring is total CPU. With an app burning unattended it fills amber, `severity` 1, or
    /// red, 2, and that is the one time it has a color.
    static func lamp(fill: Double, severity: Int) -> NSImage {
        let size: CGFloat = 18
        guard let (ctx, w, h) = makeContext(w: size, h: size) else { return NSImage() }
        let center = CGPoint(x: size / 2, y: size / 2)
        if severity <= 0, fill < 0.15 {
            // The context counts up from the bottom, and the outline down from the top.
            let outline = OrbitBubblePainter.settled(1), r: CGFloat = 7
            let points = outline.points.map { CGPoint(x: center.x + $0.x * r, y: center.y - $0.y * r) }
            ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.9))
            ctx.setLineWidth(1.5)
            ctx.setLineJoin(.round)
            ctx.addLines(between: points)
            ctx.closePath()
            ctx.strokePath()
            ctx.setFillColor(CGColor(gray: 1, alpha: 0.45))
            ctx.addEllipse(in: CGRect(x: center.x - 2, y: center.y - 2, width: 4, height: 4))
            ctx.fillPath()
            return finish(ctx, w: w, h: h)
        }
        let isBurning = severity > 0, track: CGFloat = isBurning ? 6 : 7, width: CGFloat = 2
        if isBurning {
            ctx.setFillColor(severity > 1
                ? CGColor(red: 0.90, green: 0.22, blue: 0.27, alpha: 1)
                : CGColor(red: 0.82, green: 0.62, blue: 0.0, alpha: 1))
            ctx.addEllipse(in: CGRect(x: 0, y: 0, width: size, height: size))
            ctx.fillPath()
        }
        ctx.setStrokeColor(isBurning ? CGColor(gray: 0, alpha: 0.25) : CGColor(gray: 1, alpha: dim))
        ctx.setLineWidth(width)
        ctx.addArc(center: center, radius: track, startAngle: 0, endAngle: .pi * 2, clockwise: false)
        ctx.strokePath()
        if fill > 0.01 {
            ctx.setStrokeColor(CGColor(gray: 1, alpha: bright))
            ctx.setLineCap(.round)
            let start = CGFloat.pi / 2
            ctx.addArc(center: center, radius: track, startAngle: start, endAngle: start - CGFloat(min(1, fill)) * .pi * 2, clockwise: true)
            ctx.strokePath()
        }
        ctx.setFillColor(CGColor(gray: 1, alpha: bright))
        ctx.addEllipse(in: CGRect(x: center.x - 2.5, y: center.y - 2.5, width: 5, height: 5))
        ctx.fillPath()
        guard isBurning else { return finish(ctx, w: w, h: h) }
        guard let cg = ctx.makeImage() else { return NSImage() }
        let image = NSImage(cgImage: cg, size: NSSize(width: w, height: h))
        image.isTemplate = false
        return image
    }

    /// The Dome window, small. Its outline is the ring of total CPU, as the window's rim is.
    /// With an app burning unattended it fills amber, `severity` 1, or red, 2, and that is
    /// the one time it has a color.
    static func dome(fill: Double, severity: Int) -> NSImage {
        let size: CGFloat = 18
        guard let (ctx, w, h) = makeContext(w: size, h: size) else { return NSImage() }
        // The context counts up from the bottom, and the outline down from the top.
        let shape = DomeGeometry(center: CGPoint(x: 9, y: 8.6), halfWidth: 6.7, rise: 6.1, fall: 6.4)
        let isBurning = severity > 0
        let outline = shape.points(inset: isBurning ? 2.4 : 0).map { CGPoint(x: $0.x, y: size - $0.y) }
        if isBurning {
            ctx.setFillColor(severity > 1
                ? CGColor(red: 0.90, green: 0.22, blue: 0.27, alpha: 1)
                : CGColor(red: 0.82, green: 0.62, blue: 0.0, alpha: 1))
            ctx.addLines(between: shape.points(inset: -1.3).map { CGPoint(x: $0.x, y: size - $0.y) })
            ctx.closePath()
            ctx.fillPath()
        }
        ctx.setLineJoin(.round)
        ctx.setLineWidth(isBurning ? 1.5 : 1.6)
        ctx.setStrokeColor(isBurning ? CGColor(gray: 0, alpha: 0.25) : CGColor(gray: 1, alpha: 0.32))
        ctx.addLines(between: outline)
        ctx.closePath()
        ctx.strokePath()
        // The ring starts at the top and runs clockwise, by how far around the outline it has come.
        var lengths: [CGFloat] = [0]
        for index in 1...outline.count {
            let a = outline[index - 1], b = outline[index % outline.count]
            lengths.append(lengths[index - 1] + hypot(b.x - a.x, b.y - a.y))
        }
        let reach = CGFloat(min(1, max(0, fill))) * (lengths.last ?? 0)
        let lit = (0...outline.count).filter { lengths[$0] <= reach }.map { outline[$0 % outline.count] }
        if lit.count > 1 {
            ctx.setStrokeColor(CGColor(gray: 1, alpha: bright))
            ctx.setLineCap(.round)
            ctx.addLines(between: lit)
            ctx.strokePath()
        }
        ctx.setFillColor(CGColor(gray: 1, alpha: isBurning || fill >= 0.15 ? bright : 0.5))
        ctx.addEllipse(in: CGRect(x: 9 - 1.9, y: size - shape.center.y - 2.4, width: 3.8, height: 3.8))
        ctx.fillPath()
        guard isBurning else { return finish(ctx, w: w, h: h) }
        guard let cg = ctx.makeImage() else { return NSImage() }
        let image = NSImage(cgImage: cg, size: NSSize(width: w, height: h))
        image.isTemplate = false
        return image
    }

    /// A ring of total CPU. When an app burns unattended, `burn` has its level, as
    /// `Burn.level` gives it, and its icon, and the icon takes the ring's place on flames
    /// that grow and redden with the level. The image is as tall as the menu bar and the
    /// icon is in its middle, level with the icons beside it, so the flames have the room
    /// above it. Most icons are as dark as a dark bar, so a line in the color of the bar's
    /// text follows the icon's outline.
    static func appOnFire(fill: Double, burn: (level: Double, icon: NSImage)?, isDarkBar: Bool, height: CGFloat) -> NSImage {
        let width: CGFloat = 18, size: CGFloat = 12, line: CGFloat = 0.5
        guard let (ctx, w, h) = makeContext(w: width, h: height) else { return NSImage() }
        let level = burn?.level ?? 0
        // How much of the icon has come: none of it under 0.4, and all of it at a suspect.
        let arrived = ease(from: 0.4, to: 1, level)
        let tile = arrived > 0 ? burn.flatMap { Self.tile(of: $0.icon) } : nil
        // Alone, the ring is a template, and the menu bar gives it its color.
        let ink: CGFloat = tile == nil || isDarkBar ? 1 : 0
        let middle = CGPoint(x: width / 2, y: height / 2)

        if tile == nil || arrived < 1 {
            ctx.saveGState()
            ctx.setAlpha(tile == nil ? 1 : 1 - arrived)
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            // As wide as the slot allows, and bright enough to find at rest.
            ctx.setLineWidth(1.8)
            ctx.setStrokeColor(CGColor(gray: ink, alpha: 0.5))
            ctx.addArc(center: middle, radius: 7.1, startAngle: 0, endAngle: .pi * 2, clockwise: false)
            ctx.strokePath()
            if fill > 0.01 {
                ctx.setStrokeColor(CGColor(gray: ink, alpha: bright))
                ctx.setLineCap(.round)
                let start = CGFloat.pi / 2
                ctx.addArc(center: middle, radius: 7.1, startAngle: start, endAngle: start - CGFloat(min(1, fill)) * .pi * 2, clockwise: true)
                ctx.strokePath()
            }
            ctx.setFillColor(CGColor(gray: ink, alpha: fill >= 0.15 ? bright : 0.85))
            ctx.addEllipse(in: CGRect(x: middle.x - 2.3, y: middle.y - 2.3, width: 4.6, height: 4.6))
            ctx.fillPath()
            ctx.endTransparencyLayer()
            ctx.restoreGState()
        }
        guard let tile else { return finish(ctx, w: w, h: h) }

        ctx.setAlpha(arrived)
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        // The icon grows into its place as it comes.
        let grow = 0.6 + 0.4 * arrived
        ctx.translateBy(x: middle.x, y: middle.y)
        ctx.scaleBy(x: grow, y: grow)
        ctx.translateBy(x: -middle.x, y: -middle.y)

        // The flames are three tongues behind the icon, the same on both sides of its middle.
        // They are drawn with y counting down from the top, and the context counts up.
        ctx.saveGState()
        ctx.translateBy(x: 0, y: height)
        ctx.scaleBy(x: 1, y: -1)
        // The icon keeps its proportions: one that is not square is 12 points the long way.
        let scale = size / CGFloat(max(tile.image.width, tile.image.height))
        let across = CGFloat(tile.image.width) * scale, down = CGFloat(tile.image.height) * scale
        let left = middle.x - across / 2, top = middle.y - down / 2
        // They stop a little short of the top of the menu bar.
        let reach = (0.25 + 0.75 * CGFloat(min(1, max(0, level / 2)))) * (top - 0.5) * 0.86
        func point(_ part: CGFloat, _ up: CGFloat) -> CGPoint {
            CGPoint(x: left + part * across, y: top - up)
        }
        let flames = CGMutablePath()
        flames.move(to: CGPoint(x: left - 0.5, y: top + 3.7))
        flames.addQuadCurve(to: point(0.16, 0.7 * reach), control: CGPoint(x: left - 0.5, y: top - 0.1 * reach))
        flames.addQuadCurve(to: point(0.33, 0.3), control: point(0.25, 0.5))
        flames.addQuadCurve(to: point(0.5, reach), control: point(0.4, 0.5 * reach))
        flames.addQuadCurve(to: point(0.67, 0.3), control: point(0.6, 0.5 * reach))
        flames.addQuadCurve(to: point(0.84, 0.7 * reach), control: point(0.75, 0.5))
        flames.addQuadCurve(to: CGPoint(x: left + across + 0.5, y: top + 3.7), control: CGPoint(x: left + across + 0.5, y: top - 0.1 * reach))
        flames.closeSubpath()
        // Amber at a suspect, as severity 1 is on the other icons, and red at a culprit.
        let red = ease(from: 1.2, to: 1.6, level)
        ctx.setFillColor(CGColor(red: 0.82 + 0.08 * red, green: 0.62 - 0.40 * red, blue: 0.27 * red, alpha: 1))
        ctx.addPath(flames)
        ctx.fillPath()
        let core = CGMutablePath()
        core.move(to: point(0.37, -0.4))
        core.addQuadCurve(to: point(0.5, 0.62 * reach), control: point(0.43, 0.25 * reach))
        core.addQuadCurve(to: point(0.63, -0.4), control: point(0.57, 0.25 * reach))
        core.closeSubpath()
        ctx.setFillColor(CGColor(red: 1, green: 0.88, blue: 0.47, alpha: ease(from: 1.1, to: 1.8, level)))
        ctx.addPath(core)
        ctx.fillPath()
        ctx.restoreGState()

        let box = CGRect(x: left, y: top, width: across, height: down)
        ctx.saveGState()
        ctx.clip(to: box.insetBy(dx: -line, dy: -line), mask: tile.outline)
        ctx.setFillColor(CGColor(gray: ink, alpha: 0.9))
        ctx.fill(box.insetBy(dx: -line, dy: -line))
        ctx.restoreGState()
        ctx.interpolationQuality = .high
        ctx.draw(tile.image, in: box)
        ctx.endTransparencyLayer()
        return finish(ctx, w: w, h: h, isTemplate: false)
    }

    /// An app's icon without the room and the shadow macOS leaves around it: the tile
    /// itself, and its outline, to draw a line around it with.
    private static func tile(of icon: NSImage) -> (image: CGImage, outline: CGImage)? {
        let side = 96
        guard let ctx = CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        icon.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
        NSGraphicsContext.restoreGraphicsState()
        guard let data = ctx.data else { return nil }
        let pixels = data.bindMemory(to: UInt8.self, capacity: side * side * 4)

        // The shadow is faint and the tile is not, so the tile is what is more than half there.
        var solid = [UInt8](repeating: 0, count: side * side)
        var minX = side, maxX = -1, minY = side, maxY = -1
        for y in 0..<side {
            for x in 0..<side {
                let alpha = Int(pixels[(y * side + x) * 4 + 3])
                solid[y * side + x] = UInt8(min(255, max(0, alpha * 6 - 765)))
                guard alpha > 153 else { continue }
                minX = min(minX, x); maxX = max(maxX, x)
                minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        guard maxX >= minX, let whole = ctx.makeImage(), let provider = CGDataProvider(data: Data(solid) as CFData),
              let mask = CGImage(
                  width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: side,
                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
              ) else { return nil }
        let frame = CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
        guard let image = whole.cropping(to: frame), let outline = mask.cropping(to: frame) else { return nil }
        return (image, outline)
    }

    // A: Pill Bar
    static func pillBar(fill: Double) -> NSImage {
        let w: CGFloat = 24, h: CGFloat = 10, r: CGFloat = 5
        guard let (ctx, w, h) = makeContext(w: w, h: h) else { return NSImage() }

        ctx.setFillColor(CGColor(gray: 1, alpha: dim))
        ctx.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: w, height: h), cornerWidth: r, cornerHeight: r, transform: nil))
        ctx.fillPath()

        let fw = max(r * 2, w * fill)
        ctx.setFillColor(CGColor(gray: 1, alpha: bright))
        ctx.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: fw, height: h), cornerWidth: r, cornerHeight: r, transform: nil))
        ctx.fillPath()

        return finish(ctx, w: w, h: h)
    }

    // B: Segments
    static func segments(fill: Double) -> NSImage {
        let count = 8, segW: CGFloat = 3, gap: CGFloat = 1.5, h: CGFloat = 10
        let w = CGFloat(count) * (segW + gap) - gap
        guard let (ctx, w, h) = makeContext(w: w, h: h) else { return NSImage() }

        let filledCount = Int(round(fill * Double(count)))
        for i in 0..<count {
            let x = CGFloat(i) * (segW + gap)
            let alpha: CGFloat = i < filledCount ? bright : dim
            ctx.setFillColor(CGColor(gray: 1, alpha: alpha))
            ctx.addPath(CGPath(roundedRect: CGRect(x: x, y: 0, width: segW, height: h), cornerWidth: 1, cornerHeight: 1, transform: nil))
            ctx.fillPath()
        }

        return finish(ctx, w: w, h: h)
    }

    // C: Thin Line
    static func thinLine(fill: Double) -> NSImage {
        let w: CGFloat = 32, h: CGFloat = 4, r: CGFloat = 2
        guard let (ctx, w, h) = makeContext(w: w, h: h) else { return NSImage() }

        ctx.setFillColor(CGColor(gray: 1, alpha: dim))
        ctx.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: w, height: h), cornerWidth: r, cornerHeight: r, transform: nil))
        ctx.fillPath()

        let fw = max(r * 2, w * fill)
        ctx.setFillColor(CGColor(gray: 1, alpha: bright))
        ctx.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: fw, height: h), cornerWidth: r, cornerHeight: r, transform: nil))
        ctx.fillPath()

        return finish(ctx, w: w, h: h)
    }

    // D: Ring Gauge
    static func ringGauge(fill: Double) -> NSImage {
        let size: CGFloat = 14, lw: CGFloat = 2.5
        guard let (ctx, w, h) = makeContext(w: size, h: size) else { return NSImage() }

        let center = CGPoint(x: size / 2, y: size / 2)
        let radius = (size - lw) / 2

        // Track
        ctx.setStrokeColor(CGColor(gray: 1, alpha: dim))
        ctx.setLineWidth(lw)
        ctx.addArc(center: center, radius: radius, startAngle: 0, endAngle: .pi * 2, clockwise: false)
        ctx.strokePath()

        // Fill arc (starts from top, goes clockwise)
        if fill > 0.01 {
            ctx.setStrokeColor(CGColor(gray: 1, alpha: bright))
            ctx.setLineWidth(lw)
            ctx.setLineCap(.round)
            let startAngle = CGFloat.pi / 2
            let endAngle = startAngle - CGFloat(fill) * .pi * 2
            ctx.addArc(center: center, radius: radius, startAngle: startAngle, endAngle: endAngle, clockwise: true)
            ctx.strokePath()
        }

        return finish(ctx, w: w, h: h)
    }

    // E: Battery
    static func battery(fill: Double) -> NSImage {
        let w: CGFloat = 26, h: CGFloat = 11, r: CGFloat = 2.5
        let totalW = w + 4 // extra for nub
        guard let (ctx, tw, th) = makeContext(w: totalW, h: h) else { return NSImage() }

        let bw: CGFloat = 1.5
        // Outline
        ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.6))
        ctx.setLineWidth(bw)
        ctx.addPath(CGPath(roundedRect: CGRect(x: bw/2, y: bw/2, width: w - bw, height: h - bw), cornerWidth: r, cornerHeight: r, transform: nil))
        ctx.strokePath()

        // Nub
        ctx.setFillColor(CGColor(gray: 1, alpha: 0.5))
        ctx.fill(CGRect(x: w, y: 3, width: 2, height: 5))

        // Fill inside
        let inset: CGFloat = 2.5
        let innerW = w - inset * 2
        let innerH = h - inset * 2
        let fw = max(2, innerW * fill)
        ctx.setFillColor(CGColor(gray: 1, alpha: bright))
        ctx.addPath(CGPath(roundedRect: CGRect(x: inset, y: inset, width: fw, height: innerH), cornerWidth: 1, cornerHeight: 1, transform: nil))
        ctx.fillPath()

        return finish(ctx, w: tw, h: th)
    }

    // F: Dots
    static func dots(fill: Double) -> NSImage {
        let count = 8, dotR: CGFloat = 2, gap: CGFloat = 2.5
        let h: CGFloat = dotR * 2
        let w = CGFloat(count) * (dotR * 2 + gap) - gap
        guard let (ctx, w, h) = makeContext(w: w, h: h) else { return NSImage() }

        let filledCount = Int(round(fill * Double(count)))
        for i in 0..<count {
            let cx = CGFloat(i) * (dotR * 2 + gap) + dotR
            let alpha: CGFloat = i < filledCount ? bright : dim
            ctx.setFillColor(CGColor(gray: 1, alpha: alpha))
            ctx.addEllipse(in: CGRect(x: cx - dotR, y: 0, width: dotR * 2, height: dotR * 2))
            ctx.fillPath()
        }

        return finish(ctx, w: w, h: h)
    }

    // G: Mini Bars (history)
    static func miniBars(samples: [Double]) -> NSImage {
        let count = 8, barW: CGFloat = 3, gap: CGFloat = 1.5, h: CGFloat = 14
        let w = CGFloat(count) * (barW + gap) - gap
        guard let (ctx, w, h) = makeContext(w: w, h: h) else { return NSImage() }

        let display: [Double]
        if samples.count >= count {
            display = Array(samples.suffix(count))
        } else {
            display = Array(repeating: 0, count: count - samples.count) + samples
        }

        for (i, val) in display.enumerated() {
            let norm = min(1.0, max(0.0, val / 100.0))
            let x = CGFloat(i) * (barW + gap)

            // Ghost track
            ctx.setFillColor(CGColor(gray: 1, alpha: dim * 0.5))
            ctx.fill(CGRect(x: x, y: 0, width: barW, height: h))

            // Filled portion
            let barH = max(1.5, norm * h)
            ctx.setFillColor(CGColor(gray: 1, alpha: bright))
            ctx.fill(CGRect(x: x, y: 0, width: barW, height: barH))
        }

        return finish(ctx, w: w, h: h)
    }

    // H: Dual Stack
    static func dualStack(cpu: Double, mem: Double) -> NSImage {
        let w: CGFloat = 28, h: CGFloat = 12, barH: CGFloat = 4, gap: CGFloat = 3, r: CGFloat = 2
        guard let (ctx, w, h) = makeContext(w: w, h: h) else { return NSImage() }

        // Top bar (CPU)
        let topY = gap + barH
        ctx.setFillColor(CGColor(gray: 1, alpha: dim))
        ctx.addPath(CGPath(roundedRect: CGRect(x: 0, y: topY, width: w, height: barH), cornerWidth: r, cornerHeight: r, transform: nil))
        ctx.fillPath()
        ctx.setFillColor(CGColor(gray: 1, alpha: bright))
        ctx.addPath(CGPath(roundedRect: CGRect(x: 0, y: topY, width: max(r*2, w * cpu), height: barH), cornerWidth: r, cornerHeight: r, transform: nil))
        ctx.fillPath()

        // Bottom bar (Memory)
        ctx.setFillColor(CGColor(gray: 1, alpha: dim))
        ctx.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: w, height: barH), cornerWidth: r, cornerHeight: r, transform: nil))
        ctx.fillPath()
        ctx.setFillColor(CGColor(gray: 1, alpha: bright))
        ctx.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: max(r*2, w * mem), height: barH), cornerWidth: r, cornerHeight: r, transform: nil))
        ctx.fillPath()

        return finish(ctx, w: w, h: h)
    }
}
