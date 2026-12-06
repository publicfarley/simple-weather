import SwiftUI
import CoreLocation
import SwiftData
import WeatherCore
import WeatherLive

struct WeatherContentView: View {
    let location: SavedLocation
    var locationManager: LocationManager
    @Binding var showingAbout: Bool

    @Environment(Store<AppFeature>.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @State private var animateCurrentWeather = false
    @State private var animateHourlyWeather = false

    private var locationStatus: LocationStatus {
        guard location.isCurrentLocation else {
            return Coordinate(latitude: location.latitude, longitude: location.longitude).map(LocationStatus.ready) ?? .none
        }
        if locationManager.isLoading && !locationManager.didUseCachedLocation { return .locating }
        if let error = locationManager.locationError { return .unavailable(error.localizedDescription) }
        let coordinate = locationManager.location?.coreCoordinate
            ?? Coordinate(latitude: location.latitude, longitude: location.longitude)
        return coordinate.map(LocationStatus.ready) ?? .none
    }

    private var screen: ScreenState {
        ScreenState.render(location: locationStatus, weather: store.state.weather, now: Date(), calendar: .current)
    }

    private var requestedCoordinate: Coordinate? {
        if case let .ready(coordinate) = locationStatus { coordinate } else { nil }
    }

    private var shownFetchDate: Date? {
        if case let .showing(data, _) = screen { data.fetchedAt } else { nil }
    }

    var body: some View {
        Group {
            if showingAbout {
                AboutView(showingAbout: $showingAbout)
                    .toolbar {
                        ToolbarItem(placement: .navigationBarTrailing) {
                            Button("Done") {
                                showingAbout = false
                            }
                        }
                    }
            } else {
                switch screen {
                case .empty, .loading: loadingWeatherView
                case .locating: loadingLocationView
                case let .locationUnavailable(message): locationUnavailableView(message: message)
                case .noData: noWeatherDataView
                case let .showing(data, _): weatherDisplayView(data)
                }
            }
        }
        .task(id: requestedCoordinate) {
            await request(force: false)
        }
        .onChange(of: shownFetchDate, initial: true) { _, date in
            // Replay the entrance animation whenever new data arrives
            animateCurrentWeather = false
            animateHourlyWeather = false
            guard date != nil else { return }
            withAnimation {
                animateCurrentWeather = true
                animateHourlyWeather = true
            }
        }
        .refreshable {
            await refreshWeather()
        }
        .onChange(of: scenePhase) { oldPhase, newPhase in
            if newPhase == .active && oldPhase != .active {
                Task { await request(force: false) }
            }
        }
        .toolbar {
            if !showingAbout {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(action: { showingAbout = true }) {
                        Image(systemName: "info.circle")
                            .imageScale(.large)
                            .accessibilityLabel("About")
                    }
                }
            }
        }
    }

    private func request(force: Bool) async {
        guard let coordinate = requestedCoordinate else { return }
        await store.send(.weather(.requested(coordinate, at: Date(), force: force)))
    }

    private func refreshWeather() async {
        if location.isCurrentLocation { locationManager.requestLocation() }
        await request(force: true)
    }

    // MARK: - Subviews
    
    private var loadingLocationView: some View {
        VStack {
            Spacer()
            ProgressView("Fetching your location...")
                .scaleEffect(1.5)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    
    private var loadingWeatherView: some View {
        VStack {
            Spacer()
            ProgressView("Fetching weather data...")
                .scaleEffect(1.5)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    
    private var noWeatherDataView: some View {
        VStack(spacing: 20) {
            Image(systemName: "cloud.slash")
                .font(.system(size: 60))
                .foregroundColor(.secondary)
            
            Text("No Weather Data")
                .font(.title2)
                .fontWeight(.semibold)
            
            Text("Unable to load weather information for this location.")
                .multilineTextAlignment(.center)
                .foregroundColor(.secondary)
            
            Button("Retry") {
                Task {
                    await refreshWeather()
                }
            }
            .buttonStyle(.borderedProminent)
        }
        .padding()
    }
    
    private func locationUnavailableView(message: String) -> some View {
        VStack(spacing: 20) {
            Text("Location Unavailable")
                .font(.title2)
                .fontWeight(.semibold)
            
            Text(message)
                .multilineTextAlignment(.center)
                .foregroundColor(.secondary)
            
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            .buttonStyle(.bordered)
            .padding(.top, 10)
        }
        .padding()
    }
    
    private func weatherDisplayView(_ data: ForecastViewData) -> some View {
        let current = CurrentWeather(data)
        let forecast = data.dailyForecasts(now: Date(), calendar: .current)
        let hourlyForecast = data.hourlyForecasts
        return ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                CurrentWeatherView(
                    currentWeather: current,
                    location: location.isCurrentLocation ? 
                        (locationManager.location ?? CLLocation(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude)) :
                        CLLocation(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude)
                )
                .opacity(animateCurrentWeather ? 1.0 : 0.0)
                .offset(y: animateCurrentWeather ? 0 : 30)
                .scaleEffect(animateCurrentWeather ? 1.0 : 0.95)
                .animation(.spring(response: 0.8, dampingFraction: 0.8).delay(0.2), value: animateCurrentWeather)
                
                if !hourlyForecast.isEmpty {
                    HourlyWeatherView(hourlyForecasts: hourlyForecast)
                        .opacity(animateHourlyWeather ? 1.0 : 0.0)
                        .offset(y: animateHourlyWeather ? 0 : 30)
                        .scaleEffect(animateHourlyWeather ? 1.0 : 0.95)
                        .animation(.spring(response: 0.8, dampingFraction: 0.8).delay(0.4), value: animateHourlyWeather)
                }
                
                if !forecast.isEmpty {
                    ForecastView(dailyForecasts: forecast)
                        .padding(.top)
                } else {
                    Text("Forecast data is currently unavailable.")
                        .foregroundColor(.secondary)
                        .padding()
                }
                
                // Refresh button
                HStack {
                    Spacer()
                    Button("Refresh Weather") {
                        Task {
                            await refreshWeather()
                        }
                    }
                    .buttonStyle(.bordered)
                    Spacer()
                }
                .padding(.vertical, 10)
            }
        }
    }
}

#Preview {
    let sampleLocation = SavedLocation(
        name: "New York, NY, United States",
        coordinate: CLLocationCoordinate2D(latitude: 40.7128, longitude: -74.0060)
    )
    
    let container = try! ModelContainer(for: SavedLocation.self, CachedLocation.self)
    let locationCache = LocationCache(modelContext: container.mainContext)
    let locationManager = LocationManager(locationCache: locationCache)
    let store = Store<AppFeature>(initial: .init(), environment: .init(client: .weatherKit(), now: { Date() }))

    WeatherContentView(
        location: sampleLocation,
        locationManager: locationManager,
        showingAbout: .constant(false)
    )
    .environment(store)
}
