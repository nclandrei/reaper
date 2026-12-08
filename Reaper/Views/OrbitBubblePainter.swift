import SwiftUI

/// Draws an Orbit bubble in one of the `OrbitBubbleStyle`s, into the canvas that sits over
/// the field. `OrbitBubble` draws the `today` style as a view.
enum OrbitBubblePainter {
    /// A color as numbers, so it can be blended.
    struct RGB {
        var r: Double, g: Double, b: Double

        static let white = RGB(1, 1, 1)
        static let black = RGB(0, 0, 0)

        init(_ r: Double, _ g: Double, _ b: Double) {
            self.r = r
            self.g = g
            self.b = b
        }

        init(hex: UInt32) {
            self.init(Double((hex >> 16) & 255) / 255, Double((hex >> 8) & 255) / 255, Double(hex & 255) / 255)
        }

        init(_ color: Color) {
            let c = NSColor(color).usingColorSpace(.sRGB) ?? .gray
            self.init(Double(c.redComponent), Double(c.greenComponent), Double(c.blueComponent))
        }

        func toward(_ other: RGB, _ k: Double) -> RGB {
            RGB(r + (other.r - r) * k, g + (other.g - g) * k, b + (other.b - b) * k)
        }

        func lit(_ k: Double) -> RGB { toward(.white, k) }
        func shaded(_ k: Double) -> RGB { toward(.black, k) }

        func color(_ opacity: Double = 1) -> Color {
            Color(red: r, green: g, blue: b, opacity: min(1, max(0, opacity)))
        }
    }

    struct Helper {
        let pid: pid_t
        let name: String
        let cpu: Double
        let memory: UInt64
    }

    /// Everything a style needs to know about one bubble on one frame.
    struct Look {
        /// The group it draws.
        var id: pid_t = 0
        var center: CGPoint
        var radius: CGFloat
        var heat: HeatLevel
        /// CPU as shown, eased toward the reading.
        var cpu: Double
        var memory: UInt64
        var name: String
        var icon: Image?
        /// The app's own color, from its icon.
        var tint: RGB
        /// A number that differs between bubbles and stays the same for one.
        var seed: Double
        var lift: CGFloat = 0
        var near: CGFloat = 0
        var nameOpacity: CGFloat = 0
        var light = CGVector.zero
        var awake: CGFloat = 0
        /// 1 when a bubble next to it has just been reaped, easing back to 0.
        var startle: CGFloat = 0
        /// CPU burned while nobody was using the app: 0 at rest, 1 at a suspect and 2 at a
        /// culprit, as `Burn.level` gives it.
        var fever: Double = 0
        /// How long it has been burning, as written on its edge. Nil when it is not.
        var burning: String?
        /// Whether the Mac is short of memory and this bubble holds some of the most of it.
        var isHeavy = false
        /// How much of the writing on its edge shows.
        var labelOpacity: Double = 1
        /// 0 to 1: how far its name is hidden while the first-run labels are over the field.
        var hush: CGFloat = 0
        /// 0 to 1: how much the first-run labels show on this bubble.
        var coach: CGFloat = 0
        /// How far a hold on this bubble has come.
        var charge: Double = 0
        var time: Double = 0
        var reduceMotion = false
        /// Recent CPU samples, oldest first, the number of the newest one, and how far its
        /// bar has grown in.
        var history: [Double] = []
        var sample = 0
        var tip: CGFloat = 1
        var helpers: [Helper] = []
        /// The helper under the pointer, and how far a hold on it has come.
        var moon: pid_t?
        var moonCharge: Double = 0

        /// The same bubble around the origin, as a reap animation shrinks it: the name and
        /// anything opened under the pointer go first.
        func collapsing(_ progress: Double) -> Look {
            var look = self
            look.center = .zero
            look.nameOpacity *= CGFloat(max(0, 1 - progress * 4))
            look.near *= CGFloat(max(0, 1 - progress * 3))
            look.labelOpacity *= max(0, 1 - progress * 4)
            return look
        }
    }

    struct Moon {
        let helper: Helper
        let center: CGPoint
        let radius: CGFloat
    }

    struct Moons {
        var moons: [Moon] = []
        /// The radius left for the bubble itself, the ring the moons sit on, and how far
        /// the opened fan reaches.
        var body: CGFloat = 0
        var orbit: CGFloat = 0
        var reach: CGFloat = 0
        /// Helpers that do not fit on the ring.
        var more = 0
    }

    /// How many samples the Corona rim holds: a minute at the default refresh.
    static let coronaSamples = 30

    // MARK: - Palette

    private static let heatColors: [RGB] = [HeatLevel.cold, .cool, .warm, .hot, .critical].map { RGB($0.color) }
    private static let glowColors: [RGB] = [HeatLevel.cold, .cool, .warm, .hot].map { RGB($0.color) } + [RGB(Color.reaperRed)]
    /// How strong and how wide the glow around a bubble is, by heat.
    private static let glows: [(opacity: Double, reach: CGFloat)] = [(0, 0), (0, 0), (0.3, 7), (0.4, 12), (0.5, 18)]
    private static let coldMoon = (top: RGB(hex: 0x8497BA).color(), bottom: RGB(hex: 0x6C7FA3).color())
    /// The body of the styles that show a reading in their own colors.
    private static let dark = (top: RGB(hex: 0x262931).color(), bottom: RGB(hex: 0x1A1C23).color())
    private static let luminous: [(cpu: Double, color: RGB)] = [
        (0, RGB(hex: 0x4AA3E8)), (3, RGB(hex: 0x4AA3E8)), (10, RGB(hex: 0xE3B800)),
        (20, RGB(hex: 0xF58A25)), (30, RGB(hex: 0xFF4458)),
    ]

    /// A color for things that give off light: blue when idle, through amber and orange to
    /// red at 30% CPU, the same thresholds as `HeatLevel`.
    static func luminous(_ cpu: Double) -> RGB {
        for index in 1..<luminous.count where cpu <= luminous[index].cpu {
            let low = luminous[index - 1], high = luminous[index]
            return low.color.toward(high.color, (cpu - low.cpu) / (high.cpu - low.cpu))
        }
        return luminous[luminous.count - 1].color
    }

    // MARK: - Styles

    static func draw(_ style: OrbitBubbleStyle, _ look: Look, in context: inout GraphicsContext) {
        guard look.radius > 0.5 else { return }
        switch style {
        case .today: break
        case .flat: flat(look, &context)
        case .glass: glass(look, &context)
        case .outline: outline(look, &context)
        case .artwork: artwork(look, &context)
        case .gauge: gauge(look, &context)
        case .tank: tank(look, &context)
        case .core: core(look, &context)
        case .corona: corona(look, &context)
        case .moons: moons(look, &context)
        case .flip: flip(look, &context)
        case .critters: critters(look, &context)
        }
    }

    /// How long until a bubble in this style next moves with nothing happening to it: 0
    /// when it is moving now, and nil when it will not move at all. The field stops drawing
    /// while no bubble moves, and starts again on time.
    static func nextMotion(_ style: OrbitBubbleStyle, _ d: Look) -> TimeInterval? {
        switch style {
        case .tank:
            return !d.reduceMotion && d.cpu >= 8 && d.cpu < 100 ? 0 : nil
        case .core:
            return !d.reduceMotion && d.cpu > 30 ? 0 : nil
        case .corona:
            return d.tip < 1 ? 0 : nil
        case .today, .flat, .glass, .outline, .artwork, .gauge, .moons, .flip, .critters:
            // Nothing on a critter moves by itself but its flames, and the panel draws
            // those on a layer of their own.
            return nil
        }
    }

    /// Today's colors with the gloss taken off: a matte disc.
    private static func flat(_ d: Look, _ g: inout GraphicsContext) {
        heatGlow(d, &g)
        matte(&g, d.center, d.radius, d.heat)
        rim(&g, d.center, d.radius, .white.opacity(0.16 + 0.69 * d.lift), 1 + d.lift)
        content(d, &g, radius: d.radius)
    }

    /// A flat pane in the app's color. Heat is a ring around it, and the pointer is a lamp
    /// held over the field.
    private static func glass(_ d: Look, _ g: inout GraphicsContext) {
        let c = d.center, r = d.radius
        let ring: CGFloat = d.heat >= .warm ? 2 : 0, body = r - ring - (ring > 0 ? 1.5 : 0)
        heatGlow(d, &g)
        matte(&g, c, body, d.tint.shaded(0.3).color(), d.tint.shaded(0.52).color())
        wash(d, &g, radius: body)
        edgeLight(d, &g, radius: body)
        if ring > 0 {
            rim(&g, c, r, heatColors[d.heat.rawValue].lit(0.12).color(), ring)
        }
        content(d, &g, radius: body)
    }

    /// An outline when idle, filled in when working.
    private static func outline(_ d: Look, _ g: inout GraphicsContext) {
        let c = d.center, r = d.radius, heat = d.heat.rawValue
        let fill = [0, 0.1, 0.42, 0.72, 1][heat], shown = HeatLevel(rawValue: max(1, heat)) ?? .cool
        if d.heat >= .hot { heatGlow(d, &g) }
        if fill > 0 {
            var inside = g
            inside.opacity *= fill
            matte(&inside, c, r, shown)
        }
        let line = d.heat == .cold ? RGB(0.44, 0.5, 0.63).color(0.55) : heatColors[heat].lit(0.18).color(0.95)
        rim(&g, c, r, line, 1.5 + 0.25 * CGFloat(heat))
        if hypot(d.light.dx, d.light.dy) > 0.01 || d.lift > 0.01 {
            edgeLight(d, &g, radius: r, base: 0)
        }
        content(d, &g, radius: r, opacity: min(1, [0.6, 0.82, 1, 1, 1][heat] + 0.4 * Double(d.lift)))
    }

    /// The app is the bubble. Heat is a ring around it.
    private static func artwork(_ d: Look, _ g: inout GraphicsContext) {
        let c = d.center, r = d.radius, heat = d.heat.rawValue
        let width: CGFloat = [0, 1.5, 2.5, 3.5, 4.5][heat], body = r - width - (width > 0 ? 2 : 0)
        if d.heat >= .hot { heatGlow(d, &g) }
        matte(&g, c, body, d.tint.lit(0.06).color(), d.tint.shaded(0.3).color())
        rim(&g, c, body, .white.opacity(0.14 + 0.6 * d.lift), 1 + d.lift)
        if width > 0 {
            rim(&g, c, r, heatColors[heat].lit(heat == 1 ? 0.25 : 0.12).color(), width)
        }
        content(d, &g, radius: body, largest: 36, share: 0.52)
    }

    /// A neutral body with a CPU ring: one turn is one core.
    private static func gauge(_ d: Look, _ g: inout GraphicsContext) {
        let c = d.center, r = d.radius
        let width = min(7, max(3, r * 0.14)), track = r - width / 2 - 2.5
        let color = luminous(d.cpu), laps = d.cpu / 100, from = -CGFloat.pi / 2
        matte(&g, c, r, dark.top, dark.bottom)
        rim(&g, c, r, .white.opacity(0.1 + 0.6 * d.lift), 1 + d.lift)
        g.stroke(disc(c, track), with: .color(.white.opacity(0.08)), lineWidth: width)
        if d.cpu > 0.4 {
            let turn = { (share: Double) in from + 2 * .pi * CGFloat(min(1, share)) }
            if d.cpu > 10 {
                sweep(&g, c, track, from, turn(laps), color.color(0.16), width + 6, cap: .butt)
            }
            sweep(&g, c, track, from, turn(laps), (laps > 1 ? color.shaded(0.28) : color).color(), width)
            // Past one core the ring laps itself: each lap sits on the one before.
            var lap = 1.0
            while lap < laps {
                let end = turn(laps - lap), isTop = lap + 1 >= laps
                if isTop {
                    arc(&g, c, track, end - 0.05, end + 0.16, .black.opacity(0.55), width + 1.5, cap: .butt)
                }
                sweep(&g, c, track, from, end, (isTop ? color.lit(0.18) : color.shaded(0.12)).color(), width)
                lap += 1
            }
            let head = turn(laps >= 1 && laps == laps.rounded(.down) ? 1 : laps.truncatingRemainder(dividingBy: 1))
            g.fill(disc(CGPoint(x: c.x + cos(head) * track, y: c.y + sin(head) * track), width * 0.26), with: .color(.white.opacity(0.95)))
        }
        content(d, &g, radius: r - width - 3, share: 0.56, figure: Formatters.cpu(d.cpu))
    }

    /// A vessel that fills with CPU. The surface ripples only while the app works.
    private static func tank(_ d: Look, _ g: inout GraphicsContext) {
        let c = d.center, r = d.radius
        let color = luminous(d.cpu), level = CGFloat(min(1, max(0.03, d.cpu / 100)))
        if d.cpu > 100 {
            glow(&g, c, from: r, to: r + 6 + 8 * CGFloat(min(1, (d.cpu - 100) / 100)), color, 0.45)
        }
        matte(&g, c, r, dark.top, dark.bottom)
        let top = c.y + r - 2 * r * level
        let swell: CGFloat = d.reduceMotion || d.cpu < 8 || level >= 1 ? 0 : min(2.6, 0.6 + CGFloat(d.cpu) / 60)
        let surface = { (dx: CGFloat) in top + CGFloat(sin(Double(dx) * 0.11 + d.time * 1.5 + d.seed)) * swell }
        var liquid = Path(), line = Path()
        liquid.move(to: CGPoint(x: c.x - r, y: c.y + r))
        for dx in stride(from: -r, through: r + 3, by: 3) {
            let point = CGPoint(x: c.x + dx, y: surface(dx))
            liquid.addLine(to: point)
            if dx == -r { line.move(to: point) } else { line.addLine(to: point) }
        }
        liquid.addLine(to: CGPoint(x: c.x + r, y: c.y + r))
        liquid.closeSubpath()
        var inside = g
        inside.clip(to: disc(c, r - 1.5))
        inside.fill(liquid, with: .linearGradient(
            Gradient(colors: [color.lit(0.12).color(0.96), color.shaded(0.55).color(0.96)]),
            startPoint: CGPoint(x: c.x, y: top), endPoint: CGPoint(x: c.x, y: c.y + r)
        ))
        if level < 1 {
            inside.stroke(line, with: .color(.white.opacity(0.6)), lineWidth: 1)
        }
        rim(&g, c, r, .white.opacity(0.16 + 0.6 * d.lift), 1 + d.lift)
        content(d, &g, radius: r, figure: Formatters.cpu(d.cpu))
    }

    /// A dark disc with a light inside. The light is CPU.
    private static func core(_ d: Look, _ g: inout GraphicsContext) {
        let c = d.center, r = d.radius
        let color = luminous(d.cpu), k = min(1, d.cpu / 100)
        let breathing = d.cpu > 30 && !d.reduceMotion ? 1 + 0.045 * sin(d.time * 2 * .pi / 3.4 + d.seed) : 1
        if d.cpu > 40 {
            glow(&g, c, from: r * 0.9, to: r + 8 + 16 * CGFloat(min(1, (d.cpu - 40) / 160)), color, 0.5 * min(1, (d.cpu - 40) / 60))
        }
        matte(&g, c, r, dark.top, dark.bottom)
        let reach = r * CGFloat((0.62 + 0.5 * k.squareRoot()) * breathing), power = 0.36 + 0.64 * min(1, d.cpu / 40)
        var inside = g
        inside.clip(to: disc(c, r - 1))
        inside.fill(disc(c, reach), with: .radialGradient(
            Gradient(stops: [
                .init(color: .white.opacity(0.95 * power), location: 0),
                .init(color: color.lit(0.4).color(0.9 * power), location: 0.22),
                .init(color: color.color(0.5 * power), location: 0.55),
                .init(color: color.color(0), location: 1),
            ]),
            center: c, startRadius: 0, endRadius: reach
        ))
        if d.cpu > 30 {
            rim(&g, c, r, color.lit(0.2).color(0.55 + 0.4 * d.lift), 1 + d.lift)
        } else {
            rim(&g, c, r, .white.opacity(0.13 + 0.6 * d.lift), 1 + d.lift)
        }
        content(d, &g, radius: r)
    }

    /// The rim is the last minute of CPU, written like a clock hand going round.
    private static func corona(_ d: Look, _ g: inout GraphicsContext) {
        let c = d.center, r = d.radius
        let body = r * (r < 22 ? 0.66 : 0.72), base = body + 2, span = r - base
        let history = d.history.suffix(coronaSamples), count = history.count
        var inner = d
        inner.radius = body
        heatGlow(inner, &g)
        matte(&g, c, body, d.heat)
        rim(&g, c, body, .white.opacity(0.16 + 0.69 * d.lift), 1 + d.lift)
        guard count > 0 else {
            content(d, &g, radius: body, share: 0.5)
            return
        }
        let slot = 2 * CGFloat.pi / CGFloat(coronaSamples), pad = min(0.03, slot * 0.14)
        let head = d.sample % coronaSamples
        let height = { (value: Double, isNewest: Bool) in
            // An idle sample still leaves a mark, so the rim reads as a ring of time.
            max(1, span * CGFloat(min(1, max(0.06, value / 100)))) * (isNewest ? d.tip : 1)
        }
        for (index, value) in history.enumerated() {
            let from = -CGFloat.pi / 2 + CGFloat(head - (count - 1 - index)) * slot
            let bar = height(value, index == count - 1)
            guard bar >= 0.3 else { continue }
            let color = value > 100 ? luminous(value).lit(0.3) : luminous(value)
            arc(&g, c, base + bar / 2, from + pad, from + slot - pad, color.color(min(1, Double(index + 1) / 6) * 0.95), bar, cap: .butt)
        }
        let at = -CGFloat.pi / 2 + (CGFloat(head) + 0.5) * slot, tip = base + height(history.last ?? 0, true)
        g.fill(disc(CGPoint(x: c.x + cos(at) * tip, y: c.y + sin(at) * tip), max(1.2, r * 0.035)), with: .color(.white.opacity(0.95)))
        content(d, &g, radius: body, share: 0.5)
    }

    /// Helpers ride the rim as moons and fan out under the pointer.
    private static func moons(_ d: Look, _ g: inout GraphicsContext) {
        let c = d.center, layout = moons(for: d), body = layout.moons.isEmpty ? d.radius : layout.body
        if d.near > 0.01, !layout.moons.isEmpty {
            g.fill(disc(c, layout.reach), with: .color(RGB(0.07, 0.07, 0.085).color(0.82 * d.near)))
            g.stroke(disc(c, layout.reach), with: .color(.white.opacity(0.1 * d.near)), lineWidth: 1)
        }
        var inner = d
        inner.radius = body
        heatGlow(inner, &g)
        matte(&g, c, body, d.heat)
        rim(&g, c, body, .white.opacity(0.16 + 0.69 * d.lift), 1 + d.lift)
        if !layout.moons.isEmpty {
            g.stroke(disc(c, layout.orbit), with: .color(.white.opacity(0.07 + 0.08 * d.near)), lineWidth: 1)
        }
        for moon in layout.moons {
            let heat = HeatLevel.forProcess(cpu: moon.helper.cpu, memory: 0)
            let pointed: CGFloat = d.moon == moon.helper.pid ? 1 : 0
            let squeeze = pointed > 0 ? 1 - 0.1 * CGFloat(OrbitHoldEffect.closing(d.moonCharge)) : 1
            let r = moon.radius * (1 + 0.12 * pointed) * squeeze
            if heat >= .hot {
                glow(&g, moon.center, from: r, to: r + 5 + 4 * d.near, glowColors[heat.rawValue], 0.5)
            }
            if heat == .cold {
                matte(&g, moon.center, r, coldMoon.top, coldMoon.bottom)
            } else {
                matte(&g, moon.center, r, heat)
            }
            rim(&g, moon.center, r, .white.opacity((0.2 + 0.7 * pointed) * min(1, r / 4)), r > 5 ? 1 + pointed : 0.6)
        }
        if layout.more > 0 {
            label("+\(layout.more)", &g, at: CGPoint(x: c.x, y: c.y + layout.orbit + 1), size: 9, opacity: d.near, color: .white.opacity(0.6))
        }
        content(d, &g, radius: body)
    }

    /// Where a bubble's helpers sit: small on the rim, and fanned out as `near` rises.
    /// The busiest helpers get the places on the ring, in an order that does not change
    /// as their readings do.
    static func moons(for d: Look) -> Moons {
        let count = d.helpers.count
        guard count > 0 else { return Moons() }
        let isSmall = d.radius < 24
        let shut = d.radius - (isSmall ? 2.4 : 4), wide = d.radius + 15
        let largest: CGFloat = count > 10 ? 9 : 10
        let places = min(count, max(3, Int(2 * .pi * wide / (2 * largest + 5))))
        let open = 1 - pow(1 - min(1, max(0, d.near)), 3)
        let shown = d.helpers
            .sorted { ($0.cpu, $0.memory, $1.pid) > ($1.cpu, $1.memory, $0.pid) }
            .prefix(places)
            .sorted { $0.pid < $1.pid }
        let most = max(1, shown.map(\.memory).max() ?? 1)
        var layout = Moons(
            body: d.radius - (isSmall ? 6.5 : 9), orbit: shut + (wide - shut) * open,
            reach: wide + largest + 6, more: count - places
        )
        for (index, helper) in shown.enumerated() {
            let angle = -CGFloat.pi / 2 + CGFloat(index) * 2 * .pi / CGFloat(places)
            let part = CGFloat((Double(helper.memory) / Double(most)).squareRoot())
            let closed = isSmall ? 2 : 2.4 + 1.6 * part, opened = largest * (0.82 + 0.18 * part)
            layout.moons.append(Moon(
                helper: helper,
                center: CGPoint(x: d.center.x + cos(angle) * layout.orbit, y: d.center.y + sin(angle) * layout.orbit),
                radius: closed + (opened - closed) * open
            ))
        }
        return layout
    }

    /// A coin: the icon on the front, the numbers on the back.
    private static func flip(_ d: Look, _ g: inout GraphicsContext) {
        let c = d.center
        let f = smooth(d.near), r = d.radius + (max(d.radius, 32) - d.radius) * f
        let turn = cos(f * .pi)
        var grown = d
        grown.radius = r
        heatGlow(grown, &g)
        var coin = g
        coin.translateBy(x: c.x, y: 0)
        coin.scaleBy(x: max(0.03, abs(turn)), y: 1)
        coin.translateBy(x: -c.x, y: 0)
        if turn >= 0 {
            matte(&coin, c, r, d.heat)
            rim(&coin, c, r, .white.opacity(0.16 + 0.69 * d.lift), 1 + d.lift)
            content(d, &coin, radius: r)
        } else {
            matte(&coin, c, r, dark.top, dark.bottom)
            rim(&coin, c, r, heatColors[max(1, d.heat.rawValue)].lit(0.2).color(0.95), 2)
            let big = min(26, max(13, r * 0.5))
            label(Formatters.cpu(d.cpu), &coin, at: CGPoint(x: c.x, y: c.y - big * 0.28), size: big, weight: .bold, mono: true, width: r * 1.8)
            label(
                Formatters.memory(d.memory), &coin, at: CGPoint(x: c.x, y: c.y + big * 0.6),
                size: min(12, max(8.5, r * 0.26)), weight: .medium, mono: true, color: .white.opacity(0.62)
            )
        }
        // The face goes dark as it turns away.
        let shade: Double = 0.4 * (1 - abs(Double(turn)))
        coin.fill(disc(c, r), with: .color(.black.opacity(shade)))
    }

    // MARK: - Critters

    /// What a critter's body is painted in.
    struct Body {
        var top: RGB
        var bottom: RGB
        /// The CPU ring on the rim.
        var ring: RGB
        var glow: RGB
        var glowOpacity: Double
        var glowReach: CGFloat
    }

    /// Slow burn: slate at rest, amber for a suspect and red for a culprit.
    private static let burnBodies: [(top: RGB, bottom: RGB, ring: RGB)] = {
        let slate = RGB(hex: 0x3B4252), amber = RGB(HeatLevel.warm.gradientColors[0]), red = RGB(HeatLevel.critical.gradientColors[0])
        let pale = RGB(hex: 0x8CC4FF), cream = RGB(hex: 0xFFE3A0)
        return [
            (slate, RGB(hex: 0x2B313E), pale),
            (amber, RGB(HeatLevel.warm.gradientColors[2]), cream),
            (red, RGB(HeatLevel.critical.gradientColors[2]), cream),
        ]
    }()

    /// The color of a critter's body, and the only place it is decided. It is `Look.fever`,
    /// the CPU the app has burned while nobody was using it, so an app that is only big or
    /// only busy in front stays slate. The ring reads CPU alone.
    static func critterBody(_ d: Look) -> Body {
        let fever = min(2, max(0, d.fever)), index = min(1, Int(fever)), k = fever - Double(index)
        let low = burnBodies[index], high = burnBodies[index + 1], top = low.top.toward(high.top, k)
        return Body(
            top: top, bottom: low.bottom.toward(high.bottom, k), ring: low.ring.toward(high.ring, k),
            glow: fever > 1 ? top.toward(ember, 0.5) : top,
            glowOpacity: fever > 0.5 ? 0.16 + 0.17 * fever : 0, glowReach: 4 + 7 * CGFloat(fever)
        )
    }

    /// The edge of a critter's body that has settled onto a flat base, for a body of
    /// radius 1. It covers as much as the circle it settled from, around the same middle.
    struct Outline {
        /// Clockwise from the top.
        let points: [CGPoint]
        /// How far under the middle the base is.
        let depth: CGFloat
        /// The share of the radius that is left for the icon and the name.
        let room: CGFloat

        func path(at center: CGPoint, radius: CGFloat) -> Path {
            var path = Path()
            path.addLines(points.map { CGPoint(x: center.x + $0.x * radius, y: center.y + $0.y * radius) })
            path.closeSubpath()
            return path
        }
    }

    /// The outlines worked out so far, by how far the body has settled, in 24 steps.
    private static var outlines: [Int: Outline] = [:]

    /// The outline of a body that has settled by `sit`, from 0, a circle, to 1, asleep.
    private static func outline(settled sit: CGFloat) -> Outline {
        let key = Int((min(1, max(0, sit)) * 24).rounded())
        if let kept = outlines[key] { return kept }
        let k = Double(key) / 24, count = 96
        let power = 2 + 0.8 * k, wide = 1 + 0.06 * k, base = 1 - 0.3 * k
        let raw: [(x: Double, y: Double)] = (0..<count).map { index in
            let angle = Double(index) / Double(count) * 2 * Double.pi - Double.pi / 2
            let c = cos(angle), s = sin(angle)
            // The top half stays round. The bottom half is squarer, and not as deep.
            let m: Double = s < 0 ? 2 : power, deep: Double = s < 0 ? 1 : base
            let reach = pow(pow(abs(c / wide), m) + pow(abs(s / deep), m), -1 / m)
            return (x: c * reach, y: s * reach)
        }
        // Moved so the middle of its mass is the center, and sized to cover what a circle does.
        var twice = 0.0, cx = 0.0, cy = 0.0
        for index in 0..<count {
            let a = raw[index], b = raw[(index + 1) % count]
            let cross = a.x * b.y - b.x * a.y
            twice += cross
            cx += (a.x + b.x) * cross
            cy += (a.y + b.y) * cross
        }
        cx /= 3 * twice
        cy /= 3 * twice
        let scale = (2 * Double.pi / abs(twice)).squareRoot()
        let points = raw.map { CGPoint(x: ($0.x - cx) * scale, y: ($0.y - cy) * scale) }
        let outline = Outline(points: points, depth: points.map(\.y).max() ?? 1, room: CGFloat(1 - 0.1 * k))
        outlines[key] = outline
        return outline
    }

    /// Where a critter's body is on one frame. `outline` is nil for a circle.
    private struct Silhouette {
        let center: CGPoint
        let radius: CGFloat
        let outline: Outline?

        /// The share of the radius that is left for the icon and the name.
        var room: CGFloat { radius * (outline?.room ?? 1) }
        /// How far under the center the bottom edge is.
        var depth: CGFloat { radius * (outline?.depth ?? 1) }

        /// The edge of the body, moved in by `inset`.
        func path(inset: CGFloat = 0) -> Path {
            outline?.path(at: center, radius: radius - inset) ?? OrbitBubblePainter.disc(center, radius - inset)
        }
    }

    /// How awake a critter is, 0 to 1. Pointing at a sleeper stirs it, and holding it wakes it.
    static func wakefulness(_ d: Look) -> CGFloat {
        max(d.awake, CGFloat(min(1, d.charge * 6)), 0.6 * d.near)
    }

    private static func bodyShape(_ d: Look, wake: CGFloat) -> Silhouette {
        Silhouette(center: d.center, radius: d.radius, outline: wake < 0.98 ? outline(settled: 1 - wake) : nil)
    }

    /// A body, the app's icon and a ring. The size of the body is memory, the ring is CPU
    /// and the color is what the app has burned unattended. An idle app is asleep: it sits
    /// on a flat base and its icon is dim. A working one is round, with a lit disc behind
    /// its icon. Nothing on it moves unless something happens to it, but a culprit's flames.
    private static func critters(_ d: Look, _ g: inout GraphicsContext) {
        let c = d.center, r = d.radius, body = critterBody(d)
        let wake = wakefulness(d), shape = bodyShape(d, wake: wake), room = shape.room
        glow(&g, c, from: r, to: r + body.glowReach, body.glow, body.glowOpacity)
        // Flames that flicker are drawn by the panel, on a layer under this one.
        if d.reduceMotion { flames(d, time: 0, in: &g) }
        g.fill(shape.path(), with: .linearGradient(
            Gradient(colors: [body.top.color(), body.bottom.color()]),
            startPoint: CGPoint(x: c.x, y: c.y - r), endPoint: CGPoint(x: c.x, y: c.y + r)
        ))
        let edge = 1 + d.lift
        if r > edge {
            g.stroke(
                shape.path(inset: edge / 2), with: .color(.white.opacity(0.16 + 0.69 * d.lift)),
                style: StrokeStyle(lineWidth: edge, lineJoin: .round)
            )
        }
        cpuRing(&g, shape, d.cpu, body.ring)
        memoryMark(d, shape, &g)

        let side = min(44, room * 0.8)
        // The lit disc is wider than the icon, so the icon rises and the name drops until
        // the name is clear of the disc.
        let clear = max(0, room * 0.2 - 1) * d.nameOpacity * wake
        let middle = c.y + room * 0.04
        let badge = CGPoint(x: c.x, y: middle - 5 * d.nameOpacity - clear / 2)
        let lit = min(side / 2 + room * 0.2, room - abs(badge.y - c.y) - 6)
        if wake > 0.01, lit > 1 {
            g.fill(disc(badge, lit), with: .color(body.top.lit(0.22).color(Double(wake))))
        }
        icon(d, &g, at: badge, side: side, opacity: 0.5 + 0.5 * Double(wake))
        let writing = burnWriting(d)
        // On a bubble too small for both, the writing on its edge takes the name's place.
        // Under the first-run labels the names go, and they are back only once the labels
        // have mostly gone.
        let named = writing != nil && r < 40 ? 0 : d.nameOpacity * (1 - min(1, d.hush * 2))
        label(d.name, &g, at: CGPoint(x: c.x, y: middle + side / 2 + 3 + clear / 2), size: 10, opacity: named, width: room * 1.3)
        if let writing { burnLabel(d, &g, writing.text, writing.color, below: shape.depth) }
    }

    /// A thin CPU ring just inside the edge of the body, in `color`: one turn is one core.
    /// Past a core it laps itself, and each lap is drawn over the one before in the other
    /// of two tones.
    private static func cpuRing(_ g: inout GraphicsContext, _ shape: Silhouette, _ cpu: Double, _ color: RGB) {
        let width = min(4, max(2, shape.radius * 0.07)), inset = width / 2 + 1.5, track = shape.radius - inset
        guard track > width else { return }
        let edge = shape.path(inset: inset)
        g.stroke(edge, with: .color(.black.opacity(0.22)), style: StrokeStyle(lineWidth: width, lineJoin: .round))
        guard cpu > 0.4 else { return }
        let laps = cpu / 100, done = laps.rounded(.down), part = laps - done
        let tone = { (lap: Double) in Int(lap) % 2 == 1 ? Color.white : color.lit(0.25).color() }
        if done > 0 {
            g.stroke(edge, with: .color(tone(done - 1)), style: StrokeStyle(lineWidth: width, lineJoin: .round))
        }
        guard part > 0.005 else { return }
        let cap: CGLineCap = done > 0 ? .butt : .round
        guard shape.outline != nil else {
            let from = -CGFloat.pi / 2, end = from + 2 * .pi * CGFloat(part)
            if done > 0 {
                arc(&g, shape.center, track, end, end + 0.14, .black.opacity(0.5), width + 1, cap: .butt)
            }
            arc(&g, shape.center, track, from, end, tone(done), width, cap: cap)
            return
        }
        // A settled outline starts at the top and runs clockwise, as the ring does.
        let share = CGFloat(part)
        if done > 0 {
            g.stroke(
                edge.trimmedPath(from: share, to: min(1, share + 0.022)), with: .color(.black.opacity(0.5)),
                style: StrokeStyle(lineWidth: width + 1, lineCap: .butt, lineJoin: .round)
            )
        }
        g.stroke(
            edge.trimmedPath(from: 0, to: share), with: .color(tone(done)),
            style: StrokeStyle(lineWidth: width, lineCap: cap, lineJoin: .round)
        )
    }

    // MARK: - Slow burn

    private static let ember = RGB(Color.reaperRed)
    private static let amber = RGB(hex: 0xE3B800)
    private static let pillFill = RGB(hex: 0x11131A)

    /// The color of the writing on a burning critter: amber for a suspect, toward red for a culprit.
    private static func burnInk(_ fever: Double) -> RGB {
        RGB(hex: 0xF2C200).toward(RGB(hex: 0xFF8090), min(1, max(0, fever - 1)))
    }

    /// How far a critter is into being a culprit, 0 to 1. The flames grow with it.
    private static func burnStrength(_ d: Look) -> Double {
        min(1, max(0, (d.fever - Burn.flameLevel) / (2 - Burn.flameLevel)))
    }

    /// Whether a critter has burned long enough to be on fire.
    static func hasFlames(_ d: Look) -> Bool {
        burnStrength(d) > 0
    }

    /// Tongues of flame behind a critter that has burned long enough to be a culprit, taller
    /// at the top. They flicker in place as `time` goes on.
    static func flames(_ d: Look, time: Double, in g: inout GraphicsContext) {
        let strength = CGFloat(burnStrength(d))
        guard strength > 0 else { return }
        let c = d.center, r = d.radius, steps = 90
        let height = (r * 0.3 + 5) * strength
        var path = Path()
        for step in 0...steps {
            let angle = Double(step) / Double(steps) * 2 * .pi, up = 0.25 + 0.75 * max(0, -sin(angle))
            let tongue = 0.5 + 0.5 * sin(angle * 9 + d.seed + 0.7 * sin(time * 1.3))
            let flicker = 0.62 + 0.38 * sin(time * 8.5 + Double(step) * 1.7)
            let reach = r - 1 + height * CGFloat(up * (0.2 + 0.8 * tongue * tongue * flicker))
            let point = CGPoint(x: c.x + CGFloat(cos(angle)) * reach, y: c.y + CGFloat(sin(angle)) * reach)
            if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.closeSubpath()
        g.fill(path, with: .radialGradient(
            Gradient(stops: [
                .init(color: RGB(hex: 0xFF4830).color(0.95), location: 0),
                .init(color: RGB(hex: 0xFF9628).color(0.9), location: 0.5),
                .init(color: RGB(hex: 0xFFE078).color(0.25), location: 1),
            ]),
            center: c, startRadius: r * 0.92, endRadius: r + height
        ))
    }

    /// Memory gets a mark only when the Mac is short of it: a dashed amber edge.
    private static func memoryMark(_ d: Look, _ shape: Silhouette, _ g: inout GraphicsContext) {
        guard d.isHeavy else { return }
        g.stroke(shape.path(inset: -3.5), with: .color(amber.color()), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round, dash: [5, 4]))
    }

    /// Whether a critter says how long it has burned: a culprit always, and a suspect when
    /// it is big enough or pointed at.
    static func isTimed(_ d: Look) -> Bool {
        d.burning != nil && (d.fever >= Burn.burningLevel || (d.fever >= 1 && (d.radius >= 26 || d.lift > 0.5)))
    }

    /// What is written on a critter's bottom edge, and in what color: how long it has burned
    /// and, when memory is short, how much it holds. While it is pointed at, or the first-run
    /// labels are on it, the time gives way to what to do about it. Nil when there is
    /// nothing to say.
    private static func burnWriting(_ d: Look) -> (text: String, color: RGB)? {
        guard d.labelOpacity > 0.01 else { return nil }
        let asked: String? = d.charge > 0.05 ? "keep holding" : max(d.lift, d.coach) > 0.5 ? "hold to reap" : nil
        let burning: String? = isTimed(d) ? (asked ?? d.burning) : nil
        let held: String? = d.isHeavy ? Formatters.memory(d.memory) : nil
        let parts = [burning, held].compactMap { $0 }
        guard !parts.isEmpty else { return nil }
        return (parts.joined(separator: " · "), burning == nil ? amber : burnInk(d.fever))
    }

    /// The writing as a pill that sits on the bottom edge, `below` the center.
    private static func burnLabel(_ d: Look, _ g: inout GraphicsContext, _ string: String, _ ink: RGB, below: CGFloat) {
        let c = d.center, color = ink.color()
        let text = written(g, string, size: 9.5, mono: true, color: color)
        let width = text.width + 12, height: CGFloat = 15
        let middle = c.y + below + 1
        let capsule = Path(
            roundedRect: CGRect(x: c.x - width / 2, y: middle - height / 2, width: width, height: height), cornerRadius: height / 2
        )
        var layer = g
        layer.opacity *= d.labelOpacity
        layer.fill(capsule, with: .color(pillFill.color(0.94)))
        layer.stroke(capsule, with: .color(color), lineWidth: 1)
        layer.draw(text.text, at: CGPoint(x: c.x, y: middle))
    }

    // MARK: - Labels

    /// A label: a word in bold and, after it, a reading.
    private struct Chip {
        let key: Written
        let value: Written?
        let width: CGFloat
        let isSolid: Bool
    }

    /// A first-run label: its words, how far out from the center the part it reads is, as
    /// a share of the radius, and the angle of that part below the horizontal.
    private struct Callout {
        let key: String
        let value: String
        let far: CGFloat
        let angle: CGFloat
    }

    private static let chipHeight: CGFloat = 18
    private static let chipInk = RGB(hex: 0x14161D)
    private static let chipPaper = RGB(hex: 0xF2F2F4)

    /// A label with its text measured. A solid one is light with dark writing, for what to do.
    private static func chip(_ g: GraphicsContext, _ key: String, _ value: String, solid: Bool = false) -> Chip {
        let ink: Color = solid ? chipInk.color() : .white
        let bold = written(g, key, size: 10, color: ink)
        guard !value.isEmpty else {
            return Chip(key: bold, value: nil, width: bold.width + 14, isSolid: solid)
        }
        let plain = written(g, value, size: 10, weight: .regular, color: ink.opacity(solid ? 0.72 : 0.66))
        return Chip(key: bold, value: plain, width: bold.width + 5 + plain.width + 14, isSolid: solid)
    }

    private static func drawChip(_ chip: Chip, _ g: inout GraphicsContext, left: CGFloat, middle: CGFloat, opacity: Double) {
        guard opacity > 0.01 else { return }
        let box = Path(
            roundedRect: CGRect(x: left, y: middle - chipHeight / 2, width: chip.width, height: chipHeight), cornerRadius: 6
        )
        var layer = g
        layer.opacity *= opacity
        if chip.isSolid {
            layer.fill(box, with: .color(chipPaper.color()))
        } else {
            layer.fill(box, with: .color(pillFill.color(0.94)))
            layer.stroke(box, with: .color(.white.opacity(0.18)), lineWidth: 1)
        }
        layer.draw(chip.key.text, at: CGPoint(x: left + 7, y: middle), anchor: .leading)
        if let value = chip.value {
            layer.draw(value.text, at: CGPoint(x: left + 7 + chip.key.width + 5, y: middle), anchor: .leading)
        }
    }

    /// Where the left edge of a label `width` wide goes to be centered on `x` and stay in a
    /// field `across` wide.
    private static func centered(_ width: CGFloat, on x: CGFloat, across: CGFloat) -> CGFloat {
        min(max(4, x - width / 2), max(4, across - 4 - width))
    }

    /// A critter's name tag: its name, its state in words and its figures. It sits above
    /// the critter, or below it when there is no room above.
    static func tag(_ d: Look, _ g: inout GraphicsContext, opacity: Double, in size: CGSize) {
        let c = d.center, r = d.radius
        let burning: String? = d.fever >= 1 ? d.burning.map { "burning \($0)" } : nil
        let state = burning ?? (d.awake < 0.5 ? "asleep" : "awake")
        let card = chip(g, d.name, "\(state) · \(Formatters.cpu(d.cpu)) · \(Formatters.memory(d.memory))")
        // Clear of the flames above, and of the writing on the edge below.
        let flame: CGFloat = d.fever > Burn.flameLevel ? r * 0.3 + 5 : 0
        let above = r + 15 + flame, isAbove = c.y - above >= 12
        let middle = isAbove ? c.y - above : c.y + r + 15 + (isTimed(d) ? 8 : 0)
        var leader = Path()
        leader.move(to: CGPoint(x: c.x, y: middle + (isAbove ? 9 : -9)))
        leader.addLine(to: CGPoint(x: c.x, y: isAbove ? c.y - r - 2 : c.y + r + 2))
        g.stroke(leader, with: .color(.white.opacity(0.5 * opacity)), lineWidth: 1)
        drawChip(card, &g, left: centered(card.width, on: c.x, across: size.width), middle: middle, opacity: opacity)
    }

    /// The first-run labels on one critter. Each has a leader to the part it reads: the
    /// ring for CPU, the edge for memory, and the fill, or the flat base, for its state. A
    /// critter with no writing on its edge also gets a label for what holding it does.
    static func callouts(_ d: Look, _ g: inout GraphicsContext, opacity: Double, in size: CGSize) {
        let c = d.center, r = d.radius
        let state: Callout
        if d.fever >= 1 {
            state = Callout(key: "Burning", value: d.burning ?? "", far: 0.6, angle: 0.5)
        } else if d.awake < 0.5 {
            state = Callout(key: "Asleep", value: "", far: 0.86, angle: 1.05)
        } else {
            state = Callout(key: "Awake", value: "", far: 0.6, angle: 0.5)
        }
        let rows = [
            Callout(key: "CPU", value: Formatters.cpu(d.cpu), far: (r - 3.5) / max(r, 1), angle: -0.9),
            Callout(key: "Memory", value: Formatters.memory(d.memory), far: 1, angle: 0),
            state,
        ]
        let cards = rows.map { chip(g, $0.key, $0.value) }
        let widest = cards.map(\.width).max() ?? 0, gap: CGFloat = 20
        // On the side with room for them.
        let right = size.width - 4 - (c.x + r + 18), left = c.x - r - 18 - 4
        let side: CGFloat = right >= widest || right >= left ? 1 : -1
        let span = CGFloat(rows.count - 1) * gap
        let top = min(max(13, c.y - span / 2), max(13, size.height - 13 - span))
        for (index, row) in rows.enumerated() {
            let card = cards[index]
            let part = CGPoint(x: c.x + side * cos(row.angle) * r * row.far, y: c.y + sin(row.angle) * r * row.far)
            let middle = top + CGFloat(index) * gap
            let edge = c.x + side * (r + 18)
            let from = min(max(4, side > 0 ? edge : edge - card.width), max(4, size.width - 4 - card.width))
            let inner = side > 0 ? from : from + card.width
            var leader = Path()
            leader.move(to: CGPoint(x: inner, y: middle))
            leader.addLine(to: CGPoint(x: inner - side * 7, y: middle))
            leader.addLine(to: part)
            g.stroke(leader, with: .color(.white.opacity(0.6 * opacity)), style: StrokeStyle(lineWidth: 1, lineJoin: .round))
            g.fill(disc(part, 2), with: .color(.white.opacity(opacity)))
            drawChip(card, &g, left: from, middle: middle, opacity: opacity)
        }
        guard !isTimed(d) else { return }
        let card = chip(g, "Hold", "to reap", solid: true), below = r + 17
        drawChip(
            card, &g, left: centered(card.width, on: c.x, across: size.width),
            middle: c.y + below <= size.height - 11 ? c.y + below : c.y - below, opacity: opacity
        )
    }

    // MARK: - Pieces

    /// The icon and, on bubbles big enough, the name under it, laid out as `OrbitBubble`
    /// does. `figure` takes the name's place while the bubble is pointed at.
    private static func content(
        _ d: Look, _ g: inout GraphicsContext, radius r: CGFloat,
        largest: CGFloat = 30, share: CGFloat = 0.46, opacity: Double = 1, figure: String? = nil
    ) {
        let side = min(largest, r * 2 * share)
        let named = figure == nil ? d.nameOpacity : max(d.nameOpacity, d.lift)
        icon(d, &g, at: CGPoint(x: d.center.x, y: d.center.y - 7 * named), side: side, opacity: opacity)
        let below = CGPoint(x: d.center.x, y: d.center.y + side / 2 + 1)
        if let figure {
            label(d.name, &g, at: below, size: 10, opacity: d.nameOpacity * (1 - d.lift), width: r * 1.68)
            label(figure, &g, at: below, size: 10, opacity: d.lift, mono: true)
        } else {
            label(d.name, &g, at: below, size: 10, opacity: d.nameOpacity * opacity, width: r * 1.68)
        }
    }

    private static func icon(_ d: Look, _ g: inout GraphicsContext, at point: CGPoint, side: CGFloat, opacity: Double = 1) {
        guard side >= 2, opacity > 0 else { return }
        var layer = g
        layer.opacity *= opacity
        if let icon = d.icon {
            // Its shadow is part of the bitmap, around the icon. An image made ready to draw
            // once serves every frame after.
            let whole = side * iconBleed
            let kept = icons[d.id], ready = kept?.image == icon ? kept!.ready : g.resolve(icon)
            if kept?.image != icon {
                if icons.count > 300 { icons.removeAll() }
                icons[d.id] = (icon, ready)
            }
            layer.draw(ready, in: CGRect(x: point.x - whole / 2, y: point.y - whole / 2, width: whole, height: whole))
        } else {
            // In half-point sizes, so a gear made ready for one bubble serves the others of its size.
            let key = Int((side * 2).rounded())
            let gear = gears[key] ?? g.resolve(
                Text(Image(systemName: "gearshape.fill")).font(.system(size: CGFloat(key) / 2 * 0.6)).foregroundColor(.secondary)
            )
            if gears[key] == nil {
                if gears.count > 200 { gears.removeAll() }
                gears[key] = gear
            }
            // Its shadow is the gear once more, dark and a point lower.
            let shade = gearShades[key] ?? g.resolve(
                Text(Image(systemName: "gearshape.fill")).font(.system(size: CGFloat(key) / 2 * 0.6)).foregroundColor(.black)
            )
            if gearShades[key] == nil {
                if gearShades.count > 200 { gearShades.removeAll() }
                gearShades[key] = shade
            }
            var under = layer
            under.opacity *= 0.35
            under.draw(shade, at: CGPoint(x: point.x, y: point.y + 1))
            layer.draw(gear, at: point)
        }
    }

    /// How much wider than the icon its bitmap is, for the shadow around it.
    static let iconBleed: CGFloat = 50.0 / 44.0

    /// The gear that stands in for a missing icon, made ready to draw, by twice its size,
    /// and the same for its shadow.
    private static var gears: [Int: GraphicsContext.ResolvedText] = [:]
    private static var gearShades: [Int: GraphicsContext.ResolvedText] = [:]
    /// Each group's icon, and that icon made ready to draw.
    private static var icons: [pid_t: (image: Image, ready: GraphicsContext.ResolvedImage)] = [:]

    /// Text made ready to draw, and how wide it is.
    private struct Written {
        let text: GraphicsContext.ResolvedText
        let width: CGFloat
    }

    private struct Writing: Hashable {
        let string: String
        let size: CGFloat
        let weight: Font.Weight
        let isMono: Bool
        let color: Color
    }

    /// Text that has been drawn before. Making text ready to draw is slow, and the canvas
    /// draws the same names and figures on every frame.
    private static var writings: [Writing: Written] = [:]

    private static func written(
        _ g: GraphicsContext, _ string: String, size: CGFloat, weight: Font.Weight = .semibold, mono: Bool = false, color: Color = .white
    ) -> Written {
        let key = Writing(string: string, size: size, weight: weight, isMono: mono, color: color)
        if let kept = writings[key] { return kept }
        let text = g.resolve(
            Text(string).font(.system(size: size, weight: weight, design: mono ? .monospaced : .default)).foregroundColor(color)
        )
        let made = Written(text: text, width: text.measure(in: CGSize(width: 2000, height: 100)).width)
        if writings.count > 800 { writings.removeAll() }
        writings[key] = made
        return made
    }

    /// Names cut to the width a bubble allows. Measuring text is slow, so each answer is kept.
    private static var fitted: [String: String] = [:]

    private static func label(
        _ string: String, _ g: inout GraphicsContext, at point: CGPoint, size: CGFloat, opacity: Double = 1,
        weight: Font.Weight = .semibold, mono: Bool = false, width: CGFloat? = nil, color: Color = .white
    ) {
        guard opacity > 0.01, size > 1 else { return }
        let font = Font.system(size: size, weight: weight, design: mono ? .monospaced : .default)
        var shown = string
        if let width {
            let key = "\(string)|\(Int(size * 2))|\(Int(width / 4))"
            if let kept = fitted[key] {
                shown = kept
            } else {
                var kept = string
                while kept.count > 1,
                      g.resolve(Text(kept == string ? kept : kept + "…").font(font)).measure(in: CGSize(width: 2000, height: 100)).width > width {
                    kept.removeLast()
                }
                shown = kept == string ? kept : kept + "…"
                if fitted.count > 600 { fitted.removeAll() }
                fitted[key] = shown
            }
        }
        var layer = g
        layer.opacity *= opacity
        // The shadow under the writing is the writing once more, dark and a point lower. A
        // shadow filter on every name on every frame costs far more.
        var under = layer
        under.opacity *= 0.45
        under.draw(written(g, shown, size: size, weight: weight, mono: mono, color: .black).text, at: CGPoint(x: point.x, y: point.y + 1))
        layer.draw(written(g, shown, size: size, weight: weight, mono: mono, color: color).text, at: point)
    }

    /// A matte disc: one color easing to a darker one from top to bottom, with no sheen and
    /// nothing that would round it.
    private static func matte(_ g: inout GraphicsContext, _ c: CGPoint, _ r: CGFloat, _ top: Color, _ bottom: Color) {
        guard r > 0.5 else { return }
        g.fill(disc(c, r), with: .linearGradient(
            Gradient(colors: [top, bottom]), startPoint: CGPoint(x: c.x, y: c.y - r), endPoint: CGPoint(x: c.x, y: c.y + r)
        ))
    }

    /// A matte disc in a heat color.
    private static func matte(_ g: inout GraphicsContext, _ c: CGPoint, _ r: CGFloat, _ heat: HeatLevel) {
        matte(&g, c, r, heat.gradientColors[0], heat.gradientColors[1])
    }

    /// The edge of a disc, brightest where it faces the pointer. With no pointer it is an
    /// even line.
    private static func edgeLight(_ d: Look, _ g: inout GraphicsContext, radius r: CGFloat, base: Double = 0.14) {
        let reach = Double(hypot(d.light.dx, d.light.dy)), width = 1 + d.lift, low = base + 0.3 * Double(d.lift)
        guard r > width / 2 else { return }
        g.stroke(disc(d.center, r - width / 2), with: .conicGradient(
            Gradient(stops: [
                .init(color: .white.opacity(low), location: 0),
                .init(color: .white.opacity(low), location: 0.28),
                .init(color: .white.opacity(min(1, low + 0.8 * reach)), location: 0.5),
                .init(color: .white.opacity(low), location: 0.72),
                .init(color: .white.opacity(low), location: 1),
            ]),
            center: d.center, angle: .radians(Double(atan2(d.light.dy, d.light.dx)) - .pi)
        ), lineWidth: width)
    }

    /// Light from the pointer falling across a flat disc: strongest on the side it comes from.
    private static func wash(_ d: Look, _ g: inout GraphicsContext, radius r: CGFloat, opacity: Double = 0.2) {
        let reach = Double(hypot(d.light.dx, d.light.dy))
        guard reach > 0.01, r > 0.5 else { return }
        let lamp = CGPoint(x: d.center.x + d.light.dx * 1.2 * r, y: d.center.y + d.light.dy * 1.2 * r)
        g.fill(disc(d.center, r), with: .radialGradient(
            Gradient(colors: [.white.opacity(opacity * min(1, reach * 1.5)), .white.opacity(0)]),
            center: lamp, startRadius: 0, endRadius: 1.5 * r
        ))
    }

    /// A line just inside the edge of a disc.
    private static func rim(_ g: inout GraphicsContext, _ c: CGPoint, _ r: CGFloat, _ color: Color, _ width: CGFloat) {
        guard r > width / 2 else { return }
        g.stroke(disc(c, r - width / 2), with: .color(color), lineWidth: width)
    }

    private static func glow(_ g: inout GraphicsContext, _ c: CGPoint, from inner: CGFloat, to outer: CGFloat, _ color: RGB, _ opacity: Double) {
        guard opacity > 0, outer > inner else { return }
        g.fill(disc(c, outer), with: .radialGradient(
            Gradient(colors: [color.color(opacity), color.color(0)]), center: c, startRadius: inner * 0.8, endRadius: outer
        ))
    }

    private static func heatGlow(_ d: Look, _ g: inout GraphicsContext) {
        let strength = glows[d.heat.rawValue]
        glow(&g, d.center, from: d.radius, to: d.radius + strength.reach, glowColors[d.heat.rawValue], strength.opacity)
    }

    private static func disc(_ c: CGPoint, _ r: CGFloat) -> Path {
        let radius = max(0, r)
        return Path(ellipseIn: CGRect(x: c.x - radius, y: c.y - radius, width: radius * 2, height: radius * 2))
    }

    private static func arc(
        _ g: inout GraphicsContext, _ c: CGPoint, _ r: CGFloat, _ from: CGFloat, _ to: CGFloat,
        _ color: Color, _ width: CGFloat, cap: CGLineCap = .round
    ) {
        guard r > 0, width > 0 else { return }
        var path = Path()
        path.addArc(center: c, radius: r, startAngle: .radians(Double(from)), endAngle: .radians(Double(to)), clockwise: false)
        g.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: cap))
    }

    /// An arc that may be a whole turn.
    private static func sweep(
        _ g: inout GraphicsContext, _ c: CGPoint, _ r: CGFloat, _ from: CGFloat, _ to: CGFloat,
        _ color: Color, _ width: CGFloat, cap: CGLineCap = .round
    ) {
        if to - from >= 2 * .pi - 0.001 {
            g.stroke(disc(c, r), with: .color(color), lineWidth: width)
        } else {
            arc(&g, c, r, from, to, color, width, cap: cap)
        }
    }

    private static func smooth(_ t: CGFloat) -> CGFloat {
        let u = min(1, max(0, t))
        return u * u * (3 - 2 * u)
    }
}

// MARK: - Outside the field

extension OrbitBubblePainter {
    /// The colors of a critter's body for the window around the field, which draws small
    /// bodies of its own: the fill from top to bottom, the CPU ring, and the lit disc.
    static func bodyTones(fever: Double) -> (top: Color, bottom: Color, ring: Color, lit: Color) {
        let fever = min(2, max(0, fever)), index = min(1, Int(fever)), k = fever - Double(index)
        let low = burnBodies[index], high = burnBodies[index + 1], top = low.top.toward(high.top, k)
        return (top.color(), low.bottom.toward(high.bottom, k).color(), low.ring.toward(high.ring, k).lit(0.25).color(), top.lit(0.22).color())
    }

    /// The writing on a critter's bottom edge, once more. The panel draws it over the
    /// corners that rest on a marked critter, so they do not cross its first and last letters.
    static func edgeWriting(_ d: Look, _ g: inout GraphicsContext) {
        guard let writing = burnWriting(d) else { return }
        burnLabel(d, &g, writing.text, writing.color, below: bodyShape(d, wake: wakefulness(d)).depth)
    }

    /// The edge of a body that has settled by `sit`, from 0, a circle, to 1, asleep.
    static func settled(_ sit: CGFloat) -> Outline {
        outline(settled: sit)
    }
}
