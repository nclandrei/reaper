import SwiftUI
import KeyboardShortcuts

/// Settings as a page of the window, drawn the way the window around the field is. It has
/// what a person sets: the menu bar icon, the hotkey, how often to refresh, launching at
/// login and updates. The bubble, hold and reap pickers of the old Settings were for
/// choosing a design, and that choice is made.
struct WindowSettings: View {
    let style: WindowStyle
    @ObservedObject var viewModel: SettingsViewModel
    @ObservedObject var updaterService: UpdaterService
    let close: () -> Void
    @AppStorage("menuBarStyle") private var menuBarStyle = MenuBarStyle.appOnFire.rawValue
    @AppStorage(WindowStyle.showsCPUKey) private var showsCPU = false

    private static let intervals: [Double] = [1, 2, 3, 5]

    /// The icons offered, and the stored one when it is another.
    private var icons: [MenuBarStyle] {
        let offered: [MenuBarStyle] = [.appOnFire, .lamp, .skull, .ringGauge]
        guard let stored = MenuBarStyle(rawValue: menuBarStyle), !offered.contains(stored) else { return offered }
        return offered + [stored]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            title
            VStack(spacing: style == .dials ? 10 : 14) {
                group {
                    row("Menu bar icon", isFirst: true) {
                        WordPicker(
                            style: style, options: icons.map { $0 == .ringGauge ? "Ring" : $0.rawValue },
                            selected: icons.firstIndex { $0.rawValue == menuBarStyle } ?? 0
                        ) { menuBarStyle = icons[$0].rawValue }
                    }
                    if [MenuBarStyle.appOnFire, .lamp].map(\.rawValue).contains(menuBarStyle) {
                        row("Show CPU beside it") { toggle($showsCPU) }
                    }
                }
                group {
                    row("Hotkey", isFirst: true) {
                        KeyboardShortcuts.Recorder(for: .togglePanel)
                            .frame(width: 130)
                    }
                    row("Refresh every") {
                        WordPicker(
                            style: style, options: Self.intervals.map { String(format: "%.0f s", $0) },
                            selected: Self.intervals.firstIndex(of: viewModel.refreshInterval) ?? 2
                        ) {
                            viewModel.refreshInterval = Self.intervals[$0]
                            viewModel.saveRefreshInterval()
                        }
                    }
                    row("Launch at login") {
                        toggle(Binding(get: { viewModel.launchAtLogin }, set: { viewModel.setLaunchAtLogin($0) }))
                    }
                }
                group {
                    row("Update automatically", isFirst: true) {
                        toggle(Binding(
                            get: { updaterService.automaticallyChecksForUpdates },
                            set: { updaterService.automaticallyChecksForUpdates = $0 }
                        ))
                    }
                    row(lastChecked, isQuiet: true) {
                        LinkButton(title: "Check now") { updaterService.checkForUpdates() }
                            .disabled(!updaterService.canCheckForUpdates)
                    }
                }
            }
            Spacer(minLength: 0)
            Text("Reaper \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")")
                .font(.system(size: 10))
                .foregroundStyle(.white.opacity(0.3))
                .frame(maxWidth: .infinity, alignment: style == .brief ? .leading : .center)
        }
        .padding(.horizontal, style == .brief ? 16 : style == .open ? 12 : 14)
        .padding(.top, style == .brief ? 14 : 12)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(style.ground)
        .onExitCommand(perform: close)
    }

    private var lastChecked: String {
        updaterService.lastUpdateCheckDate.map {
            "Last checked \($0.formatted(date: .abbreviated, time: .shortened))"
        } ?? "Not checked yet"
    }

    // MARK: - Pieces

    @ViewBuilder
    private var title: some View {
        switch style {
        case .open:
            HStack(spacing: 6) {
                Text("Settings")
                    .font(.system(size: 11, weight: .semibold))
                    .padding(.horizontal, 8)
                    .frame(height: 24)
                    .labelBack()
                Spacer()
                Button(action: close) {
                    Text("Done")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Tone.paperInk)
                        .padding(.horizontal, 10)
                        .frame(height: 24)
                        .labelBack(solid: true)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.bottom, 14)
        case .brief:
            HStack(alignment: .firstTextBaseline) {
                Text("Settings.")
                    .font(.system(size: 19, weight: .semibold))
                Spacer()
                LinkButton(title: "Done", action: close)
            }
            .padding(.bottom, 10)
        default:
            HStack(spacing: 10) {
                LampButton(symbol: "chevron.left", help: "Back", action: close)
                Text("Settings")
                    .font(.system(size: 15, weight: .semibold))
                Spacer()
            }
            .frame(height: 36)
            .padding(.bottom, 8)
        }
    }

    /// Rows that belong together: in one tray for Dials, and a little apart from the next
    /// rows for the others.
    @ViewBuilder
    private func group<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        switch style {
        case .dials:
            VStack(spacing: 0, content: content)
                .padding(.horizontal, 12)
                .background(RoundedRectangle(cornerRadius: 16).fill(.black.opacity(0.22)))
                .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.white.opacity(0.06), lineWidth: 1))
        case .open:
            VStack(spacing: 6, content: content)
        default:
            VStack(spacing: 0, content: content)
        }
    }

    @ViewBuilder
    private func row<Control: View>(
        _ name: String, isFirst: Bool = false, isQuiet: Bool = false, @ViewBuilder control: () -> Control
    ) -> some View {
        let line = HStack(spacing: 8) {
            Text(name)
                .font(.system(size: style == .open ? 11 : 12, weight: style == .open && !isQuiet ? .semibold : .regular))
                .foregroundStyle(isQuiet ? Tone.dim : Tone.text)
                .lineLimit(1)
            Spacer(minLength: 8)
            control()
        }
        switch style {
        case .dials:
            line
                .frame(height: 42)
                .overlay(alignment: .top) {
                    if !isFirst { Rectangle().fill(.white.opacity(0.06)).frame(height: 1) }
                }
        case .open:
            line
                .padding(.horizontal, 10)
                .frame(height: 36)
                .labelBack(radius: 8)
        default:
            line
                .frame(height: 42)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(.white.opacity(0.07)).frame(height: 1)
                }
        }
    }

    @ViewBuilder
    private func toggle(_ isOn: Binding<Bool>) -> some View {
        if style == .dials {
            LampToggle(isOn: isOn)
        } else {
            WordPicker(style: style, options: ["Off", "On"], selected: isOn.wrappedValue ? 1 : 0) {
                isOn.wrappedValue = $0 == 1
            }
        }
    }
}
