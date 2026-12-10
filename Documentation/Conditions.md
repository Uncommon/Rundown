# Condition traits

Conditions enable groups, examples, or individual hooks. Native conditions require only `Rundown`.

`.enabled(if:)`, `.disabled(if:)`, and `.disabled()` support synchronous and asynchronous runs. Closure forms such as `.enabled { ... }` support async predicates and require an async run.

Group and example conditions run before their target's hooks and fixtures. A false result omits that target; a thrown error follows the runner's failure policy.

## Conditional hooks

Disabling a hook omits only that hook. Setup and cleanup conditions are independent. Use `aroundEach` to keep them together; when disabled, its inner lifecycle still runs.

For example, inside a synchronous spec (with `Foundation` imported):

```swift
let lock = NSRecursiveLock()
let usesSharedResource = true

aroundEach("shared resource", .enabled(if: usesSharedResource)) { run in
  lock.lock()
  defer { lock.unlock() }
  try run()
}
```

## Reuse Swift Testing conditions

With `RundownSwiftTesting` and `Testing` imported, existing `Testing.ConditionTrait` values and custom factories returning them work directly. Inside an async `SwiftTestingSuite` test:

```swift
let condition = Testing.ConditionTrait.enabled(if: true)

try await spec("Checkout") {
  it("starts with an empty cart", condition) {
    #expect([Int]().isEmpty)
  }
}
```

Qualify Swift Testing factories with `Testing.ConditionTrait`; their shorthand is not inferred in Rundown trait arguments. All imported conditions require an async run, including unconditional `.disabled()`. Synchronous execution rejects selected async-only conditions with `AsynchronousConditionError` before any predicates or setup run.

A user-owned trait can share its predicate through dual conformance:

```swift
struct ServiceCondition: Rundown.SyncConditionTrait, Testing.TestTrait {
  let available: Bool

  func evaluateSynchronously() -> Bool { available }

  func prepare(for test: Testing.Test) async throws {
    try await Testing.ConditionTrait.enabled(if: evaluateSynchronously()).prepare(for: test)
  }
}
```

Rundown uses the evaluation witness; Swift Testing uses `prepare(for:)`. An async-only custom condition can implement `Rundown.AsyncConditionTrait.evaluate()` instead. Other Swift Testing traits whose behavior depends on `prepare(for:)` or `TestScoping` belong on the host `@Test` or `@Suite`.

## Execution notes

False conditions are logged without marking the enclosing host test as skipped. Experimental `@Spec` discovery does not evaluate predicates, so disabled elements can still appear as discovered cases.

Results should remain stable throughout a run, but conditions may be evaluated multiple times or concurrently. Keep setup and mutation in hooks or fixtures.
