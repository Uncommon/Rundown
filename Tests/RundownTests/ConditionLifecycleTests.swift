import XCTest
@testable import Rundown

private final class ConditionFixtureValue {
  var uses = 0
}

private func failCleanupCondition() throws -> Bool { throw TestError(id: 3) }

private func checkNestedLifecycle(_ events: [String], file: StaticString = #filePath, line: UInt = #line) {
  XCTAssertEqual(events.filter { !$0.hasPrefix("condition:") }, [
    "root setup", "peer enter", "peer before", "nested setup", "each enter", "before",
    "fixture setup", "body", "fixture cleanup", "after", "each exit", "nested cleanup",
    "peer after", "peer exit", "root cleanup",
  ], file: file, line: line)
  for (condition, boundary) in [("root", "root setup"), ("group", "peer enter"), ("example", "each enter")] {
    let evaluations = events.indices.filter { events[$0] == "condition:" + condition }
    let start = events.firstIndex(of: boundary)

    XCTAssertFalse(evaluations.isEmpty, condition, file: file, line: line)
    XCTAssertNotNil(start, boundary, file: file, line: line)
    if let start { XCTAssertTrue(evaluations.allSatisfy { $0 < start }, condition, file: file, line: line) }
  }
}

extension MultiRunTests {
  func testNestedConditionsPrecedePeerHooksAndFreshFixturesAcrossRepeatedSyncRuns() throws {
    try useSyncRunners { runner, type in
      let log = Box([String]())
      let fixture = Fixture {
        log.note("fixture setup")
        return ConditionFixtureValue()
      } cleanup: { value in
        XCTAssertEqual(value.uses, 1, type)
        log.note("fixture cleanup")
      }
      let group: ExampleGroup<SyncCall> = describe("root", .enabled(if: { log.note("condition:root"); return true }())) {
        beforeAll { log.note("root setup") }
        aroundEach { run in
          log.note("each enter")
          defer { log.note("each exit") }
          try run()
        }
        aroundEachPeer { run in
          log.note("peer enter")
          defer { log.note("peer exit") }
          try run()
        }
        beforeEach { log.note("before") }
        beforeEachPeer { log.note("peer before") }
        context("nested", .enabled(if: { log.note("condition:group"); return true }())) {
          beforeAll { log.note("nested setup") }
          it("uses a fresh fixture after its conditions pass", .enabled(if: { log.note("condition:example"); return true }()), using: fixture) { value in
            XCTAssertEqual(value.uses, 0, type)
            value.uses += 1
            log.note("body")
          }
          afterAll { log.note("nested cleanup") }
        }
        afterEach { log.note("after") }
        afterEachPeer { log.note("peer after") }
        afterAll { log.note("root cleanup") }
      }

      XCTAssertTrue(log.wrappedValue.isEmpty)
      for _ in 0..<2 {
        log.wrappedValue = []
        try runner(group)
        checkNestedLifecycle(log.wrappedValue)
      }
    }
  }

  func testRepeatedConditionalHookValuesRemainSeparateDeclarations() async throws {
    try await useAllRunners { runner, type in
      let log = Box([String]())
      let hook: TestHook<BeforeEachPhase, SyncCall> = beforeEach("shared", .enabled(if: true)) { log.note("hook") }
      let group: ExampleGroup<SyncCall> = describe("root") {
        hook
        hook
        it("runs both declarations") { log.note("first") }
        it("runs them again for its sibling") { log.note("second") }
      }

      try await runner(group)
      XCTAssertEqual(log.wrappedValue, ["hook", "hook", "first", "hook", "hook", "second"], type)
    }
  }
}

final class ConditionLifecycleTests: XCTestCase {
  func testAsyncNestedConditionsAndFixtureCallbacksKeepLifecycleOrderAcrossRuns() async throws {
    let log = Box([String]())
    let fixture = AsyncFixture {
      await Task.yield()
      log.note("fixture setup")
      return ConditionFixtureValue()
    } cleanup: { value in
      await Task.yield()
      XCTAssertEqual(value.uses, 1)
      log.note("fixture cleanup")
    }
    let group: ExampleGroup<AsyncCall> = describe("root", .enabled {
      await Task.yield()
      log.note("condition:root")
      return true
    }) {
      beforeAll { log.note("root setup") }
      aroundEach { run in
        log.note("each enter")
        defer { log.note("each exit") }
        try await run()
      }
      aroundEachPeer { run in
        log.note("peer enter")
        defer { log.note("peer exit") }
        try await run()
      }
      beforeEach { log.note("before") }
      beforeEachPeer { log.note("peer before") }
      context("nested", .enabled {
        await Task.yield()
        log.note("condition:group")
        return true
      }) {
        beforeAll { log.note("nested setup") }
        it("uses a fresh fixture after asynchronous conditions pass", .enabled {
          await Task.yield()
          log.note("condition:example")
          return true
        }, using: fixture) { value in
          XCTAssertEqual(value.uses, 0)
          value.uses += 1
          log.note("body")
        }
        afterAll { log.note("nested cleanup") }
      }
      afterEach { log.note("after") }
      afterEachPeer { log.note("peer after") }
      afterAll { log.note("root cleanup") }
    }

    XCTAssertTrue(log.wrappedValue.isEmpty)
    for _ in 0..<2 {
      log.wrappedValue = []
      try await group.run()
      checkNestedLifecycle(log.wrappedValue)
    }
  }

  func testFixtureAndConditionalCleanupFailuresPreserveTheFirstErrorAndRemainingCleanup() throws {
    for decision in [ErrorHandlingDecision.handled, .propagate] {
      let log = Box([String]())
      let reporter = RecordingReporter(decision: decision)
      let fixture = Fixture {
        log.note("fixture setup")
        return 42
      } cleanup: { _ in
        log.note("fixture cleanup")
        throw TestError(id: 2)
      }
      let cleanupCondition = SyncCondition.enabled(if: try failCleanupCondition())
      let group: ExampleGroup<SyncCall> = describe("root") {
        context("failed lifecycle") {
          it("reports its original body failure", using: fixture) { _ in
            log.note("body")
            throw TestError(id: 1)
          }
          afterEach("conditional", cleanupCondition) { XCTFail("Failed cleanup gate") }
          afterEach("disabled", .disabled()) { XCTFail("Disabled cleanup") }
          afterEach { log.note("remaining cleanup") }
        }
        it("runs after the failed lifecycle") { log.note("sibling") }
        afterAll { log.note("root cleanup") }
      }

      do {
        try group.node.run(with: reporter)
        XCTAssertEqual(decision, .handled)
      }
      catch {
        XCTAssertEqual(decision, .propagate)
        XCTAssertEqual(error as? TestError, .init(id: 1))
      }
      XCTAssertEqual(log.wrappedValue, ["fixture setup", "body", "fixture cleanup", "remaining cleanup", "sibling", "root cleanup"])
      XCTAssertEqual(reporter.events.filter { $0.hasPrefix("failure") }, [
        "failure root/failed lifecycle/reports its original body failure",
        "failure root/failed lifecycle/reports its original body failure/fixture cleanup",
        "failure root/failed lifecycle/after each: conditional",
      ])
    }
  }
}
