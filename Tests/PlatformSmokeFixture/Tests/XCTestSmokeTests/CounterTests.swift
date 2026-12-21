import Rundown
import XCTest

private extension SpecTag {
  @SpecTag static var smoke: Self
  @SpecTag static var unselected: Self
}

private enum ScopeContext {
  @TaskLocal static var active = false
}

private struct CounterScope: SyncMainScopeTrait, AsyncMainScopeTrait {
  @MainActor
  func provideScope(for context: TraitContext, performingOnMainActor body: SyncMainCall.Callback) throws {
    try ScopeContext.$active.withValue(true) { try body() }
  }

  @MainActor
  func provideScope(for context: TraitContext, performingOnMainActor body: AsyncMainCall.Callback) async throws {
    try await ScopeContext.$active.withValue(true) { try await body() }
  }
}

@MainActor
private final class Counter {
  var value = 0
}

final class CounterTests: Rundown.TestCase {
  @MainActor
  func testSynchronousFixture() throws {
    let counter = MainActorFixture {
      XCTAssertTrue(ScopeContext.active)
      return Counter()
    } cleanup: { _ in XCTAssertTrue(ScopeContext.active) }

    try spec("Counter") {
      context("with a fresh fixture", CounterScope()) {
        aroundEach { run in try run() }
        it("increments its value", .tags(.smoke), using: counter) { counter in
          XCTAssertTrue(ScopeContext.active)
          counter.value += 1
          XCTAssertEqual(counter.value, 1)
        }
        it("starts each example at zero", .tags(.smoke), using: counter) { counter in
          XCTAssertEqual(counter.value, 0)
        }
        it("remains unselected", .tags(.unselected), using: counter) { _ in XCTFail("Unmatched example ran") }
      }.withTagFilter([.smoke])
    }
  }

  @MainActor
  func testAsynchronousFixture() async throws {
    let counter = AsyncMainActorFixture {
      await Task.yield()
      XCTAssertTrue(ScopeContext.active)
      return Counter()
    } cleanup: { _ in XCTAssertTrue(ScopeContext.active) }

    try await spec("Async counter") {
      context("with a fresh fixture") {
        it("increments after suspension", CounterScope(), .tags(.smoke), using: counter) { counter in
          await Task.yield()
          XCTAssertTrue(ScopeContext.active)
          counter.value += 1
          XCTAssertEqual(counter.value, 1)
        }
        it("remains unselected", .tags(.unselected)) { XCTFail("Unmatched example ran") }
      }.withTagFilter([.smoke])
    }
  }
}
