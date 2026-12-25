import SwiftUI
import WeatherCore

/// The root screen. Compact widths (iPhone, narrow iPad windows) show the weather in a
/// stack with Locations as a sheet; regular widths show Locations as a sidebar beside it.
/// Which place the window shows lives in the store, so switching between the two keeps it.
struct LocationTabView: View {
    let window: WindowID

    @Environment(Store<AppFeature>.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @State private var showingLocationList = false
    @State private var showingAbout = false
    @State private var showingAddPlace = false

    private var layout: RootLayout { RootLayout(horizontalSizeClass) }

    private var title: String {
        store.state.place(in: window)?.shortName ?? "SimpleWeather"
    }

    var body: some View {
        Group {
            switch layout {
            case .sidebar:
                // About takes the whole window rather than the detail column.
                if showingAbout {
                    aboutScreen
                } else {
                    splitLayout
                }
            case .stack:
                stackLayout
            }
        }
        .onChange(of: scenePhase) { old, new in
            if new == .active && old != .active {
                store.dispatch(.scenePhaseBecameActive(in: window, at: Date()))
            }
        }
        .focusedSceneValue(\.weatherWindow, focusedWindow)
    }

    private var focusedWindow: FocusedWeatherWindow {
        FocusedWeatherWindow(id: window, places: store.state.places.saved.map { MenuPlace(id: $0.id, name: $0.shortName) },
                             layout: layout, canRefresh: !showingAbout, perform: perform)
    }

    private func perform(_ command: WindowCommand) {
        switch command {
        case .addPlace:
            showingAbout = false
            // On top of the list, so the new place is in view afterwards.
            if layout == .stack { showingLocationList = true }
            showingAddPlace = true
        case .refresh:
            store.dispatch(.refreshRequested(in: window, at: Date()))
        case .about:
            closeSheets()
            showingAbout = true
        case let .show(place):
            closeSheets()
            showingAbout = false
            store.dispatch(place == .current ? .useCurrentLocationTapped(in: window, at: Date())
                                             : .selected(place, in: window, at: Date()))
        }
    }

    private func closeSheets() {
        showingAddPlace = false
        showingLocationList = false
    }

    /// The store is passed explicitly: on Mac, a sheet from a split view doesn't inherit it,
    /// and reading the missing store traps.
    private var addPlaceSheet: some View {
        LocationSearchView(window: window)
            .environment(store)
    }

    private var stackLayout: some View {
        NavigationStack {
            WeatherContentView(window: window, showingAbout: $showingAbout)
                .navigationTitle(showingAbout ? "" : title)
                .navigationBarTitleDisplayMode(.large)
                .toolbar {
                    if !showingAbout {
                        ToolbarItem(placement: .navigationBarLeading) {
                            Button(action: { showingLocationList = true }) {
                                Image(systemName: "location.circle")
                                    .imageScale(.large)
                                    .accessibilityLabel("Locations")
                            }
                        }
                    }
                }
        }
        .sceneryBars()
        .sheet(isPresented: $showingLocationList) {
            LocationListView(window: window, onAdd: { showingAddPlace = true })
                .environment(store)
                .sheet(isPresented: $showingAddPlace) { addPlaceSheet }
        }
        .onAppear { showingAddPlace = false }
    }

    private var aboutScreen: some View {
        NavigationStack {
            AboutView(showingAbout: $showingAbout)
                .toolbar {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button("Done") {
                            showingAbout = false
                        }
                    }
                }
        }
    }

    private var splitLayout: some View {
        NavigationSplitView {
            LocationCardsList(window: window, onChoose: { showingAbout = false }, onAdd: { showingAddPlace = true })
                .navigationTitle("Locations")
                .navigationSplitViewColumnWidth(min: 320, ideal: 360, max: 420)
        } detail: {
            NavigationStack {
                WeatherContentView(window: window, showingAbout: $showingAbout)
                    .navigationTitle(showingAbout ? "" : title)
                    .navigationBarTitleDisplayMode(.large)
            }
            .sceneryBars()
        }
        // Side by side in portrait too, rather than the sidebar covering the forecast.
        .navigationSplitViewStyle(.balanced)
        // Not on the sidebar, which may be hidden when the menu bar asks for this.
        .sheet(isPresented: $showingAddPlace) { addPlaceSheet }
        // The sheet may be open when a window widens; the sidebar replaces it.
        .onAppear { showingLocationList = false }
    }
}

struct EmptyStateView: View {
    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "location.slash")
                .font(.system(size: 60))
                .foregroundColor(.secondary)

            Text("No Location Selected")
                .font(.title2)
                .fontWeight(.semibold)

            Text("Choose a location to see its weather.")
                .multilineTextAlignment(.center)
                .foregroundColor(.secondary)
                .padding(.horizontal)
        }
        .padding()
    }
}
