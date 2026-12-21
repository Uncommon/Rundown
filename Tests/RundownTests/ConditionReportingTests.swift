import XCTest
@testable import Rundown

private enum ConditionReportError: Error { case failure, alreadyReported }

private struct UnlocatedCondition: SyncConditionTrait {
  var error = ConditionReportError.failure

  func evaluateSynchronously() throws -> Bool { throw error }
}

private func failReportedCondition() throws -> Bool { throw ConditionReportError.failure }

private final class ConditionReporter: Reporter, @unchecked Sendable {
  private let lock = NSLock()
  private var disabledStorage: [(String, [String], TraitMetadata)] = []
  private var failureStorage: [(any Error, ErrorKind, ExampleNode, DeclarationLocation?)] = []
  let decision: ErrorHandlingDecision

  init(decision: ErrorHandlingDecision = .handled) { self.decision = decision }

  var disabling: [(String, [String], TraitMetadata)] { lock.withLock { disabledStorage } }
  var failures: [(any Error, ErrorKind, ExampleNode, DeclarationLocation?)] { lock.withLock { failureStorage } }

  func scope(for node: ExampleNode, _ body: () -> Void) { body() }
  func scope(for node: ExampleNode, _ body: () async -> Void) async { await body() }

  func classify(_ error: any Error) -> ErrorKind {
    if case ConditionReportError.alreadyReported = error { return .alreadyReported }
    return error is RecordingReporter.TestSkip ? .skip : .failure
  }

  func report(_ error: any Error, kind: ErrorKind, at node: ExampleNode,
              sourceLocation: DeclarationLocation?) -> ErrorHandlingDecision {
    lock.withLock { failureStorage.append((error, kind, node, sourceLocation)) }
    return decision
  }

  func reportDisabled(_ metadata: TraitMetadata, at node: ExampleNode) {
    var path = ExampleRunner.current?.path ?? []
    if node.isAroundHook { path.append(node.description) }
    lock.withLock { disabledStorage.append((node.name, path, metadata)) }
  }
}

final class ConditionReportingTests: XCTestCase {
  func testFalseRootReportsOnlyTheFirstDisablingConditionsMetadata() throws {
    let reporter = ConditionReporter()
    let condition = SyncCondition.disabled("Unavailable service", fileID: "Client/Conditions.swift",
                                           filePath: "/client/Conditions.swift", line: 23, column: 7)
    let group: ExampleGroup<SyncCall> = describe("root", condition, .disabled("Unreached reason")) {
      beforeAll { XCTFail("Disabled root setup") }
      it("remains disabled") { XCTFail("Disabled root example") }
      afterAll { XCTFail("Disabled root cleanup") }
    }

    try group.node.run(with: reporter)

    let report = try XCTUnwrap(reporter.disabling.first)

    XCTAssertEqual(reporter.disabling.count, 1)
    XCTAssertEqual(report.0, "root")
    XCTAssertEqual(report.1, ["root"])
    XCTAssertEqual(report.2.comments, ["Unavailable service"])
    XCTAssertEqual(report.2.sourceLocation, .init(fileID: "Client/Conditions.swift", filePath: "/client/Conditions.swift",
                                                line: 23, column: 7))
    XCTAssertTrue(reporter.failures.isEmpty)
    XCTAssertFalse(reporter.shouldStop)
  }

  func testDisabledTargetsAndHooksReportTheirOwnPathsWithoutStoppingSiblings() throws {
    let reporter = ConditionReporter()
    let log = Box([String]())
    let group: ExampleGroup<SyncCall> = describe("root") {
      aroundEach("off", .disabled("each")) { _ in XCTFail("Disabled wrapper") }
      aroundEachPeer("off", .disabled("peer")) { _ in XCTFail("Disabled peer wrapper") }
      beforeEach("off", .disabled("setup")) { XCTFail("Disabled setup") }
      context("disabled group", .disabled("group")) {
        it("remains unreachable", .disabled("descendant")) { XCTFail("Disabled descendant") }
      }
      it("remains disabled", .disabled("example")) { XCTFail("Disabled example") }
      context("nested") {
        it("runs with the remaining hooks") { log.note("body") }
      }
      afterEach("off", .disabled("cleanup")) { XCTFail("Disabled cleanup") }
      afterAll { log.note("group cleanup") }
    }

    try group.node.run(with: reporter)
    XCTAssertEqual(log.wrappedValue, ["body", "group cleanup"])
    XCTAssertEqual(reporter.disabling.map { $0.2.comments }, [["group"], ["example"], ["peer"], ["each"], ["setup"], ["cleanup"]])
    XCTAssertEqual(reporter.disabling.map { $0.1 }, [
      ["root", "disabled group"], ["root", "remains disabled"], ["root", "around each peer: off"],
      ["root", "nested", "around each: off"], ["root", "nested", "before each: off"], ["root", "nested", "after each: off"],
    ])
    XCTAssertTrue(reporter.failures.isEmpty)
  }

  func testConditionFailuresUseMetadataLocationsAndFallBackToTargetDeclarations() throws {
    for decision in [ErrorHandlingDecision.handled, .propagate] {
      let reporter = ConditionReporter(decision: decision)
      let log = Box([String]())
      let location = DeclarationLocation(fileID: "Client/Conditions.swift", filePath: "/client/Conditions.swift", line: 91, column: 5)
      let condition = SyncCondition.enabled(if: try failReportedCondition(), fileID: location.fileID,
                                            filePath: location.filePath, line: location.line, column: location.column)
      let group: ExampleGroup<SyncCall> = describe("root") {
        context("group", condition) { it("does not enter after its group gate fails") { XCTFail("Failed gate") } }
        context("hook") {
          beforeEach("gate", condition) { XCTFail("Failed hook gate") }
          it("does not enter after its setup gate fails") { XCTFail("Failed gate") }
          afterEach { log.note("hook cleanup") }
        }
        context("wrapper") {
          aroundEach("gate", condition) { _ in XCTFail("Failed around gate") }
          it("does not enter after its wrapper gate fails") { XCTFail("Failed gate") }
        }
        it("does not enter after its example gate fails", condition) { XCTFail("Failed gate") }
        it("uses its declaration as a fallback", UnlocatedCondition()) { XCTFail("Failed gate") }
        it("continues after failed gates") { log.note("sibling") }
        afterAll { log.note("group cleanup") }
      }

      do {
        try group.node.run(with: reporter)
        XCTAssertEqual(decision, .handled)
      }
      catch {
        XCTAssertEqual(decision, .propagate)
        XCTAssertTrue(error is ConditionReportError)
      }
      XCTAssertEqual(reporter.failures.count, 5)
      for (error, kind, node, source) in reporter.failures {
        XCTAssertTrue(error is ConditionReportError)
        XCTAssertEqual(kind, .failure)
        XCTAssertEqual(source, node.name == "uses its declaration as a fallback" ? node.declarationLocation : location)
      }
      XCTAssertEqual(log.wrappedValue, ["hook cleanup", "sibling", "group cleanup"])
      XCTAssertTrue(reporter.disabling.isEmpty)
    }
  }

  func testAlreadyReportedConditionFailureIsNotReportedAgain() throws {
    let reporter = ConditionReporter()
    let log = Box([String]())
    let group: ExampleGroup<SyncCall> = describe("root") {
      beforeEach("gate", UnlocatedCondition(error: .alreadyReported)) { XCTFail("Failed setup gate") }
      it("does not enter after an already reported failure") { XCTFail("Failed gate") }
      afterEach { log.note("cleanup") }
      afterAll { log.note("group cleanup") }
    }

    try group.node.run(with: reporter)
    XCTAssertTrue(reporter.failures.isEmpty)
    XCTAssertTrue(reporter.disabling.isEmpty)
    XCTAssertEqual(log.wrappedValue, ["cleanup", "group cleanup"])
  }

  func testConcurrentDisablingReportsWithoutSharingTargetState() async throws {
    let reporter = ConditionReporter()
    let log = Box([String]())
    let group: ExampleGroup<AsyncCall> = describe("root", .concurrent) {
      for number in 0..<8 {
        it("remains disabled in branch \(number)", .enabled("Unavailable") { await Task.yield(); return false }) {
          XCTFail("Disabled concurrent example")
        }
      }
      it("runs despite disabled siblings") { log.note("sibling") }
    }

    try await group.node.run(with: reporter)
    XCTAssertEqual(reporter.disabling.count, 8)
    for (name, path, metadata) in reporter.disabling {
      XCTAssertEqual(path, ["root", name])
      XCTAssertEqual(metadata.comments, ["Unavailable"])
      XCTAssertNotNil(metadata.sourceLocation)
    }
    XCTAssertTrue(reporter.failures.isEmpty)
    XCTAssertEqual(log.wrappedValue, ["sibling"])
  }
}
