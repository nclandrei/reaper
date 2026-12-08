import SwiftUI

// Dials: everything around the field is a small body like the ones in it. The totals are
// two bodies whose rings fill, the focused app sits in a tray as a body of its own, and
// the footer's buttons are sleepers that wake under the pointer.

struct DialsHeader: View {
    let chrome: WindowChrome
    @Binding var query: String

    var body: some View {
        HStack(spacing: 14) {
            dial("cpu", laps: chrome.cpu / 100, ring: nil, value: Formatters.cpu(chrome.cpu), label: "CPU", freed: chrome.freedCPU)
            dial(
                "memorychip", laps: chrome.memoryShare, ring: Tone.amber,
                value: chrome.usedGB, label: "of \(chrome.totalGB)", freed: chrome.freedMemory
            )
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.36))
                TextField("Find a process", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
            }
            .padding(.horizontal, 11)
            .frame(minWidth: 90, maxWidth: 170)
            .frame(height: 30)
            .background(Capsule().fill(.black.opacity(0.22)))
            .overlay(Capsule().strokeBorder(.white.opacity(0.08), lineWidth: 1))
        }
        .animation(.easeOut(duration: 0.2), value: chrome.freedCPU)
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 6)
    }

    private func dial(_ symbol: String, laps: Double, ring: Color?, value: String, label: String, freed: String?) -> some View {
        HStack(spacing: 8) {
            MiniLamp(size: 36, laps: laps, ring: ring) {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
            }
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(value)
                        .font(.system(size: 15, weight: .semibold, design: .monospaced))
                        .fixedSize()
                    if let freed {
                        Text(freed)
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Tone.freed)
                            .fixedSize()
                            .transition(.opacity)
                    }
                }
                Text(label)
                    .font(.system(size: 10))
                    .foregroundStyle(Tone.dim)
                    .fixedSize()
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct DialsDetail: View {
    let chrome: WindowChrome

    var body: some View {
        ZStack {
            if let focus = chrome.focus {
                HStack(spacing: 10) {
                    MiniLamp(
                        size: 38, fever: focus.wasReaped ? 0 : focus.fever,
                        wake: focus.wasReaped ? 0 : focus.isAwake || focus.isHeld ? 1 : 0,
                        laps: focus.wasReaped ? nil : focus.cpu / 100
                    ) {
                        GroupIcon(group: focus.group, size: 20)
                            .saturation(focus.wasReaped ? 0 : 1)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(focus.title)
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                        Text(focus.line)
                            .font(.system(size: 10.5).monospacedDigit())
                            .foregroundStyle(focus.wasReaped ? Tone.freed : Tone.dim)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                    Spacer(minLength: 6)
                    if focus.canHold {
                        HoldButton(chrome: chrome, focus: focus, shape: AnyShape(Capsule())) { isHeld in
                            Text(isHeld ? "Keep holding" : "Hold to reap")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(minWidth: 72)
                                .padding(.horizontal, 12)
                                .frame(height: 28)
                        }
                        .overlay(Capsule().strokeBorder(Tone.rim, lineWidth: 1))
                    } else if !focus.wasReaped {
                        Text(focus.hint)
                            .font(.system(size: 10))
                            .foregroundStyle(Tone.dim)
                            .fixedSize()
                    }
                }
                .id(focus.id)
                .transition(.opacity)
            } else {
                Text("Nothing left to reap")
                    .font(.system(size: 11))
                    .foregroundStyle(Tone.dim)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .animation(.easeOut(duration: 0.14), value: chrome.focus?.id)
        .padding(.horizontal, 10)
        .frame(height: 54)
        .background(RoundedRectangle(cornerRadius: 16).fill(.black.opacity(0.22)))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.white.opacity(0.06), lineWidth: 1))
        .padding(.horizontal, 10)
    }
}

struct DialsFooter: View {
    let chrome: WindowChrome

    var body: some View {
        HStack(spacing: 8) {
            LampButton(symbol: "gearshape.fill", help: "Settings", action: chrome.openSettings)
            LampButton(symbol: "questionmark", help: "Label the parts again", action: chrome.relabel)
            Spacer(minLength: 4)
            Text("\(chrome.processCount) processes")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.36))
                .fixedSize()
            Spacer(minLength: 4)
            LinkButton(title: "Quit Reaper", action: chrome.quit)
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .padding(.bottom, 10)
    }
}

/// A footer button that is a sleeper: it wakes under the pointer.
struct LampButton: View {
    let symbol: String
    let help: String
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            MiniLamp(size: 26, wake: isHovering ? 1 : 0) {
                Image(systemName: symbol)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}
