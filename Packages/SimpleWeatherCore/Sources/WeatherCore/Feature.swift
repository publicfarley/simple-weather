/// A unit of app behaviour: a pure `reduce` and an impure `perform`.
public protocol Feature: Sendable {
    associatedtype State: Equatable & Sendable
    associatedtype Action: Sendable
    associatedtype Effect: Sendable & Equatable
    associatedtype Environment: Sendable

    /// PURE: no I/O, no clock, no randomness. Same inputs, same output.
    static func reduce(_ state: State, _ action: Action) -> Reduced<State, Effect>

    /// IMPURE: runs one effect against the environment and returns follow-up actions.
    static func perform(_ effect: Effect, _ env: Environment) async -> [Action]
}
