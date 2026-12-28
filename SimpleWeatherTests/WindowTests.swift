import Foundation
import SwiftUI
import Testing
import WeatherCore
@testable import SimpleWeather

@Suite("Window request")
struct WindowRequestTests {
    private let launch = UUID(), place = PlaceID(rawValue: UUID())

    @Test("a request from this launch gives its place")
    func thisLaunch() {
        #expect(WindowRequest(id: UUID(), launch: launch, place: place).placeID(inLaunch: launch) == place)
    }

    @Test("a request from an earlier launch gives My Location")
    func earlierLaunch() {
        #expect(WindowRequest(id: UUID(), launch: UUID(), place: place).placeID(inLaunch: launch) == nil)
    }

    @Test("a request without a place gives My Location")
    func noPlace() {
        #expect(WindowRequest(id: UUID(), launch: launch, place: nil).placeID(inLaunch: launch) == nil)
    }

    @Test("a request survives being stored by the system")
    func roundTrip() throws {
        let request = WindowRequest(id: UUID(), launch: launch, place: place)
        #expect(try JSONDecoder().decode(WindowRequest.self, from: JSONEncoder().encode(request)) == request)
    }
}

@Suite("Place shortcuts")
struct PlaceShortcutTests {
    @Test("the first nine saved places get the keys 1 to 9", arguments: zip(0..<9, "123456789"))
    func keys(index: Int, key: Character) {
        #expect(PlaceShortcut.key(forSavedPlaceAt: index) == KeyEquivalent(key))
    }

    @Test("other positions get no key", arguments: [-1, 9, 40])
    func noKey(index: Int) {
        #expect(PlaceShortcut.key(forSavedPlaceAt: index) == nil)
    }
}

@Suite("What the menus see of a window")
struct FocusedWeatherWindowTests {
    private let id = WindowID(rawValue: UUID()), paris = MenuPlace(id: PlaceID(rawValue: UUID()), name: "Paris")

    private func window(places: [MenuPlace], layout: RootLayout = .sidebar, showsSidebar: Bool = true,
                        canRefresh: Bool = true) -> FocusedWeatherWindow {
        FocusedWeatherWindow(id: id, places: places, layout: layout, showsSidebar: showsSidebar,
                             canRefresh: canRefresh, perform: { _ in })
    }

    @Test("drawing the window again changes nothing, so an open menu is not rebuilt")
    func unchanged() {
        #expect(window(places: [paris]) == window(places: [paris]))
    }

    @Test("the sidebar can be hidden only where it is on screen")
    func sidebarToggle() {
        #expect(window(places: []).canToggleSidebar)
        #expect(window(places: [], showsSidebar: false).canToggleSidebar)
        #expect(!window(places: [], layout: .stack).canToggleSidebar)
        #expect(!window(places: [], canRefresh: false).canToggleSidebar, "About covers it")
    }

    @Test("a saved, removed or renamed place, another layout, a hidden sidebar, and About each change the menus")
    func changed() {
        let before = window(places: [paris])
        #expect(before != window(places: []))
        #expect(before != window(places: [MenuPlace(id: paris.id, name: "Lyon")]))
        #expect(before != window(places: [paris], layout: .stack))
        #expect(before != window(places: [paris], showsSidebar: false))
        #expect(before != window(places: [paris], canRefresh: false))
    }
}
