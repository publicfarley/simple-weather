// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SimpleWeatherCore",
    platforms: [.iOS("27.0"), .watchOS("27.0"), .macOS("27.0")],
    products: [
        .library(name: "WeatherCore", targets: ["WeatherCore"]),
        .library(name: "WeatherLive", targets: ["WeatherLive"]),
    ],
    targets: [
        // Pure functional core: no WeatherKit, SwiftUI, UIKit, CoreLocation, MapKit or SwiftData.
        .target(name: "WeatherCore"),
        // Imperative shell adapters (WeatherKit, CoreLocation, MapKit, SwiftData).
        .target(name: "WeatherLive", dependencies: ["WeatherCore"]),
        .testTarget(name: "WeatherCoreTests", dependencies: ["WeatherCore"]),
    ]
)
