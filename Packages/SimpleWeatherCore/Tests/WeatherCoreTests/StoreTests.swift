import Testing
@testable import WeatherCore

private enum Counter: Feature {
    struct State: Equatable { var value = 0; var log: [String] = [] }
    enum Action { case increment, doubled(Int) }
    enum Effect: Equatable { case double(Int) }
    typealias Environment = Void

    static func reduce(_ state: State, _ action: Action) -> Reduced<State, Effect> {
        switch action {
        case .increment:
            var next = state
            next.value += 1
            return Reduced(next, effects: [.double(next.value)])
        case let .doubled(n):
            var next = state
            next.log.append("doubled:\(n)")
            return Reduced(next)
        }
    }

    static func perform(_ effect: Effect, _ env: Void) async -> [Action] {
        switch effect {
        case let .double(n): [.doubled(n * 2)]
        }
    }
}

@Suite("Reducer and Store")
struct StoreTests {
    @Test("reduce is pure and emits effects")
    func reduceIsPure() {
        let result = Counter.reduce(.init(), .increment)
        #expect(result.state.value == 1)
        #expect(result.effects == [.double(1)])
    }

    @Test("Store feeds effect results back through the reducer")
    @MainActor
    func storeRunsEffects() async {
        let store = Store<Counter>(initial: .init(), environment: ())
        await store.send(.increment)
        #expect(store.state.value == 1)
        #expect(store.state.log == ["doubled:2"])
    }

    @Test("Store consumes a subscription stream")
    @MainActor
    func storeRunsSubscription() async {
        let store = Store<Counter>(initial: .init(), environment: ())
        let stream = AsyncStream<Counter.Action> { c in
            c.yield(.increment); c.yield(.increment); c.finish()
        }
        await store.run(subscription: stream)
        #expect(store.state.value == 2)
    }
}
