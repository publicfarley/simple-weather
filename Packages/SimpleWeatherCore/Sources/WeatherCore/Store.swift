import Observation

/// Main-actor shell around a `Feature`: applies actions through the pure reducer,
/// then runs the resulting effects and feeds their actions back in.
@MainActor
@Observable
public final class Store<F: Feature> {
    public private(set) var state: F.State
    private let environment: F.Environment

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

    /// Consumes a long-lived event source (e.g. location events) for the Store's lifetime.
    public func run(subscription: AsyncStream<F.Action>) async {
        for await action in subscription { await send(action) }
    }
}
