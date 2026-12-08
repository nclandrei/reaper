import SwiftUI

// Open: the window has no bars. Everything around the field is a label like the ones the
// field itself puts on a body: dark with a thin light edge, and light for the thing to do.

struct OpenTop: View {
    let chrome: WindowChrome
    @Binding var query: String

    var body: some View {
        HStack(spacing: 6) {
            chip("CPU", Formatters.cpu(chrome.cpu), freed: chrome.freedCPU)
            chip("Memory", "\(chrome.usedGB) / \(chrome.totalGB)", freed: chrome.freedMemory)
            Spacer(minLength: 6)
            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.5))
                TextField("Find", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11))
            }
            .padding(.horizontal, 8)
            .frame(minWidth: 70, maxWidth: 130)
            .frame(height: 24)
            .labelBack()
        }
        .animation(.easeOut(duration: 0.2), value: chrome.freedCPU)
        .padding(.horizontal, 12)
        .padding(.top, 12)
        .padding(.bottom, 4)
    }

    private func chip(_ key: String, _ value: String, freed: String?) -> some View {
        HStack(spacing: 5) {
            Text(key)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white)
            Text(value)
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.66))
            if let freed {
                Text(freed)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Tone.freed)
                    .transition(.opacity)
            }
        }
        .fixedSize()
        .padding(.horizontal, 8)
        .frame(height: 24)
        .labelBack()
        .accessibilityElement(children: .combine)
    }
}

struct OpenBottom: View {
    let chrome: WindowChrome

    var body: some View {
        VStack(spacing: 8) {
            card
            HStack(spacing: 6) {
                tool("gearshape", help: "Settings", action: chrome.openSettings)
                tool("questionmark", help: "Label the parts again", action: chrome.relabel)
                Spacer(minLength: 4)
                Text("\(chrome.processCount) processes")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.36))
                    .fixedSize()
                Spacer(minLength: 4)
                Button(action: chrome.quit) {
                    Text("Quit Reaper")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.66))
                        .padding(.horizontal, 8)
                        .frame(height: 22)
                        .labelBack(radius: 6)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 4)
        .padding(.bottom, 12)
    }

    private var card: some View {
        let focus = chrome.focus
        let isCulprit = (focus?.fever ?? 0) >= 1.5 && focus?.wasReaped == false
        return ZStack {
            if let focus {
                HStack(spacing: 10) {
                    GroupIcon(group: focus.group, size: 26)
                        .saturation(focus.wasReaped ? 0 : 1)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(focus.title)
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                        Text(focus.line)
                            .font(.system(size: 10))
                            .foregroundStyle(focus.wasReaped ? Tone.freed : .white.opacity(0.66))
                            .lineLimit(1)
                    }
                    Spacer(minLength: 6)
                    if focus.canHold {
                        // Light for the thing to do. Held, it turns dark, so the red that fills it
                        // and the writing on it both read.
                        HoldButton(chrome: chrome, focus: focus, rest: focus.isHeld ? Tone.paperInk : Tone.paper) { isHeld in
                            HStack(spacing: 4) {
                                Text(isHeld ? "Keep" : "Hold")
                                    .font(.system(size: 11, weight: .semibold))
                                Text(isHeld ? "holding" : "to reap")
                                    .font(.system(size: 11))
                                    .opacity(isHeld ? 1 : 0.72)
                            }
                            .foregroundStyle(isHeld ? Color.white : Tone.paperInk)
                            .fixedSize()
                            .padding(.horizontal, 10)
                            .frame(height: 26)
                        }
                    } else if !focus.wasReaped {
                        Text(focus.hint)
                            .font(.system(size: 10))
                            .foregroundStyle(.white.opacity(0.66))
                            .fixedSize()
                    }
                }
                .id(focus.id)
                .transition(.opacity)
            } else {
                Text("Nothing left to reap")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.66))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .animation(.easeOut(duration: 0.14), value: focus?.id)
        .padding(.horizontal, 10)
        .frame(height: 48)
        .labelBack(radius: 10, edge: isCulprit ? Tone.ember.opacity(0.7) : Tone.labelRim)
    }

    private func tool(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white.opacity(0.66))
                .frame(width: 24, height: 22)
                .labelBack(radius: 6)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }
}
