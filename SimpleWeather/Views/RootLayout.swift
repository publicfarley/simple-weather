import SwiftUI

/// How the root screen arranges Locations and the weather. Decided from the window's width class,
/// not the device, so narrow iPad windows get the iPhone layout.
enum RootLayout: Equatable {
    /// Locations as a sidebar beside the weather.
    case sidebar
    /// The weather in a stack, with Locations as a sheet.
    case stack

    init(_ horizontalSizeClass: UserInterfaceSizeClass?) {
        self = horizontalSizeClass == .regular ? .sidebar : .stack
    }
}

/// What a window has open over its weather.
struct RootScreens: Equatable {
    var locationList = false
    var addPlace = false
    var about = false
    /// The background gallery, on top of About.
    var gallery = false

    /// Opens what a menu command asks for, and closes whatever would cover it.
    mutating func perform(_ command: WindowCommand, in layout: RootLayout) {
        switch command {
        case .refresh, .toggleSidebar: break
        // In a stack the list opens too, so the new place is in view afterwards.
        case .addPlace: self = RootScreens(locationList: layout == .stack, addPlace: true)
        case .about: self = RootScreens(about: true)
        case .show: self = RootScreens()
        }
    }

    /// Keeps the same screens open when a window widens or narrows.
    mutating func adapt(to layout: RootLayout) {
        switch layout {
        // The sidebar replaces the list.
        case .sidebar: locationList = false
        // Add a Place sits on top of the list.
        case .stack: if addPlace { locationList = true }
        }
    }
}
