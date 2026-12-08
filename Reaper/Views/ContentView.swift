import SwiftUI

struct ContentView: View {
    @ObservedObject var viewModel: ProcessListViewModel
    @ObservedObject var settingsViewModel: SettingsViewModel
    @ObservedObject var updaterService: UpdaterService
    @AppStorage(PanelDesign.storageKey) private var designRaw = PanelDesign.standard.rawValue
    @AppStorage(OrbitBubbleStyle.storageKey) private var bubbleStyleRaw = OrbitBubbleStyle.standard.rawValue
    @AppStorage(OrbitBubbleStyle.coachedKey) private var isCoached = false
    @AppStorage(WindowStyle.storageKey) private var windowStyleRaw = WindowStyle.standard.rawValue
    @State private var showSettings = false

    private var design: PanelDesign {
        PanelDesign(rawValue: designRaw) ?? .standard
    }

    /// The window around the Orbit field. A new one draws its own footer and Settings.
    private var window: WindowStyle {
        design == .orbit ? WindowStyle.shown(window: windowStyleRaw, bubble: bubbleStyleRaw) : .today
    }

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch design {
                case .orbit:
                    OrbitPanelView(
                        viewModel: viewModel, openSettings: { showSettings = true },
                        settingsViewModel: settingsViewModel, updaterService: updaterService, showSettings: $showSettings
                    )
                case .pulse:   PulsePanelView(viewModel: viewModel)
                case .heatmap: HeatmapPanelView(viewModel: viewModel)
                }
            }
            .frame(maxHeight: .infinity)

            if window == .today { footer }
        }
        // Under the Settings page, the panel is out of reach of assistive technology too.
        .accessibilityHidden(window != .today && window != .dome && showSettings)
        .overlay {
            // The Dome shows its Settings inside itself.
            if window != .today, window != .dome, showSettings {
                WindowSettings(style: window, viewModel: settingsViewModel, updaterService: updaterService) {
                    showSettings = false
                }
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.16), value: showSettings)
        .frame(width: 420, height: 560)
        .background {
            // Pulse follows the system appearance; the other panels are always dark.
            if design == .pulse {
                Color(nsColor: .windowBackgroundColor)
            } else if window == .dome {
                // The dome draws itself, in a window that is otherwise clear.
                Color.clear
            } else if window != .today {
                window.ground
            } else {
                Rectangle().fill(.ultraThinMaterial)
            }
        }
        .preferredColorScheme(design == .pulse ? nil : .dark)
        .onReceive(NotificationCenter.default.publisher(for: .labSettings)) { _ in
            showSettings.toggle()
        }
        .onChange(of: windowStyleRaw) { showSettings = false }
        .onChange(of: designRaw) {
            // Search and sort belong to the panel that set them.
            viewModel.searchText = ""
            viewModel.sortOrder = .threat
        }
    }

    private var footer: some View {
        HStack(spacing: 6) {
            Button {
                showSettings.toggle()
            } label: {
                Image(systemName: "gear")
                    .font(.system(size: 14))
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .popover(isPresented: $showSettings) {
                SettingsView(viewModel: settingsViewModel, updaterService: updaterService)
            }

            Picker("Panel design", selection: $designRaw) {
                ForEach(PanelDesign.allCases) { design in
                    Text(design.rawValue).tag(design.rawValue)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .controlSize(.small)
            .fixedSize()

            if design == .orbit {
                Picker("Bubble style", selection: $bubbleStyleRaw) {
                    ForEach(OrbitBubbleStyle.allCases) { style in
                        Text(style.rawValue).tag(style.rawValue)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .controlSize(.small)
                .fixedSize()

                if bubbleStyleRaw == OrbitBubbleStyle.critters.rawValue {
                    Button {
                        isCoached = false
                    } label: {
                        Image(systemName: "questionmark.circle")
                            .font(.system(size: 13))
                            .frame(width: 20, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("Label the parts again")
                    .accessibilityLabel("Label the parts again")
                }
            }

            Spacer(minLength: 2)

            Text("\(viewModel.groups.reduce(0) { $0 + $1.children.count }) processes")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)

            Spacer(minLength: 2)

            Button {
                NSApp.terminate(nil)
            } label: {
                Text("Quit Reaper")
                    .font(.system(size: 10, weight: .semibold))
                    .fixedSize()
                    .foregroundStyle(Color.reaperRed)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(Color.reaperRed.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(Color.reaperRed.opacity(0.2), lineWidth: 1)
                    )
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Color.primary.opacity(0.08))
                .frame(height: 1)
        }
    }
}
