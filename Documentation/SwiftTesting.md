# Swift Testing integration

Use the `RundownSwiftTesting` module, conform to `SwiftTestingSuite`, and call `spec` inside a `@Test` function.

```swift
import RundownSwiftTesting
import Testing

@Suite(.rundownPaths)
struct CartTests: SwiftTestingSuite {
  @Test func calculatesTotal() throws {
    try spec("Cart") {
      context("when empty") {
        it("has a zero total") {
          #expect(Cart().total == 0)
        }
      }
      context("with two items") {
        it("adds the prices") {
          #expect(Cart(prices: [19, 23]).total == 42)
        }
      }
    }
  }
}

private struct Cart {
  var prices: [Int] = []
  var total: Int { prices.reduce(0, +) }
}
```

For non-`async` tests, the `.rundownPaths` trait is required on the `@Suite` macro in order to add full paths to failure messages.

For `@MainActor` tests, conform to `MainActorSwiftTestingSuite`.

If you have `try` inside an `#expect()` call, the compiler may fail to type check the expression. To avoid this, use a local variable to move the `try` outside the `#expect`.

## Reusing Swift Testing traits

`Testing.ConditionTrait` values can be used directly:

```swift
let condition = Testing.ConditionTrait.enabled(if: true)

try await spec("Checkout") {
  it("starts with an empty cart", condition) {
    #expect([Int]().isEmpty)
  }
}
```

Note that Swift Testing's conditions are always `async`, so you must use the `async` version of `spec()`.

## Experimental discovery with `@Spec`

`@Spec` registers one Swift Testing case per selected top-level group or standalone example. It requires an Apple platform and Swift 6.4+.

```swift
@Spec
struct CheckoutSpec {
  var spec: SpecBody {
    context("with two items") {
      it("adds the prices") {
        #expect([19, 23].reduce(0, +) == 42)
      }
    }
    it("starts a guest cart at zero") {
      #expect([Int]().isEmpty)
    }
  }
}
```

Use a non-generic struct, and if there is an `init()` it must have no parameters. Discovery does not evaluate conditions, so disabled elements can still appear as cases.

These `@Spec` tests run with the whole target, but currently do not appear in Xcode's test navigator.
