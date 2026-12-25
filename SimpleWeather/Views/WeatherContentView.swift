import SwiftUI
import WeatherCore

struct WeatherContentView: View {
    let window: WindowID
    @Binding var showingAbout: Bool
    @Binding var showingGallery: Bool

    @Environment(Store<AppFeature>.self) private var store
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var animateCurrentWeather = false
    @State private var animateHourlyWeather = false
    @State private var dashboardColumns = DashboardColumns.one

    private var screen: ScreenState {
        ScreenState.render(app: store.state, window: window, now: Date(), calendar: .current)
    }

    private var shownFetchDate: Date? {
        if case let .showing(data, _) = screen { data.fetchedAt } else { nil }
    }

    var body: some View {
        // One view for every state, so the background stays and cross-fades while the forecast changes.
        ZStack {
            if showingAbout {
                AboutView(showingGallery: $showingGallery)
                    .toolbar {
                        ToolbarItem(placement: .navigationBarTrailing) {
                            Button("Done") {
                                showingAbout = false
                            }
                        }
                    }
            } else {
                switch screen {
                case .empty: EmptyStateView()
                case .loading: loadingWeatherView
                case .locating: loadingLocationView
                case let .locationUnavailable(message): locationUnavailableView(message: message)
                case .noData: noWeatherDataView
                case let .showing(data, _): weatherDisplayView(data)
                }
            }
        }
        .weatherBackground(showingAbout ? nil : store.state.backgroundWeather(in: window), at: store.state.place(in: window)?.coordinate)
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
            // Waits for the forecast only, not the location request's timeout.
            await store.dispatch(.refreshRequested(in: window, at: Date()), until: { !$0.isLoadingWeather(in: window) })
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
                store.dispatch(.refreshRequested(in: window, at: Date()))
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
        let isTwoColumn = dashboardColumns == .two
        let columns = isTwoColumn
            ? AnyLayout(HStackLayout(alignment: .top, spacing: 20))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 20))
        return ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                columns {
                    VStack(alignment: .leading, spacing: 20) {
                        CurrentWeatherView(
                            currentWeather: current,
                            locationName: store.state.place(in: window)?.name ?? "",
                            isCurrentLocation: store.state.place(in: window)?.kind == .current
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
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    Group {
                        if !forecast.isEmpty {
                            ForecastView(dailyForecasts: forecast)
                                .padding(.top, isTwoColumn ? 0 : nil)
                        } else {
                            Text("Forecast data is currently unavailable.")
                                .foregroundStyle(.cardSecondary)
                                .padding()
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                // Refresh button
                HStack {
                    Spacer()
                    RefreshButton { store.dispatch(.refreshRequested(in: window, at: Date())) }
                    Spacer()
                }
                .padding(.vertical, 10)
            }
            // Compact keeps its edge-to-edge cards; the split view's detail pane gets margins.
            .padding(.horizontal, horizontalSizeClass == .regular ? 20 : 0)
            // Keeps rows readable when a large window gives the pane its full width.
            .frame(maxWidth: DashboardColumns.maxContentWidth)
            .frame(maxWidth: .infinity)
        }
        .onGeometryChange(for: DashboardColumns.self) { [isAccessibilitySize = dynamicTypeSize.isAccessibilitySize] proxy in
            DashboardColumns(width: proxy.size.width, isAccessibilitySize: isAccessibilitySize)
        } action: { dashboardColumns = $0 }
    }
}

/// White on a dark tint over scenery, where the usual blue is lost against the sky.
private struct RefreshButton: View {
    let action: () -> Void

    @Environment(\.isOverScenery) private var isOverScenery

    var body: some View {
        if isOverScenery {
            Button("Refresh Weather", action: action)
                .buttonStyle(.borderedProminent)
                .tint(.black.opacity(0.45))
                .foregroundStyle(.white)
        } else {
            Button("Refresh Weather", action: action)
                .buttonStyle(.bordered)
        }
    }
}

/// How many columns the forecast dashboard uses for the width it is given. Decided from the
/// pane's actual width, not the device, so iPad split screen and Stage Manager windows
/// get one column when narrow. Accessibility text sizes always get one, for longer lines.
enum DashboardColumns: Equatable {
    case one, two

    /// Two columns each need room for the current conditions card and the daily rows.
    static let twoColumnMinimumWidth: CGFloat = 640
    /// Wider than any iPad, so cards line up with the title; it only holds back larger displays.
    static let maxContentWidth: CGFloat = 1400

    init(width: CGFloat, isAccessibilitySize: Bool) {
        self = !isAccessibilitySize && width >= Self.twoColumnMinimumWidth ? .two : .one
    }
}

// AppEnvironment.preview exists only in Debug builds.
#if DEBUG
#Preview {
    @Previewable @State var showingAbout = false
    WeatherContentView(window: WindowID(rawValue: UUID()), showingAbout: $showingAbout, showingGallery: .constant(false))
        .environment(Store<AppFeature>(initial: .init(), environment: .preview))
}
#endif
