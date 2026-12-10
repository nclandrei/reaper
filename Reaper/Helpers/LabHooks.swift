import SwiftUI

/// What a preview build adds so its windows can be tried and photographed. None of it runs
/// in the installed app, which has no panel window.
///
/// - A switch between the window styles in the title bar.
/// - `-panelWindowOrigin 40,110` puts the window's top left corner there.
/// - `kill -USR1 <pid>` plays a hover and a reap on the disposable process named by
///   `-labDemoTarget`, and `kill -USR2 <pid>` opens or closes Settings, so neither needs
///   the pointer.
/// - `-labRenderIcons <file.png>` draws the App on Fire menu bar icon large, in each of its states.
/// - `-labBarShot <file.png>` writes what the menu bar item draws to the file every two
///   seconds, for when a menu bar manager keeps the item itself off the screen.
/// - Where the menu bar icon is on screen is written to `/tmp/<bundle id>.status`.
@MainActor
enum LabHooks {
    private static var signals: [DispatchSourceSignal] = []

    /// When the field drew each of its last frames, for `-labFrameLog <file>`.
    private static var frames: [Double] = []
    private static var frameLog: String?
    private static var isLogging = false

    /// Notes that the field is drawing a frame. `kill -INFO <pid>` writes the times of the
    /// frames since the last one, in seconds, to the file `-labFrameLog` names.
    static func frame() {
        if let start = toggledAt {
            let now = CACurrentMediaTime()
            if toggleFrames.isEmpty {
                benchmark(String(format: "%@ first-frame %.1f ms", toggleKind, (now - start) * 1000))
            }
            toggleFrames.append(now)
        }
        guard isLogging else { return }
        frames.append(CACurrentMediaTime())
        if frames.count > 20000 { frames.removeFirst(10000) }
    }

    /// `window` is the preview's own window, when the panel is shown in one.
    static func install(in window: NSWindow?, statusItem: NSStatusItem) {
        let defaults = UserDefaults.standard

        if let window {
            // The Dome's window has no title bar to put a switch in.
            if window.styleMask.contains(.titled) {
                let accessory = NSTitlebarAccessoryViewController()
                let host = NSHostingView(rootView: WindowStyleSwitch())
                host.frame = NSRect(x: 0, y: 0, width: 300, height: 28)
                accessory.view = host
                accessory.layoutAttribute = .trailing
                window.addTitlebarAccessoryViewController(accessory)
            }

            let origin = (defaults.string(forKey: "panelWindowOrigin") ?? "").split(separator: ",").compactMap { Double($0) }
            if origin.count == 2, let screen = NSScreen.screens.first {
                window.setFrameTopLeftPoint(NSPoint(x: origin[0], y: screen.frame.maxY - origin[1]))
            }
        }
        if let path = defaults.string(forKey: "labFrameLog") {
            frameLog = path
            isLogging = true
            on(SIGINFO) {
                let lines = frames.map { String(format: "%.4f", $0) }.joined(separator: "\n")
                frames.removeAll()
                try? (lines + "\n").write(toFile: path, atomically: true, encoding: .utf8)
            }
        }

        if defaults.string(forKey: "labBench") != nil, let bundle = Bundle.main.bundleIdentifier {
            // `<bundle id>.benchToggle` clicks the menu bar icon, as a person would.
            DistributedNotificationCenter.default().addObserver(
                forName: Notification.Name(bundle + ".benchToggle"), object: nil, queue: .main
            ) { _ in
                MainActor.assumeIsolated { toggle(statusItem) }
            }
            // `<bundle id>.benchWatch`, with a name, counts the frames of whatever happens next.
            DistributedNotificationCenter.default().addObserver(
                forName: Notification.Name(bundle + ".benchWatch"), object: nil, queue: .main
            ) { note in
                MainActor.assumeIsolated { measure(note.object as? String ?? "watch", for: 4) {} }
            }
            // `<bundle id>.benchSettings` opens or closes the Dome's Settings.
            DistributedNotificationCenter.default().addObserver(
                forName: Notification.Name(bundle + ".benchSettings"), object: nil, queue: .main
            ) { _ in
                MainActor.assumeIsolated {
                    settingsOpen.toggle()
                    measure(settingsOpen ? "settings-open" : "settings-close") {
                        NotificationCenter.default.post(name: .labSettings, object: nil)
                    }
                }
            }
        }

        on(SIGUSR1) {
            NotificationCenter.default.post(name: .labDemo, object: defaults.string(forKey: "labDemoTarget"))
        }
        on(SIGUSR2) {
            NotificationCenter.default.post(name: .labSettings, object: nil)
        }

        if let path = defaults.string(forKey: "labRenderIcons") {
            renderIcons(to: path)
        }
        if let path = defaults.string(forKey: "labBarShot") {
            Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
                MainActor.assumeIsolated {
                    guard let button = statusItem.button,
                          let shot = button.bitmapImageRepForCachingDisplay(in: button.bounds) else { return }
                    button.cacheDisplay(in: button.bounds, to: shot)
                    try? shot.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            guard let frame = statusItem.button?.window?.frame, let screen = NSScreen.screens.first,
                  let bundle = Bundle.main.bundleIdentifier else { return }
            let line = "\(Int(frame.minX)) \(Int(screen.frame.maxY - frame.maxY)) \(Int(frame.width)) \(Int(frame.height))\n"
            try? line.write(toFile: "/tmp/\(bundle).status", atomically: true, encoding: .utf8)
        }
    }

    // MARK: - Benchmark

    /// The open or close under way, when it was asked for, and the frames the field drew since.
    private static var toggledAt: Double?
    private static var toggleKind = ""
    private static var toggleFrames: [Double] = []
    private static var settingsOpen = false

    /// Appends a line to the file `-labBench` names.
    static func benchmark(_ line: String) {
        guard let path = UserDefaults.standard.string(forKey: "labBench") else { return }
        let data = Data((line + "\n").utf8)
        if let handle = FileHandle(forWritingAtPath: path) {
            handle.seekToEndOfFile()
            handle.write(data)
            handle.closeFile()
        } else {
            FileManager.default.createFile(atPath: path, contents: data)
        }
    }

    /// Seconds since the process started, for the launch lines.
    static func sinceProcessStart() -> Double {
        var info = kinfo_proc(), size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0 else { return -1 }
        let start = info.kp_proc.p_un.__p_starttime
        return Date().timeIntervalSince1970 - (Double(start.tv_sec) + Double(start.tv_usec) / 1e6)
    }

    /// Opens or closes the panel from its menu bar icon, as a click does.
    private static func toggle(_ statusItem: NSStatusItem) {
        let isOpen = NSApp.windows.contains { $0 is DomePanel && $0.isVisible }
        measure(isOpen ? "close" : "open") {
            // The button's action, as a click sends it. `performClick` would first hold the
            // button highlighted for a tenth of a second.
            if let button = statusItem.button { NSApp.sendAction(button.action!, to: button.target, from: button) }
        }
    }

    /// Does `action` and writes how long it held the main thread, how long until what it
    /// changed was on screen, how many frames the display missed over the next `seconds`, and,
    /// for an open, how the field drew its opening.
    private static func measure(_ kind: String, for seconds: Double = 1.5, _ action: () -> Void) {
        let start = CACurrentMediaTime()
        toggledAt = start
        toggleKind = kind
        toggleFrames = []
        ticks = []
        if link == nil, let screen = NSScreen.main {
            let made = screen.displayLink(target: Ticker.shared, selector: #selector(Ticker.tick))
            made.add(to: .main, forMode: .common)
            link = made
        }
        link?.isPaused = false
        action()
        benchmark(String(format: "%@ handler %.1f ms", kind, (CACurrentMediaTime() - start) * 1000))
        // Once this pass of the run loop has committed what changed, after Core Animation's own
        // observer, it is on its way to the screen.
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, false, CFIndex.max) { _, _ in
            MainActor.assumeIsolated {
                benchmark(String(format: "%@ committed %.1f ms", kind, (CACurrentMediaTime() - start) * 1000))
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
            guard toggledAt == start else { return }
            link?.isPaused = true
            // A frame the display showed is a tick of the display link. A late tick is the
            // main thread holding the frames after it.
            let gaps = zip(ticks, ticks.dropFirst()).map { $1 - $0 }
            let sorted = gaps.sorted(), frame = sorted.isEmpty ? 1.0 / 60 : sorted[sorted.count / 2]
            let missed = gaps.reduce(0) { $0 + max(0, Int(($1 / frame).rounded()) - 1) }
            let worst = gaps.indices.max { gaps[$0] < gaps[$1] }
            benchmark(String(
                format: "%@ display missed %d of %d frames | longest stall %.1f ms, ending %.0f ms in",
                kind, missed, Int((CACurrentMediaTime() - start) / frame), (gaps.max() ?? 0) * 1000,
                worst.map { (ticks[$0 + 1] - start) * 1000 } ?? 0
            ))
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + max(3, seconds)) {
            guard toggledAt == start else { return }
            defer { toggledAt = nil }
            guard kind == "open" else { return }
            // The opening runs until the field first comes to rest.
            var times = toggleFrames
            if let rest = times.indices.dropLast().first(where: { times[$0 + 1] - times[$0] >= 0.25 }) {
                times = Array(times[...rest])
            }
            benchmark(String(
                format: "%@ field frames %d | animating for %.0f ms",
                kind, times.count, ((times.last ?? start) - start) * 1000
            ))
        }
    }

    private static var ticks: [Double] = []
    private static var link: CADisplayLink?

    private final class Ticker: NSObject {
        static let shared = Ticker()
        @objc func tick(_ link: CADisplayLink) {
            MainActor.assumeIsolated { LabHooks.ticks.append(CACurrentMediaTime()) }
        }
    }

    private static func on(_ number: Int32, perform: @escaping () -> Void) {
        signal(number, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
        source.setEventHandler(handler: perform)
        source.resume()
        signals.append(source)
    }

    /// The App on Fire icon in each of its states, on a light menu bar and on a dark one,
    /// with the icon of the app that is in front for the one that burns.
    private static func renderIcons(to path: String) {
        let states: [(name: String, fill: Double, level: Double?)] = [
            ("Calm", 0.06, nil), ("Working", 0.45, nil), ("An app warming up", 0.3, 0.7),
            ("A suspect", 0.22, 1), ("A culprit", 0.31, 2),
        ]
        let app = NSWorkspace.shared.frontmostApplication?.icon ?? NSApp.applicationIconImage ?? NSImage()
        let cell = CGSize(width: 150, height: 120)
        let points = CGSize(width: cell.width * CGFloat(states.count), height: cell.height * 2)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(points.width) * 2, pixelsHigh: Int(points.height) * 2,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) else { return }
        rep.size = points
        guard let context = NSGraphicsContext(bitmapImageRep: rep) else { return }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        let bars: [(ground: NSColor, ink: NSColor, isDark: Bool)] = [
            (NSColor(white: 0.93, alpha: 1), NSColor(white: 0.1, alpha: 1), false),
            (NSColor(red: 0.11, green: 0.11, blue: 0.122, alpha: 1), .white, true),
        ]
        let before = MenuBarRenderer.scale
        MenuBarRenderer.scale = 12
        for (row, bar) in bars.enumerated() {
            let y = CGFloat(row) * cell.height
            bar.ground.setFill()
            NSRect(x: 0, y: y, width: points.width, height: cell.height).fill()
            for (column, state) in states.enumerated() {
                let icon = MenuBarRenderer.appOnFire(
                    fill: state.fill, burn: state.level.map { ($0, app) }, isDarkBar: bar.isDark, height: 22
                )
                let box = NSRect(x: CGFloat(column) * cell.width + (cell.width - 54) / 2, y: y + 38, width: 54, height: 66)
                let cg = context.cgContext
                cg.beginTransparencyLayer(auxiliaryInfo: nil)
                icon.draw(in: box)
                if icon.isTemplate {
                    cg.setBlendMode(.sourceAtop)
                    cg.setFillColor(bar.ink.cgColor)
                    cg.fill(box)
                }
                cg.endTransparencyLayer()
                let label = NSAttributedString(string: state.name, attributes: [
                    .font: NSFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: bar.ink.withAlphaComponent(0.6),
                ])
                let size = label.size()
                label.draw(at: NSPoint(x: CGFloat(column) * cell.width + (cell.width - size.width) / 2, y: y + 14))
            }
        }
        MenuBarRenderer.scale = before
        NSGraphicsContext.restoreGraphicsState()
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}

/// The preview's one switch: which window is around the field.
private struct WindowStyleSwitch: View {
    @AppStorage(WindowStyle.storageKey) private var raw = WindowStyle.standard.rawValue

    var body: some View {
        Picker("Window", selection: $raw) {
            ForEach(WindowStyle.allCases) { style in
                Text(style.rawValue).tag(style.rawValue)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .controlSize(.small)
        .padding(.trailing, 8)
        .preferredColorScheme(.dark)
    }
}
