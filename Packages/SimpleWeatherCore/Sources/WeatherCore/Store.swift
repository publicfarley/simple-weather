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
    /// Callers suspended in `wait(until:)`, resumed when the state first meets their condition.
    @ObservationIgnored private var waiters: [Int: Waiter] = [:]
    @ObservationIgnored private var nextWaiterID = 0

    private struct Waiter {
        let condition: (F.State) -> Bool
        let continuation: CheckedContinuation<Void, Never>
    }

    public init(initial: F.State, environment: F.Environment) {
        self.state = initial
        self.environment = environment
    }

    /// Applies `action` and runs its effects to completion, including follow-up actions.
    public func send(_ action: F.Action) async {
        for effect in apply(action) {
            let followUps = await F.perform(effect, environment)
            for next in followUps { await send(next) }
        }
    }

    /// Applies `action` now and runs its effects in the background. Use for events and for
    /// effects that wait (timeouts), so nothing queues behind them.
    public func dispatch(_ action: F.Action) {
        for effect in apply(action) { spawn(effect) }
    }

    /// Dispatches `action`, then waits until the state meets `condition`, however long other
    /// effects (timeouts, say) keep running. For pull-to-refresh and similar.
    public func dispatch(_ action: F.Action, until condition: @escaping (F.State) -> Bool) async {
        dispatch(action)
        await wait(until: condition)
    }

    /// Waits until the state meets `condition`. Returns early if the calling task is cancelled.
    public func wait(until condition: @escaping (F.State) -> Bool) async {
        guard !condition(state) else { return }
        let id = nextWaiterID
        nextWaiterID += 1
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if Task.isCancelled {
                    continuation.resume()
                } else {
                    waiters[id] = Waiter(condition: condition, continuation: continuation)
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.resumeWaiter(id) }
        }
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

    private func apply(_ action: F.Action) -> [F.Effect] {
        let reduced = F.reduce(state, action)
        state = reduced.state
        for (id, waiter) in waiters where waiter.condition(state) { resumeWaiter(id) }
        return reduced.effects
    }

    private func resumeWaiter(_ id: Int) {
        waiters.removeValue(forKey: id)?.continuation.resume()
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
