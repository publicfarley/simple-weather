import Foundation
import Testing
@testable import WeatherCore

private let toronto = Coordinate(latitude: 43.65, longitude: -79.38)!
private let candidate = PlaceCandidate(name: "Toronto, ON, Canada", coordinate: toronto)

private func searching(_ q: String) -> SearchFeature.State {
    var s = SearchFeature.reduce(.init(), .queryChanged(q)).state
    s = SearchFeature.reduce(s, .submitted).state
    return s
}

@Suite("PlaceCandidate validation")
struct PlaceCandidateTests {
    @Test("valid input is accepted and the name is trimmed")
    func valid() {
        let c = PlaceCandidate(name: "  Paris, France ", latitude: 48.85, longitude: 2.35)
        #expect(c?.name == "Paris, France")
    }

    @Test("bad coordinates or blank names are rejected", arguments: [
        ("Paris", 91.0, 2.0), ("Paris", 48.0, 181.0), ("Paris", Double.nan, 2.0),
        ("Paris", 48.0, Double.infinity), ("", 48.0, 2.0), ("   ", 48.0, 2.0),
    ])
    func invalid(name: String, lat: Double, lon: Double) {
        #expect(PlaceCandidate(name: name, latitude: lat, longitude: lon) == nil)
    }
}

@Suite("SearchFeature")
struct SearchFeatureTests {
    @Test("typing updates the query without searching")
    func typing() {
        let r = SearchFeature.reduce(.init(), .queryChanged("Tor"))
        #expect(r.state.query == "Tor")
        #expect(r.effects.isEmpty)
        #expect(r.state.status == .idle)
    }

    @Test("submitting searches the trimmed query")
    func submit() {
        let typed = SearchFeature.reduce(.init(), .queryChanged("  Toronto "))
        let r = SearchFeature.reduce(typed.state, .submitted)
        #expect(r.state.status == .searching("Toronto"))
        #expect(r.effects == [.search("Toronto")])
    }

    @Test("submitting a blank query does nothing", arguments: ["", "   "])
    func blankSubmit(q: String) {
        let typed = SearchFeature.reduce(.init(), .queryChanged(q)).state
        let r = SearchFeature.reduce(typed, .submitted)
        #expect(r.effects.isEmpty)
        #expect(r.state.status == .idle)
    }

    @Test("submitting twice while searching does not search twice")
    func submitDedupe() {
        let r = SearchFeature.reduce(searching("Toronto"), .submitted)
        #expect(r.effects.isEmpty)
    }

    @Test("results for the current query are shown")
    func resultsLoaded() {
        let r = SearchFeature.reduce(searching("Toronto"), .resultsLoaded(query: "Toronto", [candidate]))
        #expect(r.state.results == [candidate])
        #expect(r.state.status == .finished("Toronto"))
    }

    @Test("an empty result is finished, not failed")
    func emptyResults() {
        let r = SearchFeature.reduce(searching("Zzzz"), .resultsLoaded(query: "Zzzz", []))
        #expect(r.state.results.isEmpty)
        #expect(r.state.status == .finished("Zzzz"))
    }

    @Test("a stale response for an earlier query is dropped")
    func staleResponse() {
        var s = searching("Tor")
        s = SearchFeature.reduce(s, .queryChanged("Toronto")).state
        s = SearchFeature.reduce(s, .submitted).state
        let r = SearchFeature.reduce(s, .resultsLoaded(query: "Tor", [candidate]))
        #expect(r.state == s)
        #expect(r.state.results.isEmpty)
    }

    @Test("a stale response after the query was edited is dropped")
    func editedAfterSubmit() {
        let s = SearchFeature.reduce(searching("Toronto"), .queryChanged("Toront")).state
        let r = SearchFeature.reduce(s, .resultsLoaded(query: "Toronto", [candidate]))
        #expect(r.state == s)
    }

    @Test("a stale failure is dropped")
    func staleFailure() {
        var s = searching("Tor")
        s = SearchFeature.reduce(s, .queryChanged("Toronto")).state
        let r = SearchFeature.reduce(s, .failed(query: "Tor", .offline))
        #expect(r.state == s)
    }

    @Test("a failure for the current query is reported and clears results")
    func failure() {
        var s = searching("Toronto")
        s.results = [candidate]
        let r = SearchFeature.reduce(s, .failed(query: "Toronto", .offline))
        #expect(r.state.status == .failed(WeatherFetchError.offline.message))
        #expect(r.state.results.isEmpty)
    }

    @Test("clearing the query clears results")
    func clearing() {
        var s = SearchFeature.reduce(searching("Toronto"), .resultsLoaded(query: "Toronto", [candidate])).state
        s = SearchFeature.reduce(s, .queryChanged("")).state
        #expect(s.results.isEmpty)
        #expect(s.status == .idle)
    }

    @Test("reset returns to the initial state")
    func reset() {
        #expect(SearchFeature.reduce(searching("Toronto"), .reset).state == .init())
    }
}

@Suite("SearchFeature effects")
struct SearchFeatureEffectTests {
    @Test("a successful search returns the results with its query")
    func success() async {
        let env = SearchEnvironment(search: { _ in [candidate] })
        let out = await SearchFeature.perform(.search("Toronto"), env)
        guard case let .resultsLoaded(q, r)? = out.first else { Issue.record("expected results"); return }
        #expect(q == "Toronto" && r == [candidate])
    }

    @Test("a thrown error is mapped and carries its query")
    func failure() async {
        let env = SearchEnvironment(search: { _ in throw URLError(.notConnectedToInternet) })
        let out = await SearchFeature.perform(.search("Toronto"), env)
        guard case let .failed(q, e)? = out.first else { Issue.record("expected failure"); return }
        #expect(q == "Toronto" && e == .offline)
    }

    @Test("a cancelled search yields no action")
    func cancelled() async {
        let env = SearchEnvironment(search: { _ in throw CancellationError() })
        #expect(await SearchFeature.perform(.search("x"), env).isEmpty)
    }
}
