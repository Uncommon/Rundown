import XCTest
@testable import Rundown

private let hookPhases: [(ExampleNode.HookKind, String)] = [
  (.beforeAll, "before all"), (.aroundEach, "around each"),
  (.beforeEach, "before each"), (.beforeEachPeer, "before each peer"),
  (.aroundEachPeer, "around each peer"), (.afterEach, "after each"),
  (.afterEachPeer, "after each peer"), (.afterAll, "after all"),
]

private func failHookCondition() throws -> Bool { throw RecordingReporter.TestSkip() }

extension MultiRunTests {
  func testDisabledHooksOmitOnlyTheirOwnBodiesAcrossRunners() async throws {
    try await useAllRunners { runner, type in
      for disabled in [ExampleNode.HookKind.beforeAll, .beforeEach, .beforeEachPeer, .afterEach, .afterEachPeer, .afterAll] {
        let log = Box([String]())
        let fixture = Fixture({ log.note("fixture>"); return 42 }, cleanup: { _ in log.note("<fixture") })

        func condition(_ phase: ExampleNode.HookKind) -> SyncCondition {
          .enabled(if: phase != disabled)
        }

        let group: ExampleGroup<SyncCall> = describe("root") {
          beforeAll("conditional", condition(.beforeAll)) { log.note("before all") }
          beforeAll { log.note("remaining before all") }
          beforeEach("conditional", condition(.beforeEach)) { log.note("before each") }
          beforeEach { log.note("remaining before each") }
          beforeEachPeer("conditional", condition(.beforeEachPeer)) { log.note("before each peer") }
          beforeEachPeer { log.note("remaining before each peer") }
          it("runs despite a disabled hook", using: fixture) { _ in log.note("body") }
          context("nested") {
            it("inherits independently enabled hooks", using: fixture) { _ in log.note("body") }
          }
          afterEach("conditional", condition(.afterEach)) { log.note("after each") }
          afterEach { log.note("remaining after each") }
          afterEachPeer("conditional", condition(.afterEachPeer)) { log.note("after each peer") }
          afterEachPeer { log.note("remaining after each peer") }
          afterAll("conditional", condition(.afterAll)) { log.note("after all") }
          afterAll { log.note("remaining after all") }
        }
        let one = ["before each peer", "remaining before each peer", "before each", "remaining before each",
                   "fixture>", "body", "<fixture", "after each", "remaining after each",
                   "after each peer", "remaining after each peer"]
        let baseline = ["before all", "remaining before all"] + one + one + ["after all", "remaining after all"]
        let disabledName = hookPhases.first { $0.0 == disabled }!.1

        try await runner(group)
        XCTAssertEqual(log.wrappedValue, baseline.filter { $0 != disabledName }, "\(type), \(disabledName)")
      }
    }
  }

#if compiler(>=6.3)
  // Swift 6.2 times out type-checking this nested result-builder expression.
  func testDisabledAroundWrappersPassThroughToOtherWrappersHooksAndFixtures() throws {
    try useSyncRunners { runner, type in
      for eachEnabled in [false, true] {
        for peerEnabled in [false, true] {
          let log = Box([String]())
          let fixture = Fixture({ log.note("fixture>"); return 42 }, cleanup: { _ in log.note("<fixture") })
          let group: ExampleGroup<SyncCall> = describe("root") {
            aroundEach("outer") { run in
              log.note("each outer>")
              defer { log.note("<each outer") }
              try run()
            }
            aroundEach("conditional", .enabled(if: eachEnabled)) { run in
              log.note("each conditional>")
              defer { log.note("<each conditional") }
              try run()
            }
            aroundEachPeer("outer") { run in
              log.note("peer outer>")
              defer { log.note("<peer outer") }
              try run()
            }
            aroundEachPeer("conditional", .enabled(if: peerEnabled)) { run in
              log.note("peer conditional>")
              defer { log.note("<peer conditional") }
              try run()
            }
            beforeEach { log.note("before") }
            beforeEachPeer { log.note("peer before") }
            it("runs through conditionally bypassed wrappers", using: fixture) { _ in log.note("body") }
            it("runs through them again", using: fixture) { _ in log.note("body") }
            afterEach { log.note("after") }
            afterEachPeer { log.note("peer after") }
          }
          let one = ["peer outer>"] + (peerEnabled ? ["peer conditional>"] : [])
            + ["peer before", "each outer>"] + (eachEnabled ? ["each conditional>"] : [])
            + ["before", "fixture>", "body", "<fixture", "after"]
            + (eachEnabled ? ["<each conditional"] : []) + ["<each outer", "peer after"]
            + (peerEnabled ? ["<peer conditional"] : []) + ["<peer outer"]

          try runner(group)
          XCTAssertEqual(log.wrappedValue, one + one, "\(type), each: \(eachEnabled), peer: \(peerEnabled)")
        }
      }
    }
  }
#endif
}

final class ConditionalHookTests: XCTestCase {
  func testHookGatesShortCircuitAndExcludedHooksDoNotEvaluateConditions() throws {
    let log = Box([String]())
    let unreachable = SyncCondition.enabled(if: { log.note("unreachable"); return true }())
    let group: ExampleGroup<SyncCall> = describe("root") {
      aroundEach("disabled", .disabled(), unreachable) { _ in XCTFail("Disabled wrapper") }
      aroundEachPeer("excluded", .excluded, unreachable) { _ in XCTFail("Excluded wrapper") }
      beforeEach("disabled", .disabled(), unreachable) { XCTFail("Disabled hook") }
      beforeEach("excluded", .excluded, unreachable) { XCTFail("Excluded hook") }
      it("runs without the omitted hooks") { log.note("body") }
      afterEach("disabled", .disabled(), unreachable) { XCTFail("Disabled cleanup") }
    }

    try group.run()
    XCTAssertEqual(log.wrappedValue, ["body"])
  }

  func testHookConditionFailuresFollowEachPhasesFailurePolicy() throws {
    for decision in [ErrorHandlingDecision.handled, .propagate] {
      for (phase, name) in hookPhases {
        let log = Box([String]())
        let reporter = RecordingReporter(decision: decision)

        func condition(_ candidate: ExampleNode.HookKind) -> SyncCondition {
          candidate == phase ? .enabled(if: try failHookCondition()) : .enabled(if: true)
        }

        let group: ExampleGroup<SyncCall> = describe("root") {
          context("target") {
            beforeAll("conditional", condition(.beforeAll)) { log.note("before all") }
            aroundEach("conditional", condition(.aroundEach)) { run in
              log.note("around each")
              try run()
            }
            aroundEachPeer("conditional", condition(.aroundEachPeer)) { run in
              log.note("around each peer")
              try run()
            }
            beforeEach("conditional", condition(.beforeEach)) { log.note("before each") }
            beforeEachPeer("conditional", condition(.beforeEachPeer)) { log.note("before each peer") }
            it("runs only after successful setup and wrapper gates") { log.note("body") }
            afterEach("conditional", condition(.afterEach)) { log.note("after each") }
            afterEach { log.note("remaining after each") }
            afterEachPeer("conditional", condition(.afterEachPeer)) { log.note("after each peer") }
            afterEachPeer { log.note("remaining after each peer") }
            afterAll("conditional", condition(.afterAll)) { log.note("after all") }
            afterAll { log.note("remaining after all") }
          }
          it("runs after a sibling hook fails") { log.note("sibling") }
          afterAll { log.note("root cleanup") }
        }

        do {
          try group.node.run(with: reporter)
          XCTAssertEqual(decision, .handled)
        }
        catch {
          XCTAssertEqual(decision, .propagate)
          XCTAssertTrue(error is RecordingReporter.TestSkip)
        }
        XCTAssertFalse(log.wrappedValue.contains(name), name)
        XCTAssertEqual(log.wrappedValue.contains("body"), [.afterEach, .afterEachPeer, .afterAll].contains(phase), name)
        XCTAssertTrue(log.wrappedValue.contains("remaining after all"), name)
        XCTAssertTrue(log.wrappedValue.contains("sibling"), name)
        XCTAssertEqual(log.wrappedValue.last, "root cleanup", name)
        XCTAssertEqual(reporter.events.filter { $0.hasPrefix("failure") },
                       ["failure root/target/\(name): conditional"])
        XCTAssertFalse(reporter.events.contains { $0.hasPrefix("skip") })
      }
    }
  }

  func testDisabledWrapperDoesNotHideInnerErrorsOrDuplicateReporting() throws {
    for decision in [ErrorHandlingDecision.handled, .propagate] {
      let log = Box([String]())
      let reporter = RecordingReporter(decision: decision)
      let group: ExampleGroup<SyncCall> = describe("root") {
        aroundEach("outer") { run in
          log.note("outer>")
          defer { log.note("<outer") }
          try run()
        }
        aroundEach("disabled", .disabled()) { _ in XCTFail("Disabled wrapper") }
        aroundEach("inner", .enabled(if: true)) { run in
          log.note("inner>")
          defer { log.note("<inner") }
          try run()
        }
        it("throws through the bypassed wrapper") { throw TestError(id: 7) }
        afterEach { log.note("cleanup") }
      }

      do {
        try group.node.run(with: reporter)
        XCTAssertEqual(decision, .handled)
      }
      catch {
        XCTAssertEqual(decision, .propagate)
        XCTAssertEqual(error as? TestError, .init(id: 7))
      }
      XCTAssertEqual(log.wrappedValue, ["outer>", "inner>", "cleanup", "<inner", "<outer"])
      XCTAssertEqual(reporter.events.filter { $0.hasPrefix("failure") }, ["failure root/throws through the bypassed wrapper"])
    }
  }

  func testAsyncHookConditionsSeeTheirPathsAndPreserveNestedWrapperOrder() async throws {
    let log = Box([String]())
    let paths = Box([String]())
    let enabled = AsyncCondition.enabled {
      paths.note(ExampleRunner.current?.description ?? "none")
      await Task.yield()
      return true
    }
    let disabled = AsyncCondition.enabled {
      paths.note(ExampleRunner.current?.description ?? "none")
      await Task.yield()
      return false
    }
    let group: ExampleGroup<AsyncCall> = describe("root") {
      beforeAll("enabled", enabled) { log.note("setup") }
      aroundEach("disabled", disabled) { _ in XCTFail("Disabled inherited wrapper") }
      aroundEachPeer("disabled", disabled) { _ in XCTFail("Disabled peer wrapper") }
      beforeEach("disabled", disabled) { XCTFail("Disabled setup") }
      context("nested") {
        aroundEach("enabled", enabled) { run in
          log.note("around>")
          defer { log.note("<around") }
          try await run()
        }
        beforeEach("enabled", enabled) { log.note("before") }
        it("runs through disabled outer wrappers") { log.note("body") }
        afterEach("enabled", enabled) { log.note("after") }
      }
      afterEach("disabled", disabled) { XCTFail("Disabled cleanup") }
      afterAll("enabled", enabled) { log.note("cleanup") }
    }

    try await group.run()
    XCTAssertEqual(log.wrappedValue, ["setup", "around>", "before", "body", "after", "<around", "cleanup"])
    XCTAssertEqual(Set(paths.wrappedValue), Set([
      "root, before all: enabled", "root, around each peer: disabled", "root, nested, around each: disabled",
      "root, nested, around each: enabled", "root, nested, before each: disabled", "root, nested, before each: enabled",
      "root, nested, after each: enabled", "root, nested, after each: disabled", "root, after all: enabled",
    ]))
  }

  func testAsyncHookGateFailuresPreserveCleanupAndSiblingExecution() async throws {
    for around in [false, true] {
      for decision in [ErrorHandlingDecision.handled, .propagate] {
        let log = Box([String]())
        let reporter = RecordingReporter(decision: decision)
        let failing = AsyncCondition.enabled { throw TestError(id: 7) }
        let enabled = AsyncCondition.enabled { true }
        let group: ExampleGroup<AsyncCall> = describe("root") {
          context("target") {
            aroundEach("conditional", around ? failing : enabled) { run in try await run() }
            beforeEach("conditional", around ? enabled : failing) { XCTFail("Failed setup gate") }
            it("does not enter after a gate failure") { XCTFail("Failed gate") }
            afterEach { log.note("example cleanup") }
            afterAll { log.note("group cleanup") }
          }
          it("runs after the failed lifecycle") { log.note("sibling") }
        }

        do {
          try await group.node.run(with: reporter)
          XCTAssertEqual(decision, .handled)
        }
        catch {
          XCTAssertEqual(decision, .propagate)
          XCTAssertEqual(error as? TestError, .init(id: 7))
        }
        XCTAssertEqual(log.wrappedValue, (around ? [] : ["example cleanup"]) + ["group cleanup", "sibling"])
        XCTAssertEqual(reporter.events.filter { $0.hasPrefix("failure") },
                       ["failure root/target/\(around ? "around each" : "before each"): conditional"])
      }
    }
  }
}

@MainActor
final class MainActorConditionalHookTests: Rundown.TestCase {
  func testSyncMainActorHooksAndWrappersRespectConditions() throws {
    var value = 0
    let group: ExampleGroup<SyncMainCall> = describe("root") {
      aroundEach("disabled", .disabled()) { _ in XCTFail("Disabled actor wrapper") }
      aroundEachPeer("enabled", .enabled(if: true)) { run in
        value += 1
        defer { value += 100 }
        try run()
      }
      beforeEach("disabled", .disabled()) { XCTFail("Disabled actor setup") }
      it("runs inside the enabled actor wrapper") { value += 10 }
      afterEach("disabled", .disabled()) { XCTFail("Disabled actor cleanup") }
    }

    try group.run()
    XCTAssertEqual(value, 111)
  }

  func testAsyncMainActorHooksAndWrappersRespectConditions() async throws {
    var value = 0
    let group: ExampleGroup<AsyncMainCall> = describe("root") {
      aroundEach("enabled", .enabled { true }) { run in
        value += 1
        defer { value += 100 }
        try await run()
      }
      aroundEachPeer("disabled", .enabled { false }) { _ in XCTFail("Disabled actor wrapper") }
      beforeEach("disabled", .enabled { false }) { XCTFail("Disabled actor setup") }
      it("runs inside the enabled actor wrapper") { value += 10 }
      afterEach("disabled", .enabled { false }) { XCTFail("Disabled actor cleanup") }
    }

    try await group.run()
    XCTAssertEqual(value, 111)
  }
}
