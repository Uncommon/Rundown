# Swift Testing integration

Use the `RundownSwiftTesting` module, conform to `Rundown.Suite`, and call `spec` inside a `@Test` function.

```swift
import RundownSwiftTesting
import Testing

@Suite(.rundownPaths)
struct CartTests: Rundown.Suite {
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

For `@MainActor` tests, conform to `Rundown.MainActorSuite`.

If you have `try` inside an `#expect()` call, the compiler may fail to type check the expression. To avoid this, use a local variable to move the `try` outside the `#expect`.

## Reusing Swift Testing traits

While Rundown has its own condition traits, `Testing.ConditionTrait` values can also be used directly:

```swift
let condition = Testing.ConditionTrait.enabled(if: true)

try await spec("Checkout") {
  it("starts with an empty cart", condition) {
    #expect([Int]().isEmpty)
  }
}
```

Note that Swift Testing's conditions are always `async`, so you must use the `async` version of `spec()`.

Swift Testing tags can also be reused directly alongside [Rundown tags](Elements.md#tags). Mixed calls require type-qualified values: `.tags(SpecTag.fast, Tag.integration)`. In mixed lists, Swift Testing tags are converted to Rundown's `SpecTag` values; lists containing only Swift Testing tags retain their original values.

Filters also accept both kinds, including `.includingTags([SpecTag.fast, Tag.integration])`. Tags with the same declared name and namespace match across frameworks.

Tags on Rundown elements are not added to the enclosing Swift Testing test, including generated `@Spec` cases. Host tag filters therefore do not see inner Rundown tags.

Custom scope traits can conform to both frameworks and delegate to a shared helper. For the [`Tenant` trait](Elements.md#scopes) example, add:

```swift
extension Tenant: Testing.TestTrait, Testing.TestScoping {
  func provideScope(for test: Testing.Test, testCase: Testing.Test.Case?,
                    performing body: @Sendable () async throws -> Void) async throws {
    try await withTenant(performing: body)
  }
}
```

The same value can then be used on a Rundown element or a host `@Test`. Host-only behavior such as `prepare(for:)` or an existing `TestScoping` witness does not automatically run for inner Rundown elements.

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

Use a non-generic struct, and if there is an `init()` it must have no parameters. Discovery does not evaluate conditions, so omitted elements can still appear as cases. Group/example conditions finish selection before shared setup, in the host function context (`Test.Case.current == nil`). This preparation can evaluate predicates for cases the host later filters out. Hook conditions are checked when invoked.

These `@Spec` tests run with the whole target, but currently do not appear in Xcode's test navigator.
