import SwiftUI

/// The panel layouts the popover can show. The choice is stored in UserDefaults under
/// `storageKey`, so `-panelDesign Orbit` on the command line also selects one.
enum PanelDesign: String, CaseIterable, Identifiable {
    case orbit = "Orbit"
    case pulse = "Pulse"
    case heatmap = "Heatmap"

    static let storageKey = "panelDesign"
    static let standard: PanelDesign = .orbit

    var id: String { rawValue }
}

extension Color {
    static let reaperRed = Color(red: 1.0, green: 0.09, blue: 0.27)
}
