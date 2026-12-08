import SwiftUI

/// The original panel: a thermal overview bar, search, and the eight heaviest groups as tiles.
struct HeatmapPanelView: View {
    @ObservedObject var viewModel: ProcessListViewModel

    var body: some View {
        VStack(spacing: 0) {
            ThermalOverviewBar(
                groups: viewModel.appGroups,
                systemStats: viewModel.systemStats
            )

            // Search
            HStack(spacing: 8) {
                Image(systemName: "thermometer.medium")
                    .foregroundStyle(.white.opacity(0.35))
                    .font(.system(size: 13))
                TextField("Scan for heat...", text: $viewModel.searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))

                Text("/")
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.25))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(.white.opacity(0.06))
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                    .overlay(
                        RoundedRectangle(cornerRadius: 4)
                            .stroke(.white.opacity(0.08), lineWidth: 0.5)
                    )
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(.white.opacity(0.05))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(.white.opacity(0.08), lineWidth: 1)
            )
            .padding(.horizontal, 12)
            .padding(.bottom, 8)

            HeatmapGridView(
                groups: viewModel.appGroups,
                onKill: { viewModel.killProcess(pid: $0) },
                onForceKill: { viewModel.forceKillProcess(pid: $0) },
                onKillGroup: { viewModel.killGroup($0) }
            )
            .padding(.horizontal, 12)

            ThermalLegend()
        }
    }
}
