import SwiftUI

/// What a preview build adds so its windows can be tried and photographed. None of it runs
/// in the installed app, which has no panel window.
///
/// - A switch between the window styles in the title bar.
/// - `-panelWindowOrigin 40,110` puts the window's top left corner there.
/// - `kill -USR1 <pid>` plays a hover and a reap on the disposable process named by
///   `-labDemoTarget`, and `kill -USR2 <pid>` opens or closes Settings, so neither needs
///   the pointer.
/// - `-labRenderIcons <file.png>` draws the Lamp menu bar icon large, in each of its states.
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

        on(SIGUSR1) {
            NotificationCenter.default.post(name: .labDemo, object: defaults.string(forKey: "labDemoTarget"))
        }
        on(SIGUSR2) {
            NotificationCenter.default.post(name: .labSettings, object: nil)
        }

        if let path = defaults.string(forKey: "labRenderIcons") {
            renderIcons(to: path)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            guard let frame = statusItem.button?.window?.frame, let screen = NSScreen.screens.first,
                  let bundle = Bundle.main.bundleIdentifier else { return }
            let line = "\(Int(frame.minX)) \(Int(screen.frame.maxY - frame.maxY)) \(Int(frame.width)) \(Int(frame.height))\n"
            try? line.write(toFile: "/tmp/\(bundle).status", atomically: true, encoding: .utf8)
        }
    }

    private static func on(_ number: Int32, perform: @escaping () -> Void) {
        signal(number, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
        source.setEventHandler(handler: perform)
        source.resume()
        signals.append(source)
    }

    /// The Lamp icon in its four states, on a dark menu bar and on a light one.
    private static func renderIcons(to path: String) {
        let states: [(name: String, fill: Double, severity: Int)] = [
            ("Calm", 0.06, 0), ("Working", 0.45, 0), ("An app warming up", 0.55, 1), ("An app burning", 0.8, 2),
        ]
        let before = MenuBarRenderer.scale
        MenuBarRenderer.scale = 12
        let icons = states.map { MenuBarRenderer.lamp(fill: $0.fill, severity: $0.severity) }
        MenuBarRenderer.scale = before

        let cell = CGSize(width: 170, height: 110), points = CGSize(width: cell.width * 4, height: cell.height * 2)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(points.width) * 2, pixelsHigh: Int(points.height) * 2,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) else { return }
        rep.size = points
        guard let context = NSGraphicsContext(bitmapImageRep: rep) else { return }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        let bars: [(ground: NSColor, ink: NSColor)] = [
            (NSColor(white: 0.93, alpha: 1), NSColor(white: 0.1, alpha: 1)),
            (NSColor(red: 0.11, green: 0.11, blue: 0.122, alpha: 1), .white),
        ]
        for (row, bar) in bars.enumerated() {
            let y = CGFloat(row) * cell.height
            bar.ground.setFill()
            NSRect(x: 0, y: y, width: points.width, height: cell.height).fill()
            for (column, icon) in icons.enumerated() {
                let box = NSRect(x: CGFloat(column) * cell.width + (cell.width - 54) / 2, y: y + 38, width: 54, height: 54)
                let cg = context.cgContext
                cg.beginTransparencyLayer(auxiliaryInfo: nil)
                icon.draw(in: box)
                if icon.isTemplate {
                    cg.setBlendMode(.sourceAtop)
                    cg.setFillColor(bar.ink.cgColor)
                    cg.fill(box)
                }
                cg.endTransparencyLayer()
                let label = NSAttributedString(string: states[column].name, attributes: [
                    .font: NSFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: bar.ink.withAlphaComponent(0.6),
                ])
                let size = label.size()
                label.draw(at: NSPoint(x: CGFloat(column) * cell.width + (cell.width - size.width) / 2, y: y + 14))
            }
        }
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
