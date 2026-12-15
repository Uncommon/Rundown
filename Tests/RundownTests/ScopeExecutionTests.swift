import XCTest
@testable import Rundown

private enum ScopeValues {
  @TaskLocal static var names: [String] = []
}

private struct RecordingScope: SyncScopeTrait, AsyncScopeTrait, SyncMainScopeTrait, AsyncMainScopeTrait {
  let name: String
  let log: Box<[String]>
  let contexts: Box<[TraitContext]>
  let flavors: Box<[String]>

  init(_ name: String, log: Box<[String]>, contexts: Box<[TraitContext]> = Box([]),
       flavors: Box<[String]> = Box([])) {
    self.name = name
    self.log = log
    self.contexts = contexts
    self.flavors = flavors
  }

  private func enter(_ context: TraitContext, flavor: String) {
    XCTAssertEqual(ExampleRunner.current?.path, context.path)
    contexts.wrappedValue.append(context)
    flavors.note(flavor)
    log.note("\(name)>")
  }

  func provideScope(for context: TraitContext, performing body: SyncCall.Callback) throws {
    enter(context, flavor: "sync")
    defer { log.note("<\(name)") }
    try ScopeValues.$names.withValue(ScopeValues.names + [name]) { try body() }
  }

  func provideScope(for context: TraitContext, performing body: AsyncCall.Callback) async throws {
    enter(context, flavor: "async")
    defer { log.note("<\(name)") }
    try await ScopeValues.$names.withValue(ScopeValues.names + [name]) { try await body() }
  }

  @MainActor
  func provideScope(for context: TraitContext, performingOnMainActor body: SyncMainCall.Callback) throws {
    enter(context, flavor: "sync main")
    defer { log.note("<\(name)") }
    try ScopeValues.$names.withValue(ScopeValues.names + [name]) { try body() }
  }

  @MainActor
  func provideScope(for context: TraitContext, performingOnMainActor body: AsyncMainCall.Callback) async throws {
    enter(context, flavor: "async main")
    defer { log.note("<\(name)") }
    try await ScopeValues.$names.withValue(ScopeValues.names + [name]) { try await body() }
  }
}

private struct SyncOnlyScope: SyncScopeTrait {
  func provideScope(for context: TraitContext, performing body: SyncCall.Callback) throws { try body() }
}

private struct AsyncOnlyScope: AsyncScopeTrait {
  func provideScope(for context: TraitContext, performing body: AsyncCall.Callback) async throws { try await body() }
}

private struct FailingScope: SyncScopeTrait {
  func provideScope(for context: TraitContext, performing body: SyncCall.Callback) throws { throw TestError(id: 1) }
}

private struct ErrorObservingScope: SyncScopeTrait {
  let log: Box<[String]>

  func provideScope(for context: TraitContext, performing body: SyncCall.Callback) throws {
    do { try body() }
    catch {
      log.note("caught inner failure")
      throw error
    }
  }
}

final class ScopeExecutionTests: XCTestCase {
  func testScopesWrapPeerHooksFixturesAndCleanupInDeclarationOrder() throws {
    let log = Box([String]())
    let contexts = Box([TraitContext]())
    let fixture = Fixture({
      XCTAssertEqual(ScopeValues.names, ["root", "second", "nested", "hook", "example"])
      log.note("fixture>")
      return 42
    }, cleanup: { _ in log.note("<fixture") })

    func scope(_ name: String) -> RecordingScope { .init(name, log: log, contexts: contexts) }

    let group: ExampleGroup<SyncCall> = describe("root", scope("root"), scope("second")) {
      beforeAll { log.note("root setup") }
      aroundEachPeer("wrapper", scope("hook")) { run in
        log.note("around>")
        defer { log.note("<around") }
        try run()
      }
      beforeEachPeer { log.note("peer setup") }
      context("nested", scope("nested")) {
        beforeAll { log.note("nested setup") }
        beforeEach { log.note("each setup") }
        it("runs inside all scopes", scope("example"), using: fixture) { _ in log.note("body") }
        afterEach { log.note("each cleanup") }
        afterAll { log.note("nested cleanup") }
      }
      afterEachPeer { log.note("peer cleanup") }
      afterAll { log.note("root cleanup") }
    }

    try group.run()
    XCTAssertEqual(log.wrappedValue, ["root>", "second>", "root setup", "nested>", "hook>", "around>", "peer setup",
                                      "nested setup", "example>", "each setup", "fixture>", "body", "<fixture",
                                      "each cleanup", "<example", "nested cleanup", "peer cleanup", "<around",
                                      "<hook", "<nested", "root cleanup", "<second", "<root"])
    XCTAssertEqual(contexts.wrappedValue.map(\.path), [["root"], ["root"], ["root", "nested"],
                                                      ["root", "around each peer: wrapper"],
                                                      ["root", "nested", "runs inside all scopes"]])
    XCTAssertEqual(contexts.wrappedValue.map(\.kind), [.group, .group, .group, .hook, .example])
    XCTAssertEqual(contexts.wrappedValue.map(\.name), ["root", "root", "nested", "around each peer: wrapper", "runs inside all scopes"])
    XCTAssertNotNil(contexts.wrappedValue.last?.declarationLocation)
    XCTAssertEqual(ScopeValues.names, [])
  }

  func testOrdinaryHookScopesWrapOnlyTheirOwnInvocation() throws {
    let log = Box([String]())
    let scope = RecordingScope("hook", log: log)
    let group: ExampleGroup<SyncCall> = describe("root") {
      beforeEach("scoped", scope) {
        XCTAssertEqual(ScopeValues.names, ["hook"])
        log.note("setup")
      }
      it("runs after the hook scope exits") {
        XCTAssertEqual(ScopeValues.names, [])
        log.note("body")
      }
      afterEach("scoped", scope) { log.note("cleanup") }
    }

    try group.run()
    XCTAssertEqual(log.wrappedValue, ["hook>", "setup", "<hook", "body", "hook>", "cleanup", "<hook"])
  }

  func testAsyncRunUsesAsyncScopeEvenOnSynchronousDeclarations() async throws {
    let log = Box([String]())
    let flavors = Box([String]())
    let scope = RecordingScope("scope", log: log, flavors: flavors)
    let sync: ExampleGroup<SyncCall> = describe("root", scope) {
      it("inherits the scope task local") {
        XCTAssertEqual(ScopeValues.names, ["scope"])
        log.note("body")
      }
    }
    let group = try ExampleGroup<AsyncCall>(fromSync: sync)

    try await group.run()
    XCTAssertEqual(log.wrappedValue, ["scope>", "body", "<scope"])
    XCTAssertEqual(flavors.wrappedValue, ["async"])
    XCTAssertEqual(ScopeValues.names, [])
  }

  func testConditionsAndExclusionPreventScopeEntry() throws {
    let log = Box([String]())
    let scope = RecordingScope("unexpected", log: log)
    let group: ExampleGroup<SyncCall> = describe("root") {
      aroundEachPeer("disabled", scope, .disabled()) { _ in XCTFail("Disabled wrapper") }
      beforeEach("disabled", scope, .disabled()) { XCTFail("Disabled setup") }
      context("disabled", scope, .disabled()) {
        it("does not enter the disabled group") { XCTFail("Disabled group") }
      }
      it("does not enter a disabled scope", scope, .disabled()) { XCTFail("Disabled example") }
      it("does not enter an excluded scope", scope, .excluded) { XCTFail("Excluded example") }
      it("runs without disabled scopes") { log.note("body") }
    }

    try group.run()
    let root: ExampleGroup<SyncCall> = describe("disabled root", scope, .disabled()) {
      it("does not enter its root scope") { XCTFail("Disabled root") }
    }
    try root.run()
    XCTAssertEqual(log.wrappedValue, ["body"])
  }

  func testIncompatibleScopesAreRejectedBeforeConditionsAndSetup() async throws {
    let log = Box([String]())
    let condition = SyncCondition.enabled(if: { log.note("condition"); return true }())
    let sync: ExampleGroup<SyncCall> = describe("root", condition) {
      beforeAll { log.note("setup") }
      it("requires an async run", AsyncOnlyScope()) { log.note("body") }
      afterAll { log.note("cleanup") }
    }

    XCTAssertThrowsError(try sync.run()) {
      XCTAssertEqual(($0 as? IncompatibleScopeError)?.path, ["root", "requires an async run"])
    }
    let async: ExampleGroup<AsyncCall> = describe("root", condition) {
      beforeAll { log.note("setup") }
      it("requires a sync run", SyncOnlyScope()) { await Task.yield() }
    }
    do {
      try await async.run()
      XCTFail("Expected incompatible scope")
    }
    catch {
      XCTAssertEqual((error as? IncompatibleScopeError)?.path, ["root", "requires a sync run"])
    }
    XCTAssertTrue(log.wrappedValue.isEmpty)
  }

  func testSynchronousConcurrentGroupsRejectEnclosingScopesBeforeEntry() {
    let log = Box([String]())
    let scope = RecordingScope("root", log: log)
    let group: ExampleGroup<SyncCall> = describe("root", scope) {
      beforeAll { log.note("setup") }
      context("parallel", .concurrent) {
        it("would cross a GCD boundary") { log.note("body") }
      }
    }

    XCTAssertThrowsError(try group.run()) {
      let error = $0 as? IncompatibleScopeError
      XCTAssertEqual(error?.path, ["root", "parallel"])
      XCTAssertTrue(error?.reason.contains("task-local") == true)
    }
    XCTAssertTrue(log.wrappedValue.isEmpty)
  }

  func testFailedSetupScopeStopsSetupAndIsReportedOnce() throws {
    let reporter = RecordingReporter(decision: .record)
    let log = Box([String]())
    let group: ExampleGroup<SyncCall> = describe("root", RecordingScope("root", log: log)) {
      beforeEach("failing", FailingScope()) { log.note("unreachable setup") }
      beforeEach { log.note("unreachable second setup") }
      it("does not run after setup scope failure") { log.note("unreachable body") }
      afterEach { log.note("cleanup") }
    }

    try group.node.run(with: reporter)
    XCTAssertEqual(log.wrappedValue, ["root>", "cleanup", "<root"])
    XCTAssertEqual(reporter.events.filter { $0.hasPrefix("failure") },
                   ["failure root/before each: failing"])
  }

  func testInnerScopeErrorsReachOuterScopesWithoutDuplicateReporting() {
    let reporter = RecordingReporter(decision: .propagate)
    let log = Box([String]())
    let group: ExampleGroup<SyncCall> = describe("root") {
      it("fails before entering its body", ErrorObservingScope(log: log), FailingScope()) {
        log.note("unreachable body")
      }
      afterAll { log.note("cleanup") }
    }

    XCTAssertThrowsError(try group.node.run(with: reporter)) { XCTAssertEqual($0 as? TestError, TestError(id: 1)) }
    XCTAssertEqual(log.wrappedValue, ["caught inner failure", "cleanup"])
    XCTAssertEqual(reporter.events.filter { $0.hasPrefix("failure") },
                   ["failure root/fails before entering its body"])
  }
}

@MainActor
private final class ActorScopeState {
  var events: [String] = []
}

private struct ActorScope: SyncMainScopeTrait, AsyncMainScopeTrait {
  let state: ActorScopeState

  @MainActor
  func provideScope(for context: TraitContext, performingOnMainActor body: SyncMainCall.Callback) throws {
    state.events.append("sync>")
    defer { state.events.append("<sync") }
    try body()
  }

  @MainActor
  func provideScope(for context: TraitContext, performingOnMainActor body: AsyncMainCall.Callback) async throws {
    state.events.append("async>")
    defer { state.events.append("<async") }
    try await body()
  }
}

@MainActor
final class MainActorScopeExecutionTests: Rundown.TestCase {
  func testMainActorScopesRetainActorConfinedStateInBothRunModes() async throws {
    let state = ActorScopeState()
    let scope = ActorScope(state: state)
    let log = Box([String]())
    let flavors = Box([String]())
    let multiScope = RecordingScope("root", log: log, flavors: flavors)
    let sync: ExampleGroup<SyncMainCall> = describe("sync", multiScope, scope) {
      beforeEach { state.events.append("setup") }
      it("accesses actor state synchronously") { state.events.append("body") }
      afterEach { state.events.append("cleanup") }
    }

    try sync.runActivity(under: self)
    let async: ExampleGroup<AsyncMainCall> = describe("async", multiScope, scope) {
      beforeEach { state.events.append("setup") }
      it("accesses actor state after suspension") {
        await Task.yield()
        state.events.append("body")
      }
      afterEach { state.events.append("cleanup") }
    }
    try await async.run()
    XCTAssertEqual(state.events, ["sync>", "setup", "body", "cleanup", "<sync",
                                  "async>", "setup", "body", "cleanup", "<async"])
    XCTAssertEqual(flavors.wrappedValue, ["sync main", "async main"])
  }

  func testNonisolatedScopeCannotEraseTheMainActorCallbackContract() {
    let state = ActorScopeState()
    let group: ExampleGroup<SyncMainCall> = describe("root", SyncOnlyScope()) {
      beforeAll { state.events.append("setup") }
      it("requires a main actor scope") { state.events.append("body") }
    }

    XCTAssertThrowsError(try group.run()) { XCTAssertTrue($0 is IncompatibleScopeError) }
    XCTAssertTrue(state.events.isEmpty)
  }
}
