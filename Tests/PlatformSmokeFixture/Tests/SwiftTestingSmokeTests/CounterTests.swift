import RundownSwiftTesting
import Testing

private enum ScopeContext {
  @TaskLocal static var active = false
}

private struct CounterScope: SyncScopeTrait, AsyncScopeTrait, AsyncMainScopeTrait {
  func provideScope(for context: TraitContext, performing body: SyncCall.Callback) throws {
    try ScopeContext.$active.withValue(true) { try body() }
  }

  func provideScope(for context: TraitContext, performing body: AsyncCall.Callback) async throws {
    try await ScopeContext.$active.withValue(true) { try await body() }
  }

  @MainActor
  func provideScope(for context: TraitContext, performingOnMainActor body: AsyncMainCall.Callback) async throws {
    try await ScopeContext.$active.withValue(true) { try await body() }
  }
}

private final class Counter {
  var value = 0
}

@Suite(.rundownPaths)
struct CounterTests: Rundown.Suite {
  @Test func synchronousFixture() throws {
    let counter = Fixture {
      #expect(ScopeContext.active)
      return Counter()
    } cleanup: { _ in #expect(ScopeContext.active) }

    try spec("Counter") {
      context("with a fresh fixture", CounterScope()) {
        it("increments its value", using: counter) { counter in
          #expect(ScopeContext.active)
          counter.value += 1
          #expect(counter.value == 1)
        }
        it("starts each example at zero", using: counter) { counter in
          #expect(counter.value == 0)
        }
      }
    }
  }

  @Test func asynchronousFixture() async throws {
    let counter = AsyncFixture {
      await Task.yield()
      #expect(ScopeContext.active)
      return Counter()
    } cleanup: { _ in #expect(ScopeContext.active) }

    try await spec("Async counter") {
      aroundEach { run in try await run() }
      it("increments after suspension", CounterScope(), using: counter) { counter in
        await Task.yield()
        #expect(ScopeContext.active)
        counter.value += 1
        #expect(counter.value == 1)
      }
    }
  }
}

@Suite(.rundownPaths)
struct MainActorCounterTests: Rundown.MainActorSuite {
  @Test func mainActorFixture() async throws {
    let counter = AsyncMainActorFixture {
      #expect(ScopeContext.active)
      return Counter()
    } cleanup: { _ in #expect(ScopeContext.active) }

    try await spec("Main-actor counter") {
      it("increments on the main actor", CounterScope(), using: counter) { counter in
        MainActor.assertIsolated()
        #expect(ScopeContext.active)
        counter.value += 1
        #expect(counter.value == 1)
      }
    }
  }
}
