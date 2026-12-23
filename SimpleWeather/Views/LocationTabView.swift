import SwiftUI
import WeatherCore

/// The root screen. Compact widths (iPhone, narrow iPad windows) show the weather in a
/// stack with Locations as a sheet; regular widths show Locations as a sidebar beside it.
/// Which place is selected lives in the store, so switching between the two keeps it.
struct LocationTabView: View {
    @Environment(Store<AppFeature>.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @State private var showingLocationList = false
    @State private var showingAbout = false

    private var title: String {
        store.state.places.selected?.shortName ?? "SimpleWeather"
    }

    var body: some View {
        Group {
            switch RootLayout(horizontalSizeClass) {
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
                store.dispatch(.scenePhaseBecameActive(at: Date()))
            }
        }
    }

    private var stackLayout: some View {
        NavigationStack {
            WeatherContentView(showingAbout: $showingAbout)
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
            LocationListView()
                .environment(store)
        }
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
            LocationCardsList(onChoose: { showingAbout = false })
                .navigationTitle("Locations")
                .navigationSplitViewColumnWidth(min: 320, ideal: 360, max: 420)
        } detail: {
            NavigationStack {
                WeatherContentView(showingAbout: $showingAbout)
                    .navigationTitle(showingAbout ? "" : title)
                    .navigationBarTitleDisplayMode(.large)
            }
            .sceneryBars()
        }
        // Side by side in portrait too, rather than the sidebar covering the forecast.
        .navigationSplitViewStyle(.balanced)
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
