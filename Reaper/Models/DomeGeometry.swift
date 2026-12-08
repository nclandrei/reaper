import CoreGraphics
import Foundation

/// The outline of the Dome window: a round top on a squarer base, like a body in the field
/// that has settled. The window, the rings on its rim, its flames and the room the bodies
/// keep to are all worked out from this one outline.
struct DomeGeometry: Equatable {
    /// The size of the window the dome is drawn in. The dome leaves room around itself for
    /// its flames and its shadow.
    static let window = CGSize(width: 420, height: 560)

    var center: CGPoint
    /// Half its width, and how far its top and its base are from `center`.
    var halfWidth: CGFloat
    var rise: CGFloat
    var fall: CGFloat

    /// How round the top and the base are: 2 is an ellipse, and more is squarer.
    private static let topPower: CGFloat = 2.6
    private static let basePower: CGFloat = 7
    private static let steps = 200
    /// What the bodies stay clear of: the rings on the rim, the totals and the find field
    /// at the top, and the lamp at the bottom.
    private static let sideMargin: CGFloat = 18
    private static let topMargin: CGFloat = 82
    private static let baseMargin: CGFloat = 54

    init(in size: CGSize = DomeGeometry.window) {
        let top: CGFloat = 22, bottom = size.height - 14
        rise = min(250, (bottom - top) / 2)
        center = CGPoint(x: size.width / 2, y: top + rise)
        halfWidth = size.width / 2 - 12
        fall = bottom - center.y
    }

    /// A dome of any size, for the menu bar icon.
    init(center: CGPoint, halfWidth: CGFloat, rise: CGFloat, fall: CGFloat) {
        self.center = center
        self.halfWidth = halfWidth
        self.rise = rise
        self.fall = fall
    }

    var top: CGFloat { center.y - rise }
    var bottom: CGFloat { center.y + fall }

    /// The outline for a dome that is one unit wide each way, clockwise from the top. It is
    /// the same for every dome, so it is worked out once.
    private static let unit: [CGPoint] = (0..<steps).map { step in
        let angle = CGFloat(step) / CGFloat(steps) * 2 * .pi - .pi / 2
        let c = cos(angle), s = sin(angle), power = s < 0 ? topPower : basePower
        let reach = pow(pow(abs(c), power) + pow(abs(s), power), -1 / power)
        return CGPoint(x: c * reach, y: s * reach)
    }

    /// The outline moved in by `inset`, clockwise from the top, so a trimmed stroke of it
    /// fills the way a ring on a body does.
    func points(inset: CGFloat = 0) -> [CGPoint] {
        Self.unit.map { unit in
            CGPoint(
                x: center.x + unit.x * (halfWidth - inset),
                y: center.y + unit.y * ((unit.y < 0 ? rise : fall) - inset)
            )
        }
    }

    func path(inset: CGFloat = 0) -> CGPath {
        let path = CGMutablePath()
        path.addLines(between: points(inset: inset))
        path.closeSubpath()
        return path
    }

    /// The outline with tongues of flame along its top, `height` points at the most. They
    /// flicker in place as `time` goes on, the way a culprit's flames do.
    func flames(height: CGFloat, time: Double) -> CGPath {
        let path = CGMutablePath()
        var points: [CGPoint] = []
        points.reserveCapacity(Self.steps)
        for (step, unit) in Self.unit.enumerated() {
            let angle = Double(step) / Double(Self.steps) * 2 * .pi - .pi / 2
            let x = unit.x * halfWidth, y = unit.y * (unit.y < 0 ? rise : fall), length = max(1, hypot(x, y))
            let up = pow(max(0, -sin(angle)), 1.5)
            let tongue = 0.5 + 0.5 * sin(angle * 23 + 0.7 * sin(time * 1.3))
            let flicker = 0.62 + 0.38 * sin(time * 8.5 + Double(step) * 1.7)
            let reach = height * CGFloat(up * (0.2 + 0.8 * tongue * tongue * flicker)) - 1
            points.append(CGPoint(x: center.x + x + x / length * reach, y: center.y + y + y / length * reach))
        }
        path.addLines(between: points)
        path.closeSubpath()
        return path
    }

    /// Where the bodies gather, and how much room they have between them.
    var fieldCenter: CGPoint {
        CGPoint(x: center.x, y: (top + Self.topMargin + bottom - Self.baseMargin) / 2)
    }

    var room: CGFloat {
        (2 * halfWidth - 2 * Self.sideMargin) * (rise + fall - Self.topMargin - Self.baseMargin) * 0.82
    }

    /// The nearest place to `point` where a body that reaches `reach` from its middle is
    /// inside the dome and clear of what is written on it.
    func keep(_ point: CGPoint, reach: CGFloat) -> CGPoint {
        let dx = point.x - center.x, dy = point.y - center.y
        let isTop = dy < 0, power = isTop ? Self.topPower : Self.basePower
        let across = max(1, halfWidth - Self.sideMargin - reach)
        let along = max(1, (isTop ? rise - Self.topMargin : fall - Self.baseMargin) - reach)
        let out = pow(abs(dx / across), power) + pow(abs(dy / along), power)
        guard out > 1 else { return point }
        let back = pow(out, -1 / power)
        return CGPoint(x: center.x + dx * back, y: center.y + dy * back)
    }

    /// How wide the dome is inside its rings at `y`, for what is written near its top.
    func width(at y: CGFloat, inset: CGFloat = 18) -> CGFloat {
        let dy = y - center.y, isTop = dy < 0, power = isTop ? Self.topPower : Self.basePower
        let share = min(1, abs(dy) / max(1, (isTop ? rise : fall) - inset))
        return 2 * (halfWidth - inset) * pow(max(0, 1 - pow(share, power)), 1 / power)
    }
}
