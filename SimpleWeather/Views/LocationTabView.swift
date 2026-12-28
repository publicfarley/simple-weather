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

    private static let sidebarWidth: CGFloat = 360

    @State private var screens = RootScreens()
    @State private var showsSidebar = true

    private var layout: RootLayout { RootLayout(horizontalSizeClass) }

    private var backgroundWeather: SceneWeather? { store.state.backgroundWeather(in: window) }
    private var coordinate: Coordinate? { store.state.place(in: window)?.coordinate }

    private var title: String {
        store.state.place(in: window)?.shortName ?? "SimpleWeather"
    }

    var body: some View {
        Group {
            switch layout {
            case .sidebar:
                // About takes the whole window rather than the detail column.
                if screens.about {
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
        // Not when the sheet disappears: it also does when the layout changes, and opens again with the same search.
        .onChange(of: screens.addPlace) { _, isShown in
            if !isShown { store.dispatch(.search(.reset, in: window)) }
        }
        .focusedSceneValue(\.weatherWindow, focusedWindow)
    }

    private var focusedWindow: FocusedWeatherWindow {
        FocusedWeatherWindow(id: window, places: store.state.places.saved.map { MenuPlace(id: $0.id, name: $0.shortName) },
                             layout: layout, showsSidebar: showsSidebar, canRefresh: !screens.about, perform: perform)
    }

    private func perform(_ command: WindowCommand) {
        screens.perform(command, in: layout)
        switch command {
        case .addPlace, .about:
            break
        case .toggleSidebar:
            withAnimation { showsSidebar.toggle() }
        case .refresh:
            store.dispatch(.refreshRequested(in: window, at: Date()))
        case let .show(place):
            store.dispatch(place == .current ? .useCurrentLocationTapped(in: window, at: Date())
                                             : .selected(place, in: window, at: Date()))
        }
    }

    /// The store is passed explicitly: on Mac, a sheet from a split view doesn't inherit it,
    /// and reading the missing store traps.
    private var addPlaceSheet: some View {
        LocationSearchView(window: window)
            .environment(store)
    }

    private var stackLayout: some View {
        NavigationStack {
            WeatherContentView(window: window, showingAbout: $screens.about, showingGallery: $screens.gallery)
                .weatherBackground(screens.about ? nil : backgroundWeather, at: coordinate)
                .navigationTitle(screens.about ? "" : title)
                .navigationBarTitleDisplayMode(.large)
                .toolbar {
                    if !screens.about {
                        ToolbarItem(placement: .navigationBarLeading) {
                            Button(action: { screens.locationList = true }) {
                                Image(systemName: "location.circle")
                                    .imageScale(.large)
                                    .accessibilityLabel("Locations")
                            }
                        }
                    }
                }
                .navigationDestination(isPresented: $screens.gallery) { BackgroundGalleryView() }
        }
        .sceneryBars()
        .sheet(isPresented: $screens.locationList) {
            LocationListView(window: window, onAdd: { screens.addPlace = true })
                .environment(store)
                .sheet(isPresented: $screens.addPlace) { addPlaceSheet }
        }
        .onAppear { screens.adapt(to: .stack) }
    }

    private var aboutScreen: some View {
        NavigationStack {
            AboutView(showingGallery: $screens.gallery)
                .navigationDestination(isPresented: $screens.gallery) { BackgroundGalleryView() }
                .toolbar {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button("Done") {
                            screens.about = false
                        }
                    }
                }
        }
    }

    /// Not a `NavigationSplitView`: that puts its own blurred material behind the sidebar, which nothing
    /// removes, and the scenery should show through. One background runs behind both columns.
    private var splitLayout: some View {
        HStack(spacing: 0) {
            if showsSidebar {
                sidebar
                    .overlay(alignment: .trailing) { SidebarEdge() }
                    .transition(.move(edge: .leading))
            }
            NavigationStack {
                WeatherContentView(window: window, showingAbout: $screens.about, showingGallery: $screens.gallery)
                    .navigationTitle(title)
                    .navigationBarTitleDisplayMode(.large)
                    .toolbar {
                        if ProcessInfo.processInfo.isiOSAppOnMac {
                            ToolbarItem(placement: .largeTitle) { MacLargeTitle(title: title, isBesideSidebar: showsSidebar) }
                        }
                        if !showsSidebar {
                            ToolbarItem(placement: .topBarLeading) {
                                Button("Show Sidebar", systemImage: "sidebar.leading") { perform(.toggleSidebar) }
                            }
                        }
                    }
                    .clearOverScenery()
            }
        }
        .weatherBackground(backgroundWeather, at: coordinate)
        .sceneryBars()
        // Not on the sidebar, which may be hidden when the menu bar asks for this.
        .sheet(isPresented: $screens.addPlace) { addPlaceSheet }
        .onAppear { screens.adapt(to: .sidebar) }
    }

    private var sidebar: some View {
        NavigationStack {
            LocationCardsList(window: window, onHideSidebar: { perform(.toggleSidebar) },
                              onChoose: { screens.about = false }, onAdd: { screens.addPlace = true })
                // A grouped list starts with a gap; the first card belongs right under the title.
                .contentMargins(.top, 0, for: .scrollContent)
                .navigationTitle("Locations")
                .navigationBarTitleDisplayMode(.inline)
                // The cards need the grouped color to stand out when there is no scenery.
                .clearOverScenery(plain: Color(.systemGroupedBackground))
        }
        .frame(width: Self.sidebarWidth)
    }
}

/// On Mac the system gives a large title no margin unless it starts at the window's edge, so beside
/// the sidebar it touched the line between them.
private struct MacLargeTitle: View {
    let title: String
    let isBesideSidebar: Bool

    var body: some View {
        Text(title)
            .font(.largeTitle.bold())
            .lineLimit(1)
            // Lines up with the forecast cards.
            .padding(.leading, isBesideSidebar ? 20 : 0)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A faint line where the clear sidebar meets the forecast, as light as the edge of a weather card.
private struct SidebarEdge: View {
    @Environment(\.isOverScenery) private var isOverScenery

    var body: some View {
        Rectangle()
            .fill(isOverScenery ? AnyShapeStyle(.white.opacity(0.22)) : AnyShapeStyle(.separator))
            .frame(width: 0.5)
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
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
