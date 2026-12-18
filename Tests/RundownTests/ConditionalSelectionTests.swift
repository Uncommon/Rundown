import XCTest
@testable import Rundown

extension MultiRunTests {
  func testFalseDescendantConditionsOmitAllAncestorLifecycles() async throws {
    try await useAllRunners { runner, type in
      let log = Box([String]())
      let scope = RecordingScope("unexpected", log: log)
      let fixture = Fixture {
        XCTFail("Omitted fixture")
        return 0
      }
      let group: ExampleGroup<SyncCall> = describe("root", scope) {
        beforeAll { log.note("root setup") }
        beforeEachPeer { log.note("peer setup") }
        beforeEach { log.note("example setup") }
        context("nested", scope) {
          beforeAll { log.note("nested setup") }
          it("remains omitted", .disabled("unavailable"), using: fixture) { _ in log.note("body") }
          afterAll { log.note("nested cleanup") }
        }
        afterEach { log.note("example cleanup") }
        afterAll { log.note("root cleanup") }
      }

      try await runner(group)
      XCTAssertTrue(log.wrappedValue.isEmpty, type)
    }
  }

  func testEmptyConditionalBranchesDoNotEnterTheirParentPeerLifecycle() async throws {
    try await useAllRunners { runner, type in
      let log = Box([String]())
      let group: ExampleGroup<SyncCall> = describe("root") {
        beforeAll { log.note("root setup") }
        beforeEachPeer { log.note("peer setup") }
        context("omitted", RecordingScope("unexpected", log: log)) {
          beforeAll { log.note("unexpected setup") }
          it("remains omitted", .disabled()) { log.note("unexpected body") }
          afterAll { log.note("unexpected cleanup") }
        }
        it("keeps the root lifecycle selected") { log.note("body") }
        afterEachPeer { log.note("peer cleanup") }
        afterAll { log.note("root cleanup") }
      }

      try await runner(group)
      XCTAssertEqual(log.wrappedValue, ["root setup", "peer setup", "body", "peer cleanup", "root cleanup"], type)
    }
  }

  func testFalseFocusedConditionsDoNotRunOrRestoreUnfocusedSiblings() async throws {
    try await useAllRunners { runner, type in
      let log = Box([String]())
      let group: ExampleGroup<SyncCall> = describe("root", RecordingScope("unexpected", log: log)) {
        beforeAll { log.note("setup") }
        fIt("remains omitted despite focus", .disabled()) { log.note("focused body") }
        it("remains unfocused", .enabled(if: { XCTFail("Unfocused predicate"); return true }())) {
          log.note("unfocused body")
        }
        afterAll { log.note("cleanup") }
      }

      try await runner(group)
      XCTAssertTrue(log.wrappedValue.isEmpty, type)
    }
  }

  func testFalseFocusedGroupConditionsDoNotReachTheirDescendants() async throws {
    try await useAllRunners { runner, type in
      let log = Box([String]())
      let group: ExampleGroup<SyncCall> = describe("root") {
        beforeAll { log.note("setup") }
        fContext("omitted", .disabled()) {
          it("does not evaluate its condition", .enabled(if: { XCTFail("Omitted descendant predicate"); return true }())) {
            log.note("focused body")
          }
        }
        it("remains unfocused") { log.note("unfocused body") }
        afterAll { log.note("cleanup") }
      }

      try await runner(group)
      XCTAssertTrue(log.wrappedValue.isEmpty, type)
    }
  }

  func testConditionalSelectionIsFreshForEachRunOfTheSameTree() async throws {
    try await useAllRunners { runner, type in
      let enabled = Box(false)
      let log = Box([String]())
      let group: ExampleGroup<SyncCall> = describe("root") {
        beforeAll { log.note("setup") }
        context("nested") {
          it("runs when included for this run", .enabled(if: enabled.wrappedValue)) { log.note("body") }
        }
        afterAll { log.note("cleanup") }
      }

      try await runner(group)
      XCTAssertTrue(log.wrappedValue.isEmpty, type)
      enabled.wrappedValue = true
      try await runner(group)
      XCTAssertEqual(log.wrappedValue, ["setup", "body", "cleanup"], type)
      XCTAssertTrue(group.node.isSelected, type)
      XCTAssertTrue(group.node.selectedChildren[0].selectedChildren[0].isSelected, type)
    }
  }
}

final class ConditionalSelectionFailureTests: XCTestCase {
  func testFailedSelectionReportsItsErrorWithoutEnteringEmptyAncestors() throws {
    let log = Box([String]())
    let reporter = RecordingReporter(decision: .propagate)
    let condition = SyncCondition.enabled(if: try { () throws -> Bool in throw TestError(id: 17) }())
    let group: ExampleGroup<SyncCall> = describe("root", RecordingScope("unexpected", log: log)) {
      beforeAll { log.note("setup") }
      context("nested") {
        it("does not enter after its condition fails", condition) { log.note("body") }
      }
      afterAll { log.note("cleanup") }
    }

    XCTAssertThrowsError(try group.node.run(with: reporter)) { error in
      XCTAssertEqual(error as? TestError, TestError(id: 17))
    }
    XCTAssertTrue(log.wrappedValue.isEmpty)
    // No reporting scope was entered for the omitted nested group.
    XCTAssertEqual(reporter.events.filter { $0.hasPrefix("failure") },
                   ["failure root/does not enter after its condition fails"])
  }
}

@MainActor
final class MainActorConditionalSelectionTests: Rundown.TestCase {
  func testAsyncMainActorConditionsOmitTheAncestorLifecycle() async throws {
    var entered = false
    let group: ExampleGroup<AsyncMainCall> = describe("root") {
      beforeAll { entered = true }
      context("nested") {
        it("remains omitted after an async predicate", .enabled {
          await Task.yield()
          return false
        }) { entered = true }
      }
      afterAll { entered = true }
    }

    try await group.run()
    XCTAssertFalse(entered)
  }
}
