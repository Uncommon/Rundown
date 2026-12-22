import XCTest
import Rundown

private struct ConditionXCTestFailure: Error {
  let line: Int
}

private func failingXCTestCondition(at line: Int) throws -> Bool { throw ConditionXCTestFailure(line: line) }

@MainActor
final class ConditionReportingXCTests: Rundown.TestCase {
  func testFailedSelectionKeepsItsFullPathWithoutEnteringAncestorLifecycles() throws {
    let issues = Box([XCTIssue]())
    let conditionLine = #line + 1
    let condition = SyncCondition.enabled(if: try failingXCTestCondition(at: conditionLine))
    let options = XCTExpectedFailure.Options()
    options.issueMatcher = { issue in
      guard issue.associatedError is ConditionXCTestFailure
      else { return false }
      issues.wrappedValue.append(issue)
      return true
    }

    try XCTExpectFailure("Deliberate selection failure", options: options) {
      try spec("root") {
        beforeAll { XCTFail("Entered an empty ancestor's setup") }
        context("nested") {
          it("does not enter after selection fails", condition) { XCTFail("Failed selection") }
        }
        afterAll { XCTFail("Entered an empty ancestor's cleanup") }
      }
    }

    XCTAssertEqual(issues.wrappedValue.map(\.compactDescription),
                   ["root, nested, does not enter after selection fails uncaught exception"])
    XCTAssertEqual(issues.wrappedValue.first?.sourceCodeContext.location?.lineNumber, conditionLine)
  }

  func testConditionFailuresKeepOriginalErrorsAndConditionLocations() throws {
    let issues = Box([XCTIssue]())
    let trace = Box([String]())
    let conditionLine = #line + 1
    let condition = SyncCondition.enabled(if: try failingXCTestCondition(at: conditionLine))
    let options = XCTExpectedFailure.Options()
    options.issueMatcher = { issue in
      guard issue.associatedError is ConditionXCTestFailure
      else { return false }
      issues.wrappedValue.append(issue)
      return true
    }

    try XCTExpectFailure("Deliberate condition failures", options: options) {
      try spec("root") {
        context("group", condition) {
          it("does not start after a group gate failure") { XCTFail("Failed gate") }
        }
        context("hook") {
          beforeEach("gate", condition) { XCTFail("Failed hook gate") }
          it("does not start after a setup gate failure") { XCTFail("Failed gate") }
          afterEach { trace.note("hook cleanup") }
        }
        context("wrapper") {
          aroundEach("gate", condition) { _ in XCTFail("Failed wrapper gate") }
          it("does not start after a wrapper gate failure") { XCTFail("Failed gate") }
        }
        context("peer wrapper") {
          aroundEachPeer("gate", condition) { _ in XCTFail("Failed wrapper gate") }
          it("does not start after a peer wrapper gate failure") { XCTFail("Failed gate") }
        }
        it("does not start after an example gate failure", condition) { XCTFail("Failed gate") }
        it("runs after failed gates") { trace.note("sibling") }
        afterAll("disabled", .disabled("No cleanup needed")) { XCTFail("Disabled cleanup") }
      }
    }

    XCTAssertEqual(issues.wrappedValue.map(\.compactDescription), [
      "root, group uncaught exception", "root, does not start after an example gate failure uncaught exception",
      "root, hook, before each: gate uncaught exception",
      "root, wrapper, around each: gate uncaught exception", "root, peer wrapper, around each peer: gate uncaught exception",
    ])
    for issue in issues.wrappedValue {
      XCTAssertEqual(issue.sourceCodeContext.location?.fileURL.path, #filePath)
      XCTAssertEqual(issue.sourceCodeContext.location?.lineNumber, conditionLine)
      XCTAssertEqual((issue.associatedError as? ConditionXCTestFailure)?.line, conditionLine)
    }
    XCTAssertEqual(trace.wrappedValue, ["hook cleanup", "sibling"])
  }
}
