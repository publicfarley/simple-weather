import Foundation

public struct RequestID: Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
}

public struct LocationEnvironment: Sendable {
    public var now: @Sendable () -> Date
    public var requestAuthorization: @Sendable () async -> Void
    public var requestFix: @Sendable () async -> Void
    public var loadCachedFix: @Sendable () async -> CachedFix?
    public var saveFix: @Sendable (CachedFix) async -> Void
    public var sleep: @Sendable (Duration) async throws -> Void

    public init(now: @escaping @Sendable () -> Date,
                requestAuthorization: @escaping @Sendable () async -> Void,
                requestFix: @escaping @Sendable () async -> Void,
                loadCachedFix: @escaping @Sendable () async -> CachedFix?,
                saveFix: @escaping @Sendable (CachedFix) async -> Void,
                sleep: @escaping @Sendable (Duration) async throws -> Void) {
        self.now = now
        self.requestAuthorization = requestAuthorization
        self.requestFix = requestFix
        self.loadCachedFix = loadCachedFix
        self.saveFix = saveFix
        self.sleep = sleep
    }
}

/// Device location: authorization, the current fix and its cache, and a timeout per request.
public enum LocationFeature: Feature {
    public enum Authorization: Equatable, Sendable { case notDetermined, denied, authorized }
    public enum FixSource: Equatable, Sendable { case cache, device }
    public enum Failure: Equatable, Sendable {
        case denied, timedOut
        case unavailable(String)

        public var message: String {
            switch self {
            case .denied: "Location access is off. Allow location access for this app in Settings."
            case .timedOut: "We couldn't determine your location. Please make sure location services are enabled for this app."
            case let .unavailable(text): text
            }
        }
    }

    public static let requestTimeoutSeconds = 5

    public struct State: Equatable, Sendable {
        public var authorization: Authorization = .notDetermined
        public var fix: Coordinate?
        public var fixSource: FixSource?
        public var isLocating = false
        public var failure: Failure?
        public var pendingRequest: RequestID?
        var requestCount = 0

        public init(isLocating: Bool = false) { self.isLocating = isLocating }
    }

    public enum Action: Sendable {
        case launched
        case cachedFixLoaded(CachedFix?, at: Date)
        case authorizationChanged(Authorization)
        case fixReceived(Coordinate, at: Date)
        case fixFailed(String)
        case refreshRequested
        case requestTimedOut(RequestID)
    }

    public enum Effect: Equatable, Sendable {
        case loadCachedFix
        case requestAuthorization
        case requestFix
        case persistFix(Coordinate, at: Date)
        case startTimeout(RequestID, seconds: Int)
    }

    public typealias Environment = LocationEnvironment

    private static func begin(_ s: inout State) -> [Effect] {
        s.requestCount += 1
        let id = RequestID(rawValue: s.requestCount)
        s.pendingRequest = id
        s.isLocating = true
        return [.requestFix, .startTimeout(id, seconds: requestTimeoutSeconds)]
    }

    public static func reduce(_ state: State, _ action: Action) -> Reduced<State, Effect> {
        var s = state
        switch action {
        case .launched:
            s.isLocating = true
            return Reduced(s, effects: [.loadCachedFix, .requestAuthorization])

        case let .cachedFixLoaded(cached, now):
            guard s.fix == nil, let cached,
                  !Staleness.isStale(cachedAt: cached.cachedAt, now: now, maxAge: Staleness.locationMaxAge)
            else { return Reduced(s) }
            s.fix = cached.coordinate
            s.fixSource = .cache
            return Reduced(s)

        case let .authorizationChanged(auth):
            let was = s.authorization
            s.authorization = auth
            switch auth {
            case .authorized:
                guard was != .authorized else { return Reduced(s) }
                s.failure = nil
                let effects = begin(&s)
                return Reduced(s, effects: effects)
            case .denied:
                s.fix = nil
                s.fixSource = nil
                s.isLocating = false
                s.pendingRequest = nil
                s.failure = .denied
                return Reduced(s)
            case .notDetermined:
                return Reduced(s)
            }

        case let .fixReceived(coordinate, now):
            s.isLocating = false
            s.pendingRequest = nil
            s.failure = nil
            s.fixSource = .device
            // Two fixes are never quite equal. Keeping the old one keeps its forecast too, and measuring from
            // it lets small moves add up to a real one.
            if let old = s.fix, !Geo.isSignificantMove(from: old, to: coordinate) {
                return Reduced(s, effects: [.persistFix(old, at: now)])
            }
            s.fix = coordinate
            return Reduced(s, effects: [.persistFix(coordinate, at: now)])

        case let .fixFailed(message):
            s.isLocating = false
            s.pendingRequest = nil
            if s.fix == nil { s.failure = .unavailable(message) }
            return Reduced(s)

        case .refreshRequested:
            switch s.authorization {
            case .authorized:
                guard s.pendingRequest == nil else { return Reduced(s) }
                let effects = begin(&s)
                return Reduced(s, effects: effects)
            case .notDetermined: return Reduced(s, effects: [.requestAuthorization])
            case .denied: return Reduced(s)
            }

        case let .requestTimedOut(id):
            guard s.pendingRequest == id else { return Reduced(s) }
            s.pendingRequest = nil
            s.isLocating = false
            if s.fix == nil { s.failure = .timedOut }
            return Reduced(s)
        }
    }

    public static func perform(_ effect: Effect, _ env: Environment) async -> [Action] {
        switch effect {
        case .loadCachedFix:
            return [.cachedFixLoaded(await env.loadCachedFix(), at: env.now())]
        case .requestAuthorization:
            await env.requestAuthorization()
            return []
        case .requestFix:
            await env.requestFix()
            return []
        case let .persistFix(coordinate, at):
            await env.saveFix(CachedFix(coordinate: coordinate, cachedAt: at))
            return []
        case let .startTimeout(id, seconds):
            do { try await env.sleep(.seconds(seconds)) } catch { return [] }
            return [.requestTimedOut(id)]
        }
    }
}
