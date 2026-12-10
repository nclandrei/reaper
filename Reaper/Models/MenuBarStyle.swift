import Foundation

enum MenuBarStyle: String, CaseIterable, Identifiable {
    case skull = "Skull"
    /// A body like the ones in the Orbit field.
    case lamp = "Lamp"
    /// The Dome window, small: its rim is total CPU, and it fills when an app burns.
    case dome = "Dome"
    /// A ring of total CPU, and in its place the icon of an app that burns unattended, on
    /// flames that grow and redden as it burns.
    case appOnFire = "App on Fire"
    case pillBar = "Pill Bar"
    case segments = "Segments"
    case thinLine = "Thin Line"
    case ringGauge = "Ring Gauge"
    case battery = "Battery"
    case dots = "Dots"
    case miniBars = "Mini Bars"
    case dualStack = "Dual Stack"
    case textOnly = "Text Only"

    var id: String { rawValue }

    static var defaultForCPU: MenuBarStyle { .skull }
    static var defaultForMemory: MenuBarStyle { .skull }
}
