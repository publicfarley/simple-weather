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

private enum Slow: Feature {
    struct State: Equatable { var events: [String] = [] }
    enum Action { case start, tick(Int), done }
    enum Effect: Equatable { case wait }
    typealias Environment = @Sendable () async -> Void

    static func reduce(_ state: State, _ action: Action) -> Reduced<State, Effect> {
        var next = state
        switch action {
        case .start: next.events.append("start"); return Reduced(next, effects: [.wait])
        case let .tick(n): next.events.append("tick\(n)"); return Reduced(next)
        case .done: next.events.append("done"); return Reduced(next)
        }
    }
    static func perform(_ effect: Effect, _ env: @Sendable () async -> Void) async -> [Action] {
        await env(); return [.done]
    }
}

extension StoreTests {
    @Test("dispatch does not wait for effects, so later actions are not blocked")
    @MainActor
    func dispatchDoesNotBlock() async {
        let gate = AsyncStream<Void>.makeStream()
        let store = Store<Slow>(initial: .init(), environment: { for await _ in gate.stream { break } })
        store.dispatch(.start)
        store.dispatch(.tick(1))                      // processed while .wait is still pending
        #expect(store.state.events == ["start", "tick1"])
        gate.continuation.yield()
        await store.idle()
        #expect(store.state.events == ["start", "tick1", "done"])
    }

    @Test("run accepts any async sequence of actions")
    @MainActor
    func runAnySequence() async {
        let store = Store<Counter>(initial: .init(), environment: ())
        await store.run(subscription: AsyncStream<Int> { c in c.yield(1); c.yield(2); c.finish() }.map { _ in Counter.Action.increment })
        #expect(store.state.value == 2)
    }
}

