import SwiftUI

/// What the window around the Orbit field looks like: its totals, search, detail bar,
/// footer, Settings and menu bar icon. The choice is stored in UserDefaults under
/// `storageKey`, so `-windowStyle Dials` on the command line also selects one.
enum WindowStyle: String, CaseIterable, Identifiable {
    /// The window as it shipped before the Lamp field.
    case today = "Today"
    /// Every control is a small body: totals are dials with rings, toggles are lamps.
    case dials = "Dials"
    /// The field fills the window, and everything else is a label floating on it.
    case open = "Open"
    /// The window says what is wrong in a sentence, and the reap button is as wide as it is.
    case brief = "Brief"
    /// The window is itself a body, the menu bar icon grown: its rim is the Mac's CPU and
    /// memory, it catches fire when an app burns, and its settings are lamps.
    case dome = "Dome"

    static let storageKey = "windowStyle"
    static let standard: WindowStyle = .dome
    /// Whether the menu bar shows total CPU as a figure beside the icon.
    static let showsCPUKey = "menuBarShowsCPU"

    var id: String { rawValue }

    /// The window that is drawn for these stored choices. Only the guided Lamp field has
    /// the new windows; the other bubble styles keep the one they were made in.
    static func shown(window: String, bubble: String) -> WindowStyle {
        bubble == OrbitBubbleStyle.critters.rawValue ? WindowStyle(rawValue: window) ?? .standard : .today
    }

    /// The flat color behind the field.
    var ground: Color {
        switch self {
        case .today, .dials, .dome: Tone.ground
        case .open: Color(hex: 0x17181C)
        case .brief: Color(hex: 0x191A1E)
        }
    }
}

/// The colors the Lamp field is drawn in, for the window around it.
enum Tone {
    static let ground = Color(hex: 0x1C1C1F)
    static let slateTop = Color(hex: 0x3B4252)
    static let slateBottom = Color(hex: 0x2B313E)
    /// The fill of a label in the field, and the writing on a light one.
    static let ink = Color(hex: 0x11131A)
    static let paper = Color(hex: 0xF2F2F4)
    static let paperInk = Color(hex: 0x14161D)
    /// The CPU ring on a slate body.
    static let ring = Color(hex: 0x8CC4FF)
    /// The memory mark.
    static let amber = Color(hex: 0xE3B800)
    /// What a reap gave back.
    static let freed = Color(hex: 0x6FD08C)
    /// The writing on a culprit.
    static let ember = Color(hex: 0xFF8090)
    static let text = Color(hex: 0xF2F2F4)
    static let dim = Color.white.opacity(0.5)
    static let rim = Color.white.opacity(0.16)
    static let labelRim = Color.white.opacity(0.18)
}

extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255
        )
    }
}
