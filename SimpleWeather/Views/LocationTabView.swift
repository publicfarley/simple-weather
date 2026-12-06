import SwiftUI
import WeatherCore

struct LocationTabView: View {
    @Environment(Store<AppFeature>.self) private var store
    @Environment(\.scenePhase) private var scenePhase

    @State private var showingLocationList = false
    @State private var showingSearch = false
    @State private var showingAbout = false

    private var title: String {
        store.state.places.selected?.shortName ?? "SimpleWeather"
    }

    var body: some View {
        NavigationStack {
            WeatherContentView(showingAbout: $showingAbout)
                .navigationTitle(title)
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

                        ToolbarItem(placement: .navigationBarTrailing) {
                            Button(action: { showingSearch = true }) {
                                Image(systemName: "plus.circle")
                                    .imageScale(.large)
                                    .accessibilityLabel("Add Location")
                            }
                        }
                    }
                }
        }
        .sheet(isPresented: $showingLocationList) {
            LocationListView()
        }
        .sheet(isPresented: $showingSearch) {
            LocationSearchView()
        }
        .onChange(of: scenePhase) { old, new in
            if new == .active && old != .active {
                store.dispatch(.scenePhaseBecameActive(at: Date()))
            }
        }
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

            Text("Tap the location button to add or select a location for weather information.")
                .multilineTextAlignment(.center)
                .foregroundColor(.secondary)
                .padding(.horizontal)
        }
        .padding()
    }
}
