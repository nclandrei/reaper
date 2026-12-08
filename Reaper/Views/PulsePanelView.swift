import SwiftUI

/// Pulse: the panel says what is wrong in one sentence and offers the fix as one button.
/// Below it, a stream of who used the CPU recently and a short list you swipe to reap.
struct PulsePanelView: View {
    @ObservedObject var viewModel: ProcessListViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var snoozedID: pid_t?

    private static let runawayCPU = 100.0
    private static let busySystemCPU = 40.0
    private static let rowCount = 6

    private var ranked: [ProcessGroup] {
        viewModel.groups.sorted { $0.totalCPU > $1.totalCPU }
    }

    var body: some View {
        let verdict = self.verdict
        VStack(alignment: .leading, spacing: 0) {
            verdictView(verdict)
                .id(verdict.key)
                .transition(.opacity.combined(with: .offset(y: 6)))
                .padding(.horizontal, 18)
                .padding(.top, 16)
                .padding(.bottom, 10)

            PulseStream(
                layers: streamLayers,
                sampleCount: viewModel.groupHistorySize,
                lastSample: viewModel.lastSample,
                interval: viewModel.refreshInterval,
                animate: !reduceMotion
            )
            .frame(height: 96)
            .background(Color.primary.opacity(0.05))
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .padding(.horizontal, 18)
            .accessibilityLabel("CPU by app over the last \(viewModel.groupHistorySize) samples")

            rows
                .padding(.horizontal, 10)
                .padding(.top, 8)
            Spacer(minLength: 0)
        }
        .animation(.easeOut(duration: 0.25), value: verdict.key)
    }

    // MARK: - Verdict

    private struct Verdict {
        enum Kind: String {
            case runaway = "Runaway process"
            case snoozed = "Snoozed"
            case busy = "Busy"
            case calm = "Calm"
        }

        let kind: Kind
        let subject: ProcessGroup?
        let headline: String
        let detail: String

        var key: String { "\(kind.rawValue)-\(subject?.id ?? 0)" }

        var tone: Color {
            switch kind {
            case .runaway: .red
            case .snoozed, .busy: .orange
            case .calm: .green
            }
        }
    }

    /// Averaged over the last three samples, so one spike does not raise the alarm.
    private func sustainedCPU(_ group: ProcessGroup) -> Double {
        let recent = (viewModel.groupHistory[group.id] ?? []).suffix(3)
        return recent.isEmpty ? group.totalCPU : recent.reduce(0, +) / Double(recent.count)
    }

    private func shortName(_ group: ProcessGroup) -> String {
        group.name.hasPrefix("Google ") ? String(group.name.dropFirst(7)) : group.name
    }

    private var verdict: Verdict {
        let list = ranked
        let system = viewModel.systemStats.totalCPU

        if let hot = list.first(where: { sustainedCPU($0) > Self.runawayCPU }) {
            let usage = "\(Formatters.cpu(hot.totalCPU)) CPU and \(Formatters.memory(hot.totalMemory))"
            if hot.id == snoozedID {
                return Verdict(
                    kind: .snoozed, subject: hot,
                    headline: "Keeping an eye on \(shortName(hot))",
                    detail: "It is still using \(usage)."
                )
            }
            let others = list.reduce(0) { $0 + $1.totalCPU } - hot.totalCPU
            return Verdict(
                kind: .runaway, subject: hot,
                headline: "\(hot.name) is running away",
                detail: "It is using \(usage). Everything else adds up to \(Formatters.cpu(others))."
            )
        }
        if system > Self.busySystemCPU, list.count >= 2 {
            return Verdict(
                kind: .busy, subject: list[0],
                headline: "Busy, but nothing is stuck",
                detail: "\(shortName(list[0])) and \(shortName(list[1])) lead at \(Formatters.cpu(list[0].totalCPU)) and \(Formatters.cpu(list[1].totalCPU))."
            )
        }
        return Verdict(
            kind: .calm, subject: nil,
            headline: "All quiet",
            detail: "\(list.count) apps and processes are sharing \(Formatters.cpu(system)) of the CPU."
        )
    }

    private func verdictView(_ verdict: Verdict) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Circle().fill(verdict.tone).frame(width: 7, height: 7)
                Text(verdict.kind.rawValue)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Text(verdict.headline)
                .font(.system(size: 21, weight: .semibold))
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Text(verdict.detail)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                if let subject = verdict.subject {
                    Button("Reap \(shortName(subject))") { viewModel.killGroup(subject) }
                        .buttonStyle(PillButtonStyle(prominent: verdict.kind == .runaway))
                    if verdict.kind == .runaway {
                        Button("Not now") { snoozedID = subject.id }
                            .buttonStyle(PillButtonStyle(prominent: false))
                    }
                }
            }
            .frame(height: 30)
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Stream

    private var streamLayers: [PulseStream.Layer] {
        let count = viewModel.groupHistorySize
        func samples(_ id: pid_t) -> [Double] {
            let history = (viewModel.groupHistory[id] ?? []).suffix(count)
            return Array(repeating: 0, count: count - history.count) + history
        }
        let byLoad = viewModel.groups
            .map { (group: $0, samples: samples($0.id)) }
            .sorted { $0.samples.reduce(0, +) > $1.samples.reduce(0, +) }

        var layers = byLoad.prefix(5).map {
            PulseStream.Layer(color: IconColor.color(for: $0.group), samples: $0.samples)
        }
        var rest = [Double](repeating: 0, count: count)
        for entry in byLoad.dropFirst(5) {
            for index in 0..<count { rest[index] += entry.samples[index] }
        }
        layers.append(PulseStream.Layer(color: Color.primary.opacity(0.28), samples: rest))
        return layers
    }

    // MARK: - Rows

    private var rows: some View {
        let top = Array(ranked.prefix(Self.rowCount))
        let scale = max(20, top.first?.totalCPU ?? 0)
        return VStack(spacing: 2) {
            ForEach(top) { group in
                PulseRow(
                    group: group,
                    color: IconColor.color(for: group),
                    // Square root, so the runaway does not flatten every other bar.
                    fraction: min(1, max(0.03, (group.totalCPU / scale).squareRoot())),
                    onReap: { viewModel.killGroup(group) }
                )
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: top.map(\.id))
    }
}

// MARK: - Components

private struct PillButtonStyle: ButtonStyle {
    let prominent: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(prominent ? Color(nsColor: .windowBackgroundColor) : Color.primary)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(prominent ? Color.primary : Color.primary.opacity(0.08))
            .clipShape(Capsule())
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

/// Stacked CPU per group. It slides one sample to the left over each refresh interval, so
/// new data arrives from the right edge instead of jumping in.
private struct PulseStream: View {
    struct Layer {
        let color: Color
        let samples: [Double]
    }

    let layers: [Layer]
    let sampleCount: Int
    let lastSample: Date
    let interval: TimeInterval
    let animate: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !animate)) { timeline in
            Canvas { context, size in
                let count = sampleCount
                guard count > 2 else { return }
                let phase = animate ? min(1, max(0, timeline.date.timeIntervalSince(lastSample) / max(interval, 0.1))) : 1
                let step = size.width / CGFloat(count - 2)

                var totals = [Double](repeating: 0, count: count)
                for layer in layers {
                    for index in 0..<count { totals[index] += layer.samples[index] }
                }
                let ceiling = max(40, totals.max() ?? 0) * 1.08
                func point(_ index: Int, _ value: Double) -> CGPoint {
                    CGPoint(x: (CGFloat(index) - CGFloat(phase)) * step, y: size.height * CGFloat(1 - value / ceiling))
                }

                var base = [Double](repeating: 0, count: count)
                for layer in layers {
                    let upper = (0..<count).map { base[$0] + layer.samples[$0] }
                    var path = Path()
                    path.move(to: point(0, upper[0]))
                    for index in 1..<count { path.addLine(to: point(index, upper[index])) }
                    for index in stride(from: count - 1, through: 0, by: -1) { path.addLine(to: point(index, base[index])) }
                    path.closeSubpath()
                    context.fill(path, with: .color(layer.color))
                    base = upper
                }
            }
        }
    }
}

private struct PulseRow: View {
    let group: ProcessGroup
    let color: Color
    let fraction: Double
    let onReap: () -> Void

    @State private var offset: CGFloat = 0
    @State private var isHovering = false

    private static let threshold: CGFloat = -110

    var body: some View {
        ZStack {
            // Revealed as the row is dragged left.
            RoundedRectangle(cornerRadius: 10)
                .fill(Color.red)
                .overlay(alignment: .trailing) {
                    Text(offset < Self.threshold ? "Release to reap" : "Reap")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.trailing, 16)
                }
                .opacity(offset < 0 ? 1 : 0)

            HStack(spacing: 9) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(color)
                    .frame(width: 4, height: 20)
                GroupIcon(group: group, size: 20)
                Text(group.name)
                    .font(.system(size: 13))
                    .lineLimit(1)
                Spacer(minLength: 4)
                Capsule()
                    .fill(Color.primary.opacity(0.08))
                    .frame(width: 64, height: 4)
                    .overlay(alignment: .leading) {
                        Capsule()
                            .fill(color)
                            .frame(width: 64 * fraction, height: 4)
                    }
                Text(Formatters.cpu(group.totalCPU))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .frame(width: 46, alignment: .trailing)
                Button(action: onReap) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(isHovering ? Color.white : Color.secondary)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(isHovering ? Color.red : Color.clear))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .onHover { isHovering = $0 }
                .help("Reap \(group.name)")
                .accessibilityLabel("Reap \(group.name)")
            }
            .padding(.horizontal, 8)
            .frame(height: 40)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .windowBackgroundColor)))
            .offset(x: offset)
        }
        .frame(height: 40)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 6)
                .onChanged { offset = min(0, $0.translation.width) }
                .onEnded { _ in
                    guard offset < Self.threshold else {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { offset = 0 }
                        return
                    }
                    withAnimation(.easeOut(duration: 0.18)) { offset = -460 }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { onReap() }
                    // If the process survives, the row comes back.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { offset = 0 }
                    }
                }
        )
        .contextMenu { GroupMenu(group: group, onReap: onReap) }
    }
}
