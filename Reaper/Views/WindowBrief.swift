import SwiftUI

// Brief: the window says what is wrong in a sentence, and what to do about it is a button
// as wide as the window. There are no gauges and no boxes; the field is the only picture.

struct BriefHeader: View {
    let chrome: WindowChrome
    @Binding var query: String

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            sentence
                .font(.system(size: 19, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(Formatters.cpu(chrome.cpu)) CPU · \(chrome.usedGB) of \(chrome.totalGB)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Tone.dim)
                    .fixedSize()
                Spacer(minLength: 8)
                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.white.opacity(0.36))
                    TextField("Find a process", text: $query)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11))
                }
                .frame(width: 120)
                .padding(.bottom, 4)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(.white.opacity(0.14)).frame(height: 1)
                }
            }
        }
        .animation(.easeOut(duration: 0.2), value: chrome.freedLine)
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 4)
    }

    private var sentence: Text {
        if let freed = chrome.freedLine {
            return Text(freed + ".").foregroundColor(Tone.freed)
        }
        guard let worst = chrome.burning.first else {
            if let warming = chrome.warming {
                return Text(warming).foregroundColor(Tone.amber) + Text(" is warming up.")
            }
            return Text("Nothing is burning.")
        }
        if chrome.burning.count == 1 {
            return Text(worst.name).foregroundColor(Tone.ember) + Text(" is burning \(Self.cores(worst.cores)).")
        }
        let total = chrome.burning.reduce(0) { $0 + $1.cores }
        return Text("\(chrome.burning.count) apps").foregroundColor(Tone.ember) + Text(" are burning \(Self.cores(total)).")
    }

    private static func cores(_ cores: Double) -> String {
        abs(cores - 1) < 0.05 ? "a core" : String(format: "%.1f cores", cores)
    }
}

struct BriefDetail: View {
    let chrome: WindowChrome

    var body: some View {
        VStack(spacing: 8) {
            if let focus = chrome.focus {
                HStack(spacing: 8) {
                    GroupIcon(group: focus.group, size: 20)
                        .saturation(focus.wasReaped ? 0 : 1)
                    Text(focus.title)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                        .layoutPriority(1)
                    Spacer(minLength: 8)
                    // What a reap gave back is the headline, and is not said twice.
                    if !focus.wasReaped {
                        Text(focus.line)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(Tone.dim)
                            .lineLimit(1)
                            .truncationMode(.head)
                    }
                }
                .id(focus.id)
                .transition(.opacity)
                if focus.canHold {
                    // The button is plain for an app that is doing no harm, and stands out for one that burns.
                    let isBurning = focus.fever >= 1 || focus.isHeld
                    HoldButton(
                        chrome: chrome, focus: focus, shape: AnyShape(RoundedRectangle(cornerRadius: 9)),
                        rest: .white.opacity(isBurning ? 0.12 : 0.05)
                    ) { isHeld in
                        Text(isHeld ? "Keep holding" : "Hold to reap \(focus.group.name)")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white.opacity(isBurning ? 1 : 0.6))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .padding(.horizontal, 12)
                            .frame(maxWidth: .infinity)
                            .frame(height: 34)
                    }
                } else {
                    Text(focus.wasReaped ? "Gone" : focus.hint)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.36))
                        .frame(maxWidth: .infinity)
                        .frame(height: 34)
                        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(.white.opacity(0.08), lineWidth: 1))
                }
            } else {
                Text("Nothing left to reap")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Tone.dim)
                    .frame(maxWidth: .infinity)
                    .frame(height: 62)
            }
        }
        .animation(.easeOut(duration: 0.14), value: chrome.focus?.id)
        .padding(.horizontal, 16)
        .padding(.top, 6)
    }
}

struct BriefFooter: View {
    let chrome: WindowChrome

    var body: some View {
        HStack(spacing: 14) {
            LinkButton(title: "Settings", action: chrome.openSettings)
            LinkButton(title: "Label the parts", action: chrome.relabel)
            Spacer(minLength: 4)
            Text("\(chrome.processCount) processes")
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.3))
                .fixedSize()
            Spacer(minLength: 4)
            LinkButton(title: "Quit Reaper", action: chrome.quit)
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 12)
    }
}
