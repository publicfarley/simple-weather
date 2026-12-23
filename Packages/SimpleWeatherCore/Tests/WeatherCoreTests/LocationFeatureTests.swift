import Foundation
import Testing
@testable import WeatherCore

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

private func authorized(_ s: LocationFeature.State = .init()) -> LocationFeature.State {
    LocationFeature.reduce(s, .authorizationChanged(.authorized)).state
}

@Suite("LocationFeature")
struct LocationFeatureTests {
    private let toronto, nearToronto, ottawa: Coordinate

    init() throws {
        toronto = try #require(Coordinate(latitude: 43.65, longitude: -79.38))
        nearToronto = try #require(Coordinate(latitude: 43.651, longitude: -79.381))   // ~130 m
        ottawa = try #require(Coordinate(latitude: 45.42, longitude: -75.69))
    }

    @Test("launch starts locating and asks for the cache and authorization")
    func launch() {
        let r = LocationFeature.reduce(.init(), .launched)
        #expect(r.state.isLocating)
        #expect(r.effects == [.loadCachedFix, .requestAuthorization])
    }

    @Test("a fresh cached fix is used, a stale one is not", arguments: [
        (23.0, true), (25.0, false),
    ])
    func cachedFix(hoursOld: Double, used: Bool) {
        let cached = CachedFix(coordinate: toronto, cachedAt: t0.addingTimeInterval(-hoursOld * 3600))
        let r = LocationFeature.reduce(.init(isLocating: true), .cachedFixLoaded(cached, at: t0))
        #expect((r.state.fix == toronto) == used)
        #expect(r.state.fixSource == (used ? .cache : nil))
    }

    @Test("a cached fix never overrides a fix that already arrived")
    func cacheDoesNotOverride() {
        var s = LocationFeature.State(); s.fix = ottawa; s.fixSource = .device
        let r = LocationFeature.reduce(s, .cachedFixLoaded(CachedFix(coordinate: toronto, cachedAt: t0), at: t0))
        #expect(r.state.fix == ottawa)
    }

    @Test("becoming authorized requests a fix with a 5 second timeout")
    func authorizedRequestsFix() throws {
        let r = LocationFeature.reduce(.init(isLocating: true), .authorizationChanged(.authorized))
        let id = try #require(r.state.pendingRequest)
        #expect(r.effects == [.requestFix, .startTimeout(id, seconds: 5)])
    }

    @Test("a repeated authorized event does not request again")
    func authorizedTwice() {
        let r = LocationFeature.reduce(authorized(), .authorizationChanged(.authorized))
        #expect(r.effects.isEmpty)
    }

    @Test("denied clears the fix and reports it")
    func denied() {
        var s = authorized(); s.fix = toronto
        let r = LocationFeature.reduce(s, .authorizationChanged(.denied))
        #expect(r.state.fix == nil)
        #expect(!r.state.isLocating)
        #expect(r.state.failure == .denied)
    }

    @Test("first fix is stored and persisted")
    func firstFix() {
        let r = LocationFeature.reduce(authorized(), .fixReceived(toronto, at: t0))
        #expect(r.state.fix == toronto)
        #expect(r.state.fixSource == .device)
        #expect(!r.state.isLocating && r.state.pendingRequest == nil)
        #expect(r.effects == [.persistFix(toronto, at: t0)])
    }

    @Test("with a cached fix, a nearby device fix is not a move")
    func cachedThenNearby() {
        var s = authorized(); s.fix = toronto; s.fixSource = .cache
        let r = LocationFeature.reduce(s, .fixReceived(nearToronto, at: t0))
        #expect(r.state.fix == toronto)
        #expect(r.state.fixSource == .device)
        #expect(r.effects == [.persistFix(toronto, at: t0)])
    }

    @Test("with a cached fix, a distant device fix replaces it")
    func cachedThenFar() {
        var s = authorized(); s.fix = toronto; s.fixSource = .cache
        let r = LocationFeature.reduce(s, .fixReceived(ottawa, at: t0))
        #expect(r.state.fix == ottawa)
        #expect(r.effects == [.persistFix(ottawa, at: t0)])
    }

    @Test("after a device fix, a nearby fix keeps the old one and renews its time")
    func deviceThenNearby() {
        var s = authorized(); s.fix = toronto; s.fixSource = .device
        let r = LocationFeature.reduce(s, .fixReceived(nearToronto, at: t0 + 60))
        #expect(r.state.fix == toronto)
        #expect(r.effects == [.persistFix(toronto, at: t0 + 60)])
    }

    @Test("after a device fix, a distant fix replaces it")
    func deviceThenFar() {
        var s = authorized(); s.fix = toronto; s.fixSource = .device
        let r = LocationFeature.reduce(s, .fixReceived(ottawa, at: t0))
        #expect(r.state.fix == ottawa)
        #expect(r.effects == [.persistFix(ottawa, at: t0)])
    }

    @Test("small moves add up to a real one")
    func driftAddsUp() throws {
        let first = try #require(Coordinate(latitude: 43.6554, longitude: -79.38))     // ~600 m north
        let second = try #require(Coordinate(latitude: 43.6608, longitude: -79.38))    // ~1.2 km north
        var s = authorized(); s.fix = toronto; s.fixSource = .device
        let kept = LocationFeature.reduce(s, .fixReceived(first, at: t0))
        #expect(kept.state.fix == toronto)
        #expect(kept.effects == [.persistFix(toronto, at: t0)])
        #expect(LocationFeature.reduce(kept.state, .fixReceived(second, at: t0)).state.fix == second)
    }

    @Test("failure without a fix is reported; with a fix it is not")
    func failure() {
        let none = LocationFeature.reduce(authorized(), .fixFailed("boom"))
        #expect(none.state.failure == .unavailable("boom"))
        var s = authorized(); s.fix = toronto
        #expect(LocationFeature.reduce(s, .fixFailed("boom")).state.failure == nil)
    }

    @Test("a fix clears an earlier failure")
    func fixClearsFailure() {
        let failed = LocationFeature.reduce(authorized(), .fixFailed("boom")).state
        #expect(LocationFeature.reduce(failed, .fixReceived(toronto, at: t0)).state.failure == nil)
    }

    @Test("refresh requests a fix once, even if asked twice")
    func refreshDedupe() {
        var s = authorized(); s.pendingRequest = nil; s.isLocating = false
        let first = LocationFeature.reduce(s, .refreshRequested)
        #expect(first.effects.count == 2)
        #expect(LocationFeature.reduce(first.state, .refreshRequested).effects.isEmpty)
    }

    @Test("refresh while undetermined asks for authorization; while denied does nothing")
    func refreshOtherStates() {
        #expect(LocationFeature.reduce(.init(), .refreshRequested).effects == [.requestAuthorization])
        var d = LocationFeature.State(); d.authorization = .denied
        #expect(LocationFeature.reduce(d, .refreshRequested).effects.isEmpty)
    }

    @Test("timeout for the pending request ends locating and reports it")
    func timeout() throws {
        let s = authorized()
        let r = try LocationFeature.reduce(s, .requestTimedOut(#require(s.pendingRequest)))
        #expect(!r.state.isLocating)
        #expect(r.state.failure == .timedOut)
    }

    @Test("timeout for an old request is ignored")
    func staleTimeout() throws {
        let first = authorized()
        let oldID = try #require(first.pendingRequest)
        let done = LocationFeature.reduce(first, .fixReceived(toronto, at: t0)).state
        let second = LocationFeature.reduce(done, .refreshRequested).state
        let r = LocationFeature.reduce(second, .requestTimedOut(oldID))
        #expect(r.state == second)
    }

    @Test("a timeout does not discard an existing fix")
    func timeoutKeepsFix() throws {
        var s = authorized(); s.fix = toronto
        let r = try LocationFeature.reduce(s, .requestTimedOut(#require(s.pendingRequest)))
        #expect(r.state.fix == toronto)
        #expect(r.state.failure == nil)
    }
}

@Suite("LocationFeature effects")
struct LocationFeatureEffectTests {
    private let toronto: Coordinate

    init() throws {
        toronto = try #require(Coordinate(latitude: 43.65, longitude: -79.38))
    }

    @Test("timeout effect returns the timed-out action after sleeping")
    func timeoutEffect() async {
        let env = LocationEnvironment(now: { t0 }, requestAuthorization: {}, requestFix: {},
                                      loadCachedFix: { nil }, saveFix: { _ in }, sleep: { _ in })
        let out = await LocationFeature.perform(.startTimeout(RequestID(rawValue: 3), seconds: 5), env)
        guard case let .requestTimedOut(id)? = out.first else { Issue.record("expected timeout"); return }
        #expect(id == RequestID(rawValue: 3))
    }

    @Test("a cancelled sleep yields no action")
    func cancelledSleep() async {
        let env = LocationEnvironment(now: { t0 }, requestAuthorization: {}, requestFix: {},
                                      loadCachedFix: { nil }, saveFix: { _ in },
                                      sleep: { _ in throw CancellationError() })
        let out = await LocationFeature.perform(.startTimeout(RequestID(rawValue: 1), seconds: 5), env)
        #expect(out.isEmpty)
    }

    @Test("cache load carries the clock reading")
    func cacheLoad() async {
        let fix = CachedFix(coordinate: toronto, cachedAt: t0)
        let env = LocationEnvironment(now: { t0 }, requestAuthorization: {}, requestFix: {},
                                      loadCachedFix: { fix }, saveFix: { _ in }, sleep: { _ in })
        let out = await LocationFeature.perform(.loadCachedFix, env)
        guard case let .cachedFixLoaded(f, at)? = out.first else { Issue.record("expected action"); return }
        #expect(f == fix && at == t0)
    }
}
