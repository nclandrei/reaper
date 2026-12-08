import SwiftUI

/// Context menu items shared by the Orbit, Command, and Pulse panels.
struct GroupMenu: View {
    let group: ProcessGroup
    let onReap: () -> Void

    var body: some View {
        Button("Reap") { onReap() }
        if let main = group.children.first {
            Divider()
            Button("Copy PID (\(main.pid))") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString("\(main.pid)", forType: .string)
            }
        }
    }
}

/// The app icon for a group, or a placeholder for processes that have none.
struct GroupIcon: View {
    let group: ProcessGroup
    let size: CGFloat

    var body: some View {
        if let icon = group.icon {
            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
                .frame(width: size, height: size)
        } else {
            Image(systemName: "gearshape.fill")
                .font(.system(size: size * 0.6))
                .foregroundStyle(.secondary)
                .frame(width: size, height: size)
        }
    }
}
