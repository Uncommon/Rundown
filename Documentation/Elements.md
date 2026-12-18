# Rundown elements

The same elements work with [Swift Testing](SwiftTesting.md) and [XCTest](XCTest.md). Examples below use Swift Testing assertions.

## Examples and groups

Tests are organized into examples and groups:

- An **example** is a test body, with a description of the behavior it checks. Examples are created with `it`.
- A **group** collects related examples and can contain other groups. Groups are created with `describe` (identifying a feature) or `context` (identifying a scenario). The distiction between the two is only conceptual; they function the same.

Example and group descriptions form a sentence identifying each example, such as "Cart, with two items, adds the prices" as seen below.

Call the `spec` function inside a Swift Testing or XCTest test function. It creates the outer group, then executes the examples, and any supporting setup and cleanup, declared inside its closure:

```swift
try spec("Cart") {
  context("with two items") {
    let cart = Cart(prices: [19, 23])
    it("adds the prices") {
      #expect(cart.total == 42)
    }
  }
}
```

Groups can be built in helper functions and reused. Put `MainActor` isolated helpers in a type conforming to the `MainActorDSL` protocol.

## Hooks

Hooks define setup and cleanup steps:

| Hooks | Scope |
| --- | --- |
| `beforeAll`, `afterAll` | Once for their group |
| `beforeEach`, `afterEach` | Every example, including nested examples |
| `beforeEachPeer`, `afterEachPeer` | Each immediate child; a nested group is one unit |
| `aroundEach`, `aroundEachPeer` | Wrap the corresponding setup, example or group, and cleanup |

Outer per-example setup runs first; cleanup unwinds from inner groups outward. "Around" hooks receive a callback for the inner lifecycle, letting setup and cleanup share one scope. For example:

```swift
let lock = NSRecursiveLock()

aroundEach("shared resource") { run in
  lock.lock()
  defer { lock.unlock() }
  try run()
}
```

## Fixtures

A `Fixture` supplies a fresh value to each example that runs:

```swift
final class Counter {
  var value = 0
}

let counter = Fixture { Counter() }

try spec("Counter") {
  it("increments its value", using: counter) { counter in
    counter.value += 1
    #expect(counter.value == 1)
  }
  it("starts the next example at zero", using: counter) { counter in
    #expect(counter.value == 0)
  }
}
```

The factory runs after `beforeEach`. An optional `cleanup:` closure runs after the example, before `afterEach`, including when the example throws. No fixture is created for an example that does not run.

Use `AsyncFixture`, `MainActorFixture`, or `AsyncMainActorFixture` when the factory or cleanup needs those capabilities.

## Traits

Traits are modifiers that can be added to any test element. The currently implemented traits control selection and execution. Pass them after an element's description, as in `it("adds the prices", .focused) { ... }`.

#### Focus and exclusion

`.focused` limits execution to focused examples or groups and their enclosing hooks. If any elements are focused, then only they will run; if no elements are focused, then all will run. `.excluded` leaves an element out, even if it contains focused descendants. The shortcuts `fIt`, `fContext`, and `fDescribe` focus elements; their `x` counterparts exclude them. Groups with no selected children do not run their hooks.

#### Tags

Declare tags as static properties, then apply them with `.tags(.fast, .storage)`:

```swift
extension SpecTag {
  @SpecTag static var fast: Self
  @SpecTag static var storage: Self
}
```

Tags on a group also apply to its descendant examples. Call `.includingTags([.fast])` on a group to get a copy that selects only examples matching any requested tag. It can be run directly or included in a `spec` builder. Focus and exclusion still apply, and the required hooks remain selected. An empty filter selects nothing; nested filters must also match. Hook tags do not affect example selection.

#### Conditions

Use `.enabled(if:)`, `.disabled(if:)`, or unconditional `.disabled("reason")`. Closure forms such as `.enabled { ... }` also accept async predicates.

Group and example conditions are decided before any hooks, fixtures, or scopes enter. A false condition omits its element; groups with no remaining examples also omit their lifecycles. Focus and tag filtering apply first, so a a focused element still suppresses its siblings even if it has a false condition. Multiple conditions short-circuit in declaration order. A thrown predicate is a failure; false conditions are logged without skipping the host test.

Disabling a hook omits only that hook. Setup and cleanup conditions are independent; use an around hook, as above, when one condition should control both. A disabled around hook still runs the inner lifecycle.

For custom conditions, implement `SyncConditionTrait.evaluateSynchronously()` or `AsyncConditionTrait.evaluate()`. Optional `MetadataTrait.traitMetadata` supplies reasons and source locations. [Swift Testing conditions](SwiftTesting.md#reusing-swift-testing-traits) can also be reused directly.

Results should remain stable throughout a run, but Rundown may evaluate conditions multiple times or concurrently. Conditions should not perform setup or depend on hooks, fixtures, or scope bindings.

#### Scopes

Scope traits wrap an element's complete lifecycle, including its hooks, fixtures, and cleanup. Conditions are checked first. When attached to a group, a scope trait wraps the group and its descendants once. When attached to a hook, it wraps each invocation of that hook.

```swift
enum RequestContext {
  @TaskLocal static var tenantID: String?
}

struct Tenant: AsyncScopeTrait {
  let id: String

  func provideScope(for context: TraitContext, performing body: AsyncCall.Callback) async throws {
    try await withTenant(performing: body)
  }

  func withTenant(performing body: @Sendable () async throws -> Void) async throws {
    try await RequestContext.$tenantID.withValue(id) { try await body() }
  }
}

try await spec("Requests") {
  context("for Acme", Tenant(id: "acme")) {
    it("uses the tenant context") {
      #expect(RequestContext.tenantID == "acme")
    }
  }
}
```

Choose the protocol matching the run and the element's isolation. A type can support several forms; all inherit from `ScopeTrait`.

| Execution | Protocol |
| --- | --- |
| Synchronous | `SyncScopeTrait` |
| Asynchronous | `AsyncScopeTrait` |
| Synchronous, `@MainActor` | `SyncMainScopeTrait` |
| Asynchronous, `@MainActor` | `AsyncMainScopeTrait` |

The main-actor forms use the `performingOnMainActor:` label. `TraitContext` supplies the element's kind, name, execution path, and optional declaration location.

Call the body exactly once, or throw if scope entry fails. Rundown reports missing or repeated calls as `ScopeBodyCallError` and prevents a repeated call from rerunning the lifecycle. Multiple scopes enter in declaration order and exit in reverse order.

#### Concurrent execution

Groups run children in order by default. The `.concurrent` trait allows independent children to overlap. Use separate fixtures for concurrent examples. The Swift Testing synchronous adapter and XCTest activity runner execute children serially; async main-actor groups require serial execution.

Incompatible scopes are rejected before setup. Plain synchronous concurrent groups also reject scopes whose bindings would cross a GCD boundary; use async execution for that combination.

## Failures and paths

If an exception is thrown during setup (eg in `beforeAll` or `beforeEach`), it prevents the affected group or example from running. Cleanup for entered lifecycles still runs, including remaining cleanup hooks if one fails, and independent siblings continue. Framework-specific skip behavior is described in the integration guides.

Use `ExampleRunner.current?.description` inside a hook or example to get its full description path. Condition trait errors use the condition's source location when available; scope errors use the wrapped element's declaration location when available.

When a helper function builds a group, errors point to declarations inside that helper. If you wrap an element function, forward location arguments so errors point to the wrapper's caller:

```swift
func example(_ description: String,
             fileID: String = #fileID,
             filePath: String = #filePath,
             line: Int = #line,
             column: Int = #column,
             execute: @escaping SyncCall.Callback) -> It<SyncCall> {
  it(description, fileID: fileID, filePath: filePath,
     line: line, column: column, execute: execute)
}
```
