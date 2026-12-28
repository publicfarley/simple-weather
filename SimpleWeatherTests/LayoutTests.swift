import Foundation
import SwiftUI
import Testing
import WeatherCore
@testable import SimpleWeather

@Suite("Dashboard columns")
struct DashboardColumnsTests {
    @Test("narrow panes use one column", arguments: [0, 320, 474, 639.5])
    func oneColumn(width: Double) {
        #expect(DashboardColumns(width: width, isAccessibilitySize: false) == .one)
    }

    @Test("wide panes use two columns", arguments: [640, 672, 699.5, 834, 1032, 1376])
    func twoColumns(width: Double) {
        #expect(DashboardColumns(width: width, isAccessibilitySize: false) == .two)
    }

    @Test("accessibility text sizes use one column, however wide the pane",
          arguments: DynamicTypeSize.allCases.filter(\.isAccessibilitySize), [640, 1376])
    func accessibilitySizes(size: DynamicTypeSize, width: Double) {
        #expect(DashboardColumns(width: width, isAccessibilitySize: size.isAccessibilitySize) == .one)
    }

    @Test("the forecast may fill the widest iPad window, 1376 pt, but not much more")
    func contentWidthLimit() {
        #expect(DashboardColumns.maxContentWidth == 1400)
    }
}

@Suite("Root layout")
struct RootLayoutTests {
    @Test("regular widths show the sidebar")
    func regular() { #expect(RootLayout(.regular) == .sidebar) }

    @Test("compact and unknown widths show the stack", arguments: [UserInterfaceSizeClass.compact, nil])
    func compact(sizeClass: UserInterfaceSizeClass?) { #expect(RootLayout(sizeClass) == .stack) }
}

@Suite("Screens open in a window")
struct RootScreensTests {
    /// Every mix of open screens.
    private static let all: [RootScreens] = (0 ..< 16).map { bits in
        RootScreens(locationList: bits & 1 != 0, addPlace: bits & 2 != 0, about: bits & 4 != 0, gallery: bits & 8 != 0)
    }

    @Test("choosing a place closes everything over it, the gallery too", arguments: all, [RootLayout.stack, .sidebar])
    func show(open: RootScreens, layout: RootLayout) {
        var screens = open
        screens.perform(.show(.current), in: layout)
        #expect(screens == RootScreens())
    }

    @Test("About closes everything over it", arguments: all, [RootLayout.stack, .sidebar])
    func about(open: RootScreens, layout: RootLayout) {
        var screens = open
        screens.perform(.about, in: layout)
        #expect(screens == RootScreens(about: true))
    }

    @Test("Add a Place opens on top of the list in a stack, and alone beside the sidebar", arguments: all)
    func addPlace(open: RootScreens) {
        var stack = open, sidebar = open
        stack.perform(.addPlace, in: .stack)
        sidebar.perform(.addPlace, in: .sidebar)
        #expect(stack == RootScreens(locationList: true, addPlace: true))
        #expect(sidebar == RootScreens(addPlace: true))
    }

    @Test("a refresh, or hiding the sidebar, leaves every screen open", arguments: all, [WindowCommand.refresh, .toggleSidebar])
    func leavesOpen(open: RootScreens, command: WindowCommand) {
        var screens = open
        screens.perform(command, in: .stack)
        #expect(screens == open)
    }

    @Test("Add a Place stays open as a window widens and narrows")
    func addPlaceSurvivesResizing() {
        var screens = RootScreens(locationList: true, addPlace: true)
        screens.adapt(to: .sidebar)
        #expect(screens == RootScreens(addPlace: true))
        screens.adapt(to: .stack)
        #expect(screens == RootScreens(locationList: true, addPlace: true))
    }

    @Test("the gallery stays open as a window widens and narrows", arguments: [RootLayout.stack, .sidebar])
    func gallerySurvivesResizing(layout: RootLayout) {
        var screens = RootScreens(about: true, gallery: true)
        screens.adapt(to: layout)
        #expect(screens == RootScreens(about: true, gallery: true))
    }
}

@Suite("Location card size")
@MainActor
struct LocationCardSizeTests {
    /// The narrowest sidebar, less the list's side margins.
    private static let width: CGFloat = 288

    private func size(region: String, at typeSize: DynamicTypeSize) throws -> CGSize {
        let place = Place(id: PlaceID(rawValue: UUID()), name: "Springfield, \(region)",
                          coordinate: try #require(Coordinate(latitude: 40, longitude: -89)), kind: .saved, timeZone: .gmt)
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let current = WeatherSnapshot.Current(
            date: start, temperature: .init(value: 4, unit: .celsius), apparentTemperature: .init(value: 1, unit: .celsius),
            windSpeed: .init(value: 9, unit: .kilometersPerHour), windDirection: nil, humidity: 0.9, uvIndex: 0,
            conditionRaw: "drizzle", conditionDescription: "Drizzle", symbolName: "cloud.drizzle",
            precipitationIntensity: nil, pressure: .init(value: 1012, unit: .hectopascals), cloudCover: 1,
            visibility: .init(value: 10, unit: .kilometers), isDaylight: true)
        let today = WeatherSnapshot.Day(date: start, high: .init(value: 6, unit: .celsius), low: .init(value: 2, unit: .celsius),
                                        conditionRaw: "drizzle", conditionDescription: "Drizzle", symbolName: "cloud.drizzle",
                                        precipitationChance: 0.9)
        let summary = try WeatherSummary(snapshot: WeatherSummarySnapshot(current: current, daily: [today]), fetchedAt: start)
        let card = LocationCard(model: LocationCardModel(place: place, summary: .loaded(summary), isSelected: true),
                                now: start)
        let renderer = ImageRenderer(content: card
            .environment(\.dynamicTypeSize, typeSize)
            .environment(\.locale, Locale(identifier: "en_US")))
        renderer.proposedSize = ProposedViewSize(width: Self.width, height: nil)
        let image = try #require(renderer.cgImage)
        return CGSize(width: CGFloat(image.width) / renderer.scale, height: CGFloat(image.height) / renderer.scale)
    }

    @Test("the card fits the narrowest sidebar at every text size", arguments: DynamicTypeSize.allCases)
    func fits(typeSize: DynamicTypeSize) throws {
        #expect(try size(region: "Saint Helena, Ascension and Tristan da Cunha", at: typeSize).width <= Self.width + 1)
    }

    @Test("a long region wraps rather than being cut off", arguments: DynamicTypeSize.allCases)
    func regionWraps(typeSize: DynamicTypeSize) throws {
        let long = try size(region: "Saint Helena, Ascension and Tristan da Cunha", at: typeSize)
        #expect(try long.height > size(region: "ON", at: typeSize).height + 1)
    }
}
