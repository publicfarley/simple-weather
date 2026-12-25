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
