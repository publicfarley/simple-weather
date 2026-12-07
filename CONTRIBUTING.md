# Contributing

These rules apply to every change, including one-line fixes.

## Language and platform

- Swift 6 strict concurrency. No `@preconcurrency`, no `@unchecked Sendable`, no suppressed
  concurrency warnings. If it doesn't compile cleanly, the design is wrong.
- Latest production iOS / iPadOS only. No availability checks for older versions.
- SwiftUI only. Use UIKit only when there is no SwiftUI equivalent, and raise it first.

## Optionals

- Never force unwrap (`!`), force cast (`as!`) or force try (`try!`), in app code or tests.
  Use `guard let` / `if let`, `??`, optional chaining, or throw a real error.
- No implicitly unwrapped optionals (`T!`).
- An optional that "can't be nil" is a modelling error: fix the type so the impossible state
  can't be expressed.

## Architecture

- Functional core, imperative shell. Business logic is pure functions over values in
  `WeatherCore`; effects live only in the shell (`WeatherLive` and the app target).
- Model with value types: `struct` and `enum` by default. A `class` needs justification.
- Shared mutable state is an `actor`. There is no other permitted mechanism.
- Async work at boundaries uses `async`/`await`. No completion handlers, no Combine.
- Reducers are pure and synchronous. Side effects are returned as values, not performed.

## Boundaries

- External data (network, disk, user input, system APIs) is validated at the boundary and
  parsed into immutable domain values before it enters the core.
- Domain values are converted to transport or persistence types on the way out.
- Domain types are not `Codable` against a wire format. Use separate DTOs.

## Testing

- Swift Testing, not XCTest.
- Tests are deterministic: no sleeps, real clocks, network, or shared global state.
- Inject time, randomness and IDs as dependencies.
- The core is unit tested with zero mocks; it is pure functions.
- Coverage goals: 90%+ for pure rules and reducers, 85%+ for persistence.

## Workflow

1. Branch from `main` (`feature/...`, `fix/...`).
2. Implement the change with tests.
3. Run `swift test` in `Packages/SimpleWeatherCore`, the app tests in Xcode, `swiftlint lint`
   and `swiftformat .`.
4. Write plain commit messages: a subject line and a body.
5. Merge to `main` once the change is reviewed.
