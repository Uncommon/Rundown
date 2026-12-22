import XCTest
@testable import Rundown

private enum ScopeLifecycleFailure: String, Error, CaseIterable {
  case rootSetup = "root setup", peerSetup = "peer setup", groupSetup = "group setup", eachSetup = "each setup"
  case fixtureSetup = "fixture setup", body, fixtureCleanup = "fixture cleanup", eachCleanup = "each cleanup"
  case groupCleanup = "group cleanup", peerCleanup = "peer cleanup", rootCleanup = "root cleanup"
}

@DeAsyncRD
private func scopedLifecycle(failure: ScopeLifecycleFailure?, log: Box<[String]>) async -> ExampleGroup<AsyncCall> {
  @Sendable func step(_ event: String) throws {
    log.note(event)
    if let failure, event == failure.rawValue { throw failure }
  }

  let fixture = Fixture({ try step("fixture setup"); return 42 }, cleanup: { _ in try step("fixture cleanup") })
  let nested: ExampleGroup<SyncCall> = context("nested", RecordingScope("group", log: log)) {
    beforeAll { try step("group setup") }
    it("keeps entered cleanup inside its scope", RecordingScope("example", log: log), using: fixture) { _ in try step("body") }
    afterAll { try step("group cleanup") }
  }

  return describe("root", RecordingScope("root", log: log)) {
    beforeAll { try step("root setup") }
    aroundEach("scoped", RecordingScope("each", log: log)) { run in try await run() }
    aroundEachPeer("scoped", RecordingScope("peer", log: log)) { run in try await run() }
    beforeEach { try step("each setup") }
    beforeEachPeer { try step("peer setup") }
    nested
    afterEach { try step("each cleanup") }
    afterEachPeer { try step("peer cleanup") }
    afterAll { try step("root cleanup") }
  }
}

private func runSynchronousLifecycle(failure: ScopeLifecycleFailure?, log: Box<[String]>, reporter: RecordingReporter) throws {
  let group: ExampleGroup<SyncCall> = scopedLifecycle(failure: failure, log: log)

  try group.node.run(with: reporter)
}

private func expectedLifecycle(failure: ScopeLifecycleFailure?) -> [String] {
  let rootEntry = ["root>", "root setup"]
  let rootExit = ["root cleanup", "<root"]
  let peerEntry = ["group>", "peer>", "peer setup"]
  let peerExit = ["peer cleanup", "<peer", "<group"]
  let exampleEntry = ["example>", "each>", "each setup"]
  let exampleExit = ["each cleanup", "<each", "<example"]
  let example: [String]

  switch failure {
    case .rootSetup: return rootEntry + rootExit
    case .peerSetup: return rootEntry + peerEntry + peerExit + rootExit
    case .groupSetup: example = []
    case .eachSetup: example = exampleEntry + exampleExit
    case .fixtureSetup: example = exampleEntry + ["fixture setup"] + exampleExit
    default: example = exampleEntry + ["fixture setup", "body", "fixture cleanup"] + exampleExit
  }
  return rootEntry + peerEntry + ["group setup"] + example + ["group cleanup"] + peerExit + rootExit
}

final class ScopeLifecycleTests: XCTestCase {
  func testScopesPreserveLifecycleOrderAndEnteredCleanupAtEveryFailurePhase() async throws {
    let failures: [ScopeLifecycleFailure?] = [nil] + ScopeLifecycleFailure.allCases.map { $0 }

    for asynchronous in [false, true] {
      for decision in [ErrorHandlingDecision.handled, .propagate] {
        for failure in failures {
          let log = Box([String]())
          let reporter = RecordingReporter(decision: decision)
          let label = "async: \(asynchronous), decision: \(decision), failure: \(String(describing: failure))"

          do {
            if asynchronous {
              let group: ExampleGroup<AsyncCall> = await scopedLifecycle(failure: failure, log: log)
              try await group.node.run(with: reporter)
            }
            else {
              try runSynchronousLifecycle(failure: failure, log: log, reporter: reporter)
            }
            XCTAssertTrue(failure == nil || decision == .handled, label)
          }
          catch let error as ScopeLifecycleFailure {
            XCTAssertEqual(error, failure, label)
            XCTAssertEqual(decision, .propagate, label)
          }
          XCTAssertEqual(log.wrappedValue, expectedLifecycle(failure: failure), label)
          XCTAssertEqual(reporter.events.filter { $0.hasPrefix("failure") }.count, failure == nil ? 0 : 1, label)
          XCTAssertTrue(ScopeValues.names.isEmpty, label)
          XCTAssertNil(ExampleRunner.current, label)
        }
      }
    }
  }

  func testAsyncFixtureFailureFinishesCleanupBeforeScopesExit() async throws {
    let log = Box([String]())
    let fixture = AsyncFixture {
      await Task.yield()
      XCTAssertEqual(ScopeValues.names, ["root", "example"])
      log.note("fixture setup")
      return 42
    } cleanup: { _ in
      await Task.yield()
      XCTAssertEqual(ScopeValues.names, ["root", "example"])
      log.note("fixture cleanup")
    }
    let group: ExampleGroup<AsyncCall> = describe("root", RecordingScope("root", log: log)) {
      beforeEachPeer { log.note("peer setup") }
      it("unwinds its asynchronous fixture before leaving its scope", RecordingScope("example", log: log), using: fixture) { _ in
        log.note("body")
        throw TestError(id: 1)
      }
      afterEachPeer { log.note("peer cleanup") }
    }

    do {
      try await group.run()
      XCTFail("Expected body failure")
    }
    catch { XCTAssertEqual(error as? TestError, TestError(id: 1)) }
    XCTAssertEqual(log.wrappedValue, ["root>", "example>", "peer setup", "fixture setup", "body",
                                      "fixture cleanup", "peer cleanup", "<example", "<root"])
    XCTAssertTrue(ScopeValues.names.isEmpty)
  }
}
