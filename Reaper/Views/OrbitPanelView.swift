import SwiftUI

/// Orbit: every group is a bubble. Size is memory, color is CPU, and the heaviest sink to
/// the center. Hold a bubble to reap it; the rest flow into the gap.
///
/// The bubbles are drawn into one canvas, and the field works out which of them the
/// pointer is on. A view for each bubble would be laid out again on every frame.
struct OrbitPanelView: View {
    @ObservedObject var viewModel: ProcessListViewModel
    /// Opens Settings, for a window style that draws its own footer.
    var openSettings: () -> Void = {}
    /// What the Dome window needs for its Settings, which are inside it, and whether they are open.
    var settingsViewModel: SettingsViewModel?
    var updaterService: UpdaterService?
    var showSettings: Binding<Bool> = .constant(false)
    @FocusState private var isFinding: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(WindowStyle.storageKey) private var windowStyleRaw = WindowStyle.standard.rawValue
    @AppStorage(OrbitHoldEffect.storageKey) private var holdEffectRaw = OrbitHoldEffect.standard.rawValue
    @AppStorage(OrbitReapEffect.storageKey) private var reapEffectRaw = OrbitReapEffect.standard.rawValue
    @AppStorage(OrbitBubbleStyle.storageKey) private var bubbleStyleRaw = OrbitBubbleStyle.standard.rawValue
    @AppStorage(OrbitBubbleStyle.coachedKey) private var isCoached = false
    @State private var query = ""
    @State private var hoveredID: pid_t?
    @State private var hold: Hold?
    @State private var letGo: LetGo?
    @State private var reaped: Reaped?
    @State private var bursts: [OrbitBurst] = []
    @State private var engine = OrbitEngine()
    /// Where the pointer is in the field, for a bubble style that follows it from place to
    /// place. Nil for the other styles, and when the pointer is outside.
    @State private var pointer: CGPoint?
    /// The bubble the pointer is on, or nil between bubbles and outside the field.
    @State private var pointedID: pid_t?
    @State private var isPointerInside = false
    /// Helpers that were just reaped, hidden until the next refresh drops them.
    @State private var reapedHelpers: Set<pid_t> = []
    @State private var artwork = Artwork()
    @State private var frame = Frame()
    /// How often the field is drawn: every frame while bubbles move, half as often while
    /// they only drift the last of the way into place, readings ease or a bubble style moves
    /// on its own, and not at all while nothing in it changes.
    @State private var pace = OrbitEngine.Activity.moving
    /// When a resting field next has something to draw with nothing happening to it, for a
    /// bubble style that moves by itself now and then.
    @State private var wake: Date?

    private static let slowFrame: TimeInterval = 1.0 / 30
    private static let holdDuration: TimeInterval = 0.65
    /// How far the pointer may move during a hold before the hold is let go.
    private static let holdReach: CGFloat = 40
    /// How long the hold effect takes to unwind after an early release.
    private static let unwindDuration: TimeInterval = 0.18
    /// How long the detail bar says what was just reaped.
    private static let reapedNotice: TimeInterval = 1.8

    private struct Hold {
        let id: pid_t
        /// The helper being held, when the hold is on one of the bubble's moons.
        var helper: pid_t?
        let start: Date
    }

    /// A hold that was released before it finished.
    private struct LetGo {
        let id: pid_t
        var helper: pid_t?
        let charge: Double
        let at: Date
    }

    private struct Reaped {
        let id = UUID()
        let group: ProcessGroup
        /// The helper that was reaped, when the rest of the group was left running.
        var helper: ProcessInfo?
    }

    /// Icons at the size bubbles draw them, and each group's icon color. The canvas draws
    /// every icon on every frame, so it gets small bitmaps instead of the full icons.
    private final class Artwork {
        private var icons: [pid_t: Image] = [:]
        private var tints: [pid_t: OrbitBubblePainter.RGB] = [:]

        /// The color a bubble takes from its app: slate for a process with no icon, or
        /// with an icon that has no color of its own.
        func tint(for group: ProcessGroup) -> OrbitBubblePainter.RGB {
            if let tint = tints[group.id] { return tint }
            if tints.count > 300 { tints.removeAll() }
            let tint = group.icon.flatMap(IconColor.vivid).map(OrbitBubblePainter.RGB.init) ?? OrbitBubblePainter.RGB(hex: 0x66708A)
            tints[group.id] = tint
            return tint
        }

        /// The gear that stands in for a missing icon. Every process without an icon shares it.
        private lazy var gear: Image? = {
            let symbol = NSImage(systemSymbolName: "gearshape.fill", accessibilityDescription: nil)?
                .withSymbolConfiguration(
                    NSImage.SymbolConfiguration(pointSize: 52, weight: .regular)
                        .applying(.init(paletteColors: [NSColor(white: 1, alpha: 0.9)]))
                )
            return symbol.flatMap { bitmap(of: $0, share: 0.78) }
        }()

        func icon(for group: ProcessGroup) -> Image? {
            if let icon = icons[group.id] { return icon }
            // Not kept under the group: its icon may yet arrive.
            guard let source = group.icon else { return gear }
            if icons.count > 300 { icons.removeAll() }
            let icon = bitmap(of: source, share: 1)
            icons[group.id] = icon
            return icon
        }

        /// A picture as a small bitmap, filling `share` of the room an icon has, over its shadow.
        private func bitmap(of source: NSImage, share: CGFloat) -> Image? {
            // The shadow is drawn into the bitmap, once. A shadow made on every frame costs
            // more than the icon it is under.
            let bleed = OrbitBubblePainter.iconBleed
            let points = 44.0 * bleed, pixels = Int(88 * bleed), margin = (CGFloat(pixels) - 88) / 2
            guard let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
            ), let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = context
            context.imageInterpolation = .high
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
            shadow.shadowBlurRadius = 4
            shadow.shadowOffset = NSSize(width: 0, height: -2)
            shadow.set()
            // Fitted into its room, whatever its proportions.
            let room = 88 * share, fit = min(room / max(1, source.size.width), room / max(1, source.size.height))
            let width = source.size.width * fit, height = source.size.height * fit
            source.draw(
                in: NSRect(x: margin + (88 - width) / 2, y: margin + (88 - height) / 2, width: width, height: height),
                from: .zero, operation: .sourceOver, fraction: 1
            )
            NSGraphicsContext.restoreGraphicsState()
            rep.size = NSSize(width: points, height: points)
            let small = NSImage(size: rep.size)
            small.addRepresentation(rep)
            return Image(nsImage: small)
        }
    }

    /// What the last frame drew, and where the pointer is, for the gestures to look up.
    /// None of it is state: changing it does not draw the panel again.
    private final class Frame {
        var looks: [pid_t: OrbitBubblePainter.Look] = [:]
        /// The bubbles that take the pointer.
        var targets: [Target] = []
        /// The flames the flame layer draws.
        var flames: [Flame] = []
        /// Where the pointer is in the field, whatever the bubble style.
        var pointer: CGPoint?
        /// Where the press that is going on began, in the field and on the bar's button.
        var press: CGPoint?
        var buttonPress: CGPoint?
    }

    /// A bubble as the pointer finds it: where it was drawn and how far out it reaches.
    private struct Target {
        let item: OrbitEngine.Item
        let center: CGPoint
        let reach: CGFloat
    }

    private struct Flame {
        let look: OrbitBubblePainter.Look
        let opacity: Double
    }

    /// Whether the field points out a culprit and explains itself, as the Critters style does.
    private var isGuided: Bool {
        bubbleStyle == .critters
    }

    private var windowStyle: WindowStyle {
        WindowStyle.shown(window: windowStyleRaw, bubble: bubbleStyleRaw)
    }

    /// The Dome window shows its Settings where the field is, and the field waits out of sight.
    private var isAway: Bool {
        windowStyle == .dome && showSettings.wrappedValue
    }

    /// The apps that match what is typed in the find field.
    private var matches: [ProcessGroup] {
        query.isEmpty ? [] : viewModel.groups.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    /// The one app the search has narrowed down to. The field marks it, and holding Return reaps it.
    private var found: ProcessGroup? {
        let matches = matches
        return matches.count == 1 ? matches[0] : nil
    }

    private var holdEffect: OrbitHoldEffect {
        OrbitHoldEffect(rawValue: holdEffectRaw) ?? .standard
    }

    private var reapEffect: OrbitReapEffect {
        OrbitReapEffect(rawValue: reapEffectRaw) ?? .standard
    }

    private var bubbleStyle: OrbitBubbleStyle {
        OrbitBubbleStyle(rawValue: bubbleStyleRaw) ?? .standard
    }

    /// The bubble the detail bar describes: the one being held, else the last one the
    /// pointer was over, else the heaviest.
    private var focused: ProcessGroup? {
        // With nothing held or pointed at, a guided field's bar is on the bubble its corners mark.
        let id = hold?.id ?? hoveredID ?? (isGuided ? found?.id ?? culprit : nil)
        return viewModel.groups.first { $0.id == id }
            ?? viewModel.groups.max { $0.threatScore < $1.threatScore }
    }

    var body: some View {
        VStack(spacing: 0) {
            switch windowStyle {
            case .dome:
                dome
            case .today:
                header
                field
                detail
            case .dials:
                DialsHeader(chrome: chrome, query: $query)
                field
                DialsDetail(chrome: chrome)
                DialsFooter(chrome: chrome)
            case .open:
                OpenTop(chrome: chrome, query: $query)
                field
                OpenBottom(chrome: chrome)
            case .brief:
                BriefHeader(chrome: chrome, query: $query)
                field
                BriefDetail(chrome: chrome)
                BriefFooter(chrome: chrome)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .labDemo)) { note in
            playDemo(on: note.object as? String)
        }
    }

    private var header: some View {
        // What the last reap gave back, beside the totals it changed.
        let freed: ProcessGroup? = isGuided && hold == nil && reaped?.helper == nil ? reaped?.group : nil
        let cores = Double(max(1, Foundation.ProcessInfo.processInfo.activeProcessorCount))
        return HStack(spacing: 14) {
            stat(
                Formatters.cpu(viewModel.systemStats.totalCPU), "CPU",
                freed: freed.map { "−" + Formatters.cpu($0.totalCPU / cores) }
            )
            stat(
                Formatters.memoryFraction(
                    used: viewModel.systemStats.usedMemory,
                    total: viewModel.systemStats.totalMemory
                ),
                "Memory",
                freed: freed.map { "−" + Formatters.memory($0.totalMemory) }
            )

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12))
                    .foregroundStyle(.tertiary)
                TextField("Find a process", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(.white.opacity(0.06))
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
        .animation(.easeOut(duration: 0.2), value: reaped?.id)
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 4)
    }

    private func stat(_ value: String, _ label: String, freed: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value)
                    .font(.system(size: 16, weight: .semibold, design: .monospaced))
                    .fixedSize()
                if let freed {
                    Text(freed)
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.green)
                        .fixedSize()
                        .transition(.opacity)
                }
            }
            Text(label)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Field

    private var field: some View {
        GeometryReader { geo in
            ZStack {
                flameLayer
                TimelineView(.animation(minimumInterval: pace == .easing ? Self.slowFrame : nil, paused: isPaused)) { timeline in
                    // A paused field is drawn again only when something in it changes, and that
                    // is not at a time the timeline knows of.
                    let now = isPaused ? Date() : timeline.date
                    let time = now.timeIntervalSinceReferenceDate
                    let effect = holdEffect
                    let style = bubbleStyle
                    let active = hold?.id ?? letGo?.id
                    let heldHelper = hold != nil ? hold?.helper : letGo?.helper
                    let charge = active.map { self.charge(of: $0, at: now) } ?? 0
                    // A hold on a helper leaves its bubble and the others as they are.
                    let whole = heldHelper == nil ? active : nil
                    let aside = whole == nil ? 0 : charge
                    let matched = matches
                    let guide: OrbitEngine.Guide? = style == .critters
                        ? OrbitEngine.Guide(marked: matched.count == 1 ? matched[0].id : culprit, isHolding: hold != nil, isCoaching: isCoaching)
                        : nil
                    let _ = (engine.dome = windowStyle == .dome ? DomeGeometry(in: geo.size) : nil)
                    let _ = LabHooks.frame()
                    // Out of sight, the field shows nothing, and it starts afresh when it is shown again.
                    let items = viewModel.isPanelHidden || isAway ? engine.hide() : engine.step(
                        groups: viewModel.groups, size: geo.size, now: now,
                        focus: hold?.id ?? hoveredID,
                        pointer: pointer,
                        guide: guide,
                        // An app that is searched for is shown, however light it is.
                        wanted: Set(matched.prefix(8).map(\.id)),
                        isDimmed: { !query.isEmpty && !$0.name.localizedCaseInsensitiveContains(query) }
                    )
                    let pose = effect.pose(charge: aside, time: time, reduceMotion: reduceMotion)
                    let heavy = heavyGroups
                    let coaching: CGFloat = guide == nil ? 0 : engine.coach
                    let coached: pid_t? = coaching > 0.02 ? coachedBubble(among: items, culprit: guide?.marked) : nil
                    // The burn is sampled on the refresh tick, so its color glides from one
                    // sample to the next. The interval is a stored setting, read once a frame.
                    let glide = now.timeIntervalSince(viewModel.lastSample) / max(0.1, viewModel.refreshInterval)
                    let looks: [OrbitBubblePainter.Look] = style == .today ? [] : items.map { item in
                        let isHeld = item.id == whole
                        return look(
                            for: item, pose: isHeld ? pose : .init(), charge: isHeld ? charge : 0, helperCharge: item.id == active ? charge : 0,
                            isHeavy: heavy.contains(item.id),
                            coach: item.id == coached ? coaching : 0, hush: coached == nil || item.id == coached ? 0 : coaching,
                            glide: glide, now: now
                        )
                    }
                    let _ = remember(looks, of: items, held: whole, pose: pose, aside: aside, style: style)

                    ZStack {
                        if style == .today {
                            ForEach(items) { item in
                                let isHeld = item.id == whole
                                bubble(item, pose: isHeld ? pose : .init(), aside: isHeld ? 0 : aside)
                            }
                        }
                        Canvas { context, size in
                            // The one under the pointer is drawn last, over its neighbours.
                            let order = zip(items, looks).sorted { $0.0.ball.lift + $0.0.ball.near < $1.0.ball.lift + $1.0.ball.near }
                            for (item, look) in order {
                                draw(style, look, item: item, aside: item.id == whole ? 0 : aside, saturation: item.id == whole ? pose.saturation : 1, in: &context)
                            }
                            // The bubble the field points out waits in brackets. A Lock On hold
                            // draws them itself, from where they wait.
                            let isLocking = charge > 0 && heldHelper == nil && effect == .lockOn
                            for (item, look) in order where item.ball.mark > 0.01 && !item.isLeaving && !(isLocking && item.id == active) {
                                var marks = context
                                marks.opacity = fade(of: item, hush: 0, aside: item.id == whole ? 0 : aside)
                                OrbitEffects.drawLockOn(
                                    in: &marks, center: look.center, radius: look.radius, charge: 0,
                                    rest: Self.easeOut(item.ball.mark), lift: item.ball.lift
                                )
                                OrbitBubblePainter.edgeWriting(look, &marks)
                            }
                            if charge > 0, let item = items.first(where: { $0.id == active }) {
                                let look = frame.looks[item.id]
                                let moon = heldHelper.flatMap { pid in look.flatMap { OrbitBubblePainter.moons(for: $0).moons.first { $0.helper.pid == pid } } }
                                if heldHelper == nil || moon != nil {
                                    OrbitEffects.drawHold(
                                        effect, in: &context,
                                        center: moon?.center ?? center(of: item, pose: pose),
                                        radius: moon.map { $0.radius * (1 - 0.1 * CGFloat(OrbitHoldEffect.closing(charge))) } ?? item.ball.drawn * pose.scale,
                                        charge: charge,
                                        time: time,
                                        colors: OrbitEffects.colors(for: effectHeat(for: item.group)),
                                        rest: heldHelper == nil ? Self.easeOut(item.ball.mark) : 0,
                                        lift: item.ball.lift
                                    )
                                }
                            }
                            // A name tag for the bubble the pointer rests on, and the first-run labels.
                            for (item, look) in order where item.ball.know > 0.02 && !item.isLeaving {
                                OrbitBubblePainter.tag(look, &context, opacity: Double(item.ball.know), in: size)
                            }
                            if let coached, let look = frame.looks[coached] {
                                OrbitBubblePainter.callouts(look, &context, opacity: Double(coaching), in: size)
                            }
                            for burst in bursts {
                                OrbitEffects.drawBurst(burst, in: &context, now: now)
                            }
                        }
                        .allowsHitTesting(false)
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                    .onChange(of: now) { settle(at: now) }
                }
                bubbleElements
            }
        }
        .clipped()
        .contentShape(Rectangle())
        // The last bubble the pointer was over keeps the focus while the pointer crosses
        // the gaps between bubbles, and loses it when the pointer leaves the field.
        .onHover { inside in
            if !inside { hoveredID = nil }
        }
        .onContinuousHover(coordinateSpace: .local) { phase in
            switch phase {
            case let .active(location): point(at: location)
            case .ended: point(at: nil)
            }
        }
        // One gesture for the whole field: the bubbles are drawn, not views, so the field
        // works out which of them a press is on.
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .local)
                .onChanged { drag in
                    if frame.press != drag.startLocation {
                        frame.press = drag.startLocation
                        if let item = target(at: drag.startLocation) {
                            beginHold(item, helper: moon(under: drag.startLocation, of: item.id))
                        }
                    } else if hypot(drag.translation.width, drag.translation.height) > Self.holdReach {
                        release()
                    }
                }
                .onEnded { _ in
                    frame.press = nil
                    release()
                }
        )
        .contextMenu {
            if let id = pointedID, let pointed = item(for: id) {
                GroupMenu(group: pointed.group) { reap(pointed) }
            }
        }
        .onChange(of: viewModel.isPanelHidden || isAway) { _, isHidden in
            // A panel that closes under the pointer is not told that the pointer has left,
            // or that the button has come up: a hold does not go on to reap out of sight.
            // Coming back into sight, the field is drawn again whatever it was doing.
            guard isHidden else {
                pace = .moving
                return
            }
            release()
            frame.press = nil
            frame.buttonPress = nil
            point(at: nil)
            hoveredID = nil
        }
        .task(id: wake) {
            guard let wake else { return }
            try? await Task.sleep(for: .seconds(max(0, wake.timeIntervalSinceNow) + 0.01))
            guard !Task.isCancelled else { return }
            self.wake = nil
            pace = .easing
        }
    }

    /// What assistive technology finds in the field: an element for each bubble, where it
    /// was when the panel was last laid out. The bubbles themselves are drawn, and a
    /// drawing has no elements of its own.
    private var bubbleElements: some View {
        ForEach(frame.targets.map(\.item)) { item in
            Color.clear
                .frame(width: item.ball.drawn * 2, height: item.ball.drawn * 2)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(item.group.name), CPU \(Formatters.cpu(item.group.totalCPU)), \(Formatters.memory(item.group.totalMemory))")
                .accessibilityAction(named: "Reap") { reap(item) }
                .position(x: item.ball.x, y: item.ball.y)
        }
        .allowsHitTesting(false)
    }

    /// A culprit's flames, on a layer of their own under the bubbles. They are the one thing
    /// in the field that moves with nothing happening to it. On their own layer, a flicker
    /// draws a few flames and not every bubble in the field again. With reduced motion they
    /// hold still, and the bubbles' own canvas draws them.
    @ViewBuilder
    private var flameLayer: some View {
        if bubbleStyle == .critters, !reduceMotion {
            TimelineView(.animation(minimumInterval: Self.slowFrame, paused: !hasFlames)) { timeline in
                let time = timeline.date.timeIntervalSinceReferenceDate
                Canvas { context, _ in
                    for flame in frame.flames {
                        var layer = context
                        layer.opacity = flame.opacity
                        OrbitBubblePainter.flames(flame.look, time: time, in: &layer)
                    }
                }
            }
            .allowsHitTesting(false)
        }
    }

    /// Whether a group has burned long enough to be on fire, now or one sample ago: its
    /// flames die down over the sample after it drops under that.
    private var hasFlames: Bool {
        !viewModel.isPanelHidden && viewModel.burns.values.contains {
            Burn.level(cores: max($0.cores, $0.coresBefore)) > Burn.flameLevel
        }
    }

    /// The field stops drawing while nothing in it changes, and while the panel is closed:
    /// a closed popover keeps its views, and their timelines would go on running.
    private var isPaused: Bool {
        pace == .resting || viewModel.isPanelHidden || isAway
    }

    /// Sets how often the field is drawn from here on, by what the frame just drawn left
    /// unfinished. Anything that changes the field draws a frame, and that frame comes here.
    private func settle(at now: Date) {
        let style = bubbleStyle
        let motions = frame.looks.values.compactMap { OrbitBubblePainter.nextMotion(style, $0) }
        let isHeld = hold != nil || (letGo.map { charge(of: $0.id, at: now) > 0 } ?? false)
        var next = isHeld || bursts.contains(where: { $0.progress(at: now) < 1 }) ? .moving : engine.activity
        if motions.contains(0) { next = max(next, .easing) }
        if next != pace { pace = next }
        let due = next == .resting ? motions.min().map { now.addingTimeInterval($0) } : nil
        // Each frame works the time out again, and it comes out a hair different.
        let isSame = due.map { due in wake.map { abs($0.timeIntervalSince(due)) < 0.05 } ?? false } ?? (wake == nil)
        if !isSame { wake = due }
    }

    /// A bubble in the `today` style, which is a view. The canvas draws the other styles.
    /// `aside` is how far a hold on another bubble has come, 0 to 1: the rest step back.
    private func bubble(_ item: OrbitEngine.Item, pose: OrbitHoldEffect.Pose, aside: Double) -> some View {
        let ball = item.ball
        let dim = Double(ball.dim)
        let faded: Double = (1 - 0.86 * dim) * (1 - 0.3 * aside)
        let saturation: Double = (1 - 0.7 * dim) * (1 - 0.35 * aside) * pose.saturation
        let bloom: CGFloat = reduceMotion ? 1 : Self.bloomScale(ball.bloom)
        let arrived: Double = reduceMotion ? 1 : Double(min(1, max(0, ball.bloom * 4)))
        let size: CGFloat = ball.scale * (1 + 0.05 * ball.lift) * pose.scale * bloom

        return OrbitBubble(group: item.group, ball: ball)
            .saturation(saturation)
            .accessibilityHidden(true)
            .scaleEffect(size)
            .opacity(faded * arrived)
            .zIndex(Double(ball.lift))
            .position(center(of: item, pose: pose))
    }

    // MARK: - Input

    /// The bubble that takes the pointer at `point`. Where two do, it is the raised one.
    private func target(at point: CGPoint) -> OrbitEngine.Item? {
        frame.targets
            .filter { hypot(point.x - $0.center.x, point.y - $0.center.y) <= $0.reach }
            .max { $0.item.ball.lift < $1.item.ball.lift }?
            .item
    }

    /// The bubble of a group as the last frame drew it, if it takes the pointer.
    private func item(for id: pid_t) -> OrbitEngine.Item? {
        frame.targets.first { $0.item.id == id }?.item
    }

    /// Follows the pointer to `location`, or out of the field when that is nil. Only a
    /// bubble style that draws by where the pointer is hears of every move. The others hear
    /// when it comes onto another bubble, so a pointer moving over a resting field costs nothing.
    private func point(at location: CGPoint?) {
        frame.pointer = location
        let followed = bubbleStyle.followsPointer ? location : nil
        if followed != pointer { pointer = followed }
        let isInside = location != nil
        if isInside != isPointerInside { isPointerInside = isInside }
        focus()
    }

    /// Gives the focus to the bubble the pointer is on. Between bubbles, the last one keeps it.
    private func focus() {
        let id = frame.pointer.flatMap { target(at: $0)?.id }
        if id != pointedID { pointedID = id }
        if let id, id != hoveredID { hoveredID = id }
    }

    /// Starts a hold on a bubble, or on one of its helpers. Unless it is let go first, the
    /// bubble is reaped once the hold has lasted `holdDuration`.
    private func beginHold(_ item: OrbitEngine.Item, helper: pid_t? = nil) {
        let start = Date()
        letGo = nil
        reaped = nil
        hold = Hold(id: item.id, helper: helper, start: start)
        Self.tap(.alignment)
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.holdDuration) {
            guard let hold, hold.id == item.id, hold.start == start else { return }
            let held = self.item(for: item.id) ?? item
            if let helper = hold.helper {
                reap(helper: helper, of: held)
            } else {
                reap(held)
            }
        }
    }

    /// Lets go of a hold before it has finished.
    private func release() {
        guard let hold else { return }
        let now = Date()
        letGo = LetGo(id: hold.id, helper: hold.helper, charge: charge(of: hold.id, at: now), at: now)
        self.hold = nil
    }

    // MARK: - Guide

    /// The bubble the field points out: the worst of the apps that are burning.
    private var culprit: pid_t? {
        viewModel.burns
            .filter { $0.value.isBurning }
            .max { ($0.value.cores, $0.key) < ($1.value.cores, $1.key) }?
            .key
    }

    /// First run: until the first reap, the parts of one bubble are labelled whenever the
    /// pointer is outside the field and nothing is being held or searched for.
    private var isCoaching: Bool {
        !isCoached && !isPointerInside && hold == nil && query.isEmpty && !isAway
    }

    /// The bubble the first-run labels are on: the one the field points out, or else the heaviest.
    private func coachedBubble(among items: [OrbitEngine.Item], culprit: pid_t?) -> pid_t? {
        let shown = items.filter { !$0.isLeaving }
        if let culprit, shown.contains(where: { $0.id == culprit }) { return culprit }
        return shown.max { $0.group.threatScore < $1.group.threatScore }?.id
    }

    /// Quick at first, then slowing to a stop.
    private static func easeOut(_ t: CGFloat) -> CGFloat {
        1 - pow(1 - min(1, max(0, t)), 3)
    }

    // MARK: - Styles

    /// What the canvas needs to draw one bubble in a style on this frame.
    private func look(
        for item: OrbitEngine.Item, pose: OrbitHoldEffect.Pose, charge: Double, helperCharge: Double, isHeavy: Bool,
        coach: CGFloat, hush: CGFloat, glide: Double, now: Date
    ) -> OrbitBubblePainter.Look {
        let group = item.group, ball = item.ball
        let burn = viewModel.burns[group.id] ?? Burn()
        let bloom = reduceMotion ? 1 : Self.bloomScale(ball.bloom)
        let moon = moon(under: pointer, of: group.id)
        let heldHelper = hold?.id == group.id ? hold?.helper : letGo?.id == group.id ? letGo?.helper : nil
        return OrbitBubblePainter.Look(
            id: group.id,
            center: center(of: item, pose: pose),
            radius: ball.drawn * pose.scale * bloom,
            heat: group.heatLevel,
            cpu: ball.shownCPU,
            memory: group.totalMemory,
            name: group.name,
            icon: artwork.icon(for: group),
            tint: artwork.tint(for: group),
            seed: Double(group.id.magnitude % 628) / 100,
            lift: ball.lift,
            near: ball.near,
            nameOpacity: ball.nameOpacity,
            light: ball.light,
            awake: ball.awake,
            startle: ball.startle,
            fever: burn.level(progress: glide),
            burning: burn.since.map { Formatters.duration(now.timeIntervalSince($0)) },
            isHeavy: isHeavy,
            hush: hush,
            coach: coach,
            charge: charge,
            time: now.timeIntervalSinceReferenceDate,
            reduceMotion: reduceMotion,
            history: viewModel.groupHistory[group.id] ?? [],
            sample: viewModel.sampleCount,
            tip: CGFloat(min(1, max(0, now.timeIntervalSince(viewModel.lastSample) / 0.4))),
            helpers: group.children
                .filter { $0.pid != group.id && !reapedHelpers.contains($0.pid) }
                .map { OrbitBubblePainter.Helper(pid: $0.pid, name: $0.name, cpu: $0.cpu, memory: $0.memory) },
            moon: heldHelper ?? (hold == nil ? moon : nil),
            moonCharge: heldHelper == nil ? 0 : helperCharge
        )
    }

    private func draw(
        _ style: OrbitBubbleStyle, _ look: OrbitBubblePainter.Look, item: OrbitEngine.Item,
        aside: Double, saturation: Double, in context: inout GraphicsContext
    ) {
        let ball = item.ball
        let opacity = fade(of: item, hush: look.hush, aside: aside)
        let color = (1 - 0.7 * ball.dim) * (1 - 0.35 * aside) * saturation
        guard opacity < 0.999 || color < 0.999 else {
            OrbitBubblePainter.draw(style, look, in: &context)
            return
        }
        // A bubble that is only popping in is faded for a few frames, and every bubble pops
        // in at once as the panel opens. A layer for each would cost the opening its first
        // frames, and nobody sees its parts show through each other for that long.
        if color >= 0.999, ball.dim < 0.001, aside == 0, look.hush == 0 {
            var faded = context
            faded.opacity = opacity
            OrbitBubblePainter.draw(style, look, in: &faded)
            return
        }
        // Faded as one piece, so its layers do not show through each other.
        var faded = context
        faded.opacity = opacity
        // A bubble that is only faded, as one is under the first-run labels, keeps its color.
        if color < 0.999 { faded.addFilter(.saturation(color)) }
        faded.drawLayer { layer in
            OrbitBubblePainter.draw(style, look, in: &layer)
        }
    }

    /// How much of a bubble shows: less when it does not match the search, while another is
    /// held, while it pops in, and while the first-run labels are on another.
    private func fade(of item: OrbitEngine.Item, hush: CGFloat, aside: Double) -> Double {
        let ball = item.ball
        let arrived: CGFloat = reduceMotion ? 1 : min(1, max(0, ball.bloom * 4))
        return Double(1 - 0.86 * ball.dim) * (1 - 0.3 * aside) * Double(arrived) * Double(1 - 0.4 * hush)
    }

    /// When the Mac is short of memory, the three groups that hold the most of it, if they
    /// hold more than 2 GB. Otherwise none: heavy memory alone is not a problem.
    private var heavyGroups: Set<pid_t> {
        guard viewModel.systemStats.isMemoryShort else { return [] }
        let heaviest = viewModel.groups.sorted { $0.totalMemory > $1.totalMemory }.prefix(3)
        return Set(heaviest.filter { $0.totalMemory > 2 * 1_073_741_824 }.map(\.id))
    }

    /// The heat the hold and reap effects are drawn in. Critters are colored by what they
    /// have burned unattended, and their effects follow that.
    private func effectHeat(for group: ProcessGroup) -> HeatLevel {
        bubbleStyle == .critters ? (viewModel.burns[group.id] ?? Burn()).heat : group.heatLevel
    }

    /// Keeps what the frame drew. `held` is the bubble being held, in `pose`, and `aside`
    /// is how far the others have stepped back from it.
    private func remember(
        _ looks: [OrbitBubblePainter.Look], of items: [OrbitEngine.Item],
        held: pid_t?, pose: OrbitHoldEffect.Pose, aside: Double, style: OrbitBubbleStyle
    ) {
        frame.looks = Dictionary(zip(items.map(\.id), looks), uniquingKeysWith: { first, _ in first })
        var targets: [Target] = []
        for item in items where !item.isLeaving {
            // An opened fan of moons takes the pointer too, out to its edge.
            let fan: CGFloat = style == .moons && item.ball.near > 0.4
                ? frame.looks[item.id].map { OrbitBubblePainter.moons(for: $0).reach } ?? 0
                : 0
            let place = center(of: item, pose: item.id == held ? pose : .init())
            targets.append(Target(item: item, center: place, reach: max(item.ball.drawn, fan)))
        }
        frame.targets = targets
        var flames: [Flame] = []
        if style == .critters {
            for (item, look) in zip(items, looks) where OrbitBubblePainter.hasFlames(look) {
                flames.append(Flame(look: look, opacity: fade(of: item, hush: look.hush, aside: item.id == held ? 0 : aside)))
            }
        }
        frame.flames = flames
    }

    /// The helper whose moon is under `point`, when this bubble's fan of moons is open.
    private func moon(under point: CGPoint?, of id: pid_t) -> pid_t? {
        // The pointer first: it is nil for the other styles, and reading the style is a
        // lookup in the stored settings, here once for each bubble on every frame.
        guard let point, bubbleStyle == .moons, let look = frame.looks[id], look.near > 0.4 else { return nil }
        return OrbitBubblePainter.moons(for: look).moons
            .first { hypot(point.x - $0.center.x, point.y - $0.center.y) <= $0.radius + 3 }?
            .helper.pid
    }

    /// Where the bubble is drawn: its place in the layout, plus any shake from the hold
    /// effect. Nothing else moves it, so a bubble that is not being reaped holds still.
    private func center(of item: OrbitEngine.Item, pose: OrbitHoldEffect.Pose) -> CGPoint {
        CGPoint(x: item.ball.x + pose.dx, y: item.ball.y + pose.dy)
    }

    /// 0 when untouched, rising to 1 over the hold, and falling back after an early release.
    private func charge(of id: pid_t, at now: Date) -> Double {
        if let hold, hold.id == id {
            return min(1, max(0, now.timeIntervalSince(hold.start) / Self.holdDuration))
        }
        if let letGo, letGo.id == id {
            return max(0, letGo.charge - now.timeIntervalSince(letGo.at) / Self.unwindDuration)
        }
        return 0
    }

    /// The size a bubble pops in at as the panel opens: a little overshoot, then rest.
    private static func bloomScale(_ bloom: CGFloat) -> CGFloat {
        guard bloom > 0 else { return 0.6 }
        let t = min(1, bloom) - 1
        return 0.6 + 0.4 * (1 + 2.2 * t * t * t + 1.2 * t * t)
    }

    /// A tick on a Force Touch trackpad. Does nothing on other pointing devices.
    private static func tap(_ pattern: NSHapticFeedbackManager.FeedbackPattern) {
        NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
    }

    private func reap(_ item: OrbitEngine.Item) {
        let group = item.group
        let effect = reapEffect
        let now = Date()
        let wasHeld = hold?.id == group.id
        // A search that has found what was to be reaped has done its work.
        if found?.id == group.id { query = "" }
        let ball = engine.reap(group.id, disturbances: effect.disturbances, now: now) ?? item.ball
        // The burst starts at the size the hold left the bubble at.
        let squeeze = wasHeld ? holdEffect.pose(charge: 1, time: 0, reduceMotion: true).scale : 1
        hold = nil
        letGo = nil
        hoveredID = nil
        frame.buttonPress = nil
        // The first-run labels have done their work once something has been reaped.
        if !isCoached { isCoached = true }
        bursts.removeAll { $0.progress(at: now) >= 1 }
        bursts.append(OrbitBurst(
            effect: effect,
            center: CGPoint(x: ball.x, y: ball.y),
            radius: ball.drawn * squeeze,
            content: ball.scale * (1 + 0.05 * ball.lift) * squeeze,
            colors: OrbitEffects.colors(for: effectHeat(for: group)),
            fill: group.heatLevel.gradientColors,
            icon: group.icon,
            name: ball.nameOpacity > 0.5 ? group.name : nil,
            lift: ball.lift,
            start: now,
            seed: UInt64(now.timeIntervalSinceReferenceDate * 1000),
            locked: wasHeld && holdEffect == .lockOn,
            styled: bubbleStyle == .today ? nil : frame.looks[group.id].map { (bubbleStyle, $0) }
        ))
        Self.tap(.levelChange)

        let notice = Reaped(group: group)
        reaped = notice
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.reapedNotice) {
            if reaped?.id == notice.id { reaped = nil }
        }
        viewModel.killGroup(group)
    }

    /// Reaps one helper and leaves the rest of its group running.
    private func reap(helper pid: pid_t, of item: OrbitEngine.Item) {
        let group = item.group
        let now = Date()
        hold = nil
        letGo = nil
        if !isCoached { isCoached = true }
        guard let process = group.children.first(where: { $0.pid == pid }),
              let look = frame.looks[group.id],
              let moon = OrbitBubblePainter.moons(for: look).moons.first(where: { $0.helper.pid == pid }) else { return }
        let heat = HeatLevel.forProcess(cpu: process.cpu, memory: 0)
        bursts.removeAll { $0.progress(at: now) >= 1 }
        bursts.append(OrbitBurst(
            effect: .implode,
            center: moon.center,
            radius: moon.radius * 0.9,
            content: 1,
            colors: OrbitEffects.colors(for: heat),
            fill: OrbitEffects.colors(for: heat),
            icon: nil,
            name: nil,
            lift: 1,
            start: now,
            seed: UInt64(now.timeIntervalSinceReferenceDate * 1000),
            locked: holdEffect == .lockOn,
            isBare: true,
            reach: 0.45
        ))
        Self.tap(.levelChange)
        if reapedHelpers.count > 200 { reapedHelpers.removeAll() }
        reapedHelpers.insert(pid)

        let notice = Reaped(group: group, helper: process)
        reaped = notice
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.reapedNotice + 0.6) {
            if reaped?.id == notice.id { reaped = nil }
        }
        viewModel.killProcess(pid: pid)
    }

    // MARK: - Detail

    private var detail: some View {
        let notice = hold == nil ? reaped : nil
        let group = notice?.group ?? focused
        let helper = group.flatMap { describedHelper(of: $0, notice: notice) }
        return ZStack {
            if let group {
                HStack(spacing: 10) {
                    if let helper, notice == nil {
                        Circle()
                            .fill(RadialGradient(
                                colors: OrbitEffects.colors(for: HeatLevel.forProcess(cpu: helper.cpu, memory: 0)),
                                center: UnitPoint(x: 0.32, y: 0.28), startRadius: 0, endRadius: 16
                            ))
                            .frame(width: 20, height: 20)
                            .padding(3)
                    } else {
                        GroupIcon(group: group, size: 26)
                            .saturation(notice == nil ? 1 : 0)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title(for: group, helper: helper, wasReaped: notice != nil))
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                        Text(detailLine(for: group, helper: helper, wasReaped: notice != nil))
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    if notice == nil {
                        if isGuided, helper == nil {
                            reapButton(for: group)
                        } else {
                            Text(hold != nil ? "Keep holding" : helper == nil ? "Hold to reap" : "Hold to reap helper")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .fixedSize()
                        }
                    }
                }
                .id(notice.map { "reaped-\($0.id)" } ?? "group-\(group.id)-\(helper?.pid ?? 0)")
                .transition(.opacity)
            } else {
                Text("Nothing left to reap")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .animation(.easeOut(duration: 0.14), value: notice?.id)
        .animation(.easeOut(duration: 0.14), value: group?.id)
        .animation(.easeOut(duration: 0.14), value: helper?.pid)
        .padding(.horizontal, 14)
        .frame(height: 50)
        .overlay(alignment: .top) {
            Rectangle().fill(.white.opacity(0.06)).frame(height: 1)
        }
    }

    /// The helper the bar describes: the one just reaped, the one held, or the one pointed at.
    private func describedHelper(of group: ProcessGroup, notice: Reaped?) -> ProcessInfo? {
        if let notice { return notice.helper }
        let pid = hold?.id == group.id ? hold?.helper : hold == nil ? moon(under: pointer, of: group.id) : nil
        return group.children.first { $0.pid == pid }
    }

    /// The bar's button. Held down, with the pointer or with Space or Return, it holds the
    /// bubble the bar describes, and reaps it when the hold is done. It fills as the hold goes on.
    private func reapButton(for group: ProcessGroup) -> some View {
        let isHeld = hold?.id == group.id
        return Text(isHeld ? "Keep holding" : "Hold to reap")
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.white)
            .frame(minWidth: 68)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background {
                ZStack {
                    Color.white.opacity(0.1)
                    Color.reaperRed
                        .scaleEffect(x: isHeld ? 1 : 0, anchor: .leading)
                        .animation(
                            isHeld ? Animation.linear(duration: Self.holdDuration) : Animation.easeOut(duration: Self.unwindDuration),
                            value: isHeld
                        )
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        guard frame.buttonPress != drag.startLocation else { return }
                        frame.buttonPress = drag.startLocation
                        press(group)
                    }
                    .onEnded { _ in
                        frame.buttonPress = nil
                        release()
                    }
            )
            .focusable()
            .onKeyPress(keys: [.space, .return], phases: [.down, .up]) { key in
                if key.phase == .down {
                    press(group)
                } else {
                    release()
                }
                return .handled
            }
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel("Reap \(group.name)")
            .accessibilityAction {
                if let item = item(for: group.id) { reap(item) }
            }
    }

    /// Starts a hold from the bar's button, on the bubble of the group the bar describes.
    private func press(_ group: ProcessGroup) {
        guard hold == nil, let item = item(for: group.id) else { return }
        beginHold(item)
    }

    /// CPU as a number of cores: "1.5".
    private static func cores(_ cpu: Double) -> String {
        String(format: "%.1f", cpu / 100)
    }

    private func title(for group: ProcessGroup, helper: ProcessInfo?, wasReaped: Bool) -> String {
        let name = helper?.name ?? group.name
        return wasReaped ? "Reaped \(name)" : name
    }

    private func detailLine(for group: ProcessGroup, helper: ProcessInfo?, wasReaped: Bool) -> String {
        if let helper {
            let usage = "CPU \(Formatters.cpu(helper.cpu)) · \(Formatters.memory(helper.memory))"
            return wasReaped ? "\(group.name) is still running. It was using \(usage)" : "\(group.name) helper · \(usage)"
        }
        let usage = "CPU \(Formatters.cpu(group.totalCPU)) · \(Formatters.memory(group.totalMemory))"
        if wasReaped {
            return isGuided
                ? "Freed \(Formatters.memory(group.totalMemory)) and \(Self.cores(group.totalCPU)) cores"
                : "It was using \(usage)"
        }
        let line = group.helperCount > 0 ? "\(usage) · \(group.helperCount) helpers" : usage
        // What it has burned while nobody was using it, once that is enough to matter.
        guard let burn = viewModel.burns[group.id], let since = burn.since else { return line }
        let time = Formatters.duration(Date().timeIntervalSince(since))
        if isGuided {
            return "Burning \(Self.cores(group.totalCPU)) cores for \(time) · \(Formatters.memory(group.totalMemory))"
        }
        return burn.severity == .culprit ? "\(line) · burning \(time)" : "\(line) · unattended \(time)"
    }
}

// MARK: - Dome

extension OrbitPanelView {
    /// The Dome window: the field inside a body, with nothing around it.
    private var dome: some View {
        let chrome = self.chrome
        let found = self.found
        let fever = viewModel.burns.values.map { $0.level(progress: 1) }.max() ?? 0
        let shape = DomeGeometry()
        return ZStack {
            DomeBackdrop(
                fever: fever, cpu: chrome.cpu, memoryShare: chrome.memoryShare,
                isLit: !isAway, isHidden: viewModel.isPanelHidden
            )
            field
                .opacity(isAway ? 0 : 1)
                .allowsHitTesting(!isAway)
                .accessibilityHidden(isAway)
            if isAway, let settingsViewModel, let updaterService {
                DomeSettings(
                    viewModel: settingsViewModel, updaterService: updaterService,
                    processCount: chrome.processCount, holdDuration: Self.holdDuration,
                    relabel: {
                        isCoached = false
                        showSettings.wrappedValue = false
                    },
                    close: { showSettings.wrappedValue = false }
                )
                .padding(.top, 34)
                .transition(.opacity)
            } else {
                DomeApex(
                    chrome: chrome, query: $query, matches: matches.count, found: found?.name,
                    isHolding: found != nil && hold?.id == found?.id, isFinding: $isFinding
                )
                .frame(maxHeight: .infinity, alignment: .top)
                .padding(.top, shape.top + 27)
                .transition(.opacity)
            }
            DomeSelfLamp(isOn: isAway) { showSettings.wrappedValue.toggle() }
                .frame(maxHeight: .infinity, alignment: .bottom)
                .padding(.bottom, DomeGeometry.window.height - shape.bottom + 16)
        }
        .animation(.easeOut(duration: 0.18), value: isAway)
        .contentShape(DomeShape())
        .onAppear {
            PanelKeys.shared.handler = { key($0) }
            attend()
        }
        .onChange(of: viewModel.isPanelHidden) { attend() }
        .onChange(of: isAway) { attend() }
    }

    /// Typing goes to the find field whenever the field of apps is what the window shows.
    private func attend() {
        let isOpen = !viewModel.isPanelHidden && !isAway
        isFinding = isOpen
        // A window that is only now becoming the key window takes the focus a moment later.
        if isOpen { DispatchQueue.main.async { isFinding = true } }
        // A window that opens again starts with nothing typed.
        if viewModel.isPanelHidden, !query.isEmpty { query = "" }
    }

    /// The keys the Dome answers to wherever the focus is. Escape clears what is typed, and
    /// then closes the window. Return, held, reaps the one app the search has narrowed down
    /// to, or with nothing typed, the culprit.
    private func key(_ event: NSEvent) -> Bool {
        guard windowStyle == .dome, !viewModel.isPanelHidden, !isAway else { return false }
        switch event.keyCode {
        case 53:
            guard event.type == .keyDown else { return true }
            if !query.isEmpty {
                query = ""
            } else {
                NotificationCenter.default.post(name: .panelClose, object: nil)
            }
            return true
        case 36, 76:
            if event.type == .keyUp {
                release()
            } else if !event.isARepeat, hold == nil, let id = query.isEmpty ? culprit : found?.id, let item = item(for: id) {
                hoveredID = id
                beginHold(item)
            }
            return true
        default:
                // Whatever is typed is for the find field, wherever the focus is. While the field
            // has the focus, it takes the keys itself.
            guard event.type == .keyDown, !(event.window?.firstResponder is NSText),
                  event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return false }
            if event.keyCode == 51 {
                if !query.isEmpty { query.removeLast() }
            } else if let typed = event.characters, !typed.isEmpty,
                      typed.unicodeScalars.allSatisfy({ Self.typed.contains($0) }) {
                query += typed
            } else {
                return false
            }
            // The focus stays where it is. A field that takes it now would select what is
            // typed so far, and the next letter would replace it.
            return true
        }
    }

    /// What can be part of an app's name.
    private static let typed = CharacterSet.alphanumerics.union(.punctuationCharacters).union(.symbols).union(CharacterSet(charactersIn: " "))
}

// MARK: - Window

extension OrbitPanelView {
    /// What the window around the field shows, for a `WindowStyle` to lay out.
    private var chrome: WindowChrome {
        let notice = hold == nil ? reaped : nil
        let group = notice?.group ?? focused
        let helper = group.flatMap { describedHelper(of: $0, notice: notice) }
        let freed: ProcessGroup? = hold == nil && reaped?.helper == nil ? reaped?.group : nil
        let cores = Double(max(1, Foundation.ProcessInfo.processInfo.activeProcessorCount))
        let burning = viewModel.groups
            .filter { viewModel.burns[$0.id]?.isBurning == true }
            .sorted { $0.totalCPU > $1.totalCPU }
        let warming = viewModel.groups
            .filter { viewModel.burns[$0.id]?.severity == .suspect }
            .max { $0.totalCPU < $1.totalCPU }
        let focus = group.map { group in
            WindowChrome.Focus(
                group: group,
                title: title(for: group, helper: helper, wasReaped: notice != nil),
                line: detailLine(for: group, helper: helper, wasReaped: notice != nil),
                cpu: helper?.cpu ?? group.totalCPU,
                fever: (viewModel.burns[group.id] ?? Burn()).level(progress: 1),
                isAwake: item(for: group.id)?.ball.isAwake ?? (group.totalCPU > 3),
                wasReaped: notice != nil,
                isHeld: hold?.id == group.id,
                canHold: notice == nil && helper == nil,
                hint: hold != nil ? "Keep holding" : helper == nil ? "Hold to reap" : "Hold to reap helper",
                id: notice.map { "reaped-\($0.id)" } ?? "group-\(group.id)-\(helper?.pid ?? 0)"
            )
        }
        return WindowChrome(
            cpu: viewModel.systemStats.totalCPU,
            usedMemory: viewModel.systemStats.usedMemory,
            totalMemory: viewModel.systemStats.totalMemory,
            processCount: viewModel.groups.reduce(0) { $0 + $1.children.count },
            freedCPU: freed.map { "−" + Formatters.cpu($0.totalCPU / cores) },
            freedMemory: freed.map { "−" + Formatters.memory($0.totalMemory) },
            freedLine: freed.map { detailLine(for: $0, helper: nil, wasReaped: true) },
            burning: burning.map { (name: $0.name, cores: $0.totalCPU / 100) },
            warming: warming?.name,
            focus: focus,
            holdDuration: Self.holdDuration,
            unwindDuration: Self.unwindDuration,
            press: { if let group, helper == nil { press(group) } },
            release: { release() },
            reapNow: { if let group, let item = item(for: group.id) { reap(item) } },
            relabel: { isCoached = false },
            pin: { if let group, hold == nil, notice == nil { hoveredID = group.id } },
            openSettings: openSettings
        )
    }

    /// Preview builds: points at the disposable process whose name starts with `prefix`, as
    /// a pointer resting on it would, then holds it until it is reaped. Only a process
    /// made for this, named "window-lab-…", is ever touched.
    private func playDemo(on prefix: String?) {
        guard let prefix, prefix.hasPrefix("window-lab-"), hold == nil,
              let found = frame.targets.map(\.item).first(where: { $0.group.name.hasPrefix(prefix) }) else { return }
        isPointerInside = true
        hoveredID = found.id
        pointedID = found.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
            guard hold == nil, let item = item(for: found.id), item.group.name.hasPrefix(prefix) else { return }
            beginHold(item)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5.5) {
            isPointerInside = false
            pointedID = nil
            if hold == nil { hoveredID = nil }
        }
    }
}

// MARK: - Bubble

private struct OrbitBubble: View {
    let group: ProcessGroup
    let ball: OrbitEngine.Ball

    var body: some View {
        let diameter = ball.radius * 2
        ZStack {
            // A change of heat fades in over the old one.
            if ball.heatMix < 1 {
                fill(ball.fadingHeat, diameter: diameter)
            }
            fill(ball.heat, diameter: diameter)
                .opacity(ball.heatMix)
            Circle()
                .fill(LinearGradient(colors: [.white.opacity(0.2), .clear], startPoint: .top, endPoint: .center))
            Circle()
                .strokeBorder(.white.opacity(0.16 + 0.69 * ball.lift), lineWidth: 1 + ball.lift)

            VStack(spacing: 2) {
                GroupIcon(group: group, size: min(30, diameter * 0.46))
                    .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                if ball.nameOpacity > 0 {
                    Text(group.name)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.5), radius: 1, y: 1)
                        .lineLimit(1)
                        .frame(maxWidth: diameter * 0.84)
                        .opacity(ball.nameOpacity)
                }
            }
        }
        .frame(width: diameter, height: diameter)
    }

    private func fill(_ heat: HeatLevel, diameter: CGFloat) -> some View {
        Circle()
            .fill(RadialGradient(
                colors: heat.gradientColors,
                center: UnitPoint(x: 0.32, y: 0.28),
                startRadius: 0,
                endRadius: diameter * 0.8
            ))
            .shadow(color: heat.glowColor, radius: heat.glowRadius)
    }
}
