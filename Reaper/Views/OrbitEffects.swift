import SwiftUI

/// What a bubble shows while it is held, before it is reaped.
enum OrbitHoldEffect: String, CaseIterable, Identifiable {
    case scythe = "Scythe"
    case charge = "Charge"
    case drain = "Drain"
    case lockOn = "Lock On"
    case ring = "Ring"

    static let storageKey = "orbitHoldEffect"
    static let standard: OrbitHoldEffect = .lockOn

    var id: String { rawValue }

    /// How the held bubble itself moves and fades as `charge` goes from 0 to 1.
    func pose(charge: Double, time: Double, reduceMotion: Bool) -> Pose {
        guard charge > 0 else { return Pose() }
        let c = CGFloat(charge)
        switch self {
        case .scythe: return Pose(scale: 1 - 0.05 * c)
        case .charge:
            let shake = reduceMotion ? 0 : 3 * c * c
            return Pose(
                scale: 1 + 0.06 * c,
                dx: CGFloat(sin(time * 91)) * shake,
                dy: CGFloat(cos(time * 77)) * shake
            )
        case .drain: return Pose(scale: 1 - 0.04 * c, saturation: 1 - 0.85 * charge)
        case .lockOn:
            // Eases down as the brackets close, then a last squeeze as they lock.
            return Pose(scale: 1 - 0.06 * CGFloat(Self.closing(charge)) - 0.04 * CGFloat(Self.locking(charge)))
        case .ring: return Pose(scale: 1 - 0.07 * c)
        }
    }

    /// Lock On: how far the brackets have closed in, quick at first and slowing as they arrive.
    static func closing(_ charge: Double) -> Double {
        1 - pow(1 - min(1, max(0, charge)), 3)
    }

    /// Lock On: 0 until the last part of the hold, then easing to 1 as the brackets lock.
    static func locking(_ charge: Double) -> Double {
        let u = min(1, max(0, (charge - 0.7) / 0.3))
        return u * u * (3 - 2 * u)
    }

    struct Pose {
        var scale: CGFloat = 1
        var dx: CGFloat = 0
        var dy: CGFloat = 0
        var saturation: Double = 1
    }
}

/// How a bubble leaves the field once it has been reaped.
enum OrbitReapEffect: String, CaseIterable, Identifiable {
    case slice = "Slice"
    case shatter = "Shatter"
    case ascend = "Ascend"
    case implode = "Implode"
    case pop = "Pop"

    static let storageKey = "orbitReapEffect"
    static let standard: OrbitReapEffect = .implode

    var id: String { rawValue }

    var duration: TimeInterval {
        switch self {
        case .slice: 0.75
        case .shatter: 0.8
        case .ascend: 1.0
        case .implode: 0.95
        case .pop: 0.55
        }
    }

    /// Implode: how long the bubble takes to fall in, and how fast the shockwave that
    /// follows spreads, in points a second.
    static let collapse: TimeInterval = 0.38
    static let waveSpeed: CGFloat = 420

    /// What the reaped bubble does to its neighbours.
    var disturbances: [OrbitEngine.Disturbance] {
        switch self {
        case .slice: [.impulse(strength: 1.8, delay: 0)]
        case .shatter: [.impulse(strength: 3.0, delay: 0)]
        case .ascend: [.impulse(strength: 1.0, delay: 0)]
        case .implode: [
            // The neighbours are drawn in after it and keep coming. The wave only checks
            // them as it passes; any harder and it throws them back out to fall in again.
            .collapse(pull: 0.25, duration: Self.collapse),
            .wave(strength: 0.8, speed: Self.waveSpeed, delay: Self.collapse),
        ]
        case .pop: [.impulse(strength: 2.6, delay: 0)]
        }
    }
}

/// One reap animation in flight.
struct OrbitBurst: Identifiable {
    let id = UUID()
    let effect: OrbitReapEffect
    let center: CGPoint
    /// The radius the bubble was drawn at, and the scale its icon and name were drawn at.
    let radius: CGFloat
    let content: CGFloat
    /// The colors the effect is drawn in, and the ones the bubble itself was filled with.
    let colors: [Color]
    let fill: [Color]
    let icon: NSImage?
    /// The name, when the bubble was showing it.
    let name: String?
    /// How bright the bubble's rim was, 0 to 1.
    let lift: CGFloat
    let start: Date
    let seed: UInt64
    /// The Lock On brackets were closed on the bubble when it was reaped.
    var locked = false
    /// The bubble as its style drew it, for styles other than `today`.
    var styled: (style: OrbitBubbleStyle, look: OrbitBubblePainter.Look)?
    /// A plain disc with no icon: a helper's moon.
    var isBare = false
    /// How far the shockwave spreads, as a share of the full one.
    var reach: CGFloat = 1

    func progress(at now: Date) -> Double {
        now.timeIntervalSince(start) / effect.duration
    }
}

/// Draws the hold and reap effects into the canvas that sits over the Orbit field.
enum OrbitEffects {
    /// The bubble's own colors, or a readable blue for the cold ones that are nearly black.
    static func colors(for heat: HeatLevel) -> [Color] {
        heat == .cold ? HeatLevel.cool.gradientColors : heat.gradientColors
    }

    // MARK: - Hold

    /// `rest` and `lift` are for a bubble the field already points out, as `drawLockOn` takes them.
    static func drawHold(
        _ effect: OrbitHoldEffect, in context: inout GraphicsContext,
        center: CGPoint, radius r: CGFloat, charge: Double, time: Double, colors: [Color],
        rest: CGFloat = 0, lift: CGFloat = 0
    ) {
        let p = CGFloat(charge)
        switch effect {
        case .ring:
            context.stroke(
                arc(center, r + 5, from: -.pi / 2, to: -.pi / 2 + 2 * .pi * p),
                with: .color(.white), style: StrokeStyle(lineWidth: 3, lineCap: .round)
            )

        case .scythe:
            // A blade circles the bubble, faster and with a longer trail as the hold builds.
            let head = -CGFloat.pi / 2 + 1.75 * pow(p, 1.6) * 2 * .pi
            let trail = min(2 * CGFloat.pi * 0.95, 0.5 + p * 5.5)
            let orbit = r + 6
            context.stroke(Path(ellipseIn: square(center, orbit)), with: .color(.white.opacity(0.1 * min(1, charge * 4))), lineWidth: 1)
            // Short flat-ended pieces that overlap a little, so the taper reads as one stroke.
            let segments = 48
            for index in 0..<segments {
                let f0 = CGFloat(index) / CGFloat(segments), f1 = CGFloat(index + 1) / CGFloat(segments)
                context.stroke(
                    arc(center, orbit, from: head - trail * (1 - f0) - 0.01, to: head - trail * (1 - f1)),
                    with: .color(.white.opacity(Double(f1 * f1))),
                    style: StrokeStyle(lineWidth: 1 + 3.5 * f1, lineCap: .butt)
                )
            }
            let tip = CGPoint(x: center.x + cos(head) * orbit, y: center.y + sin(head) * orbit)
            context.fill(Path(ellipseIn: square(tip, 7)), with: .color(.white.opacity(0.25)))
            context.fill(Path(ellipseIn: square(tip, 3.2)), with: .color(.white))

        case .charge:
            // A white-hot core swells from the middle until it reaches the rim.
            let disc = Path(ellipseIn: square(center, r))
            context.fill(disc, with: .radialGradient(
                Gradient(colors: [.white.opacity(0.95 * charge), .white.opacity(0.5 * charge * charge), .white.opacity(0)]),
                center: center, startRadius: 0, endRadius: r * (0.2 + 0.9 * p)
            ))
            context.stroke(disc, with: .color(.white.opacity(charge)), lineWidth: 1 + 2 * p)
            for ring in 1...3 {
                context.stroke(
                    Path(ellipseIn: square(center, r + CGFloat(ring) * 4 * (0.5 + p))),
                    with: .color(colors[0].opacity(0.3 * charge / Double(ring))), lineWidth: 3
                )
            }

        case .drain:
            // The color drains out from the top, behind a rippling surface.
            let surface = { (x: CGFloat) -> CGFloat in
                center.y - r + 2 * r * p + CGFloat(sin(Double(x) * 0.22 + time * 7)) * 2 * (1 - p)
            }
            var emptied = Path()
            emptied.move(to: CGPoint(x: center.x - r, y: center.y - r - 2))
            emptied.addLine(to: CGPoint(x: center.x + r, y: center.y - r - 2))
            var wave = Path()
            for step in stride(from: r, through: -r, by: -3) {
                let point = CGPoint(x: center.x + step, y: surface(step))
                emptied.addLine(to: point)
                if step == r { wave.move(to: point) } else { wave.addLine(to: point) }
            }
            emptied.closeSubpath()
            var clipped = context
            clipped.clip(to: Path(ellipseIn: square(center, r)))
            clipped.fill(emptied, with: .color(.black.opacity(0.62)))
            clipped.stroke(wave, with: .color(.white.opacity(0.55)), lineWidth: 1)
            for drop in 0..<3 {
                let fall = (time * 1.3 + Double(drop) / 3).truncatingRemainder(dividingBy: 1)
                let point = CGPoint(x: center.x + CGFloat(drop - 1) * r * 0.35, y: center.y + r + 4 + CGFloat(fall) * 18)
                context.fill(
                    Path(ellipseIn: square(point, 2.2 * (1 - CGFloat(fall) * 0.5))),
                    with: .color(colors[0].opacity((1 - fall) * min(1, charge * 3)))
                )
            }

        case .lockOn:
            drawLockOn(in: &context, center: center, radius: r, charge: charge, rest: rest, lift: lift)
        }
    }

    /// Lock On: four brackets swing in onto the bubble, slowing as they arrive, and turn red
    /// as they lock.
    ///
    /// `rest`, 0 to 1, is for a bubble the field points out before anyone holds it: the
    /// brackets wait part of the way in as four short corners, tighten a little by `lift`
    /// when it is pointed at, and make a quarter turn as they close.
    static func drawLockOn(
        in context: inout GraphicsContext, center: CGPoint, radius r: CGFloat, charge: Double, rest: CGFloat = 0, lift: CGFloat = 0
    ) {
        let close = CGFloat(OrbitHoldEffect.closing(charge))
        let lock = OrbitHoldEffect.locking(charge)
        // Resting brackets wait close to the edge, inside the space the engine keeps clear
        // around a marked bubble, and nearer still around a small one.
        let near = 1 - rest * (1 - min(1, 0.4 + r / 40))
        let far = (26 - 22 * rest) * (1 - 0.6 * lift * rest) * near
        let distance = r + 5 + far * (1 - close)
        let appear = min(1, charge * 6)
        context.stroke(Path(ellipseIn: square(center, distance)), with: .color(.white.opacity(0.1 * appear * (1 - lock))), lineWidth: 1)
        if lock > 0 {
            context.fill(Path(ellipseIn: square(center, r)), with: .color(Color.reaperRed.opacity(0.2 * lock)))
        }
        let turn: CGFloat = CGFloat.pi / 4 - 1.9 * (1 - close) * (1 - rest) + CGFloat.pi / 2 * close * rest
        drawBrackets(
            in: &context, center: center, distance: distance, turn: turn, lock: lock,
            opacity: max(Double(rest * (0.62 + 0.38 * lift)), appear * (0.45 + 0.55 * charge)), weight: 2 + close,
            span: 0.42 - 0.24 * rest * (1 - close)
        )
    }

    /// The Lock On reticle: four brackets, white at `lock` 0 and red at 1, and a red ring
    /// that closes between them as they lock. `span` is half the angle each bracket covers.
    private static func drawBrackets(
        in context: inout GraphicsContext, center: CGPoint, distance: CGFloat,
        turn: CGFloat, lock: Double, opacity: Double, weight: CGFloat, span: CGFloat = 0.42
    ) {
        guard opacity > 0, distance > 1 else { return }
        if lock > 0 {
            let ring = Path(ellipseIn: square(center, distance))
            context.stroke(ring, with: .color(Color.reaperRed.opacity(0.22 * lock * opacity)), lineWidth: 6)
            context.stroke(ring, with: .color(Color.reaperRed.opacity(0.6 * lock * opacity)), lineWidth: 1)
        }
        for (color, share) in [(Color.white, 1 - lock), (Color.reaperRed, lock)] where share > 0 {
            let shading = GraphicsContext.Shading.color(color.opacity(share * opacity))
            for corner in 0..<4 {
                let angle = turn + CGFloat(corner) * .pi / 2
                // A dark casing keeps a white corner readable where it rests over flames.
                if color == Color.white {
                    context.stroke(
                        arc(center, distance, from: angle - span, to: angle + span),
                        with: .color(Color(red: 0.078, green: 0.086, blue: 0.114).opacity(0.45 * share * opacity)),
                        style: StrokeStyle(lineWidth: weight + 2, lineCap: .round)
                    )
                }
                context.stroke(
                    arc(center, distance, from: angle - span, to: angle + span),
                    with: shading, style: StrokeStyle(lineWidth: weight, lineCap: .round)
                )
                var tick = Path()
                tick.move(to: CGPoint(x: center.x + cos(angle) * distance, y: center.y + sin(angle) * distance))
                tick.addLine(to: CGPoint(x: center.x + cos(angle) * max(0, distance - 6), y: center.y + sin(angle) * max(0, distance - 6)))
                context.stroke(tick, with: shading, style: StrokeStyle(lineWidth: weight - 0.5, lineCap: .round))
            }
        }
    }

    // MARK: - Reap

    static func drawBurst(_ burst: OrbitBurst, in context: inout GraphicsContext, now: Date) {
        let t = burst.progress(at: now)
        guard t >= 0, t < 1 else { return }
        let c = burst.center, r = burst.radius
        let out = easeOut(t)
        let light = burst.colors[0]

        switch burst.effect {
        case .pop:
            if t < 0.25 {
                let flash = t / 0.25
                context.fill(Path(ellipseIn: square(c, r * (1 + 0.15 * flash))), with: .color(.white.opacity(0.8 * (1 - flash))))
            }
            context.stroke(Path(ellipseIn: square(c, r * (1 + 0.7 * out))), with: .color(light.opacity(1 - t)), lineWidth: 3 * (1 - t))
            for spark in 0..<12 {
                let angle = Double(spark) / 12 * 2 * .pi + random(burst.seed, spark) * 0.3
                let distance = r + (22 + 26 * random(burst.seed, spark + 40)) * out
                let point = CGPoint(x: c.x + cos(angle) * distance, y: c.y + sin(angle) * distance)
                context.fill(Path(ellipseIn: square(point, 2.6 * (1 - t))), with: .color(light.opacity(1 - t)))
            }

        case .slice:
            // A slash crosses the bubble, then the two halves slide apart along the cut.
            let cut = -0.6 + (random(burst.seed, 0) - 0.5) * 0.5
            let along = CGPoint(x: cos(cut), y: sin(cut)), across = CGPoint(x: -sin(cut), y: cos(cut))
            let apart = t < 0.1 ? 0 : easeOut((t - 0.1) / 0.9)
            for side in [-1.0, 1.0] {
                var half = context
                half.opacity = min(1, (1 - t) * 1.6)
                half.translateBy(
                    x: c.x + (across.x * 0.28 + along.x * 0.45) * side * r * apart,
                    y: c.y + (across.y * 0.28 + along.y * 0.45) * side * r * apart + r * 0.25 * apart * apart
                )
                let tilt = cut + side * 0.12 * apart
                half.rotate(by: .radians(tilt))
                half.clip(to: Path(CGRect(x: -2 * r, y: side > 0 ? 0 : -2 * r, width: 4 * r, height: 2 * r)))
                fillDisc(&half, CGPoint.zero, r, burst.colors)
                var edge = Path()
                edge.move(to: CGPoint(x: -r, y: 0))
                edge.addLine(to: CGPoint(x: r, y: 0))
                half.stroke(edge, with: .color(.white.opacity(1 - apart)), lineWidth: 2)
                half.rotate(by: .radians(-tilt))
                drawIcon(burst, in: &half, at: .zero, scale: 1, opacity: 1)
            }
            if t < 0.3 {
                let sweep = t / 0.3
                let reach = -1.5 * r + 3 * r * easeOut(min(1, sweep * 2))
                var slash = Path()
                slash.move(to: CGPoint(x: c.x - along.x * 1.5 * r, y: c.y - along.y * 1.5 * r))
                slash.addLine(to: CGPoint(x: c.x + along.x * reach, y: c.y + along.y * reach))
                context.stroke(slash, with: .color(.white.opacity(0.3 * (1 - sweep))), style: StrokeStyle(lineWidth: 9, lineCap: .round))
                context.stroke(slash, with: .color(.white.opacity(1 - sweep)), style: StrokeStyle(lineWidth: 1 + 3 * (1 - sweep), lineCap: .round))
            }

        case .shatter:
            // The bubble breaks into wedges that fly out, tumble, and fall.
            let shards = 10
            let weights = (0..<shards).map { 0.6 + random(burst.seed, $0) }
            let total = weights.reduce(0, +)
            var angle = random(burst.seed, 99) * 2 * .pi
            for shard in 0..<shards {
                let sweep = weights[shard] / total * 2 * .pi
                let middle = angle + sweep / 2
                let distance = r * (0.45 + random(burst.seed, shard + 20)) * out
                var piece = context
                piece.opacity = 1 - t * t
                piece.translateBy(x: c.x + cos(middle) * distance, y: c.y + sin(middle) * distance + r * 0.7 * t * t)
                piece.rotate(by: .radians((random(burst.seed, shard + 60) - 0.5) * 2.2 * out))
                piece.scaleBy(x: 1 - 0.35 * t, y: 1 - 0.35 * t)
                var wedge = Path()
                wedge.move(to: .zero)
                wedge.addArc(center: .zero, radius: r, startAngle: .radians(angle), endAngle: .radians(angle + sweep), clockwise: false)
                wedge.closeSubpath()
                piece.fill(wedge, with: .color(burst.colors[shard % burst.colors.count]))
                piece.stroke(wedge, with: .color(.white.opacity(0.5 * (1 - t))), lineWidth: 1)
                angle += sweep
            }
            if t < 0.15 {
                context.fill(Path(ellipseIn: square(c, r)), with: .color(.white.opacity(0.7 * (1 - t / 0.15))))
            }
            if t < 0.25 {
                drawIcon(burst, in: &context, at: c, scale: 1 + 0.4 * t / 0.25, opacity: 1 - t / 0.25)
            }

        case .ascend:
            // The bubble turns to dust from the top down while its icon rises out of it.
            var body = context
            body.opacity = 0.9 * (1 - out)
            fillDisc(&body, c, r * (1 - 0.25 * out), burst.colors)
            context.stroke(Path(ellipseIn: square(c, r)), with: .color(.white.opacity(0.3 * (1 - t))), lineWidth: 1)
            for mote in 0..<34 {
                let angle = random(burst.seed, mote) * 2 * .pi
                let reach = random(burst.seed, mote + 50).squareRoot()
                let startX = cos(angle) * reach, startY = sin(angle) * reach
                let delay = 0.3 * (startY + 1) / 2
                let life = (t - delay) / (1 - delay)
                guard life > 0 else { continue }
                let rise = (Double(r) * 0.6 + 50 * random(burst.seed, mote + 100)) * easeOut(life)
                let sway = sin(life * 6 + random(burst.seed, mote + 150) * 6) * 7
                let point = CGPoint(x: c.x + r * startX + sway, y: c.y + r * startY - rise)
                let size = (1.4 + 2.2 * random(burst.seed, mote + 200)) * (1 - 0.5 * life)
                let color = mote % 3 == 0 ? Color.white : light
                context.fill(Path(ellipseIn: square(point, size)), with: .color(color.opacity(1 - life)))
            }
            drawIcon(burst, in: &context, at: CGPoint(x: c.x, y: c.y - r * 1.3 * out), scale: 1 + 0.15 * out, opacity: 0.85 * (1 - t))

        case .implode:
            // The bubble swells, spins down to a point with the dust around it, and a
            // shockwave rolls out from where it was.
            let split = OrbitReapEffect.collapse / burst.effect.duration
            if t < split {
                let u = t / split
                let size = CGFloat(OrbitEngine.collapseSize(u))
                let spin = u * u * 5
                for mote in 0..<14 {
                    let delay = 0.45 * random(burst.seed, mote)
                    let life = (u - delay) / (1 - delay)
                    guard life > 0 else { continue }
                    let fall = life * life
                    let angle = random(burst.seed, mote + 30) * 2 * .pi + fall * 1.6
                    let distance = r * size + (r * 0.5 + 26 * random(burst.seed, mote + 60)) * (1 - fall)
                    let point = CGPoint(x: c.x + cos(angle) * distance, y: c.y + sin(angle) * distance)
                    context.fill(
                        Path(ellipseIn: square(point, 1.2 + 1.4 * random(burst.seed, mote + 90))),
                        with: .color((mote % 3 == 0 ? Color.white : light).opacity(0.85 * sin(life * .pi)))
                    )
                }
                // It starts out looking exactly like the bubble it replaces: the rim, the red
                // of the lock, the icon and the name fade as it goes.
                let disc = Path(ellipseIn: square(c, r * size))
                if let styled = burst.styled {
                    var body = context
                    body.translateBy(x: c.x, y: c.y)
                    body.rotate(by: .radians(spin))
                    body.scaleBy(x: size, y: size)
                    OrbitBubblePainter.draw(styled.style, styled.look.collapsing(u), in: &body)
                } else {
                    fillDisc(&context, c, r * size, burst.fill)
                }
                if burst.locked {
                    context.fill(disc, with: .color(Color.reaperRed.opacity(0.2 * (1 - u))))
                }
                if burst.styled == nil {
                    let rim = (1 + burst.lift) * burst.content
                    context.stroke(
                        Path(ellipseIn: square(c, max(0, r * size - rim / 2))),
                        with: .color(.white.opacity((0.16 + 0.69 * burst.lift) * (1 - u))), lineWidth: rim
                    )
                }
                context.fill(disc, with: .color(.white.opacity(0.8 * u * u * u)))
                for streak in 0..<3 {
                    let start = spin * 1.6 + Double(streak) * 2 * .pi / 3
                    context.stroke(
                        arc(c, r * size + 4, from: start, to: start + 0.5 + 1.6 * u),
                        with: .color(.white.opacity(0.65 * min(1, u * 6) * (1 - u * u * u))), style: StrokeStyle(lineWidth: 2, lineCap: .round)
                    )
                }
                if burst.styled == nil, !burst.isBare {
                    var icon = context
                    icon.translateBy(x: c.x, y: c.y)
                    icon.rotate(by: .radians(spin))
                    drawIcon(burst, in: &icon, at: .zero, scale: size, opacity: 1 - u * u * u)
                    drawName(burst, in: &icon, scale: size, opacity: 1 - u * 4)
                }
                if burst.locked {
                    // The brackets ride the bubble down.
                    drawBrackets(
                        in: &context, center: c, distance: r * size + 5,
                        turn: .pi / 4 + spin, lock: 1, opacity: 1 - u * u, weight: 3
                    )
                }
            } else {
                let v = (t - split) / (1 - split)
                let front = OrbitReapEffect.waveSpeed * CGFloat((t - split) * burst.effect.duration) * burst.reach
                let fade = (1 - v) * (1 - v)
                let glow = r * 1.3 + 12
                context.fill(Path(ellipseIn: square(c, glow)), with: .radialGradient(
                    Gradient(colors: [light.opacity(0.4 * fade), light.opacity(0)]),
                    center: c, startRadius: 0, endRadius: glow
                ))
                let flash = max(0, 1 - v * 3)
                if flash > 0 {
                    let core = (8 + r * 0.7) * (0.5 + 0.5 * easeOut(v * 3))
                    context.fill(Path(ellipseIn: square(c, core)), with: .radialGradient(
                        Gradient(colors: [.white.opacity(flash), .white.opacity(0.5 * flash), .white.opacity(0)]),
                        center: c, startRadius: 0, endRadius: core
                    ))
                }
                let ring = Path(ellipseIn: square(c, front))
                context.stroke(ring, with: .color(light.opacity(0.3 * fade)), lineWidth: 3 + 11 * (1 - v))
                context.stroke(ring, with: .color(.white.opacity(0.9 * fade)), lineWidth: 0.5 + 2.5 * (1 - v))
                let late = max(0, v - 0.2) / 0.8
                context.stroke(
                    Path(ellipseIn: square(c, front * 0.55)),
                    with: .color(.white.opacity(0.35 * (1 - late) * (1 - late))), lineWidth: 1.5
                )
                for ember in 0..<10 {
                    let angle = Double(ember) / 10 * 2 * .pi + random(burst.seed, ember) * 0.6
                    let distance = Double(front) * (0.5 + 0.4 * random(burst.seed, ember + 40)) + 4
                    let point = CGPoint(x: c.x + cos(angle) * distance, y: c.y + sin(angle) * distance)
                    context.fill(Path(ellipseIn: square(point, 2.2 * (1 - v))), with: .color(light.opacity(fade)))
                }
            }
        }

        // With any other reap, the Lock On brackets spring back out and fade.
        if burst.locked, burst.effect != .implode, t < 0.3 {
            let u = t / 0.3
            drawBrackets(
                in: &context, center: c, distance: r + 5 + 18 * CGFloat(easeOut(u)),
                turn: .pi / 4 + CGFloat(u) * 0.5, lock: 1, opacity: 1 - u, weight: 3
            )
        }
    }

    // MARK: - Pieces

    /// The bubble's fill and the light on its upper half, matching `OrbitBubble`.
    private static func fillDisc(_ context: inout GraphicsContext, _ center: CGPoint, _ r: CGFloat, _ colors: [Color]) {
        guard r > 0.5 else { return }
        let disc = Path(ellipseIn: square(center, r))
        context.fill(disc, with: .radialGradient(
            Gradient(colors: colors),
            center: CGPoint(x: center.x - 0.36 * r, y: center.y - 0.44 * r),
            startRadius: 0, endRadius: 1.6 * r
        ))
        context.fill(disc, with: .linearGradient(
            Gradient(colors: [.white.opacity(0.2), .clear]),
            startPoint: CGPoint(x: center.x, y: center.y - r), endPoint: center
        ))
    }

    /// How far above the bubble's center the icon sits when the name is under it.
    private static let nameShift: CGFloat = 7

    /// The icon as `GroupIcon` shows it in the bubble, at `point` when the bubble has no name.
    private static func drawIcon(_ burst: OrbitBurst, in context: inout GraphicsContext, at point: CGPoint, scale: Double, opacity: Double) {
        guard opacity > 0, scale > 0.05 else { return }
        let side = min(30, burst.radius / burst.content * 0.92) * burst.content * scale
        let y = point.y - (burst.name == nil ? 0 : nameShift * burst.content * scale)
        var layer = context
        layer.opacity *= opacity
        if let icon = burst.icon {
            layer.addFilter(.shadow(color: .black.opacity(0.35), radius: 2, y: 1))
            layer.draw(Image(nsImage: icon), in: CGRect(x: point.x - side / 2, y: y - side / 2, width: side, height: side))
        } else {
            let gear = Text(Image(systemName: "gearshape.fill"))
                .font(.system(size: side * 0.6))
                .foregroundColor(.secondary)
            layer.addFilter(.shadow(color: .black.opacity(0.35), radius: 2, y: 1))
            layer.draw(gear, at: CGPoint(x: point.x, y: y))
        }
    }

    /// The name under the icon, around the context's origin.
    private static func drawName(_ burst: OrbitBurst, in context: inout GraphicsContext, scale: Double, opacity: Double) {
        guard let name = burst.name, opacity > 0, scale > 0.05 else { return }
        let k = burst.content * scale
        let icon = min(30, burst.radius / burst.content * 0.92) * k
        let width = burst.radius * 2 * 0.84 * scale
        let font = Font.system(size: 10 * k, weight: .semibold)
        // Cut to the width the bubble allows, as the label in the bubble is.
        var label = context.resolve(Text(name).font(font).foregroundColor(.white))
        var kept = name
        while kept.count > 1, label.measure(in: CGSize(width: 1000, height: 100)).width > width {
            kept.removeLast()
            label = context.resolve(Text(kept + "…").font(font).foregroundColor(.white))
        }
        var layer = context
        layer.opacity *= opacity
        layer.addFilter(.shadow(color: .black.opacity(0.5), radius: 1, y: 1))
        let underIcon: CGFloat = icon / 2 - nameShift * k
        layer.draw(label, at: CGPoint(x: 0, y: underIcon + 8 * k))
    }

    private static func square(_ center: CGPoint, _ r: CGFloat) -> CGRect {
        CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
    }

    private static func arc(_ center: CGPoint, _ r: CGFloat, from: CGFloat, to: CGFloat) -> Path {
        var path = Path()
        path.addArc(center: center, radius: r, startAngle: .radians(from), endAngle: .radians(to), clockwise: false)
        return path
    }

    private static func easeOut(_ t: Double) -> Double {
        1 - pow(1 - min(1, max(0, t)), 3)
    }

    /// A repeatable value in 0..<1, so a burst looks the same on every frame.
    private static func random(_ seed: UInt64, _ index: Int) -> Double {
        var z = seed &+ UInt64(index + 1) &* 0x9E37_79B9_7F4A_7C15
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return Double((z ^ (z >> 31)) % 10_000) / 10_000
    }
}
