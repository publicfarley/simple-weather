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
