import CoreGraphics
import Foundation

/// Soft-body layout for the Orbit field, plus the per-frame easing of how each bubble
/// answers the pointer. A reference type, so the view can step it from a TimelineView
/// without publishing a state change every frame.
final class OrbitEngine {
    struct Ball {
        var x: CGFloat
        var y: CGFloat
        var vx: CGFloat = 0
        var vy: CGFloat = 0
        /// Radius at full size; `scale` shrinks it while the ball arrives or leaves.
        var radius: CGFloat
        var target: CGFloat
        var scale: CGFloat
        var pull: CGFloat = 1
        /// CPU as the layout sees it: the reading eased over a few seconds, so a process
        /// that works in bursts does not pump its bubble up and down.
        var load: Double = 0
        /// Whether the bubble is big enough to carry its name, and how visible the name is.
        var isNamed = false
        var nameOpacity: CGFloat = 0
        /// 0 to 1: raised under the pointer. It changes how the ball is drawn, never the
        /// room it takes, so pointing at a bubble does not move the ones around it.
        var lift: CGFloat = 0
        /// 0 to 1: faded because it does not match the search.
        var dim: CGFloat = 0
        /// Reaches 1 once the ball has popped in as the panel opens; negative while it
        /// waits its turn.
        var bloom: CGFloat = 1
        /// The heat it is drawn in, the one it is fading from, and how far the fade is.
        var heat: HeatLevel = .cold
        var fadingHeat: HeatLevel = .cold
        var heatMix: CGFloat = 1
        /// 0 to 1 at a steady rate while it has the focus. Bubble styles use it for what
        /// opens or turns over under the pointer.
        var near: CGFloat = 0
        /// CPU as the bubble shows it: the reading, eased so a gauge moves to a new value.
        var shownCPU: Double = 0
        /// The reading `shownCPU` is on its way to, the value it set out from, and how far
        /// it has come, 0 to 1.
        var readCPU: Double = 0
        var readFrom: Double = 0
        var readProgress: Double = 1
        /// Where the pointer is from the ball, at most one unit long: the way light falls
        /// on it. With no pointer in the field there is no light.
        var light = CGVector.zero
        /// Whether its process is working. It wakes above `awakeAbove` and only goes back to
        /// sleep below `asleepBelow`, so one near the limit does not keep nodding off.
        var isAwake = false
        /// 0 asleep to 1 awake, eased toward `isAwake`.
        var awake: CGFloat = 0
        /// 1 when a bubble next to it has just been reaped, easing back to 0.
        var startle: CGFloat = 0
        /// 0 to 1 at a steady rate while it is the one the field points out.
        var mark: CGFloat = 0
        /// How long the pointer has rested on it, and 0 to 1 once that is long enough for
        /// its name tag: sweeping the pointer across the field does not flash tags.
        var dwell: TimeInterval = 0
        var know: CGFloat = 0

        /// The room it takes in the pack.
        var size: CGFloat { radius * scale }
        /// The radius it is drawn at.
        var drawn: CGFloat { size * (1 + 0.05 * lift) }
    }

    struct Item: Identifiable {
        let group: ProcessGroup
        let ball: Ball
        /// The group left the list on its own; its bubble is shrinking away and takes no input.
        let isLeaving: Bool

        var id: pid_t { group.id }
    }

    /// What the field was doing at the last step, from the least that has to be drawn to the most.
    enum Activity: Comparable {
        /// Nothing is changing. The next frame would be the same as this one, so the field
        /// does not need to be drawn again until something happens to it.
        case resting
        /// Only what shows a reading is still easing, such as a CPU figure, a heat color or
        /// a name, or the bubbles are drifting the last of the way into place. Either can
        /// be drawn at half the rate.
        case easing
        /// Bubbles are moving, growing, or answering the pointer.
        case moving
    }

    /// What the field does to point out a culprit and explain itself, for a bubble style
    /// that wants it.
    struct Guide {
        /// The bubble the field points out.
        var marked: pid_t?
        /// Whether a bubble is being held. A held bubble gets no name tag.
        var isHolding = false
        /// Whether the first-run labels are wanted.
        var isCoaching = false
    }

    /// What a reaped ball does to the ones around it.
    enum Disturbance {
        /// One push away from where it was, or a pull toward it when `strength` is negative.
        case impulse(strength: CGFloat, delay: TimeInterval)
        /// It shrinks to nothing over `duration` and draws its neighbours in after it.
        case collapse(pull: CGFloat, duration: TimeInterval)
        /// A ring spreads from where it was at `speed` points a second and pushes each
        /// ball as it passes.
        case wave(strength: CGFloat, speed: CGFloat, delay: TimeInterval)
    }

    /// How many bubbles the field shows. A bubble already on screen stays until it falls
    /// `slack` places below that, so groups near the cut-off do not blink in and out.
    static let capacity = 26
    static let slack = 6

    /// The size of a collapsing ball, from 1 to 0 as `progress` goes from 0 to 1. It
    /// swells a little before it falls in.
    static func collapseSize(_ progress: Double) -> Double {
        let u = min(1, max(0, progress))
        return max(0, 1 - (2.4 * u * u * u - 1.4 * u * u))
    }

    private struct Impulse {
        let at: Date
        let point: CGPoint
        let strength: CGFloat
    }

    private struct Collapse {
        let start: Date
        let duration: TimeInterval
        let point: CGPoint
        let radius: CGFloat
        let pull: CGFloat
    }

    private struct Wave {
        let start: Date
        let point: CGPoint
        let speed: CGFloat
        let strength: CGFloat
        var passed: Set<pid_t> = []
    }

    private struct Obstacle {
        let point: CGPoint
        let radius: CGFloat
    }

    private var balls: [pid_t: Ball] = [:]
    private var snapshots: [pid_t: ProcessGroup] = [:]
    private var leaving: Set<pid_t> = []
    private var impulses: [Impulse] = []
    private var collapses: [Collapse] = []
    private var waves: [Wave] = []
    private var last: Date?
    /// Whether the pack has come to rest. It then stays exactly where it is until something
    /// changes it: a bubble that grows, shrinks, arrives, leaves or is reaped, or a field
    /// of another size. Where the pack settles depends a little on how long a frame is, so
    /// a pack that kept being stepped would twitch on every frame of a different length.
    private var isPacked = false
    private var field = CGSize.zero
    /// Whether the pack, at its last step, was only drifting: no ball was changing size
    /// and none moved faster than `drift`.
    private var isDrifting = false
    /// How hard the center still pulls, from 1 just after something changed the pack down
    /// to 0. While the pull lasts, the bubbles close up around a gap. As it fades, they
    /// stop pressing on each other, and the pack comes to rest instead of shuffling for ever.
    private var heat: CGFloat = 1
    /// Whether the mark is on its way onto a bubble or off one: its neighbours make room.
    private var isMarking = false
    private(set) var activity = Activity.moving
    /// A field that is not the whole rectangle: the bodies keep inside this dome, and
    /// gather at the middle of the room it leaves them.
    var dome: DomeGeometry? {
        didSet { if dome != oldValue { stir() } }
    }
    /// 0 to 1: how much the first-run labels show.
    private(set) var coach: CGFloat = 0

    private static let frame: TimeInterval = 1.0 / 60
    private static let arrival: TimeInterval = 0.3
    private static let gap: CGFloat = 5
    /// How much further off a marked bubble keeps its neighbours.
    private static let moat: CGFloat = 10
    /// How hard the center pulls, and how much speed a ball keeps from one frame to the next.
    private static let gravity: CGFloat = 0.0026
    private static let glide: CGFloat = 0.88
    /// How fast the pull of the center fades once nothing is changing the pack, the pull
    /// below which a slow pack counts as at rest, and the pull a small change of size brings back.
    private static let cooling: TimeInterval = 0.5
    private static let cooled: CGFloat = 0.04
    private static let nudge: CGFloat = 0.4
    /// A bubble keeps its size and its weight in the pack until the numbers behind them
    /// have changed by this much, so readings that only waver from one refresh to the
    /// next do not shuffle the pack.
    private static let sizeTolerance: CGFloat = 0.1
    private static let pullTolerance: CGFloat = 0.4
    private static let loadEasing: TimeInterval = 6
    /// A name appears at one diameter and goes at a smaller one, so a bubble whose size
    /// hovers around the limit does not flash its name on and off.
    private static let nameAppears: CGFloat = 62
    private static let nameGoes: CGFloat = 56
    /// As the panel opens, each ball pops in this long after the one before it, and the
    /// last of them no later than `bloomSpread`: a full field opens as quickly as a sparse one.
    private static let bloomTime: TimeInterval = 0.3
    private static let bloomStagger: CGFloat = 0.035
    private static let bloomSpread: CGFloat = 0.14
    /// How quickly a ball answers the pointer and the search.
    private static let response: TimeInterval = 0.07
    private static let heatFade: TimeInterval = 0.4
    /// How long a bubble takes to open under the pointer, and to show a new CPU reading.
    private static let nearTime: TimeInterval = 0.26
    private static let readingTime: TimeInterval = 0.35
    /// How quickly the light follows the pointer.
    private static let follow: TimeInterval = 0.12
    /// A ball slower than this, in points a frame of 1/60 s, and an eased value this close
    /// to where it is going, count as arrived. The speed is about half a point a second.
    private static let creep: CGFloat = 0.01
    /// A pack in which no ball is faster than this, in points a frame of 1/60 s, is only
    /// drifting into place: about 5 points a second.
    private static let drift: CGFloat = 0.08
    private static let arrived: CGFloat = 0.004
    private static let turned: CGFloat = 0.01
    /// The longest gap between two steps that the eased load catches up on.
    private static let longestGap: TimeInterval = 10
    /// A reading that moves by no more than this many points of CPU is shown at once: on
    /// a ring where a turn is a core, that is a step of 7 degrees. A bigger change is
    /// eased, so it can be watched.
    private static let smallReading = 2.0
    /// A process above this CPU is awake.
    private static let awakeAbove = 3.0
    private static let asleepBelow = 2.0
    /// How close a bubble must be to a reaped one to flinch, and how long the flinch lasts.
    private static let startleReach: CGFloat = 60
    private static let startleTime: TimeInterval = 0.9
    /// How long the mark takes to come to rest on a bubble, how long the pointer rests on
    /// one before its name tag shows, and how quickly the first-run labels come and go.
    private static let markTime: TimeInterval = 0.5
    private static let dwellTime: TimeInterval = 0.3
    private static let coachTime: TimeInterval = 0.25

    /// Takes a ball out at once, without the shrinking exit, and starts what its going
    /// does to the others. Returns the ball as it was.
    @discardableResult
    func reap(_ id: pid_t, disturbances: [Disturbance] = [], now: Date = Date()) -> Ball? {
        guard let ball = balls[id] else { return nil }
        remove(id)
        stir()
        let point = CGPoint(x: ball.x, y: ball.y)
        for other in balls.keys {
            guard let near = balls[other] else { continue }
            if hypot(near.x - ball.x, near.y - ball.y) - near.drawn - ball.drawn < Self.startleReach {
                balls[other]?.startle = 1
            }
        }
        for disturbance in disturbances {
            switch disturbance {
            case let .impulse(strength, delay):
                impulses.append(Impulse(at: now.addingTimeInterval(delay), point: point, strength: strength))
            case let .collapse(pull, duration):
                collapses.append(Collapse(start: now, duration: duration, point: point, radius: ball.drawn, pull: pull))
            case let .wave(strength, speed, delay):
                waves.append(Wave(start: now.addingTimeInterval(delay), point: point, speed: speed, strength: strength))
            }
        }
        return ball
    }

    /// The panel is out of sight: nothing is stepped and no bubble is shown. The first step
    /// after this lays the bubbles out afresh and lets them pop in, as the very first one did.
    func hide() -> [Item] {
        last = nil
        activity = .resting
        return []
    }

    func step(
        groups: [ProcessGroup], size: CGSize, now: Date,
        focus: pid_t? = nil,
        pointer: CGPoint? = nil,
        guide: Guide? = nil,
        wanted: Set<pid_t> = [],
        isDimmed: (ProcessGroup) -> Bool = { _ in false }
    ) -> [Item] {
        guard size.width > 1, size.height > 1 else { return [] }
        // The first frame, or the first after `hide`: settle before drawing, so the panel
        // never opens on bubbles still finding their place. A long gap between two frames
        // is not that. The panel was open all along and the app was held up, or the field
        // was resting, and the bubbles stay where they are.
        let cold = last == nil
        let elapsed = last.map { max(0, now.timeIntervalSince($0)) } ?? 0
        last = now

        let members = admit(groups, wanted: wanted)
        let present = Set(members.map(\.id))
        for id in balls.keys where !present.contains(id) {
            leaving.insert(id)
        }
        if cold || size != field {
            stir()
        }
        field = size
        if cold {
            for id in leaving { remove(id) }
            impulses = []
            collapses = []
            waves = []
            coach = 0
        }

        // Shrink every radius by the same factor when the bubbles would not fit the field.
        // The load eases by the time that has really passed, so it follows the readings at
        // the same pace whether every frame was drawn meanwhile or the field was resting.
        let eased = cold ? 1 : 1 - exp(-min(Self.longestGap, elapsed) / Self.loadEasing)
        let loads = members.map { group in
            balls[group.id].map { cold ? group.totalCPU : $0.load + (group.totalCPU - $0.load) * eased } ?? group.totalCPU
        }
        let wanted = zip(members, loads).map { Self.radius(memory: $0.totalMemory, cpu: $1) }
        let area = wanted.reduce(0) { $0 + .pi * $1 * $1 }
        let fit = min(1, sqrt((dome.map { 0.5 * $0.room } ?? 0.46 * size.width * size.height) / max(area, 1)))
        let middle = dome?.fieldCenter ?? CGPoint(x: size.width / 2, y: size.height / 2)
        let cx = middle.x, cy = middle.y
        var dimmed: Set<pid_t> = []
        let stagger = min(Self.bloomStagger, Self.bloomSpread / CGFloat(max(1, members.count - 1)))

        for (index, group) in members.enumerated() {
            let target = max(13, wanted[index] * fit)
            let heat = group.heatLevel
            let isNew = balls[group.id] == nil
            var ball = balls[group.id] ?? (cold
                ? Self.seeded(index: index, target: target, cx: cx, cy: cy)
                : Self.arriving(id: group.id, target: target, size: size))
            let threat = loads[index] * 2 + Double(group.totalMemory) / 1_073_741_824 * 10
            let pull = 0.6 + min(2, CGFloat(threat) / 60)
            ball.load = loads[index]
            if cold || isNew || abs(target - ball.target) > max(2, ball.target * Self.sizeTolerance) {
                ball.target = target
                // A newcomer has a gap to open, by its size. A bubble that only changes size a
                // little has none.
                stir(isNew ? Self.stirring(target) : Self.nudge)
            }
            if cold || isNew || abs(pull - ball.pull) > Self.pullTolerance {
                ball.pull = pull
                stir(isNew ? Self.stirring(target) : Self.nudge)
            }
            if isDimmed(group) { dimmed.insert(group.id) }
            if cold || isNew {
                ball.heat = heat
                ball.fadingHeat = heat
                ball.heatMix = 1
                ball.dim = dimmed.contains(group.id) ? 1 : 0
                ball.shownCPU = group.totalCPU
                ball.readCPU = group.totalCPU
                ball.readProgress = 1
                ball.isAwake = group.totalCPU > Self.awakeAbove
                ball.awake = ball.isAwake ? 1 : 0
            } else if heat != ball.heat {
                ball.fadingHeat = ball.heat
                ball.heat = heat
                ball.heatMix = 0
            }
            if cold {
                ball.radius = target
                ball.scale = 1
                ball.isNamed = target * 2 >= Self.nameAppears
                ball.nameOpacity = ball.isNamed ? 1 : 0
                ball.lift = 0
                ball.mark = 0
                ball.dwell = 0
                ball.know = 0
                // The heaviest pops in first and the rest follow it outward.
                ball.bloom = -CGFloat(index) * stagger
            }
            balls[group.id] = ball
            snapshots[group.id] = group
            leaving.remove(group.id)
        }

        if cold {
            // The last of the steps cool the pack down, so it opens already at rest. The
            // balls are taken out of the dictionary once for all the steps, not at every one:
            // this runs in the first frame the panel draws.
            let ids = balls.keys.sorted()
            var list = ids.compactMap { balls[$0] }
            for step in 0..<600 {
                heat = min(1, CGFloat(600 - step) / 180)
                relax(&list, dt: 1, size: size)
            }
            for (index, id) in ids.enumerated() {
                balls[id] = list[index]
            }
            heat = 0
            isPacked = true
            // The bubbles have yet to pop in.
            activity = .moving
        } else {
            let seconds = min(0.032, elapsed)
            let dt = CGFloat(seconds / Self.frame)
            applyImpulses(now: now)
            applyWaves(now: now)
            let obstacles = applyCollapses(now: now, dt: dt)
            let unfinished = animate(seconds: seconds, focus: focus, pointer: pointer, guide: guide, dimmed: dimmed)
            let isDisturbed = !impulses.isEmpty || !collapses.isEmpty || !waves.isEmpty || !leaving.isEmpty
            if !impulses.isEmpty || !collapses.isEmpty || !waves.isEmpty || isMarking {
                stir()
            } else if !leaving.isEmpty {
                // One that leaves has a gap to close behind it, by its size.
                stir(leaving.compactMap { balls[$0].map { Self.stirring($0.radius) } }.max() ?? Self.nudge)
            } else if !isPacked {
                // A pack that only drifts is nearly where it is going, and cools faster.
                heat *= CGFloat(exp(-seconds / (isDrifting ? Self.cooling / 3 : Self.cooling)))
            }
            if isDisturbed || !isPacked {
                let isStill = integrate(dt: dt, size: size, obstacles: obstacles)
                // A pack with no room to spare never quite stops pushing. Once it has cooled
                // it is where it is going to be, and it stays there.
                isPacked = (isStill || (heat < Self.cooled && isDrifting)) && !isDisturbed
            }
            if isPacked {
                activity = unfinished
            } else if isDisturbed || !isDrifting {
                activity = .moving
            } else {
                activity = max(unfinished, .easing)
            }
        }

        let order = leaving.sorted() + members.map(\.id)
        return order.compactMap { id in
            guard let ball = balls[id], let group = snapshots[id] else { return nil }
            return Item(group: group, ball: ball, isLeaving: leaving.contains(id))
        }
    }

    // MARK: - Membership

    /// How much a bubble of this size stirs the pack as it comes or goes. The small ones at
    /// the rim come and go all day, and the pack does not need long to take them in.
    private static func stirring(_ radius: CGFloat) -> CGFloat {
        min(1, max(nudge, radius / 40))
    }

    /// Something has changed the pack, and it has to find its rest again.
    private func stir(_ strength: CGFloat = 1) {
        isPacked = false
        heat = max(heat, strength)
    }

    private func remove(_ id: pid_t) {
        balls[id] = nil
        snapshots[id] = nil
        leaving.remove(id)
    }

    /// The groups the field shows. A group that is `wanted`, because it is being searched
    /// for, is shown however light it is.
    private func admit(_ groups: [ProcessGroup], wanted: Set<pid_t> = []) -> [ProcessGroup] {
        let ranked = groups.sorted { $0.threatScore > $1.threatScore }
        return ranked.enumerated().compactMap { rank, group in
            let shown = balls[group.id] != nil && !leaving.contains(group.id)
            return rank < Self.capacity || (shown && rank < Self.capacity + Self.slack) || wanted.contains(group.id) ? group : nil
        }
    }

    /// The first layout: a spiral with the heaviest at the center, already at full size.
    private static func seeded(index: Int, target: CGFloat, cx: CGFloat, cy: CGFloat) -> Ball {
        let angle = CGFloat(index) * 2.4, distance = 30 + CGFloat(index) * 9
        return Ball(
            x: cx + cos(angle) * distance, y: cy + sin(angle) * distance,
            radius: target, target: target, scale: 1
        )
    }

    /// A newcomer grows in from the edge of the field and drifts to its place.
    private static func arriving(id: pid_t, target: CGFloat, size: CGSize) -> Ball {
        let angle = CGFloat(id.magnitude % 360) * .pi / 180
        return Ball(
            x: size.width / 2 + cos(angle) * (size.width / 2 - target),
            y: size.height / 2 + sin(angle) * (size.height / 2 - target),
            radius: target, target: target, scale: 0.01
        )
    }

    /// Memory sets the size. CPU sets a floor, so a small process that runs away stays easy
    /// to see and to hold.
    private static func radius(memory: UInt64, cpu: Double) -> CGFloat {
        let gigabytes = Double(memory) / 1_073_741_824
        let byMemory = min(84, max(17, 15 + CGFloat(gigabytes.squareRoot()) * 24))
        let cpuFloor = min(40, 17 + CGFloat(cpu) * 0.12)
        return max(byMemory, cpuFloor)
    }

    // MARK: - Disturbances

    private func push(from point: CGPoint, strength: CGFloat, reach: CGFloat, only ids: [pid_t]? = nil) {
        for id in ids ?? Array(balls.keys) {
            guard var ball = balls[id] else { continue }
            let dx = ball.x - point.x, dy = ball.y - point.y
            let distance = max(1, hypot(dx, dy))
            // Nearby balls move the most.
            let force = strength * min(1, reach / distance)
            ball.vx += dx / distance * force
            ball.vy += dy / distance * force
            balls[id] = ball
        }
    }

    private func applyImpulses(now: Date) {
        for impulse in impulses where impulse.at <= now {
            push(from: impulse.point, strength: impulse.strength, reach: 90)
        }
        impulses.removeAll { $0.at <= now }
    }

    /// Pushes each ball once, as the front of a wave reaches it.
    private func applyWaves(now: Date) {
        for index in waves.indices {
            let front = waves[index].speed * CGFloat(now.timeIntervalSince(waves[index].start))
            guard front > 0 else { continue }
            let point = waves[index].point
            let reached = balls.filter { id, ball in
                !waves[index].passed.contains(id) && hypot(ball.x - point.x, ball.y - point.y) - ball.size <= front
            }.map(\.key)
            waves[index].passed.formUnion(reached)
            push(from: point, strength: waves[index].strength, reach: 110, only: reached)
        }
        waves.removeAll { $0.speed * CGFloat(now.timeIntervalSince($0.start)) > 700 }
    }

    /// Pulls the balls toward each collapsing one, and returns what is left of it for
    /// them to rest against.
    private func applyCollapses(now: Date, dt: CGFloat) -> [Obstacle] {
        collapses.removeAll { now.timeIntervalSince($0.start) >= $0.duration }
        return collapses.map { collapse in
            push(from: collapse.point, strength: -collapse.pull * dt, reach: 100)
            let progress = now.timeIntervalSince(collapse.start) / collapse.duration
            return Obstacle(point: collapse.point, radius: collapse.radius * CGFloat(Self.collapseSize(progress)))
        }
    }

    // MARK: - Motion

    /// Eases everything about a ball that is not its place in the pack, and returns what
    /// is still on its way after that.
    private func animate(seconds: TimeInterval, focus: pid_t?, pointer: CGPoint?, guide: Guide?, dimmed: Set<pid_t>) -> Activity {
        var activity = Activity.resting
        let grow = CGFloat(seconds / Self.arrival)
        let quick = CGFloat(1 - exp(-seconds / Self.response))
        let soft = CGFloat(1 - exp(-seconds / Self.follow))
        let marking = CGFloat(seconds / Self.markTime)
        var hasBloomed = true
        isMarking = false
        for id in balls.keys {
            guard var ball = balls[id] else { continue }
            if leaving.contains(id) {
                ball.scale -= grow
                if ball.scale <= 0 {
                    remove(id)
                    continue
                }
            } else {
                ball.scale = min(1, ball.scale + grow)
            }
            let diameter = ball.radius * 2
            if diameter >= Self.nameAppears {
                ball.isNamed = true
            } else if diameter < Self.nameGoes {
                ball.isNamed = false
            }
            ball.nameOpacity = min(1, max(0, ball.nameOpacity + (ball.isNamed ? grow : -grow) * 1.5))
            let lifted: CGFloat = id == focus ? 1 : 0, faded: CGFloat = dimmed.contains(id) ? 1 : 0
            ball.lift += (lifted - ball.lift) * quick
            ball.dim += (faded - ball.dim) * quick
            ball.bloom = min(1, ball.bloom + CGFloat(seconds / Self.bloomTime))
            ball.heatMix = min(1, ball.heatMix + CGFloat(seconds / Self.heatFade))

            let cpu = snapshots[id]?.totalCPU ?? 0
            let step = CGFloat(seconds / Self.nearTime)
            ball.near = min(1, max(0, ball.near + (id == focus ? step : -step)))
            if cpu > Self.awakeAbove {
                ball.isAwake = true
            } else if cpu < Self.asleepBelow {
                ball.isAwake = false
            }
            ball.awake = min(1, max(0, ball.awake + (ball.isAwake ? step : -step)))
            ball.startle = max(0, ball.startle - CGFloat(seconds / Self.startleTime))
            let marked: CGFloat = guide?.marked == id ? 1 : 0
            let markBefore = ball.mark
            ball.mark = min(1, max(0, ball.mark + (marked > 0 ? marking : -marking)))
            if ball.mark != markBefore { isMarking = true }
            ball.dwell = guide?.isHolding == false && id == focus ? ball.dwell + seconds : 0
            let known: CGFloat = ball.dwell > Self.dwellTime ? 1 : 0
            ball.know += (known - ball.know) * quick
            if abs(known - ball.know) <= Self.arrived { ball.know = known }
            if ball.bloom < 1 { hasBloomed = false }
            if cpu != ball.readCPU {
                ball.readCPU = cpu
                ball.readFrom = ball.shownCPU
                ball.readProgress = abs(cpu - ball.shownCPU) > Self.smallReading ? 0 : 1
            }
            ball.readProgress = min(1, ball.readProgress + seconds / Self.readingTime)
            // Quick at first, then slowing into the new reading.
            ball.shownCPU = ball.readFrom + (cpu - ball.readFrom) * (1 - pow(1 - ball.readProgress, 3))
            let light = pointer.map { Self.toward($0, from: CGPoint(x: ball.x, y: ball.y), full: 1.2 * ball.radius) } ?? .zero
            ball.light.dx += (light.dx - ball.light.dx) * soft
            ball.light.dy += (light.dy - ball.light.dy) * soft
            balls[id] = ball

            let isAnswering = abs(lifted - ball.lift) > Self.arrived || abs(faded - ball.dim) > Self.arrived
                || ball.near != lifted || ball.startle > 0
            // The pointer is resting on it and its name tag is still to come, or is coming.
            let isGuiding = ball.mark != marked || ball.know != known || (ball.dwell > 0 && ball.dwell <= Self.dwellTime)
            let isTurning = abs(light.dx - ball.light.dx) > Self.turned || abs(light.dy - ball.light.dy) > Self.turned
            if isAnswering || isGuiding || isTurning || ball.bloom < 1 {
                activity = .moving
            } else if ball.heatMix < 1 || ball.awake != (ball.isAwake ? 1 : 0) || ball.nameOpacity != (ball.isNamed ? 1 : 0)
                || ball.readProgress < 1 {
                activity = max(activity, .easing)
            }
        }
        // The first-run labels wait for the bubbles to pop in.
        let coached: CGFloat = guide?.isCoaching == true && hasBloomed ? 1 : 0
        coach += (coached - coach) * CGFloat(1 - exp(-seconds / Self.coachTime))
        if abs(coached - coach) <= Self.arrived {
            coach = coached
        } else {
            activity = .moving
        }
        return activity
    }

    /// The direction from `origin` to `point`, one unit long once it is `full` points away
    /// and shorter when it is nearer.
    private static func toward(_ point: CGPoint, from origin: CGPoint, full: CGFloat) -> CGVector {
        let dx = point.x - origin.x, dy = point.y - origin.y
        let distance = max(0.01, hypot(dx, dy))
        let length = min(1, distance / max(full, 0.01))
        return CGVector(dx: dx / distance * length, dy: dy / distance * length)
    }

    /// One step of gravity toward the center plus collision relaxation. `dt` is in frames.
    ///
    /// Velocity is taken from how far each ball ended up moving, after the collisions were
    /// resolved. A ball that gravity pulls in and its neighbours push back out has moved
    /// nowhere, so it carries no speed into the next frame and the settled pack sits still.
    ///
    /// Returns whether the pack has come to rest: every ball is at its size and none is
    /// still moving.
    @discardableResult
    private func integrate(dt: CGFloat, size: CGSize, obstacles: [Obstacle] = []) -> Bool {
        guard dt > 0 else { return false }
        let ids = balls.keys.sorted()
        var list = ids.compactMap { balls[$0] }
        let isStill = relax(&list, dt: dt, size: size, obstacles: obstacles)
        for (index, id) in ids.enumerated() {
            balls[id] = list[index]
        }
        return isStill
    }

    /// `integrate` on the balls in `list`, in the order of their ids.
    @discardableResult
    private func relax(_ list: inout [Ball], dt: CGFloat, size: CGSize, obstacles: [Obstacle] = []) -> Bool {
        let before = list.map { CGPoint(x: $0.x, y: $0.y) }
        let middle = dome?.fieldCenter ?? CGPoint(x: size.width / 2, y: size.height / 2)
        let cx = middle.x, cy = middle.y

        for i in list.indices {
            list[i].radius += (list[i].target - list[i].radius) * min(1, 0.12 * dt)
            list[i].vx += (cx - list[i].x) * Self.gravity * heat * list[i].pull * dt
            list[i].vy += (cy - list[i].y) * Self.gravity * heat * list[i].pull * dt
            list[i].x += list[i].vx * dt
            list[i].y += list[i].vy * dt
        }
        // Sizes do not change during the passes. Read once, they are not worked out again for every pair.
        let sizes = list.map(\.size), marks = list.map(\.mark)
        // A few passes, so a small hot ball is not left buried under its big neighbours.
        for _ in 0..<4 {
            for i in list.indices {
                for j in list.indices where j > i {
                    let dx = list[j].x - list[i].x, dy = list[j].y - list[i].y
                    // A marked bubble keeps its neighbours further off, so its brackets rest
                    // in open space and do not reach a neighbour's body or name.
                    let moat = Self.moat * max(marks[i], marks[j])
                    let reach = sizes[i] + sizes[j] + Self.gap + moat
                    // Most pairs are apart, and are told so without a square root.
                    guard dx * dx + dy * dy < reach * reach else { continue }
                    let distance = max(0.01, hypot(dx, dy))
                    let overlap = reach - distance
                    guard overlap > 0 else { continue }
                    // The smaller ball gives way more.
                    let ri = sizes[i] * sizes[i], rj = sizes[j] * sizes[j]
                    let share = rj / max(ri + rj, 0.01)
                    let nx = dx / distance, ny = dy / distance
                    list[i].x -= nx * overlap * share * 0.6
                    list[i].y -= ny * overlap * share * 0.6
                    list[j].x += nx * overlap * (1 - share) * 0.6
                    list[j].y += ny * overlap * (1 - share) * 0.6
                }
                // What is left of a collapsing ball does not give way at all.
                for obstacle in obstacles {
                    let dx = list[i].x - obstacle.point.x, dy = list[i].y - obstacle.point.y
                    let distance = max(0.01, hypot(dx, dy))
                    let overlap = list[i].size + obstacle.radius + Self.gap - distance
                    guard overlap > 0 else { continue }
                    list[i].x += dx / distance * overlap * 0.6
                    list[i].y += dy / distance * overlap * 0.6
                }
            }
        }
        let keep = pow(Self.glide, dt)
        for i in list.indices {
            let r = list[i].size + 4
            if let dome {
                let kept = dome.keep(CGPoint(x: list[i].x, y: list[i].y), reach: list[i].size)
                list[i].x = kept.x
                list[i].y = kept.y
            } else {
                list[i].x = min(max(r, size.width - r), max(r, list[i].x))
                list[i].y = min(max(r, size.height - r), max(r, list[i].y))
            }
            list[i].vx = (list[i].x - before[i].x) / dt * keep
            list[i].vy = (list[i].y - before[i].y) / dt * keep
        }
        isDrifting = list.allSatisfy { hypot($0.vx, $0.vy) <= Self.drift && abs($0.target - $0.radius) <= 0.5 && $0.scale >= 1 }
        return list.allSatisfy { hypot($0.vx, $0.vy) <= Self.creep && abs($0.target - $0.radius) <= 0.05 && $0.scale >= 1 }
    }
}
