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
    /// Fades the live weather in behind this view. It stays plain without weather or a place, if
    /// scenery fails to load, or without a `SceneryLibrary` in the environment.
    func weatherBackground(_ weather: SceneWeather?, at coordinate: Coordinate?) -> some View {
        modifier(WeatherBackground(subject: weather.flatMap { weather in coordinate.map { .live(weather, $0) } }))
    }

    /// Fades one chosen scene in behind this view, whatever the time.
    func weatherBackground(_ values: SceneValues) -> some View { modifier(WeatherBackground(subject: .fixed(values))) }

    /// Put this on a navigation stack holding a `weatherBackground`, so its title and buttons turn
    /// light while scenery shows.
    func sceneryBars() -> some View { modifier(SceneryBars()) }

    /// For the root of a navigation stack in front of a `weatherBackground`: lets it show through, with a
    /// light title and buttons over scenery. `plain` fills the stack while there is no scenery.
    func clearOverScenery(plain: Color = .clear) -> some View { modifier(ClearOverScenery(plain: plain)) }

    /// Undoes the light text of `sceneryBars()`, for views that bring their own background.
    func chosenAppearance() -> some View { modifier(ChosenAppearance()) }

    /// The card style for forecasts: a plain material, or barely tinted over the live background.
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

private struct ClearOverScenery: ViewModifier {
    let plain: Color

    @Environment(\.isOverScenery) private var isOverScenery

    func body(content: Content) -> some View {
        content
            .scrollContentBackground(.hidden)
            .toolbarColorScheme(isOverScenery ? .dark : nil, for: .navigationBar)
            .containerBackground(isOverScenery ? .clear : plain, for: .navigation)
    }
}

private struct ChosenAppearance: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.chosenColorScheme) private var chosenColorScheme

    func body(content: Content) -> some View { content.environment(\.colorScheme, chosenColorScheme ?? colorScheme) }
}

/// What a background shows.
private enum BackgroundSubject: Equatable {
    case live(SceneWeather, Coordinate)
    case fixed(SceneValues)
}

/// One scene on screen. A new scene is drawn out of sight, then fades in over the one before.
private struct BackgroundLayer: Identifiable {
    let renderer: BackgroundRenderer
    var values: SceneValues
    var isRevealed = false

    var id: ObjectIdentifier { ObjectIdentifier(renderer) }
}

private struct WeatherBackground: ViewModifier {
    private struct Request: Equatable {
        let subject: BackgroundSubject?
        let date: Date
    }

    private static let fade = Animation.easeInOut(duration: 0.8)

    let subject: BackgroundSubject?

    @Environment(SceneryLibrary.self) private var library: SceneryLibrary?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.chosenColorScheme) private var chosenColorScheme
    @State private var isLowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    /// Oldest first. Usually one; two while one fades in over the other.
    @State private var layers: [BackgroundLayer] = []
    @State private var hasFailed = false

    private var playback: BackgroundPlayback {
        BackgroundPlayback(isActive: scenePhase == .active, reduceMotion: reduceMotion, isLowPower: isLowPower)
    }

    private var showsScenery: Bool { layers.contains(where: \.isRevealed) }

    func body(content: Content) -> some View {
        content
            .environment(\.isOverScenery, showsScenery)
            .preference(key: ShowsSceneryKey.self, value: showsScenery)
            // A title already on screen when scenery arrives keeps its dark text without this.
            .toolbarColorScheme(showsScenery ? .dark : nil, for: .navigationBar)
            .background {
                ZStack {
                    // Scenery turns the app dark for its text at once; without this it would fade in from black.
                    Rectangle().fill(.background).environment(\.colorScheme, chosenColorScheme ?? colorScheme)
                    TimelineView(playback.sunSchedule) { timeline in
                        let request = Request(subject: subject, date: timeline.date)
                        Color.clear.task(id: request) { await show(request) }
                    }
                    ForEach(layers) { layer in
                        // A covered layer keeps its last frame, so a fade never costs twice the power.
                        MetalBackgroundView(renderer: layer.renderer, values: layer.values, style: style,
                                            playback: layer.id == layers.last?.id ? playback : .paused,
                                            onFirstFrame: { reveal(layer.id) }, onFailure: fail)
                            .opacity(layer.isRevealed ? 1 : 0)
                            .transition(.opacity)
                    }
                }
                .ignoresSafeArea()
                .accessibilityHidden(true)
            }
            .task {
                for await _ in NotificationCenter.default.notifications(named: .NSProcessInfoPowerStateDidChange).map({ _ in }) {
                    isLowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
                }
            }
    }

    private var style: BackgroundStyle { BackgroundStyle(isDark: (chosenColorScheme ?? colorScheme) == .dark) }

    private func show(_ request: Request) async {
        guard let library, let subject = request.subject, !hasFailed else {
            withAnimation(Self.fade) { layers = [] }
            return
        }
        do {
            let values = try await values(for: subject, at: request.date, library: library)
            if let last = layers.indices.last, !values.needsNewPicture(after: layers[last].values) {
                layers[last].values = values
                return
            }
            let renderer = try await library.renderer(for: values.biome)
            guard !Task.isCancelled else { return }
            layers.removeAll { !$0.isRevealed }
            layers.append(BackgroundLayer(renderer: renderer, values: values))
        } catch {
            guard !Task.isCancelled else { return }
            withAnimation(Self.fade) { layers = [] }
            log(error)
        }
    }

    private func values(for subject: BackgroundSubject, at date: Date, library: SceneryLibrary) async throws -> SceneValues {
        switch subject {
        case let .fixed(values): values
        case let .live(weather, coordinate):
            try await SceneValues(weather: weather, latitude: coordinate.latitude,
                                  time: SolarTime(date: date, longitude: coordinate.longitude), biome: library.biome(at: coordinate))
        }
    }

    private func reveal(_ id: BackgroundLayer.ID) {
        guard let index = layers.firstIndex(where: { $0.id == id }) else { return }
        withAnimation(Self.fade) { layers[index].isRevealed = true } completion: {
            // Fully covered now.
            guard let index = layers.firstIndex(where: { $0.id == id }) else { return }
            layers.removeSubrange(..<index)
        }
    }

    private func fail(_ error: any Error) {
        // White text on nothing would be unreadable, so go back to plain cards.
        hasFailed = true
        withAnimation(Self.fade) { layers = [] }
        log(error)
    }

    private func log(_ error: any Error) {
        Logger(subsystem: "SimpleWeather", category: "Background").error("No live background: \(error)")
    }
}

private struct WeatherCard: ViewModifier {
    @Environment(\.isOverScenery) private var isOverScenery
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.chosenColorScheme) private var chosenColorScheme

    func body(content: Content) -> some View {
        if isOverScenery {
            // Barely tinted, so white text holds up over snow and bright cloud. No blur: it would hide the
            // scenery, and cost power behind a moving picture.
            content
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.55), radius: 1.5)
                .shadow(color: .black.opacity(0.45), radius: 5, y: 1)
                .background(.black.opacity(0.10), in: RoundedRectangle(cornerRadius: 15))
                .overlay { RoundedRectangle(cornerRadius: 15).strokeBorder(.white.opacity(0.22), lineWidth: 0.5) }
                .environment(\.colorScheme, .dark)
        } else {
            content
                .background(.regularMaterial)
                .cornerRadius(15)
                // As it fades out for scenery, the app is already dark for the scenery's text.
                .environment(\.colorScheme, chosenColorScheme ?? colorScheme)
        }
    }
}
