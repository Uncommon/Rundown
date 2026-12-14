import XCTest
@testable import Rundown

private struct UnlocatedAsyncCondition: AsyncConditionTrait {
  func evaluate() async throws -> Bool {
    XCTFail("Preflight must not evaluate predicates")
    return false
  }
}

final class ConditionPreflightTests: XCTestCase {
  func testRejectsRootGroupAndExampleConditionsBeforeAnyUserCode() {
    for target in 0..<3 {
      let log = Box([String]())
      let sync = SyncCondition.enabled(if: { log.note("sync predicate"); return true }())
      let async = AsyncCondition.disabled { log.note("async predicate"); return true }
      let fixture = Fixture({ log.note("fixture"); return 42 }, cleanup: { _ in log.note("fixture cleanup") })
      let group = ExampleGroup<SyncCall>("root", target == 0 ? [sync, async] : [sync]) {
        beforeAll { log.note("setup") }
        it("would run before the incompatible branch") { log.note("sibling") }
        ExampleGroup<SyncCall>("nested", target == 1 ? [async] : []) {
          it("requires compatible conditions", target == 2 ? [async] : [], using: fixture) { _ in log.note("body") }
        }
        afterAll { log.note("cleanup") }
      }
      let paths = [["root"], ["root", "nested"], ["root", "nested", "requires compatible conditions"]]

      XCTAssertThrowsError(try group.run()) {
        XCTAssertEqual(($0 as? AsynchronousConditionError)?.path, paths[target])
        XCTAssertTrue($0.localizedDescription.contains("synchronous condition"))
        XCTAssertTrue($0.localizedDescription.contains("asynchronously"))
      }
      XCTAssertTrue(log.wrappedValue.isEmpty)
      XCTAssertNil(ExampleRunner.current)
    }
  }

  func testChecksEveryHookPhaseIncludingFalseAndCleanupConditions() {
    let phases: [(ExampleNode.HookKind, String)] = [
      (.beforeAll, "before all"), (.aroundEach, "around each"), (.beforeEach, "before each"), (.afterEach, "after each"),
      (.aroundEachPeer, "around each peer"), (.beforeEachPeer, "before each peer"),
      (.afterEachPeer, "after each peer"), (.afterAll, "after all"),
    ]
    for (phase, name) in phases {
      let log = Box([String]())
      let async = AsyncCondition.disabled { log.note("async predicate"); return true }

      func condition(_ candidate: ExampleNode.HookKind) -> any AsyncConditionTrait {
        candidate == phase ? async : SyncCondition.enabled(if: true)
      }

      let group: ExampleGroup<SyncCall> = describe("root", .concurrent) {
        beforeAll { log.note("root setup") }
        it("would run before the incompatible hook") { log.note("sibling") }
        context("nested") {
          beforeAll("gate", .disabled(), condition(.beforeAll)) { log.note("before all") }
          aroundEach("gate", .disabled(), condition(.aroundEach)) { _ in log.note("around each") }
          aroundEachPeer("gate", .disabled(), condition(.aroundEachPeer)) { _ in log.note("around each peer") }
          beforeEach("gate", .disabled(), condition(.beforeEach)) { log.note("before each") }
          beforeEachPeer("gate", .disabled(), condition(.beforeEachPeer)) { log.note("before each peer") }
          it("requires compatible hook conditions") { log.note("body") }
          afterEach("gate", .disabled(), condition(.afterEach)) { log.note("after each") }
          afterEachPeer("gate", .disabled(), condition(.afterEachPeer)) { log.note("after each peer") }
          afterAll("gate", .disabled(), condition(.afterAll)) { log.note("after all") }
        }
        afterAll { log.note("root cleanup") }
      }

      XCTAssertThrowsError(try group.run()) {
        XCTAssertEqual(($0 as? AsynchronousConditionError)?.path, ["root", "nested", "\(name): gate"])
      }
      XCTAssertTrue(log.wrappedValue.isEmpty, name)
    }
  }

  func testFalseAncestorCannotHideAnIncompatibleSelectedDescendant() {
    let log = Box([String]())
    let falseCondition = SyncCondition.disabled(if: { log.note("false predicate"); return true }())
    let group: ExampleGroup<SyncCall> = describe("root", falseCondition) {
      beforeAll { log.note("setup") }
      context("disabled", .disabled()) {
        it("still requires a compatible condition", UnlocatedAsyncCondition()) { log.note("body") }
      }
      afterAll { log.note("cleanup") }
    }

    XCTAssertThrowsError(try group.run()) {
      XCTAssertEqual(($0 as? AsynchronousConditionError)?.path, ["root", "disabled", "still requires a compatible condition"])
    }
    XCTAssertTrue(log.wrappedValue.isEmpty)
  }

  func testRecordAndPropagatePoliciesBothAbortTheEntireRunBeforeSetup() throws {
    for decision in [ErrorHandlingDecision.record, .propagate] {
      let reporter = RecordingReporter(decision: decision)
      let log = Box([String]())
      let group: ExampleGroup<SyncCall> = describe("root") {
        beforeAll { log.note("setup") }
        it("would otherwise run before the conflict") { log.note("sibling") }
        afterAll("gate", UnlocatedAsyncCondition()) { log.note("cleanup") }
      }

      do {
        try group.node.run(with: reporter)
        XCTAssertEqual(decision, .record)
      }
      catch {
        XCTAssertEqual(decision, .propagate)
        XCTAssertEqual((error as? AsynchronousConditionError)?.path, ["root", "after all: gate"])
      }
      XCTAssertTrue(log.wrappedValue.isEmpty)
      XCTAssertEqual(reporter.events, ["enter root", "failure root/after all: gate", "exit root"])
    }
  }

  func testPreflightIgnoresExcludedAndUnfocusedConditions() throws {
    for focused in [false, true] {
      let log = Box([String]())
      let group: ExampleGroup<SyncCall> = describe("root") {
        aroundEachPeer("excluded", .excluded, UnlocatedAsyncCondition()) { _ in XCTFail("Excluded wrapper") }
        beforeEach("excluded", .excluded, UnlocatedAsyncCondition()) { XCTFail("Excluded hook") }
        if focused {
          context("unfocused", UnlocatedAsyncCondition()) {
            it("does not run when another example is focused") { XCTFail("Unfocused example") }
            afterAll("gate", UnlocatedAsyncCondition()) { XCTFail("Unfocused cleanup") }
          }
          fIt("runs when selected") { log.note("body") }
        }
        else {
          xContext("excluded", UnlocatedAsyncCondition()) {
            it("does not run when its group is excluded") { XCTFail("Excluded group") }
          }
          it("remains excluded", .excluded, UnlocatedAsyncCondition()) { XCTFail("Excluded example") }
          it("runs without focus") { log.note("body") }
        }
        afterAll("excluded", .excluded, UnlocatedAsyncCondition()) { XCTFail("Excluded cleanup") }
      }

      try group.run()
      XCTAssertEqual(log.wrappedValue, ["body"])
    }
    let excluded: ExampleGroup<SyncCall> = describe("excluded", .excluded, UnlocatedAsyncCondition()) {
      it("does not run in an excluded root") { XCTFail("Excluded root") }
    }

    try excluded.run()
  }

  func testPreflightIgnoresHooksOfGroupsWithoutSelectedChildren() throws {
    let log = Box([String]())
    let group: ExampleGroup<SyncCall> = describe("root") {
      context("empty") {
        beforeAll("gate", UnlocatedAsyncCondition()) { XCTFail("Empty group setup") }
        aroundEach(UnlocatedAsyncCondition()) { _ in XCTFail("Empty group wrapper") }
        xIt("remains unselected") { XCTFail("Excluded example") }
        afterAll("gate", UnlocatedAsyncCondition()) { XCTFail("Empty group cleanup") }
      }
      it("runs outside the empty group") { log.note("body") }
    }

    try group.run()
    XCTAssertEqual(log.wrappedValue, ["body"])
  }

  func testAsyncRunAcceptsAsyncConditionsOnSynchronousDeclarations() async throws {
    let log = Box([String]())
    let group: ExampleGroup<SyncCall> = describe("root", .enabled { true }) {
      beforeAll("gate", .enabled { true }) { log.note("setup") }
      it("runs with asynchronous conditions", .enabled { true }) { log.note("body") }
      afterAll("gate", .enabled { true }) { log.note("cleanup") }
    }
    let converted = try ExampleGroup<AsyncCall>(fromSync: group)

    try await converted.run()
    XCTAssertEqual(log.wrappedValue, ["setup", "body", "cleanup"])
  }
}

@MainActor
final class MainActorConditionPreflightTests: Rundown.TestCase {
  func testMainActorPlainRunnerRejectsBeforeAnyActorLocalSetup() {
    var value = 0
    let group: ExampleGroup<SyncMainCall> = describe("root") {
      beforeAll { value += 1 }
      it("does not enter before incompatible cleanup is rejected") { value += 10 }
      afterAll("gate", AsyncCondition.disabled { true }) { value += 100 }
    }

    XCTAssertThrowsError(try group.run()) {
      XCTAssertEqual(($0 as? AsynchronousConditionError)?.path, ["root", "after all: gate"])
    }
    XCTAssertEqual(value, 0)
  }

  func testXCTestPreflightUsesConditionLocationAndFallsBackToHookDeclaration() throws {
    for metadata in [false, true] {
      let issues = Box([XCTIssue]())
      let log = Box([String]())
      let condition: any AsyncConditionTrait = metadata
        ? AsyncCondition.disabled(fileID: "Client/Conditions.swift", filePath: "/client/Conditions.swift", line: 41, column: 7) { true }
        : UnlocatedAsyncCondition()
      let options = XCTExpectedFailure.Options()
      options.issueMatcher = { issue in
        guard issue.associatedError is AsynchronousConditionError
        else { return false }
        issues.wrappedValue.append(issue)
        return true
      }

      try XCTExpectFailure("Deliberate incompatible condition", options: options) {
        try spec("root") {
          beforeAll { log.note("setup") }
          context("nested") {
            aroundEachPeer("gate", condition, fileID: "Client/Hooks.swift", filePath: "/client/Hooks.swift", line: 99, column: 3) { _ in
              log.note("wrapper")
            }
            it("does not enter after preflight fails") { log.note("body") }
          }
          afterAll { log.note("cleanup") }
        }
      }
      XCTAssertTrue(log.wrappedValue.isEmpty)
      XCTAssertEqual(issues.wrappedValue.count, 1)
      XCTAssertEqual(issues.wrappedValue.first?.compactDescription, "root, nested, around each peer: gate uncaught exception")
      XCTAssertEqual(issues.wrappedValue.first?.sourceCodeContext.location?.fileURL.path,
                     metadata ? "/client/Conditions.swift" : "/client/Hooks.swift")
      XCTAssertEqual(issues.wrappedValue.first?.sourceCodeContext.location?.lineNumber, metadata ? 41 : 99)
      XCTAssertEqual((issues.wrappedValue.first?.associatedError as? AsynchronousConditionError)?.path,
                     ["root", "nested", "around each peer: gate"])
    }
  }
}
