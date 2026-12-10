import SwiftUI
import KeyboardShortcuts

// Dome: the window is itself a body, the menu bar icon grown. It has no bars. Its rim is the
// Mac, a ring for CPU and a thinner one for memory, and its top catches fire when an app
// burns. What it has to say is written at its top, and its settings are lamps.

/// The outline of the Dome window, moved in by `inset`. It starts at the top and runs
/// clockwise, so a trimmed stroke fills the way a ring on a body does.
struct DomeShape: Shape {
    var inset: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        Path(DomeGeometry(in: rect.size).path(inset: inset))
    }
}

/// The body of the window: its shadow, its flames, its fill and the two rings on its rim.
/// Only the flames are drawn again and again, on a layer of their own, and only while an
/// app is burning.
struct DomeBackdrop: View {
    /// The worst that any app has burned unattended, as `Burn.level` gives it.
    let fever: Double
    /// Total CPU in percent, and the share of memory in use.
    let cpu: Double
    let memoryShare: Double
    /// Whether the apps are what the window shows. Behind its Settings there is no light.
    let isLit: Bool
    let isHidden: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let slowFrame: TimeInterval = 1.0 / 30

    /// How far the window is into being on fire, 0 to 1, from where a culprit's flames begin.
    private var blaze: Double {
        min(1, max(0, (fever - Burn.flameLevel) / (2 - Burn.flameLevel)))
    }

    var body: some View {
        let tones = OrbitBubblePainter.bodyTones(fever: fever)
        ZStack {
            DomeShape(inset: 2)
                .fill(.black.opacity(0.45))
                .blur(radius: 8)
                .offset(y: 5)
            flames
            DomeShape().fill(LinearGradient(
                colors: [Color(hex: 0x282A32), Color(hex: 0x1B1C21)], startPoint: .top, endPoint: .bottom
            ))
            // A little of the culprit's color, so the whole window warms with it.
            DomeShape().fill(tones.top.opacity(0.05 * min(1, max(0, fever))))
            // Lit behind the apps while the Mac works, as a body is lit behind its icon.
            GeometryReader { geo in
                let shape = DomeGeometry(in: geo.size), radius = min(shape.halfWidth * 0.8, 164)
                Circle()
                    .fill(Color(hex: 0x373941))
                    .frame(width: radius * 2, height: radius * 2)
                    .position(x: shape.center.x, y: shape.fieldCenter.y)
                    .opacity(isLit ? min(1, max(0.15, cpu / 30)) : 0)
            }
            DomeShape(inset: 0.5).stroke(.white.opacity(0.16), lineWidth: 1)
            DomeShape(inset: 6).stroke(.black.opacity(0.25), lineWidth: 4)
            DomeShape(inset: 6)
                .trim(from: 0, to: min(1, max(0.004, cpu / 100)))
                .stroke(tones.ring, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
            DomeShape(inset: 12.5).stroke(.black.opacity(0.25), lineWidth: 2)
            DomeShape(inset: 12.5)
                .trim(from: 0, to: min(1, max(0.004, memoryShare)))
                .stroke(Tone.amber, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        }
        .animation(.easeOut(duration: 0.6), value: cpu)
        .animation(.easeOut(duration: 0.6), value: memoryShare)
        .animation(.easeOut(duration: 0.6), value: fever)
        .animation(.easeOut(duration: 0.18), value: isLit)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// When an app burns, so does the window: the same flames, along its top.
    @ViewBuilder
    private var flames: some View {
        let strength = blaze
        if strength > 0 {
            GeometryReader { geo in
                let shape = DomeGeometry(in: geo.size), height = 15 * CGFloat(strength)
                TimelineView(.animation(minimumInterval: Self.slowFrame, paused: isHidden || reduceMotion)) { timeline in
                    let time = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate
                    Canvas { context, _ in
                        context.fill(Path(shape.flames(height: height, time: time)), with: .linearGradient(
                            Gradient(stops: [
                                .init(color: Color(hex: 0xFFE078).opacity(0.35), location: 0),
                                .init(color: Color(hex: 0xFF9628).opacity(0.9), location: 0.2),
                                .init(color: Color(hex: 0xFF4830).opacity(0.95), location: 1),
                            ]),
                            startPoint: CGPoint(x: 0, y: shape.top - height), endPoint: CGPoint(x: 0, y: shape.top + 80)
                        ))
                    }
                }
                // Only the top of the window burns, so only that much of it is drawn again.
                .frame(height: shape.center.y, alignment: .top)
                .clipped()
            }
            .transition(.opacity)
        }
    }
}

/// What the window says at its top: the Mac's CPU and memory in the colors of the rings
/// they are, and under them the field that finds an app.
struct DomeApex: View {
    let chrome: WindowChrome
    @Binding var query: String
    /// How many apps match what is typed, and the name of the one that is left when the
    /// search has narrowed down to it.
    let matches: Int
    let found: String?
    let isHolding: Bool
    @FocusState.Binding var isFinding: Bool

    var body: some View {
        VStack(spacing: 7) {
            HStack(spacing: 5) {
                Text(Formatters.cpu(chrome.cpu)).fontWeight(.semibold).foregroundStyle(Color(hex: 0xA9D3FF))
                Text("CPU")
                Text("·").foregroundStyle(.white.opacity(0.3))
                Text(chrome.usedGB).fontWeight(.semibold).foregroundStyle(Tone.amber)
                Text("of \(chrome.totalGB)")
            }
            .font(.system(size: 11, design: .monospaced))
            .foregroundStyle(Tone.dim)
            .accessibilityElement(children: .combine)

            ZStack {
                if let freed = chrome.freedLine {
                    Text(freed)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Tone.freed)
                        .frame(height: 26)
                        .transition(.opacity)
                } else {
                    find.transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.16), value: chrome.freedLine)
        }
    }

    /// The find field is a label like the ones the field puts on a body, and it is always
    /// ready: whatever is typed while the window is open goes into it.
    private var find: some View {
        let isActive = !query.isEmpty
        return HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(isActive ? Tone.ring : .white.opacity(0.78))
            TextField("Find an app", text: $query, prompt: Text(""))
                .textFieldStyle(.plain)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Tone.text)
                .focused($isFinding)
                .overlay(alignment: .leading) {
                    if !isActive {
                        Text("Type to find an app")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.white.opacity(0.66))
                            .padding(.leading, 3)
                            .allowsHitTesting(false)
                    }
                }
            if isActive {
                Text(status)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(matches == 0 ? Tone.ember : found != nil ? Tone.text : Tone.dim)
                    .fixedSize()
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.55))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear")
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, isActive ? 7 : 10)
        .frame(width: 222, height: 26)
        .background(Capsule().fill(Tone.ink.opacity(0.94)))
        .overlay(Capsule().strokeBorder(isActive ? Tone.ring.opacity(0.9) : .white.opacity(0.3), lineWidth: isActive ? 1.5 : 1))
        .contentShape(Capsule())
        .onTapGesture { isFinding = true }
        .animation(.easeOut(duration: 0.12), value: isActive)
    }

    private var status: String {
        if matches == 0 { return "no match" }
        if found != nil { return isHolding ? "keep holding ↩" : "hold ↩ to reap" }
        return "\(matches) found"
    }
}

/// Reaper's own lamp, at the foot of the window. It wakes when Settings are open, and stirs
/// under the pointer as a sleeper in the field does.
struct DomeSelfLamp: View {
    let isOn: Bool
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            MiniLamp(size: 30, wake: isOn ? 1 : isHovering ? 0.6 : 0) {
                Image(systemName: isOn ? "xmark" : "gearshape.fill")
                    .font(.system(size: isOn ? 11 : 12, weight: isOn ? .bold : .semibold))
                    .foregroundStyle(.white)
            }
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(isOn ? "Back to the apps" : "Settings")
        .accessibilityLabel(isOn ? "Back to the apps" : "Settings")
    }
}

/// A setting that is a lamp: round and lit when it is on, dim on a flat base when it is
/// off. Under the pointer a sleeper stirs.
struct LampControl<Inner: View>: View {
    var title = ""
    var size: CGFloat = 44
    let isOn: Bool
    var isToggle = true
    let action: () -> Void
    @ViewBuilder var inner: Inner
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                MiniLamp(size: size, wake: isOn ? 1 : isHovering ? 0.5 : 0) { inner }
                if !title.isEmpty {
                    Text(title)
                        .font(.system(size: 10))
                        .foregroundStyle(isOn ? Tone.text.opacity(0.8) : Tone.dim)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(width: 76)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .accessibilityLabel(title)
        .accessibilityAddTraits(isToggle ? .isToggle : [])
        .accessibilityValue(isOn ? "On" : "Off")
    }
}

/// The hotkey, as the keys that make it. A click on them listens for the next shortcut:
/// Escape leaves the hotkey as it was, and Delete takes it away.
struct HotkeyKeys: View {
    @State private var shortcut = KeyboardShortcuts.getShortcut(for: .togglePanel)
    @State private var isRecording = false
    /// The modifiers that are down while it listens.
    @State private var held: NSEvent.ModifierFlags = []
    @State private var monitor: Any?
    @State private var isHovering = false

    private static let modifiers: NSEvent.ModifierFlags = [.control, .option, .shift, .command]

    var body: some View {
        Button(action: { isRecording ? stop() : record() }) {
            VStack(spacing: 4) {
                HStack(spacing: 3) {
                    ForEach(Array(keys.enumerated()), id: \.offset) { _, key in
                        keycap(key)
                    }
                }
                // As tall as the lamps beside it, and as wide a place in their row as one of
                // them has. The keys reach past it on both sides.
                .frame(height: 44)
                .fixedSize()
                .frame(width: 76)
                Text(isRecording ? "Esc to cancel" : "Hotkey")
                    .font(.system(size: 10))
                    .foregroundStyle(isRecording ? Tone.ring : Tone.dim)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .onDisappear(perform: stop)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in stop() }
        .help(isRecording ? "Type the new hotkey. Delete takes it away." : "Change the hotkey")
        .accessibilityLabel("Hotkey")
        .accessibilityValue(isRecording ? "Type the new hotkey" : shortcut?.description ?? "None")
    }

    /// What is written on each key: the hotkey's keys, or while it listens, the modifiers
    /// that are down and a place for the key to come.
    private var keys: [String] {
        if isRecording {
            return held.ks_symbolicRepresentation.map(String.init) + [held.isEmpty ? "Type keys" : "…"]
        }
        guard let shortcut else { return ["Record"] }
        let modifiers = shortcut.modifiers.ks_symbolicRepresentation
        return modifiers.map(String.init) + [String(shortcut.description.dropFirst(modifiers.count))]
    }

    private func keycap(_ key: String) -> some View {
        let tones = OrbitBubblePainter.bodyTones(fever: 0)
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        let isLit = isRecording || isHovering
        return Text(key)
            .font(.system(size: key.count > 1 ? 10 : 12, weight: .semibold))
            .foregroundStyle(.white.opacity(shortcut == nil && !isRecording ? 0.6 : 1))
            .padding(.horizontal, key.count > 1 ? 7 : 0)
            .frame(minWidth: 22, minHeight: 24)
            .background(shape.fill(LinearGradient(
                colors: isLit ? [tones.lit, tones.top] : [tones.top, tones.bottom], startPoint: .top, endPoint: .bottom
            )))
            .overlay(shape.strokeBorder(isRecording ? Tone.ring.opacity(0.9) : Tone.rim, lineWidth: 1))
    }

    private func record() {
        guard monitor == nil else { return }
        isRecording = true
        held = []
        // The hotkey itself can be typed without it doing what it does.
        KeyboardShortcuts.isEnabled = false
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged, .leftMouseDown, .rightMouseDown]) { event in
            switch event.type {
            case .flagsChanged:
                held = event.modifierFlags.intersection(Self.modifiers)
                return event
            case .keyDown:
                take(event)
                return nil
            default:
                // A click anywhere else is the end of it. A click on the keys is the button's.
                if !isHovering { stop() }
                return event
            }
        }
    }

    private func take(_ event: NSEvent) {
        let modifiers = event.modifierFlags.intersection(Self.modifiers)
        if modifiers.isEmpty, event.keyCode == 53 { return stop() }
        if modifiers.isEmpty, event.keyCode == 51 || event.keyCode == 117 {
            KeyboardShortcuts.setShortcut(nil, for: .togglePanel)
            shortcut = nil
            return stop()
        }
        // Shift alone does not make a hotkey that works, and a function key needs no modifier.
        let isFunctionKey = event.specialKey.map {
            (NSEvent.SpecialKey.f1.rawValue...NSEvent.SpecialKey.f35.rawValue).contains($0.rawValue)
        } ?? false
        guard !modifiers.subtracting(.shift).isEmpty || isFunctionKey, let typed = KeyboardShortcuts.Shortcut(event: event) else {
            NSSound.beep()
            return
        }
        KeyboardShortcuts.setShortcut(typed, for: .togglePanel)
        shortcut = typed
        stop()
    }

    private func stop() {
        guard let monitor else { return }
        NSEvent.removeMonitor(monitor)
        self.monitor = nil
        isRecording = false
        held = []
        KeyboardShortcuts.isEnabled = true
    }
}

/// Settings as a field of lamps inside the dome. It has what a person sets: the menu bar
/// icon, how often to refresh, launching at login, updates and the hotkey. Reaper's own
/// lamp is here too, and holding it quits Reaper, as holding an app reaps it.
struct DomeSettings: View {
    @ObservedObject var viewModel: SettingsViewModel
    @ObservedObject var updaterService: UpdaterService
    let holdDuration: TimeInterval
    let relabel: () -> Void
    let close: () -> Void
    @AppStorage("menuBarStyle") private var menuBarStyle = MenuBarStyle.appOnFire.rawValue
    @AppStorage(WindowStyle.showsCPUKey) private var showsCPU = false
    @State private var quitStart: Date?

    private static let intervals: [Double] = [1, 2, 3, 5]
    /// The icons to choose between, drawn once. App on Fire is shown as it is when an app
    /// burns, with Reaper's own icon for the app.
    private static let fireIcon = MenuBarRenderer.appOnFire(
        fill: 0.3, burn: (2, NSApp.applicationIconImage), isDarkBar: true, height: 22
    )
    private static let domeIcon = MenuBarRenderer.dome(fill: 0.3, severity: 0)
    private static let skullIcon = MenuBarRenderer.skull(fill: 0)

    var body: some View {
        VStack(spacing: 20) {
            VStack(spacing: 9) {
                caption("Menu bar icon")
                HStack(alignment: .top, spacing: 6) {
                    icon(.appOnFire, image: Self.fireIcon, isTemplate: false)
                    // The Dome was the icon before App on Fire, and stays for whoever has it.
                    if menuBarStyle == MenuBarStyle.dome.rawValue {
                        icon(.dome, image: Self.domeIcon, isTemplate: true)
                    }
                    icon(.skull, image: Self.skullIcon, isTemplate: false)
                    LampControl(title: "CPU beside it", isOn: showsCPU, action: { showsCPU.toggle() }) {
                        Circle().fill(.white).frame(width: 5, height: 5)
                    }
                }
            }
            VStack(spacing: 9) {
                caption("Refresh every")
                HStack(spacing: 8) {
                    ForEach(Self.intervals, id: \.self) { seconds in
                        LampControl(size: 38, isOn: viewModel.refreshInterval == seconds, isToggle: false, action: {
                            viewModel.refreshInterval = seconds
                            viewModel.saveRefreshInterval()
                        }) {
                            Text(String(format: "%.0f s", seconds))
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.white)
                        }
                        .accessibilityLabel(String(format: "Every %.0f seconds", seconds))
                    }
                }
            }
            VStack(spacing: 14) {
                HStack(alignment: .top, spacing: 6) {
                    LampControl(title: "Launch at login", isOn: viewModel.launchAtLogin, action: {
                        viewModel.setLaunchAtLogin(!viewModel.launchAtLogin)
                    }) { glyph("power") }
                    LampControl(title: "Update automatically", isOn: updaterService.automaticallyChecksForUpdates, action: {
                        updaterService.automaticallyChecksForUpdates.toggle()
                    }) { glyph("arrow.triangle.2.circlepath") }
                    HotkeyKeys()
                }
                HStack(alignment: .top, spacing: 6) {
                    LampControl(title: "Label the parts", size: 34, isOn: false, isToggle: false, action: relabel) {
                        glyph("tag.fill", size: 11)
                    }
                    quit
                    LampControl(title: "Check for updates", size: 34, isOn: false, isToggle: false, action: {
                        updaterService.checkForUpdates()
                    }) { glyph("arrow.down.to.line", size: 11) }
                    .disabled(!updaterService.canCheckForUpdates)
                }
            }
            Text("Reaper \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")")
                .font(.system(size: 10))
                .foregroundStyle(.white.opacity(0.32))
                .padding(.top, 8)
        }
        .onExitCommand(perform: close)
    }

    /// What a lamp does, drawn on it, so the lamps are told apart without their titles.
    private func glyph(_ name: String, size: CGFloat = 13) -> some View {
        Image(systemName: name)
            .font(.system(size: size, weight: .bold))
            .foregroundStyle(.white)
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10))
            .foregroundStyle(Tone.dim)
    }

    private func icon(_ style: MenuBarStyle, image: NSImage, isTemplate: Bool) -> some View {
        LampControl(title: style.rawValue, isOn: menuBarStyle == style.rawValue, isToggle: false, action: {
            menuBarStyle = style.rawValue
        }) {
            Image(nsImage: image)
                .renderingMode(isTemplate ? .template : .original)
                .foregroundStyle(.white)
        }
        .accessibilityAddTraits(menuBarStyle == style.rawValue ? .isSelected : [])
    }

    /// Quitting Reaper is reaping Reaper: its lamp is held until it has turned red.
    private var quit: some View {
        let isHeld = quitStart != nil
        return VStack(spacing: 4) {
            MiniLamp(size: 34, wake: isHeld ? 1 : 0) {
                Image(systemName: "rectangle.portrait.and.arrow.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(isHeld ? Color.white : Tone.ember)
            }
            .overlay {
                Circle()
                    .trim(from: 0, to: isHeld ? 1 : 0)
                    .stroke(Color.reaperRed, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .padding(3)
                    .animation(isHeld ? .linear(duration: holdDuration) : .easeOut(duration: 0.18), value: isHeld)
            }
            Text(isHeld ? "Keep holding" : "Hold to quit Reaper")
                .font(.system(size: 10))
                .foregroundStyle(isHeld ? Tone.ember : Tone.dim)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: 76)
        }
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    guard quitStart == nil else { return }
                    let start = Date()
                    quitStart = start
                    DispatchQueue.main.asyncAfter(deadline: .now() + holdDuration) {
                        if quitStart == start { NSApp.terminate(nil) }
                    }
                }
                .onEnded { _ in quitStart = nil }
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Quit Reaper")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { NSApp.terminate(nil) }
    }
}

/// The keys the Dome window answers to wherever the focus is. The panel offers each key
/// press here, on the main thread, before anything else gets it.
final class PanelKeys {
    static let shared = PanelKeys()

    /// Takes a key event, and returns whether that was the end of it.
    var handler: ((NSEvent) -> Bool)?
}

extension Notification.Name {
    /// The panel is asked to close, as Escape does once there is nothing left to clear.
    static let panelClose = Notification.Name((Bundle.main.bundleIdentifier ?? "reaper") + ".panelClose")
}
