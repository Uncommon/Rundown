import XCTest
@testable import Rundown

private struct LegacyTrait: ExampleTrait {}

private struct Condition: SyncConditionTrait {
  let calls: Box<Int>

  func evaluateSynchronously() throws -> Bool {
    calls.bump()
    return false
  }
}

final class TraitAPITests: XCTestCase {
  func testSynchronousConditionSuppliesTheAsyncWitnessWithoutChangingItsResult() async throws {
    let calls = Box(0)
    let sync: any SyncConditionTrait = Condition(calls: calls)
    XCTAssertFalse(try sync.evaluateSynchronously())
    let async: any AsyncConditionTrait = sync
    let enabled = try await async.evaluate()
    XCTAssertFalse(enabled)
    XCTAssertEqual(calls.wrappedValue, 2)
  }

  func testLegacyMarkerRemainsUsableOnGroupsHooksAndExamples() throws {
    let legacy = LegacyTrait()
    let log = Box([String]())
    let group: ExampleGroup<SyncCall> = describe("legacy", legacy) {
      beforeEach("setup", legacy) { log.note("setup") }
      it("keeps existing marker behavior", legacy) { log.note("body") }
    }
    try group.run()
    XCTAssertEqual(log.wrappedValue, ["setup", "body"])
  }
}
