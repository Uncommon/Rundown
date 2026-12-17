# XCTest integration

Use the `Rundown` module and subclass `Rundown.TestCase` instead of `XCTestCase` (or see below). `@MainActor` is also required because test elements are run as nested `XCTContext` activities.

```swift
import Rundown
import XCTest

@MainActor
final class CartTests: Rundown.TestCase {
  private var prices: [Int] = []

  func testTotal() throws {
    try spec("Cart") {
      context("with two items") {
        beforeEach { self.prices = [19, 23] }

        it("adds the prices") {
          XCTAssertEqual(self.prices.reduce(0, +), 42)
        }
        it("updates after removing an item") {
          self.prices.removeLast()
          XCTAssertEqual(self.prices.reduce(0, +), 19)
        }
      }
    }
  }
}
```

Async tests can use `try await spec { ... }`, but do not produce nested activities (`XCTContext` does not support this). The activity runner executes `.concurrent` groups serially.

Custom [scope traits](Elements.md#scopes) use the main-actor scope protocols with this DSL.

Import `RundownSwiftTesting` as well if you need to [reuse Swift Testing tags](SwiftTesting.md#reusing-swift-testing-traits).

## Failures and skips

Rundown records thrown errors and continues independent work. See [failure handling](Elements.md#failures-and-paths) for shared cleanup and source-location behavior.

An `XCTSkip` ends the affected example or group while siblings continue. Example cleanup still runs. A skip in `beforeAll` or `beforeEachPeer` also omits that group's or peer's corresponding cleanup; an ordinary failure still runs it.

## Protocol conformance

If your test case class cannot subclass `Rundown.TestCase`, you can instead conform to `MainActorDSL`, build a `describe`/`context` group, and call `try group.runActivity(under: self)`. Subclassing `Rundown.TestCase` also adds the full path to failure messages.
