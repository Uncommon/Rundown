import XCTest
@testable import Rundown

private struct GateMarker: Trait {}

private final class GatePredicate: SyncConditionTrait, MetadataTrait {
  let name: String
  let log: Box<[String]>
  let value: Bool
  let error: (any Error)?

  init(_ name: String, log: Box<[String]>, value: Bool = true, error: (any Error)? = nil) {
    self.name = name
    self.log = log
    self.value = value
    self.error = error
  }

  var traitMetadata: TraitMetadata { .init(comments: [name]) }

  func evaluateSynchronously() throws -> Bool {
    log.note("gate:\(name)")
    if let error { throw error }
    return value
  }
}

private func captureGatePath(_ paths: Box<[String]>) -> Bool {
  paths.note(ExampleRunner.current?.description ?? "none")
  return true
}

private struct AsyncGateReporter: Reporter {
  let base: RecordingReporter

  func scope(for node: ExampleNode, _ body: () async -> Void) async {
    await base.scope(for: node, body)
  }

  func scope(for node: ExampleNode, _ body: () -> Void) {
    XCTFail("Async gate reporting used a synchronous scope")
    base.scope(for: node, body)
  }

  func classify(_ error: any Error) -> ErrorKind { base.classify(error) }

  func report(_ error: any Error, kind: ErrorKind, at node: ExampleNode) -> ErrorHandlingDecision {
    base.report(error, kind: kind, at: node)
  }
}

final class ConditionGateTests: XCTestCase {
  func testDeclarationsRetainDuplicatesOriginalValuesAndShortCircuitOrder() {
    let log = Box([String]())
    let shared = GatePredicate("shared", log: log)
    let disabled = GatePredicate("disabled", log: log, value: false)
    let unreachable = GatePredicate("unreachable", log: log)
    let group: ExampleGroup<SyncCall> = describe("root", GateMarker(), shared, GateMarker(), shared, disabled, unreachable) {
      it("provides a selected example") {}
    }
    let node = group.node
    let declarations = node.conditionDeclarations

    XCTAssertTrue(log.wrappedValue.isEmpty, "Tree construction must not evaluate conditions")
    XCTAssertEqual(declarations.count, 4)
    XCTAssertTrue((declarations[0].condition as? GatePredicate) === shared)
    XCTAssertTrue((declarations[1].condition as? GatePredicate) === shared)
    guard case .disabled(let declaration) = node.conditionGate()
    else { return XCTFail("Expected the first false condition") }
    XCTAssertTrue((declaration.condition as? GatePredicate) === disabled)
    XCTAssertEqual(declaration.metadata?.comments, ["disabled"])
    XCTAssertEqual(log.wrappedValue, ["gate:shared", "gate:shared", "gate:disabled"])
  }

  func testThrowingGateRetainsItsDeclarationAndOriginalError() {
    let log = Box([String]())
    let group: ExampleGroup<SyncCall> = describe("root", GateMarker(), GatePredicate("failure", log: log, error: TestError(id: 7)),
                                                 GatePredicate("unreachable", log: log)) {
      it("provides a selected example") {}
    }

    guard case .failed(let declaration, let error) = group.node.conditionGate()
    else { return XCTFail("Expected the throwing condition") }
    XCTAssertEqual(declaration.metadata?.comments, ["failure"])
    XCTAssertEqual(error as? TestError, .init(id: 7))
    XCTAssertEqual(log.wrappedValue, ["gate:failure"])
  }

  func testSelectionDoesNotEvaluateUnselectedGatesOrFallBackFromDisabledFocus() throws {
    let log = Box([String]())
    let group: ExampleGroup<SyncCall> = describe("root") {
      context("unfocused", GatePredicate("unfocused", log: log)) {
        it("stays unselected") { XCTFail("Unfocused body") }
      }
      it("remains disabled despite focus", .focused, GatePredicate("focused", log: log, value: false)) {
        XCTFail("Disabled body")
      }
      it("stays excluded", .excluded, GatePredicate("excluded", log: log)) { XCTFail("Excluded body") }
    }
    let node = group.node

    XCTAssertEqual(node.children.count, 3)
    XCTAssertTrue(node.children[0].conditionDeclarations.isEmpty)
    XCTAssertTrue(node.children[2].conditionDeclarations.isEmpty)
    try node.run(with: PlainReporter())
    XCTAssertEqual(log.wrappedValue, ["gate:focused"])
  }

  func testPredicatesSeeTargetPathsWithoutAddingActivitiesForPassingGates() throws {
    let paths = Box([String]())
    let reporter = RecordingReporter()
    let group: ExampleGroup<SyncCall> = describe("root", .enabled(if: captureGatePath(paths))) {
      beforeEachPeer {}
      it("runs", .enabled(if: captureGatePath(paths))) {}
      afterEachPeer {}
    }

    try group.node.run(with: reporter)
    XCTAssertEqual(paths.wrappedValue, ["root", "root, runs"])
    XCTAssertEqual(reporter.events, ["enter root", "enter root/before each peer", "exit root/before each peer",
                                    "enter root/runs", "exit root/runs", "enter root/after each peer",
                                    "exit root/after each peer", "exit root"])
  }

  func testGateFailuresPreserveSiblingsAndEnteredAncestorCleanup() throws {
    for decision in [ErrorHandlingDecision.record, .propagate] {
      let log = Box([String]())
      let reporter = RecordingReporter(decision: decision)
      let group: ExampleGroup<SyncCall> = describe("root") {
        beforeAll { log.note("setup") }
        beforeEachPeer { log.note("peer") }
        it("stops before setup", GatePredicate("failure", log: log, error: TestError(id: 7))) { XCTFail("Failed gate") }
        it("runs its sibling") { log.note("sibling") }
        afterAll { log.note("cleanup") }
      }

      do {
        try group.node.run(with: reporter)
        XCTAssertEqual(decision, .record)
      }
      catch {
        XCTAssertEqual(decision, .propagate)
        XCTAssertEqual(error as? TestError, .init(id: 7))
      }
      XCTAssertEqual(log.wrappedValue, ["setup", "gate:failure", "peer", "sibling", "cleanup"])
      XCTAssertEqual(reporter.events.filter { $0.hasPrefix("failure") }, ["failure root/stops before setup"])
    }
  }

  func testRootGateFailureDoesNotEnterItsLifecycle() throws {
    let log = Box([String]())
    let reporter = RecordingReporter()
    let group: ExampleGroup<SyncCall> = describe("root", GatePredicate("root", log: log, error: TestError(id: 7))) {
      beforeAll { XCTFail("Setup after root gate failure") }
      it("does not run after the root gate fails") { XCTFail("Body after root gate failure") }
      afterAll { XCTFail("Cleanup for a lifecycle that was not entered") }
    }

    try group.node.run(with: reporter)
    XCTAssertEqual(log.wrappedValue, ["gate:root"])
    XCTAssertEqual(reporter.events, ["enter root", "failure root", "exit root"])
  }

  func testAsyncGateFailuresUseAsyncReporterScopesAndContinueSiblings() async throws {
    let log = Box([String]())
    let reporter = RecordingReporter()
    let group: ExampleGroup<AsyncCall> = describe("root") {
      it("fails its gate", .enabled { throw TestError(id: 7) }) { XCTFail("Failed gate body") }
      it("runs its sibling") { log.note("sibling") }
    }

    try await group.node.run(with: AsyncGateReporter(base: reporter))
    XCTAssertEqual(log.wrappedValue, ["sibling"])
    XCTAssertEqual(reporter.events.filter { $0.hasPrefix("failure") }, ["failure root/fails its gate"])
  }

  func testGateErrorsAreFailuresEvenWhenTheReporterClassifiesThemAsSkips() throws {
    let log = Box([String]())
    let reporter = RecordingReporter()
    let group: ExampleGroup<SyncCall> = describe("root") {
      it("fails its gate", GatePredicate("failure", log: log, error: RecordingReporter.TestSkip())) { XCTFail("Failed gate") }
      it("runs its sibling") { log.note("sibling") }
    }

    try group.node.run(with: reporter)
    XCTAssertEqual(log.wrappedValue, ["gate:failure", "sibling"])
    XCTAssertEqual(reporter.events.filter { $0.hasPrefix("failure") }, ["failure root/fails its gate"])
    XCTAssertFalse(reporter.events.contains { $0.hasPrefix("skip") })
  }

  func testAsyncConditionsGateGroupsAndMixedBodiesBeforePeerLifecycles() async throws {
    let log = Box([String]())
    let fixture = AsyncFixture {
      log.note("fixture")
      return 42
    }
    let group: ExampleGroup<AsyncCall> = describe("root", .enabled {
      log.note("gate:root")
      await Task.yield()
      return true
    }) {
      beforeAll { log.note("setup") }
      aroundEach { inner in
        log.note("each>")
        try await inner()
        log.note("<each")
      }
      aroundEachPeer { inner in
        log.note("peer>")
        try await inner()
        log.note("<peer")
      }
      beforeEach { log.note("before") }
      beforeEachPeer { log.note("peer before") }
      context("disabled group", .enabled {
        log.note("gate:group")
        return false
      }) {
        beforeAll { XCTFail("Disabled group setup") }
        it("stays disabled") { XCTFail("Disabled descendant") }
      }
      it("skips a synchronous body", .enabled {
        log.note("gate:sync")
        return false
      }) { XCTFail("Disabled sync body") }
      it("skips an asynchronous fixture", .enabled {
        log.note("gate:fixture")
        return false
      }, using: fixture) { _ in XCTFail("Disabled fixture body") }
      it("runs a permitted body", .enabled {
        log.note("gate:permitted")
        return true
      }) { log.note("body") }
      afterEach { log.note("after") }
      afterEachPeer { log.note("peer after") }
      afterAll { log.note("cleanup") }
    }

    XCTAssertTrue(log.wrappedValue.isEmpty)
    try await group.run()
    XCTAssertEqual(log.wrappedValue, ["gate:root", "setup", "gate:group", "gate:sync", "gate:fixture",
                                      "gate:permitted", "peer>", "peer before", "each>", "before", "body", "after", "<each",
                                      "peer after", "<peer", "cleanup"])
  }
}

extension MultiRunTests {
  func testFalseRootGatePreventsItsEntireLifecycle() async throws {
    try await useAllRunners { runner, type in
      let log = Box([String]())
      let group: ExampleGroup<SyncCall> = describe("root", GatePredicate("root", log: log, value: false)) {
        beforeAll { XCTFail("Disabled setup") }
        it("stays disabled") { XCTFail("Disabled body") }
        afterAll { XCTFail("Disabled cleanup") }
      }

      try await runner(group)
      XCTAssertEqual(log.wrappedValue, ["gate:root"], type)
    }
  }

  func testTargetGatesPrecedePeerHooksAndFixtureCreation() throws {
    try useSyncRunners { runner, type in
      let log = Box([String]())
      let fixture = Fixture({ log.note("fixture>"); return 42 }, cleanup: { _ in log.note("<fixture") })
      let group: ExampleGroup<SyncCall> = describe("root", GatePredicate("root", log: log)) {
        beforeAll { log.note("setup") }
        aroundEach { inner in
          log.note("each>")
          try inner()
          log.note("<each")
        }
        aroundEachPeer { inner in
          log.note("peer>")
          try inner()
          log.note("<peer")
        }
        beforeEach { log.note("before") }
        beforeEachPeer { log.note("peer before") }
        context("disabled group", GatePredicate("group", log: log, value: false)) {
          beforeAll { XCTFail("Disabled group setup") }
          it("stays disabled", GatePredicate("unreachable", log: log)) { XCTFail("Disabled descendant") }
          afterAll { XCTFail("Disabled group cleanup") }
        }
        it("skips its fixture", GatePredicate("example", log: log, value: false), using: fixture) { _ in
          XCTFail("Disabled fixture")
        }
        it("runs its sibling", GatePredicate("sibling", log: log), using: fixture) { _ in log.note("body") }
        afterEach { log.note("after") }
        afterEachPeer { log.note("peer after") }
        afterAll { log.note("cleanup") }
      }

      try runner(group)
      XCTAssertEqual(log.wrappedValue, ["gate:root", "setup", "gate:group", "gate:example", "gate:sibling",
                                        "peer>", "peer before", "each>", "before", "fixture>", "body", "<fixture",
                                        "after", "<each", "peer after", "<peer", "cleanup"], type)
    }
  }
}

@MainActor
private final class GateActorValue {
  var count = 0
}

@MainActor
final class MainActorConditionGateTests: Rundown.TestCase {
  func testSyncMainActorGatesPreserveActorLocalBodies() throws {
    let value = GateActorValue()
    let group: ExampleGroup<SyncMainCall> = describe("root", .enabled(if: true)) {
      it("stays disabled", .disabled()) { XCTFail("Disabled actor body") }
      it("runs its permitted sibling", .enabled(if: true)) { value.count += 1 }
    }

    try group.run()
    XCTAssertEqual(value.count, 1)
  }

  func testAsyncMainActorGatesPrecedeActorLocalFixtureCreation() async throws {
    let value = GateActorValue()
    let fixture = MainActorFixture { value.count += 10; return GateActorValue() }
    let group: ExampleGroup<AsyncMainCall> = describe("root", .enabled { true }) {
      it("skips its actor-local fixture", .disabled { true }, using: fixture) { _ in XCTFail("Disabled fixture") }
      it("runs its actor-local sibling", .enabled { true }) { value.count += 1 }
    }

    try await group.run()
    XCTAssertEqual(value.count, 1)
  }
}
