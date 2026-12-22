import OSLog
import SwiftUI
import WeatherCore

/// Whether the background moves.
enum BackgroundPlayback: Equatable {
    case animated, still, paused

    init(isActive: Bool, reduceMotion: Bool, isLowPower: Bool) {
        self = !isActive ? .paused : reduceMotion || isLowPower ? .still : .animated
    }

    /// When to move the sun, which is slow. A still costs more to redraw, so it follows less closely.
    /// Counted from a fixed date, never from now: each redraw would otherwise bring a new time, and so
    /// a new scene and another redraw, which hung the app while an iPad rotated.
    var sunSchedule: PeriodicTimelineSchedule {
        PeriodicTimelineSchedule(from: Date(timeIntervalSinceReferenceDate: 0), by: self == .animated ? 60 : 600)
    }
}

extension EnvironmentValues {
    /// True for views in front of the live background, which need light text and clear cards.
    @Entry var isOverScenery = false
    /// The appearance the person chose, for views inside `sceneryBars()`, which may override it.
    @Entry var chosenColorScheme: ColorScheme?
}

private struct ShowsSceneryKey: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

extension View {
    /// Shows the live weather behind this view. It stays plain without a place, or if scenery fails to load.
    func weatherBackground(_ weather: SceneWeather, at coordinate: Coordinate?) -> some View {
        modifier(WeatherBackground(weather: weather, coordinate: coordinate))
    }

    /// Put this on a navigation stack holding a `weatherBackground`, so its title and buttons turn
    /// light while scenery shows.
    func sceneryBars() -> some View { modifier(SceneryBars()) }

    /// The card style for forecasts: a plain material, or fully clear over the live background.
    func weatherCard() -> some View { modifier(WeatherCard()) }
}

/// Colors for text on a weather card. Over scenery everything is white or nearly so, because grey
/// and blue are lost against the sky.
struct CardTextStyle: ShapeStyle {
    let plain: Color
    let overScenery: Color

    func resolve(in environment: EnvironmentValues) -> Color { environment.isOverScenery ? overScenery : plain }
}

extension ShapeStyle where Self == CardTextStyle {
    static var cardSecondary: CardTextStyle { CardTextStyle(plain: .secondary, overScenery: .white.opacity(0.92)) }
    static var rainChance: CardTextStyle { CardTextStyle(plain: .blue, overScenery: .white) }
}

private struct SceneryBars: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    @State private var showsScenery = false

    func body(content: Content) -> some View {
        content
            .onPreferenceChange(ShowsSceneryKey.self) { showsScenery = $0 }
            .environment(\.chosenColorScheme, colorScheme)
            .environment(\.colorScheme, showsScenery ? .dark : colorScheme)
    }
}

private struct WeatherBackground: ViewModifier {
    let weather: SceneWeather
    let coordinate: Coordinate?

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.chosenColorScheme) private var chosenColorScheme
    @State private var isLowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    @State private var renderer: BackgroundRenderer?
    @State private var biomes: BiomeGrid?
    @State private var loadedBiome: Biome?
    /// Trails what is wanted until its scenery has loaded, so the two change together.
    @State private var shown: SceneValues?

    private var playback: BackgroundPlayback {
        BackgroundPlayback(isActive: scenePhase == .active, reduceMotion: reduceMotion, isLowPower: isLowPower)
    }

    func body(content: Content) -> some View {
        content
            .environment(\.isOverScenery, shown != nil)
            .preference(key: ShowsSceneryKey.self, value: shown != nil)
            .background {
                TimelineView(playback.sunSchedule) { timeline in
                    scenery
                        .task(id: wanted(at: timeline.date)) { await show(wanted(at: timeline.date)) }
                }
                .ignoresSafeArea()
                .accessibilityHidden(true)
            }
            .animation(.easeInOut(duration: 0.6), value: shown == nil)
            .task { await prepare() }
            .task {
                for await _ in NotificationCenter.default.notifications(named: .NSProcessInfoPowerStateDidChange).map({ _ in }) {
                    isLowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
                }
            }
    }

    @ViewBuilder private var scenery: some View {
        if let renderer, let shown {
            MetalBackgroundView(renderer: renderer, values: shown, style: BackgroundStyle(isDark: (chosenColorScheme ?? colorScheme) == .dark), playback: playback) { error in
                // White text on nothing would be unreadable, so go back to plain cards.
                self.renderer = nil
                self.shown = nil
                log(error)
            }
                .transition(.opacity)
        } else {
            Color.clear
        }
    }

    /// What should be on screen, or nil if it can't be drawn.
    private func wanted(at date: Date) -> SceneValues? {
        guard let coordinate, let biomes, renderer != nil else { return nil }
        return SceneValues(weather: weather, latitude: coordinate.latitude,
                           time: SolarTime(date: date, longitude: coordinate.longitude), biome: biomes.biome(at: coordinate))
    }

    private func prepare() async {
        guard renderer == nil else { return }
        do {
            biomes = try await BiomeGrid.load()
            renderer = try BackgroundRenderer()
        } catch { log(error) }
    }

    private func show(_ values: SceneValues?) async {
        guard let values, let renderer else {
            shown = nil
            return
        }
        do {
            if values.biome != loadedBiome {
                let plate = try await SceneryPlate.load(values.biome)
                guard !Task.isCancelled else { return }
                try renderer.setPlate(plate)
                loadedBiome = values.biome
            }
            shown = values
        } catch {
            shown = nil
            log(error)
        }
    }

    private func log(_ error: any Error) {
        Logger(subsystem: "SimpleWeather", category: "Background").error("No live background: \(error)")
    }
}

private struct WeatherCard: ViewModifier {
    @Environment(\.isOverScenery) private var isOverScenery

    func body(content: Content) -> some View {
        if isOverScenery {
            // No tint and no blur: the text's own soft shadow is all that separates it.
            content
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.55), radius: 1.5)
                .shadow(color: .black.opacity(0.45), radius: 5, y: 1)
                .overlay { RoundedRectangle(cornerRadius: 15).strokeBorder(.white.opacity(0.22), lineWidth: 0.5) }
                .environment(\.colorScheme, .dark)
        } else {
            content
                .background(.regularMaterial)
                .cornerRadius(15)
        }
    }
}

// MARK: - Previews

private struct SceneryPreview: View {
    let weather: SceneWeather
    let latitude: Double
    let longitude: Double

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    CurrentWeatherView(currentWeather: CurrentWeather(
                        date: .now, temperature: Measurement(value: 19, unit: .celsius), conditionDescription: "Partly Cloudy",
                        conditionSymbolName: "cloud.sun.fill", feelsLikeTemperature: Measurement(value: 18, unit: .celsius),
                        windSpeed: Measurement(value: 14, unit: .kilometersPerHour), windDirection: Measurement(value: 90, unit: .degrees),
                        humidityFraction: 0.5, uvIndexValue: 5, uvIndexCategory: "Moderate", precipitationIntensity: nil,
                        precipitationChance: 0.2, precipitationChanceToday: 0.2, pressure: Measurement(value: 1012, unit: .hectopascals)
                    ), locationName: "Preview")
                    HourlyWeatherView(hourlyForecasts: (0 ..< 8).map { hour in
                        HourlyForecast(date: .now.addingTimeInterval(Double(hour) * 3600), temperature: Measurement(value: 19, unit: .celsius),
                                       conditionSymbolName: "cloud.sun.fill", conditionDescription: "Partly Cloudy",
                                       precipitationChance: Double(hour % 3) / 10)
                    })
                }
            }
            .weatherBackground(weather, at: Coordinate(latitude: latitude, longitude: longitude))
            .navigationTitle("Preview")
        }
        .sceneryBars()
    }
}

#Preview("Mountains") { SceneryPreview(weather: .partlyCloudy, latitude: 51.18, longitude: -115.57) }
#Preview("Desert, dark") { SceneryPreview(weather: .partlyCloudy, latitude: 25.2, longitude: 55.27).preferredColorScheme(.dark) }
#Preview("Coast") { SceneryPreview(weather: .partlyCloudy, latitude: 44.65, longitude: -63.57) }
#Preview("City, heavy rain") { SceneryPreview(weather: .heavyRain, latitude: 43.65, longitude: -79.38) }
#Preview("Mountains, snow") { SceneryPreview(weather: .snow, latitude: 51.18, longitude: -115.57) }
