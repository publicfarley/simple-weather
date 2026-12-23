import SwiftUI
import WeatherCore

/// Shows any weather over any scenery at any hour, behind sample cards. Opened from About.
struct BackgroundGalleryView: View {
    @Environment(SceneryLibrary.self) private var library: SceneryLibrary?
    @State private var look = WeatherLook.partlyCloudy
    @State private var biome = Biome.mountains
    @State private var hour = 15.0
    /// Follows `hour` once the slider is let go: each new hour is a new picture.
    @State private var shownHour = 15.0
    @State private var isDark = false
    @State private var showsCards = true

    init(look: WeatherLook = .partlyCloudy, biome: Biome = .mountains, isDark: Bool = false) {
        _look = State(initialValue: look)
        _biome = State(initialValue: biome)
        _isDark = State(initialValue: isDark)
    }

    var body: some View {
        ScrollView {
            if showsCards { SampleForecastView(look: look) }
        }
        .frame(maxWidth: .infinity)
        .safeAreaInset(edge: .bottom) { controls }
        // A midsummer day at 45 degrees north, which has every height of sun.
        .weatherBackground(SceneValues(weather: look.weather, latitude: 45, time: SolarTime(dayOfYear: 172, hour: shownHour), biome: biome))
        .environment(\.chosenColorScheme, isDark ? .dark : .light)
        .navigationTitle(look.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button(isDark ? "Use Light Appearance" : "Use Dark Appearance",
                       systemImage: isDark ? "moon.fill" : "sun.max") { isDark.toggle() }
                Button(showsCards ? "Hide Cards" : "Show Cards",
                       systemImage: showsCards ? "eye" : "eye.slash") { showsCards.toggle() }
            }
        }
        .task { await library?.prepareAll() }
        .onDisappear { library?.releaseUnneeded() }
    }

    private var controls: some View {
        VStack(spacing: 12) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(WeatherLook.allCases) { option in
                            Button(option.name) { look = option }
                                .buttonStyle(.bordered)
                                .buttonBorderShape(.capsule)
                                .tint(option == look ? .cyan : .white)
                                .accessibilityAddTraits(option == look ? .isSelected : [])
                        }
                    }
                    .padding(.horizontal)
                }
                .scrollIndicators(.hidden)
                .onChange(of: look, initial: true) { withAnimation { proxy.scrollTo(look, anchor: .center) } }
            }
            Picker("Scenery", selection: $biome) {
                ForEach(Biome.allCases, id: \.self) { Text($0.name).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            HStack {
                Text(Self.clock(hour)).monospacedDigit()
                Slider(value: quarterHour, in: 0 ... 23.75) { Text("Time of day") } onEditingChanged: { isEditing in
                    if !isEditing { shownHour = hour }
                }
                .accessibilityValue(Self.clock(hour))
            }
            .padding(.horizontal)
        }
        .padding(.vertical, 12)
        .background(.ultraThinMaterial)
        .environment(\.colorScheme, .dark)
    }

    /// Rounds here because a stepped slider draws a dot for every step.
    private var quarterHour: Binding<Double> { Binding { hour } set: { hour = ($0 * 4).rounded() / 4 } }

    private static func clock(_ hour: Double) -> String { String(format: "%02d:%02d", Int(hour), Int((hour * 60).rounded()) % 60) }
}

extension WeatherLook {
    var name: String {
        switch self {
        case .clear: "Clear"
        case .partlyCloudy: "Partly Cloudy"
        case .cloudy: "Cloudy"
        case .foggy: "Fog"
        case .haze: "Haze"
        case .drizzle: "Drizzle"
        case .sunShowers: "Sun Showers"
        case .rain: "Rain"
        case .heavyRain: "Heavy Rain"
        case .thunderstorms: "Thunderstorm"
        case .sleet: "Sleet"
        case .sunFlurries: "Sun Flurries"
        case .flurries: "Flurries"
        case .snow: "Snow"
        case .heavySnow: "Heavy Snow"
        case .blizzard: "Blizzard"
        }
    }

    fileprivate var symbolName: String {
        switch self {
        case .clear: "sun.max.fill"
        case .partlyCloudy: "cloud.sun.fill"
        case .cloudy: "cloud.fill"
        case .foggy: "cloud.fog.fill"
        case .haze: "sun.haze.fill"
        case .drizzle: "cloud.drizzle.fill"
        case .sunShowers: "cloud.sun.rain.fill"
        case .rain: "cloud.rain.fill"
        case .heavyRain: "cloud.heavyrain.fill"
        case .thunderstorms: "cloud.bolt.rain.fill"
        case .sleet: "cloud.sleet.fill"
        case .sunFlurries: "sun.snow.fill"
        case .flurries, .snow, .heavySnow: "cloud.snow.fill"
        case .blizzard: "wind.snow"
        }
    }
}

extension Biome {
    fileprivate var name: String {
        switch self {
        case .coast: "Coast"
        case .mountains: "Mountains"
        case .desert: "Desert"
        case .city: "City"
        case .prairie: "Prairie"
        }
    }
}

/// The forecast's own cards with made-up numbers, to judge how well they read over a background.
private struct SampleForecastView: View {
    let look: WeatherLook

    var body: some View {
        VStack(spacing: 20) {
            CurrentWeatherView(currentWeather: CurrentWeather(
                date: .now, temperature: Measurement(value: 19, unit: .celsius), conditionDescription: look.name,
                conditionSymbolName: look.symbolName, feelsLikeTemperature: Measurement(value: 18, unit: .celsius),
                windSpeed: Measurement(value: 14, unit: .kilometersPerHour), windDirection: Measurement(value: 90, unit: .degrees),
                humidityFraction: 0.5, uvIndexValue: 5, uvIndexCategory: "Moderate", precipitationIntensity: nil,
                precipitationChance: 0.2, precipitationChanceToday: 0.2, pressure: Measurement(value: 1012, unit: .hectopascals)
            ), locationName: "Sample")
            HourlyWeatherView(hourlyForecasts: (0 ..< 8).map { hour in
                HourlyForecast(date: .now.addingTimeInterval(Double(hour) * 3600), temperature: Measurement(value: 19, unit: .celsius),
                               conditionSymbolName: look.symbolName, conditionDescription: look.name,
                               precipitationChance: Double(hour % 3) / 10)
            })
        }
        .frame(maxWidth: 640)
    }
}

// MARK: - Previews

private struct GalleryPreview: View {
    let look: WeatherLook
    let biome: Biome
    var isDark = false
    @State private var library = SceneryLibrary()

    var body: some View {
        NavigationStack { BackgroundGalleryView(look: look, biome: biome, isDark: isDark) }
            .sceneryBars()
            .environment(library)
    }
}

#Preview("Mountains") { GalleryPreview(look: .partlyCloudy, biome: .mountains) }
#Preview("Mountains, snow") { GalleryPreview(look: .snow, biome: .mountains) }
#Preview("City, heavy rain") { GalleryPreview(look: .heavyRain, biome: .city) }
#Preview("Coast, sun flurries") { GalleryPreview(look: .sunFlurries, biome: .coast) }
#Preview("Desert, dark") { GalleryPreview(look: .partlyCloudy, biome: .desert, isDark: true) }
