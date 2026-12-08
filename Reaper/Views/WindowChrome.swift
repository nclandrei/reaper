import SwiftUI

/// What the window around the Orbit field shows, whatever it looks like. `OrbitPanelView`
/// fills one in on every pass, and a `WindowStyle` lays it out.
struct WindowChrome {
    /// The app the detail bar describes, or the one that was just reaped.
    struct Focus {
        let group: ProcessGroup
        let title: String
        let line: String
        /// CPU in percent of a core.
        let cpu: Double
        /// What it has burned unattended, as `Burn.level` gives it.
        let fever: Double
        let isAwake: Bool
        let wasReaped: Bool
        let isHeld: Bool
        /// Whether the bar's button reaps it. Not for a helper, and not for a notice.
        let canHold: Bool
        /// What to do with it, for a bar that has no button: "Hold to reap helper".
        let hint: String
        /// Changes when the bar describes something else.
        let id: String
    }

    var cpu: Double
    var usedMemory: UInt64
    var totalMemory: UInt64
    var processCount: Int
    /// What the last reap gave back, while its notice shows: beside each total, and in a sentence.
    var freedCPU: String?
    var freedMemory: String?
    var freedLine: String?
    /// The apps that are burning, worst first, with the cores each has burned.
    var burning: [(name: String, cores: Double)] = []
    /// The busiest app that is on its way to burning, when there is one.
    var warming: String?
    var focus: Focus?
    var holdDuration: TimeInterval
    var unwindDuration: TimeInterval
    /// Start and stop a hold on the focused app, from the bar's button.
    var press: () -> Void
    var release: () -> Void
    /// Reaps the focused app at once, for assistive technology.
    var reapNow: () -> Void
    /// Brings the first-run labels back.
    var relabel: () -> Void
    /// Keeps the bar on the app it describes, while the pointer is on the bar's button.
    var pin: () -> Void
    var openSettings: () -> Void
    var quit: () -> Void = { NSApp.terminate(nil) }

    var memoryShare: Double {
        totalMemory > 0 ? Double(usedMemory) / Double(totalMemory) : 0
    }

    var usedGB: String {
        String(format: "%.1f", Double(usedMemory) / 1_073_741_824)
    }

    var totalGB: String {
        String(format: "%.0f GB", Double(totalMemory) / 1_073_741_824)
    }
}

extension Notification.Name {
    /// Preview builds: opens or closes Settings without a click. The object is a Bool.
    static let labSettings = Notification.Name((Bundle.main.bundleIdentifier ?? "reaper") + ".labSettings")
    /// Preview builds: plays a hover and a reap on the process whose name starts with the object.
    static let labDemo = Notification.Name((Bundle.main.bundleIdentifier ?? "reaper") + ".labDemo")
}

// MARK: - Shared pieces

/// The outline of a body in the field: a circle when `sit` is 0, settled onto a flat base at 1.
/// It starts at the top and runs clockwise, so a trimmed stroke is a ring that fills like the
/// ones in the field.
struct LampShape: Shape {
    var sit: CGFloat

    var animatableData: CGFloat {
        get { sit }
        set { sit = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let radius = min(rect.width, rect.height) / 2, center = CGPoint(x: rect.midX, y: rect.midY)
        guard sit > 0.02 else {
            var circle = Path()
            circle.addArc(center: center, radius: radius, startAngle: .degrees(-90), endAngle: .degrees(270), clockwise: false)
            circle.closeSubpath()
            return circle
        }
        return OrbitBubblePainter.settled(sit).path(at: center, radius: radius)
    }
}

/// A small body like the ones in the field: slate, amber or red by `fever`, round with a
/// lit disc when `wake` is 1 and resting on a flat base when it is 0. `laps` draws the CPU
/// ring, where one turn is one core.
struct MiniLamp<Content: View>: View {
    var size: CGFloat
    var fever: Double = 0
    var wake: CGFloat = 1
    var laps: Double?
    var ring: Color?
    @ViewBuilder var content: Content

    var body: some View {
        let tones = OrbitBubblePainter.bodyTones(fever: fever)
        let shape = LampShape(sit: 1 - wake)
        let width = min(4, max(2, size * 0.07)), inset = width / 2 + 1.5
        let track = shape.scale((size / 2 - inset) / (size / 2))
        ZStack {
            shape.fill(LinearGradient(colors: [tones.top, tones.bottom], startPoint: .top, endPoint: .bottom))
            shape.stroke(Tone.rim, lineWidth: 1)
            if let laps {
                let done = laps.rounded(.down), part = laps - done, color = ring ?? tones.ring
                track.stroke(.black.opacity(0.22), lineWidth: width)
                if done > 0 {
                    track.stroke(Int(done) % 2 == 1 ? color : .white, lineWidth: width)
                }
                track.trim(from: 0, to: min(1, max(0, part)))
                    .stroke(Int(done) % 2 == 1 ? .white : color, style: StrokeStyle(lineWidth: width, lineCap: done > 0 ? .butt : .round))
            }
            Circle()
                .fill(tones.lit)
                .frame(width: size * 0.6, height: size * 0.6)
                .opacity(Double(wake))
            content
                .opacity(0.5 + 0.5 * Double(wake))
        }
        .frame(width: size, height: size)
        .animation(.easeOut(duration: 0.25), value: wake)
        .animation(.easeOut(duration: 0.5), value: laps)
    }
}

/// The button that reaps the focused app when it is held down, with the pointer or with
/// Space or Return. It fills from its leading edge as the hold goes on.
struct HoldButton<Label: View>: View {
    let chrome: WindowChrome
    let focus: WindowChrome.Focus
    var shape: AnyShape = AnyShape(RoundedRectangle(cornerRadius: 6))
    var rest: Color = .white.opacity(0.1)
    @ViewBuilder var label: (_ isHeld: Bool) -> Label
    @State private var isPressed = false
    @FocusState private var isFocused: Bool

    var body: some View {
        let isHeld = focus.isHeld
        label(isHeld)
            .background {
                ZStack {
                    rest
                    Color.reaperRed
                        .scaleEffect(x: isHeld ? 1 : 0, anchor: .leading)
                        .animation(
                            isHeld ? Animation.linear(duration: chrome.holdDuration) : Animation.easeOut(duration: chrome.unwindDuration),
                            value: isHeld
                        )
                }
            }
            .clipShape(shape)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        guard !isPressed else { return }
                        isPressed = true
                        chrome.press()
                    }
                    .onEnded { _ in
                        isPressed = false
                        chrome.release()
                    }
            )
            .onHover { if $0 { chrome.pin() } }
            .focusable()
            .focused($isFocused)
            // The system's focus ring is a rectangle. This one follows the button.
            .focusEffectDisabled()
            .overlay {
                if isFocused { shape.stroke(Tone.ring.opacity(0.9), lineWidth: 1.5) }
            }
            .onKeyPress(keys: [.space, .return], phases: [.down, .up]) { key in
                if key.phase == .down {
                    chrome.press()
                } else {
                    chrome.release()
                }
                return .handled
            }
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel("Reap \(focus.group.name)")
            .accessibilityAction { chrome.reapNow() }
    }
}

/// A label like the ones in the field: dark with a thin light edge, or light with dark
/// writing for the thing to do.
struct LabelBack: ViewModifier {
    var isSolid = false
    var radius: CGFloat = 7
    var edge = Tone.labelRim

    func body(content: Content) -> some View {
        content
            .background(RoundedRectangle(cornerRadius: radius).fill(isSolid ? Tone.paper : Tone.ink.opacity(0.94)))
            .overlay {
                if !isSolid {
                    RoundedRectangle(cornerRadius: radius).strokeBorder(edge, lineWidth: 1)
                }
            }
    }
}

extension View {
    func labelBack(solid: Bool = false, radius: CGFloat = 7, edge: Color = Tone.labelRim) -> some View {
        modifier(LabelBack(isSolid: solid, radius: radius, edge: edge))
    }
}

/// A choice between a few words, drawn the way its window draws things.
struct WordPicker: View {
    let style: WindowStyle
    let options: [String]
    let selected: Int
    let pick: (Int) -> Void

    var body: some View {
        switch style {
        case .open:
            HStack(spacing: 4) {
                ForEach(options.indices, id: \.self) { index in
                    option(index) {
                        Text(options[index])
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(index == selected ? Tone.paperInk : .white.opacity(0.66))
                            .padding(.horizontal, 8)
                            .frame(height: 20)
                            .labelBack(solid: index == selected, radius: 6)
                    }
                }
            }
        case .brief:
            HStack(spacing: 10) {
                ForEach(options.indices, id: \.self) { index in
                    option(index) {
                        Text(options[index])
                            .font(.system(size: 12, weight: index == selected ? .semibold : .regular))
                            .foregroundStyle(index == selected ? Tone.text : .white.opacity(0.36))
                            .padding(.bottom, 3)
                            .overlay(alignment: .bottom) {
                                Rectangle().fill(index == selected ? Tone.text : .clear).frame(height: 1)
                            }
                    }
                }
            }
        default:
            HStack(spacing: 0) {
                ForEach(options.indices, id: \.self) { index in
                    option(index) {
                        Text(options[index])
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(index == selected ? Tone.text : Tone.dim)
                            .padding(.horizontal, 10)
                            .frame(height: 22)
                            .background {
                                if index == selected {
                                    Capsule().fill(LinearGradient(colors: [Tone.slateTop, Tone.slateBottom], startPoint: .top, endPoint: .bottom))
                                    Capsule().strokeBorder(Tone.rim, lineWidth: 1)
                                }
                            }
                    }
                }
            }
            .padding(2)
            .background(Capsule().fill(.black.opacity(0.22)))
        }
    }

    private func option<Label: View>(_ index: Int, @ViewBuilder label: () -> Label) -> some View {
        Button {
            pick(index)
        } label: {
            label().contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(index == selected ? .isSelected : [])
    }
}

/// A switch that is a lamp: lit and round when it is on, dim on a flat base when it is off.
struct LampToggle: View {
    @Binding var isOn: Bool

    var body: some View {
        Button {
            isOn.toggle()
        } label: {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule().fill(isOn ? Tone.ring.opacity(0.28) : .black.opacity(0.22))
                Capsule().strokeBorder(isOn ? Tone.ring.opacity(0.5) : .white.opacity(0.08), lineWidth: 1)
                MiniLamp(size: 18, wake: isOn ? 1 : 0) {
                    Circle()
                        .fill(isOn ? Tone.paper : .white.opacity(0.3))
                        .frame(width: 5, height: 5)
                }
                .padding(.horizontal, 3)
            }
            .frame(width: 42, height: 24)
            .animation(.easeOut(duration: 0.18), value: isOn)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(isOn ? "On" : "Off")
    }
}

/// A line of text that is a button, and brightens under the pointer.
struct LinkButton: View {
    let title: String
    var color: Color = .white
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(color.opacity(isHovering ? 1 : 0.55))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
    }
}
