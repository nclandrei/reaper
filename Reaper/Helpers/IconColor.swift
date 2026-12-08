import AppKit
import SwiftUI

/// A stable color per process group, taken from its app icon, so a group keeps its color
/// in charts while its rank changes.
@MainActor
enum IconColor {
    private static var cache: [pid_t: Color] = [:]
    private static let fallback: [Color] = [.blue, .orange, .purple, .green, .pink, .teal]

    static func color(for group: ProcessGroup) -> Color {
        if let cached = cache[group.id] { return cached }
        let color = group.icon.flatMap(dominant) ?? fallback[Int(group.id.magnitude) % fallback.count]
        cache[group.id] = color
        return color
    }

    /// Averages the icon's opaque pixels, weighted by saturation so the brand color wins
    /// over white and gray.
    private static func dominant(_ image: NSImage) -> Color? {
        var red = 0.0, green = 0.0, blue = 0.0, total = 0.0
        for (r, g, b) in pixels(of: image) {
            let weight = max(r, g, b) - min(r, g, b) + 0.02
            red += r * weight
            green += g * weight
            blue += b * weight
            total += weight
        }
        guard total > 0 else { return nil }
        return Color(red: min(1, red / total), green: min(1, green / total), blue: min(1, blue / total))
    }

    /// The icon's most common strong color, or nil for an icon that is mostly white, gray
    /// or black. Unlike `dominant`, an icon of several colors gives one of them, not their mix.
    nonisolated static func vivid(_ image: NSImage) -> Color? {
        let all = pixels(of: image)
        let hues = 12
        var sums = Array(repeating: (r: 0.0, g: 0.0, b: 0.0, weight: 0.0), count: hues)
        var strong = 0
        for (r, g, b) in all {
            let high = max(r, g, b), low = min(r, g, b), spread = high - low
            guard high > 0.25, spread / high > 0.35 else { continue }
            var hue = high == r ? (g - b) / spread : high == g ? 2 + (b - r) / spread : 4 + (r - g) / spread
            if hue < 0 { hue += 6 }
            let bucket = min(hues - 1, Int(hue / 6 * Double(hues)))
            let weight = spread * high
            sums[bucket].r += r * weight
            sums[bucket].g += g * weight
            sums[bucket].b += b * weight
            sums[bucket].weight += weight
            strong += 1
        }
        guard strong * 12 >= all.count, let best = sums.max(by: { $0.weight < $1.weight }), best.weight > 0 else { return nil }
        return Color(red: best.r / best.weight, green: best.g / best.weight, blue: best.b / best.weight)
    }

    /// The opaque pixels of the icon drawn small, as red, green and blue from 0 to 1.
    nonisolated private static func pixels(of image: NSImage) -> [(Double, Double, Double)] {
        let side = 12
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: side * 4, bitsPerPixel: 32
        ), let context = NSGraphicsContext(bitmapImageRep: rep) else { return [] }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        image.draw(in: NSRect(x: 0, y: 0, width: side, height: side), from: .zero, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()

        guard let data = rep.bitmapData else { return [] }
        return (0..<(side * side)).compactMap { index in
            let pixel = data + index * 4
            let alpha = Double(pixel[3]) / 255
            guard alpha > 0.5 else { return nil }
            // Bitmap data is premultiplied.
            return (Double(pixel[0]) / 255 / alpha, Double(pixel[1]) / 255 / alpha, Double(pixel[2]) / 255 / alpha)
        }
    }
}
