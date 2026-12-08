import Foundation

/// What an Orbit bubble is made of and what it shows. The choice is stored in UserDefaults
/// under `storageKey`, so `-orbitBubbleStyle Glass` on the command line also selects one.
enum OrbitBubbleStyle: String, CaseIterable, Identifiable {
    /// A glossy disc in the heat color, lit from the upper left.
    case today = "Today"
    /// Today's colors as a matte disc, with no sheen.
    case flat = "Flat"
    /// A flat pane in the app's icon color. Heat is a ring around it, and light falls on
    /// it from the pointer.
    case glass = "Glass"
    /// An outline when the app is idle, filled in when it works.
    case outline = "Outline"
    /// A matte disc in the icon color with a heat ring around it.
    case artwork = "Artwork"
    /// A neutral body with a CPU ring, where one turn is one core.
    case gauge = "Gauge"
    /// A vessel that fills with CPU.
    case tank = "Tank"
    /// A dark disc with a light inside that grows with CPU.
    case core = "Core"
    /// The rim is the last minute of CPU.
    case corona = "Corona"
    /// Helpers ride the rim as moons, fan out under the pointer, and can be reaped alone.
    case moons = "Moons"
    /// Turns over under the pointer to show its numbers.
    case flip = "Flip"
    /// A body with the app's icon. Its size is memory, the ring on its rim is CPU, and its
    /// color is what the app has burned while nobody was using it. Idle apps sleep on a flat
    /// base. The field points out the worst culprit and labels its parts until the first reap.
    case critters = "Critters"

    static let storageKey = "orbitBubbleStyle"
    static let standard: OrbitBubbleStyle = .critters
    /// Whether the first-run labels of the Critters style have done their work: a bubble
    /// has been reaped since they were last asked for.
    static let coachedKey = "orbitCoached"

    var id: String { rawValue }

    /// Whether the style draws something that follows the pointer from place to place, and
    /// not only from one bubble to the next.
    var followsPointer: Bool {
        self == .glass || self == .outline || self == .moons
    }
}
