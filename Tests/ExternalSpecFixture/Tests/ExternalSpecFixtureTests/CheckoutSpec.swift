import os
import RundownSwiftTesting
import Testing

private enum CheckoutContext {
  @TaskLocal static var active = false
}

private struct CheckoutScope: AsyncScopeTrait {
  let count: OSAllocatedUnfairLock<Int>

  func provideScope(for context: TraitContext, performing body: AsyncCall.Callback) async throws {
    #expect(Test.Case.current == nil)
    #expect(context.kind == .group)
    count.withLock { $0 += 1 }
    try await CheckoutContext.$active.withValue(true) { try await body() }
    #expect(count.withLock { $0 } == 1)
  }
}

@Spec
struct CheckoutSpec {
  private let setupCount = OSAllocatedUnfairLock(initialState: 0)
  private let scopeCount = OSAllocatedUnfairLock(initialState: 0)

  var spec: SpecBody {
    return describe("checkout", .enabled {
      #expect(Test.Case.current == nil)
      #expect(setupCount.withLock { $0 } == 0)
      #expect(!CheckoutContext.active)
      return true
    }, CheckoutScope(count: scopeCount)) {
      beforeAll {
        #expect(CheckoutContext.active)
        setupCount.withLock { $0 += 1 }
      }
      context("Saved card") {
        it("Authorizes payment") {
          #expect(Test.Case.current?.isParameterized == true)
          #expect(CheckoutContext.active)
          #expect(ExampleRunner.current?.path == ["CheckoutSpec", "Saved card", "Authorizes payment"])
        }
        it("Uses the shared setup") {
          #expect(CheckoutContext.active)
          #expect(setupCount.withLock { $0 } == 1)
        }
      }
      it("Checks out as a guest") {
        #expect(CheckoutContext.active)
        #expect(setupCount.withLock { $0 } == 1)
      }
      afterAll {
        #expect(Test.Case.current == nil)
        #expect(CheckoutContext.active)
        #expect(scopeCount.withLock { $0 } == 1)
        #expect(setupCount.withLock { $0 } == 1)
      }
    }
  }
}
