import SwiftUI
import WeatherCore

/// The content of one window: the splash screen, then the weather. It tells the store when the window opens and closes.
struct WindowRootView: View {
    @Binding var request: WindowRequest?

    @Environment(Store<AppFeature>.self) private var store
    @Environment(SceneryLibrary.self) private var scenery
    @State private var window = WindowID(rawValue: UUID())

    private var state: WindowState? { store.state.windows[window] }

    var body: some View {
        Group {
            if store.state.isSplashVisible {
                SplashScreenView()
            } else if state != nil {
                LocationTabView(window: window)
            } else {
                Color.clear
            }
        }
        .animation(.easeInOut(duration: 0.5), value: store.state.isSplashVisible)
        // Starts behind the splash screen, and again when a place is added, removed or chosen.
        .task(id: store.state.coordinates) { await scenery.prepare(for: store.state.coordinates) }
        .onAppear { store.dispatch(.windowOpened(window, showing: request?.placeID(), at: Date())) }
        .onDisappear { store.dispatch(.windowClosed(window)) }
        // The system may drop a window in the background to free memory; this brings it back on the same place.
        .onChange(of: state?.selection) { _, place in
            if state != nil { request = WindowRequest(id: window.rawValue, place: place) }
        }
    }
}
