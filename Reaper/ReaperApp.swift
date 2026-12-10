import SwiftUI
import KeyboardShortcuts
import ServiceManagement

@main
struct ReaperApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        // Empty scene — status item is managed by AppDelegate
        Settings { EmptyView() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private var statusItem: NSStatusItem!
    private var popover: NSPopover!
    private var viewModel = ProcessListViewModel()
    private let updaterService = UpdaterService()
    private var eventMonitor: Any?
    /// The panel as a window that stays open, for preview builds: `-panelWindow YES`.
    private var panelWindow: NSWindow?
    /// The Dome window, which takes the popover's place, and whether it is a preview's that
    /// stays open while other apps are used.
    private var domePanel: DomePanel?
    private var domeStaysOpen = false

    @AppStorage("menuBarStyle") var menuBarStyleRaw: String = MenuBarStyle.appOnFire.rawValue

    private let settingsViewModel = SettingsViewModel()

    func applicationDidFinishLaunching(_ notification: Notification) {
        LabHooks.benchmark(String(format: "launch did-finish-launching %.1f ms", LabHooks.sinceProcessStart() * 1000))
        // Enable launch at login on first install
        settingsViewModel.enableLaunchAtLoginOnFirstLaunch()

        // Status item
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.action = #selector(togglePopover)
            button.target = self
        }

        // Popover
        popover = NSPopover()
        popover.contentSize = NSSize(width: 420, height: 580)
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
        let content = NSHostingController(rootView: ContentView(viewModel: viewModel, settingsViewModel: settingsViewModel, updaterService: updaterService))
        if usesDome {
            makeDome(content, staysOpen: UserDefaults.standard.bool(forKey: "panelWindow"))
        } else {
            popover.contentViewController = content
        }

        // Hotkey. A preview build that runs next to the installed app leaves the global
        // hotkey to it: `-noGlobalHotkey YES`.
        if UserDefaults.standard.bool(forKey: "noGlobalHotkey") {
            KeyboardShortcuts.setShortcut(nil, for: .togglePanel)
        } else {
            KeyboardShortcuts.reset(.togglePanel)
            KeyboardShortcuts.onKeyUp(for: .togglePanel) { [weak self] in
                self?.togglePopover()
            }
        }

        // Close popover when clicking outside
        eventMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            if self?.popover.isShown == true {
                self?.popover.performClose(nil)
            }
            if self?.domeStaysOpen == false { self?.closeDome() }
        }
        // The Dome closes as the popover does: on Escape, and when another app comes forward.
        for name in [Notification.Name.panelClose, NSApplication.didResignActiveNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    if self?.domeStaysOpen == false { self?.closeDome() }
                }
            }
        }

        // Update label on timer
        updateLabel()
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            DispatchQueue.main.async { self?.updateLabel() }
        }

        // A preview build shows the panel in a window that stays open while other apps are
        // used, and does not take the focus when it launches: `-panelWindow YES`.
        if domePanel == nil, UserDefaults.standard.bool(forKey: "panelWindow") {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 420, height: 560),
                styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView], backing: .buffered, defer: false
            )
            window.title = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Reaper"
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.isMovableByWindowBackground = false
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: .darkAqua)
            window.backgroundColor = NSColor(Tone.ground)
            // Screenshot scripts keep it behind the other windows instead: `-panelWindowBehind YES`.
            let staysBehind = UserDefaults.standard.bool(forKey: "panelWindowBehind")
            window.level = staysBehind ? .normal : .floating
            window.contentViewController = popover.contentViewController
            if !window.setFrameUsingName("panelWindow") { window.center() }
            window.setFrameAutosaveName("panelWindow")
            LabHooks.install(in: window, statusItem: statusItem)
            if staysBehind { window.orderBack(nil) } else { window.orderFrontRegardless() }
            panelWindow = window
        }

        // Lets scripts and screenshots show the panel without a click: `-openPanelOnLaunch YES`.
        if panelWindow == nil, !domeStaysOpen, UserDefaults.standard.bool(forKey: "openPanelOnLaunch") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                self?.togglePopover()
            }
        }
        if domePanel != nil, !domeStaysOpen {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.prewarmDome() }
        }
        LabHooks.benchmark(String(format: "launch ready %.1f ms", LabHooks.sinceProcessStart() * 1000))
        // The first pass of the run loop after launching, when the menu bar icon is on screen.
        DispatchQueue.main.async {
            LabHooks.benchmark(String(format: "launch idle %.1f ms", LabHooks.sinceProcessStart() * 1000))
        }
    }

    /// Whether the stored choices show the Dome window, which is not a popover.
    private var usesDome: Bool {
        let defaults = UserDefaults.standard
        let design = PanelDesign(rawValue: defaults.string(forKey: PanelDesign.storageKey) ?? "") ?? .standard
        return design == .orbit && WindowStyle.shown(
            window: defaults.string(forKey: WindowStyle.storageKey) ?? WindowStyle.standard.rawValue,
            bubble: defaults.string(forKey: OrbitBubbleStyle.storageKey) ?? OrbitBubbleStyle.standard.rawValue
        ) == .dome
    }

    /// The Dome window has no frame and no background: the dome draws itself, with its
    /// shadow and its flames, in a window that is otherwise clear.
    private func makeDome(_ content: NSViewController, staysOpen: Bool) {
        let panel = DomePanel(
            contentRect: NSRect(origin: .zero, size: DomeGeometry.window),
            styleMask: [.borderless], backing: .buffered, defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        // Said outright, so the window server stops deciding by what is drawn under the
        // pointer: left to itself it sends clicks on the field to the app behind.
        panel.ignoresMouseEvents = false
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.contentViewController = content
        panel.setContentSize(DomeGeometry.window)
        domePanel = panel
        domeStaysOpen = staysOpen
        if staysOpen {
            // Screenshot scripts keep it behind the other windows: `-panelWindowBehind YES`.
            let staysBehind = UserDefaults.standard.bool(forKey: "panelWindowBehind")
            panel.level = staysBehind ? .normal : .floating
            if !panel.setFrameUsingName("domePanel") { panel.center() }
            panel.setFrameAutosaveName("domePanel")
            LabHooks.install(in: panel, statusItem: statusItem)
            if staysBehind { panel.orderBack(nil) } else { panel.orderFrontRegardless() }
        } else {
            panel.level = .popUpMenu
            panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            // Closed, it draws nothing.
            viewModel.isPanelHidden = true
            // A preview that is tried as the installed app is, under its menu bar icon.
            if UserDefaults.standard.string(forKey: "labFrameLog") != nil || UserDefaults.standard.string(forKey: "labBench") != nil {
                LabHooks.install(in: nil, statusItem: statusItem)
            }
        }
    }

    /// Draws the closed Dome once, out of sight, soon after launch. The first frame a window
    /// draws costs several times what the ones after it do, and that is better spent now
    /// than when the menu bar icon is clicked.
    private func prewarmDome() {
        guard let domePanel, !domePanel.isVisible else { return }
        domePanel.alphaValue = 0
        domePanel.ignoresMouseEvents = true
        viewModel.isPanelHidden = false
        domePanel.orderFrontRegardless()
        // A window nobody can see is not drawn unless it is asked to be.
        domePanel.contentView?.layoutSubtreeIfNeeded()
        domePanel.displayIfNeeded()
        // Long enough for the field to draw its first few frames.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self, let domePanel = self.domePanel, domePanel.alphaValue == 0 else { return }
            domePanel.orderOut(nil)
            self.restoreDome()
            self.viewModel.isPanelHidden = true
        }
    }

    /// Visible and taking clicks again, as a window that was drawn out of sight was not.
    private func restoreDome() {
        domePanel?.alphaValue = 1
        domePanel?.ignoresMouseEvents = false
    }

    private func openDome() {
        guard let domePanel else { return }
        restoreDome()
        // Under the menu bar icon it grew from, and inside the screen.
        if !domeStaysOpen, let bar = statusItem.button?.window, let screen = bar.screen ?? NSScreen.main {
            let size = domePanel.frame.size, area = screen.visibleFrame
            let x = min(max(area.minX + 4, bar.frame.midX - size.width / 2), area.maxX - size.width - 4)
            domePanel.setFrameTopLeftPoint(NSPoint(x: x, y: bar.frame.minY + 6))
        }
        viewModel.isPanelHidden = false
        domePanel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func closeDome() {
        guard let domePanel, domePanel.isVisible else { return }
        domePanel.orderOut(nil)
        viewModel.isPanelHidden = true
    }

    @objc func togglePopover() {
        guard let button = statusItem.button else { return }
        if let domePanel {
            // While it is being drawn out of sight it is not open.
            if domePanel.isVisible, domePanel.alphaValue > 0 { closeDome() } else { openDome() }
        } else if let panelWindow {
            if panelWindow.isVisible {
                panelWindow.orderOut(nil)
                viewModel.isPanelHidden = true
            } else {
                viewModel.isPanelHidden = false
                panelWindow.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
            }
        } else if popover.isShown {
            popover.performClose(nil)
        } else {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            NSApp.activate(ignoringOtherApps: true)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    // The popover keeps its views after it closes, and SwiftUI goes on running their
    // timelines, so the panel is told when it is out of sight.
    func popoverWillShow(_ notification: Notification) {
        viewModel.isPanelHidden = false
    }

    func popoverDidClose(_ notification: Notification) {
        viewModel.isPanelHidden = true
    }

    /// What the menu bar icon was last drawn for.
    private struct ShownLabel: Equatable {
        let style: MenuBarStyle
        let cpu: Double
        let sample: Int
        let showsCPU: Bool
        /// A menu bar is dark or light by the picture behind it, which can change.
        let isDarkBar: Bool
    }

    private var shownLabel: ShownLabel?

    private func updateLabel() {
        guard let button = statusItem.button else { return }

        let style = MenuBarStyle(rawValue: menuBarStyleRaw) ?? .skull
        let stats = viewModel.systemStats
        let fill = min(1, max(0, stats.totalCPU / 100.0))
        // The timer ticks every second and a sample comes every few. Between samples the
        // icon would be drawn again the same, and the menu bar would draw it again too.
        let label = ShownLabel(
            style: style, cpu: stats.totalCPU, sample: viewModel.sampleCount,
            showsCPU: UserDefaults.standard.bool(forKey: WindowStyle.showsCPUKey),
            isDarkBar: button.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        )
        guard label != shownLabel else { return }
        shownLabel = label

        switch style {
        case .skull:      button.image = MenuBarRenderer.skull(fill: fill)
        case .lamp:
            let severity = viewModel.burns.values.map(\.severity.rawValue).max() ?? 0
            button.image = MenuBarRenderer.lamp(fill: fill, severity: severity)
        case .dome:
            let severity = viewModel.burns.values.map(\.severity.rawValue).max() ?? 0
            button.image = MenuBarRenderer.dome(fill: fill, severity: severity)
        case .appOnFire:
            button.image = MenuBarRenderer.appOnFire(
                fill: fill, burn: viewModel.worstBurn, isDarkBar: label.isDarkBar, height: NSStatusBar.system.thickness
            )
        case .pillBar:    button.image = MenuBarRenderer.pillBar(fill: fill)
        case .segments:   button.image = MenuBarRenderer.segments(fill: fill)
        case .thinLine:   button.image = MenuBarRenderer.thinLine(fill: fill)
        case .ringGauge:  button.image = MenuBarRenderer.ringGauge(fill: fill)
        case .battery:    button.image = MenuBarRenderer.battery(fill: fill)
        case .dots:       button.image = MenuBarRenderer.dots(fill: fill)
        case .miniBars:   button.image = MenuBarRenderer.miniBars(samples: viewModel.cpuHistory)
        case .dualStack:  button.image = MenuBarRenderer.dualStack(cpu: fill, mem: 0)
        case .textOnly:   button.image = nil
        }

        // The skull shows no text, and the lamp only when asked. The others show CPU%.
        if style == .skull || ((style == .lamp || style == .dome || style == .appOnFire) && !label.showsCPU) {
            button.title = ""
        } else if style == .textOnly {
            button.title = "\(Int(stats.totalCPU))%"
        } else {
            button.title = " \(Int(stats.totalCPU))%"
        }

        button.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .medium)
        button.imagePosition = .imageLeading
    }
}

/// The Dome's window. It has no title bar, and it still takes the keyboard. Each key press
/// is offered to the panel first, so Escape and Return work wherever the focus is.
final class DomePanel: NSPanel {
    override var canBecomeKey: Bool { true }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown || event.type == .keyUp, PanelKeys.shared.handler?(event) == true { return }
        // The window is a rectangle and the dome is not: a click in a clear corner is a
        // click outside, which closes the window as a click on another app does.
        if event.type == .leftMouseDown || event.type == .rightMouseDown {
            let point = CGPoint(x: event.locationInWindow.x, y: frame.height - event.locationInWindow.y)
            if !DomeGeometry(in: frame.size).path().contains(point) {
                NotificationCenter.default.post(name: .panelClose, object: nil)
                return
            }
        }
        super.sendEvent(event)
    }
}
