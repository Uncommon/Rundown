import XCTest
@testable import Rundown

private enum ConditionFactoryError: Error, Equatable { case expected }

private func observedCondition(_ value: Bool, calls: Box<Int>) -> Bool {
  calls.bump()
  return value
}

private func failingCondition() throws -> Bool {
  throw ConditionFactoryError.expected
}

final class ConditionFactoryTests: XCTestCase {
  func testSynchronousPredicatesRemainLazyAndSupportBothEvaluators() async throws {
    for value in [true, false] {
      let calls = Box(0)
      let enabled = SyncCondition.enabled(if: observedCondition(value, calls: calls))
      let disabled = SyncCondition.disabled(if: observedCondition(value, calls: calls))

      XCTAssertEqual(calls.wrappedValue, 0)

      let syncEnabled = try enabled.evaluateSynchronously()
      let syncDisabled = try disabled.evaluateSynchronously()
      let asyncEnabled = try await enabled.evaluate()
      let asyncDisabled = try await disabled.evaluate()

      XCTAssertEqual(syncEnabled, value)
      XCTAssertEqual(syncDisabled, !value)
      XCTAssertEqual(asyncEnabled, value)
      XCTAssertEqual(asyncDisabled, !value)
      XCTAssertEqual(calls.wrappedValue, 4)
    }
  }

  func testAsynchronousPredicatesRemainLazyAndInvertDisabledResults() async throws {
    for value in [true, false] {
      let calls = Box(0)
      let enabled = AsyncCondition.enabled {
        calls.bump()
        await Task.yield()
        return value
      }
      let disabled = AsyncCondition.disabled {
        calls.bump()
        await Task.yield()
        return value
      }

      XCTAssertEqual(calls.wrappedValue, 0)

      let enabledResult = try await enabled.evaluate()
      let disabledResult = try await disabled.evaluate()
      let repeatedResult = try await enabled.evaluate()

      XCTAssertEqual(enabledResult, value)
      XCTAssertEqual(disabledResult, !value)
      XCTAssertEqual(repeatedResult, value)
      XCTAssertEqual(calls.wrappedValue, 3)
    }
  }

  func testUnconditionalDisabledSupportsSynchronousAndAsynchronousEvaluation() async throws {
    let condition: SyncCondition = .disabled("maintenance")
    let syncResult = try condition.evaluateSynchronously()
    let asyncResult = try await condition.evaluate()

    XCTAssertFalse(syncResult)
    XCTAssertFalse(asyncResult)
    XCTAssertEqual(condition.traitMetadata.comments, ["maintenance"])
    XCTAssertTrue(SyncCondition.disabled().traitMetadata.comments.isEmpty)
  }

  func testThrowingPredicatesPreserveTheirErrorsThroughAllEvaluationPaths() async {
    let synchronous: [any SyncConditionTrait] = [SyncCondition.enabled(if: try failingCondition()),
                                                SyncCondition.disabled(if: try failingCondition())]
    let asynchronous: [any AsyncConditionTrait] = [AsyncCondition.enabled { throw ConditionFactoryError.expected },
                                                  AsyncCondition.disabled { throw ConditionFactoryError.expected }]

    for condition in synchronous {
      XCTAssertThrowsError(try condition.evaluateSynchronously()) { error in
        XCTAssertEqual(error as? ConditionFactoryError, .expected)
      }
    }
    for condition in synchronous.map({ $0 as any AsyncConditionTrait }) + asynchronous {
      do {
        _ = try await condition.evaluate()
        XCTFail("Expected the predicate error")
      }
      catch {
        XCTAssertEqual(error as? ConditionFactoryError, .expected)
      }
    }
  }

  func testFactoriesCaptureCallerLocationsAndReasons() {
    let syncEnabled = SyncCondition.enabled(if: true, "sync enabled")
    let syncEnabledLine = #line - 1
    let syncDisabled = SyncCondition.disabled(if: true, "sync disabled")
    let syncDisabledLine = #line - 1
    let unconditional = SyncCondition.disabled("unconditional")
    let unconditionalLine = #line - 1
    let asyncEnabled = AsyncCondition.enabled("async enabled") { true }
    let asyncEnabledLine = #line - 1
    let asyncDisabled = AsyncCondition.disabled("async disabled") { true }
    let asyncDisabledLine = #line - 1
    let declarations = [(syncEnabled.traitMetadata, syncEnabledLine, "sync enabled"),
                        (syncDisabled.traitMetadata, syncDisabledLine, "sync disabled"),
                        (unconditional.traitMetadata, unconditionalLine, "unconditional"),
                        (asyncEnabled.traitMetadata, asyncEnabledLine, "async enabled"),
                        (asyncDisabled.traitMetadata, asyncDisabledLine, "async disabled")]

    for (metadata, line, reason) in declarations {
      XCTAssertEqual(metadata.comments, [reason])
      XCTAssertEqual(metadata.sourceLocation?.fileID, #fileID)
      XCTAssertEqual(metadata.sourceLocation?.filePath, #filePath)
      XCTAssertEqual(metadata.sourceLocation?.line, line)
      XCTAssertGreaterThan(metadata.sourceLocation?.column ?? 0, 0)
    }
  }

  func testFactoriesForwardExplicitLocationComponents() {
    let expected = DeclarationLocation(fileID: "Client/Tests.swift", filePath: "/client/Tests.swift", line: 71, column: 9)
    let conditions: [any MetadataTrait] = [
      SyncCondition.enabled(if: true, fileID: expected.fileID, filePath: expected.filePath,
                            line: expected.line, column: expected.column),
      SyncCondition.disabled(if: false, fileID: expected.fileID, filePath: expected.filePath,
                             line: expected.line, column: expected.column),
      SyncCondition.disabled(fileID: expected.fileID, filePath: expected.filePath,
                             line: expected.line, column: expected.column),
      AsyncCondition.enabled(fileID: expected.fileID, filePath: expected.filePath,
                             line: expected.line, column: expected.column) { true },
      AsyncCondition.disabled(fileID: expected.fileID, filePath: expected.filePath,
                              line: expected.line, column: expected.column) { false }
    ]

    for condition in conditions {
      XCTAssertEqual(condition.traitMetadata.sourceLocation, expected)
      XCTAssertTrue(condition.traitMetadata.comments.isEmpty)
    }
  }
}
