import os
import XCTest
@testable import Rundown

private struct InvalidBodyCallScope: SyncScopeTrait, AsyncScopeTrait, SyncMainScopeTrait, AsyncMainScopeTrait {
  enum Behavior: CaseIterable { case omit, repeatCall, catchRepeatedCall }
  let behavior: Behavior

  @DeAsyncRD
  private func invoke(_ body: @Sendable () async throws -> Void) async throws {
    guard behavior != .omit
    else { return }
    try await body()
    if behavior == .catchRepeatedCall {
      do { try await body() }
      catch { /* The runner must report the violation even if the scope catches it. */ }
    }
    else { try await body() }
  }

  func provideScope(for context: TraitContext, performing body: SyncCall.Callback) throws { try invoke(body) }

  func provideScope(for context: TraitContext, performing body: AsyncCall.Callback) async throws { try await invoke(body) }

  @MainActor
  func provideScope(for context: TraitContext, performingOnMainActor body: SyncMainCall.Callback) throws {
    try invoke { try MainActor.assumeIsolated { try body() } }
  }

  @MainActor
  func provideScope(for context: TraitContext, performingOnMainActor body: AsyncMainCall.Callback) async throws {
    try await invoke { try await body() }
  }
}

private struct ConcurrentRepeatingScope: AsyncScopeTrait {
  func provideScope(for context: TraitContext, performing body: AsyncCall.Callback) async throws {
    async let first: Void = body()
    async let second: Void = body()
    _ = try await (first, second)
  }
}

private struct RetryingScope: SyncScopeTrait {
  func provideScope(for context: TraitContext, performing body: SyncCall.Callback) throws {
    do { try body() }
    catch { /* A scope must not retry a lifecycle that has already failed. */ }
    try body()
  }
}

@MainActor
final class ScopeBodyCallTests: Rundown.TestCase {
  private enum Flavor: CaseIterable { case sync, async, syncMain, asyncMain }

  func testMissingAndRepeatedCallsFailInEveryExecutionFlavorAndUnwindOuterScopes() async throws {
    for flavor in Flavor.allCases {
      for behavior in InvalidBodyCallScope.Behavior.allCases {
        let log = Box([String]())
        let scope = InvalidBodyCallScope(behavior: behavior)
        let outer = RecordingScope("outer", log: log)
        let sync: ExampleGroup<SyncCall> = Rundown.describe("root", outer, scope) {
          Rundown.beforeAll { log.note("setup") }
          Rundown.it("runs its lifecycle at most once") { log.note("body") }
          Rundown.afterAll { log.note("cleanup") }
        }

        do {
          switch flavor {
            case .sync: try sync.run()
            case .async: try await ExampleGroup<AsyncCall>(fromSync: sync).run()
            case .syncMain: try ExampleGroup<SyncMainCall>(fromSync: sync).run()
            case .asyncMain:
              let group: ExampleGroup<AsyncMainCall> = describe("root", outer, scope) {
                beforeAll { log.note("setup") }
                it("runs its lifecycle at most once") { await Task.yield(); log.note("body") }
                afterAll { log.note("cleanup") }
              }
              try await group.run()
          }
          XCTFail("Expected ScopeBodyCallError: \(flavor), \(behavior)")
        }
        catch let error as ScopeBodyCallError {
          XCTAssertEqual(error.path, ["root"])
          XCTAssertEqual(error.reason, behavior == .omit ? .notCalled : .calledMoreThanOnce)
        }
        let expected = behavior == .omit ? ["outer>", "<outer"] : ["outer>", "setup", "body", "cleanup", "<outer"]

        XCTAssertEqual(log.wrappedValue, expected, "\(flavor), \(behavior)")
        XCTAssertTrue(ScopeValues.names.isEmpty)
        XCTAssertNil(ExampleRunner.current)
      }
    }
  }

  func testRecordedViolationsLeaveSiblingsAndEnteredCleanupRunnable() throws {
    for behavior in InvalidBodyCallScope.Behavior.allCases {
      let reporter = RecordingReporter()
      let log = Box([String]())
      let fixture = Fixture({ log.note("fixture setup"); return 42 }, cleanup: { _ in log.note("fixture cleanup") })
      let group: ExampleGroup<SyncCall> = Rundown.describe("root") {
        Rundown.beforeAll { log.note("root setup") }
        Rundown.beforeEachPeer { log.note("peer setup") }
        Rundown.it("obeys the callback contract", InvalidBodyCallScope(behavior: behavior), using: fixture) { _ in log.note("body") }
        Rundown.it("runs after the invalid scope") { log.note("sibling") }
        Rundown.afterEachPeer { log.note("peer cleanup") }
        Rundown.afterAll { log.note("root cleanup") }
      }

      try group.node.run(with: reporter)
      let first = behavior == .omit ? [] : ["peer setup", "fixture setup", "body", "fixture cleanup", "peer cleanup"]

      XCTAssertEqual(log.wrappedValue, ["root setup"] + first + ["peer setup", "sibling", "peer cleanup", "root cleanup"])
      XCTAssertEqual(reporter.events.filter { $0.hasPrefix("failure") }, ["failure root/obeys the callback contract"])
    }
  }

  func testInvalidHookScopesStopSetupWithoutLosingCleanupOrRepeatingHookBodies() throws {
    for behavior in InvalidBodyCallScope.Behavior.allCases {
      let reporter = RecordingReporter()
      let log = Box([String]())
      let group: ExampleGroup<SyncCall> = Rundown.describe("root") {
        Rundown.beforeEach("invalid", InvalidBodyCallScope(behavior: behavior)) { log.note("hook") }
        Rundown.beforeEach { log.note("unreachable setup") }
        Rundown.it("does not run after invalid setup") { log.note("unreachable body") }
        Rundown.afterEach { log.note("cleanup") }
      }

      try group.node.run(with: reporter)
      XCTAssertEqual(log.wrappedValue, behavior == .omit ? ["cleanup"] : ["hook", "cleanup"])
      XCTAssertEqual(reporter.events.filter { $0.hasPrefix("failure") }, ["failure root/before each: invalid"])
    }
  }

  func testConcurrentCallsCannotRunTheLifecycleTwice() async throws {
    let calls = OSAllocatedUnfairLock(initialState: 0)
    let group: ExampleGroup<AsyncCall> = Rundown.describe("root", ConcurrentRepeatingScope()) {
      Rundown.it("runs only one of the competing callbacks") {
        calls.withLock { $0 += 1 }
        await Task.yield()
      }
    }

    do {
      try await group.run()
      XCTFail("Expected ScopeBodyCallError for the repeated call")
    }
    catch let error as ScopeBodyCallError {
      XCTAssertEqual(error.reason, .calledMoreThanOnce)
      XCTAssertEqual(error.path, ["root"])
    }
    XCTAssertEqual(calls.withLock { $0 }, 1)
  }

  func testRetryAfterAnInnerFailureReportsBothTheOriginalErrorAndTheContractViolation() {
    let reporter = RecordingReporter(decision: .propagate)
    let log = Box([String]())
    let group: ExampleGroup<SyncCall> = Rundown.describe("root") {
      Rundown.it("fails only once", RetryingScope()) {
        log.note("body")
        throw TestError(id: 1)
      }
      Rundown.afterAll { log.note("cleanup") }
    }

    XCTAssertThrowsError(try group.node.run(with: reporter)) {
      XCTAssertEqual(($0 as? ScopeBodyCallError)?.reason, .calledMoreThanOnce)
    }
    XCTAssertEqual(log.wrappedValue, ["body", "cleanup"])
    XCTAssertEqual(reporter.events.filter { $0.hasPrefix("failure") },
                   ["failure root/fails only once", "failure root/fails only once"])
  }
}
