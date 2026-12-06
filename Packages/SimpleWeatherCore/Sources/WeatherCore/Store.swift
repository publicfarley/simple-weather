import Observation

/// Main-actor shell around a `Feature`: applies actions through the pure reducer,
/// then runs the resulting effects and feeds their actions back in.
@MainActor
@Observable
public final class Store<F: Feature> {
    public private(set) var state: F.State
    private let environment: F.Environment
    @ObservationIgnored private var running: [Int: Task<Void, Never>] = [:]
    @ObservationIgnored private var nextTaskID = 0

    public init(initial: F.State, environment: F.Environment) {
        self.state = initial
        self.environment = environment
    }

    /// Applies `action` and runs its effects to completion, including follow-up actions.
    public func send(_ action: F.Action) async {
        let reduced = F.reduce(state, action)
        state = reduced.state
        for effect in reduced.effects {
            let followUps = await F.perform(effect, environment)
            for next in followUps { await send(next) }
        }
    }

    /// Applies `action` now and runs its effects in the background. Use for events and for
    /// effects that wait (timeouts), so nothing queues behind them.
    public func dispatch(_ action: F.Action) {
        let reduced = F.reduce(state, action)
        state = reduced.state
        for effect in reduced.effects { spawn(effect) }
    }

    /// Waits until every background effect started by `dispatch` has finished.
    public func idle() async {
        while let task = running.values.first { await task.value }
    }

    /// Consumes a long-lived event source (e.g. location events) for the Store's lifetime.
    public func run<S: AsyncSequence>(subscription: S) async where S.Element == F.Action {
        // Iterate with `next(isolation:)` so the iterator stays on the main actor rather than
        // being sent to a @concurrent context, which the generic `for try await` loop would do.
        var iterator = subscription.makeAsyncIterator()
        do {
            while let action = try await iterator.next(isolation: #isolation) { dispatch(action) }
        } catch {}
    }

    private func spawn(_ effect: F.Effect) {
        let id = nextTaskID
        nextTaskID += 1
        let env = environment
        running[id] = Task { [weak self] in
            let followUps = await F.perform(effect, env)
            guard let self else { return }
            for next in followUps { self.dispatch(next) }
            self.running[id] = nil
        }
    }
}
