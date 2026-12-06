/// The result of a pure reduction: the next state plus the effects the shell must run.
public struct Reduced<State: Sendable, Effect: Sendable>: Sendable {
    public let state: State
    public let effects: [Effect]

    public init(_ state: State, effects: [Effect] = []) {
        self.state = state
        self.effects = effects
    }
}
