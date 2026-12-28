import SwiftUI
import WeatherCore

/// What the menu bar can ask of a window.
enum WindowCommand {
    case addPlace, refresh, about, toggleSidebar
    case show(PlaceID)
}

/// A saved place, as the Places menu shows it.
struct MenuPlace: Equatable, Identifiable {
    let id: PlaceID
    let name: String
}

/// The window that has focus, as the menu bar sees it. The menus read nothing else: a change rebuilds them, and
/// an open menu that is rebuilt loses the person's choice. So nothing here may change when weather arrives.
struct FocusedWeatherWindow: Equatable {
    let id: WindowID
    let places: [MenuPlace]
    let layout: RootLayout
    let showsSidebar: Bool
    /// False while About covers the weather.
    let canRefresh: Bool
    let perform: (WindowCommand) -> Void

    /// About covers the sidebar too, and hiding it unseen would look like it had vanished.
    var canToggleSidebar: Bool { layout == .sidebar && canRefresh }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id && lhs.places == rhs.places && lhs.layout == rhs.layout
            && lhs.showsSidebar == rhs.showsSidebar && lhs.canRefresh == rhs.canRefresh
    }
}

extension FocusedValues {
    @Entry var weatherWindow: FocusedWeatherWindow?
}

enum PlaceShortcut {
    /// 1 to 9, in the order of the sidebar.
    static func key(forSavedPlaceAt index: Int) -> KeyEquivalent? {
        guard (0..<9).contains(index), let key = "\(index + 1)".first else { return nil }
        return KeyEquivalent(key)
    }
}

/// The menu bar and its shortcuts. All but New Window act on the focused window only.
struct AppCommands: Commands {
    @FocusedValue(\.weatherWindow) private var window

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("About SimpleWeather") { window?.perform(.about) }
                .keyboardShortcut("i")
                .disabled(window == nil)
        }
        CommandGroup(replacing: .newItem) {
            NewWindowButton()
            Button("Add a Place…") { window?.perform(.addPlace) }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(window == nil)
            Button("Refresh Weather") { window?.perform(.refresh) }
                .keyboardShortcut("r")
                .disabled(window?.canRefresh != true)
        }
        // Not `SidebarCommands`, which only know a `NavigationSplitView`.
        CommandGroup(replacing: .sidebar) {
            Button(window?.showsSidebar == false ? "Show Sidebar" : "Hide Sidebar") { window?.perform(.toggleSidebar) }
                .keyboardShortcut("s", modifiers: [.command, .control])
                .disabled(window?.canToggleSidebar != true)
        }
        CommandMenu("Places") {
            PlacesMenu(window: window)
        }
    }
}

/// The system's own New Window is in the Window menu, without a shortcut.
private struct NewWindowButton: View {
    @Environment(\.openWindow) private var openWindow
    @Environment(\.supportsMultipleWindows) private var supportsMultipleWindows

    var body: some View {
        if supportsMultipleWindows {
            Button("New Window") { openWindow(value: WindowRequest(place: nil)) }
                .keyboardShortcut("n")
        }
    }
}

private struct PlacesMenu: View {
    let window: FocusedWeatherWindow?

    var body: some View {
        Group {
            Button("My Location") { window?.perform(.show(.current)) }
                .keyboardShortcut("0")
            ForEach(Array((window?.places ?? []).enumerated()), id: \.element.id) { index, place in
                Button(place.name) { window?.perform(.show(place.id)) }
                    .keyboardShortcut(PlaceShortcut.key(forSavedPlaceAt: index).map { KeyboardShortcut($0) })
            }
        }
        .disabled(window == nil)
    }
}
