import os
import XCTest
@testable import Rundown

private struct ScopePassThroughSync: SyncScopeTrait {
  func provideScope(for context: TraitContext, performing body: SyncCall.Callback) throws { try body() }
}
private struct ScopePassThroughAsync: AsyncScopeTrait {
  func provideScope(for context: TraitContext, performing body: AsyncCall.Callback) async throws { try await body() }
}
private struct ScopePassThroughSyncMain: SyncMainScopeTrait {
  @MainActor
  func provideScope(for context: TraitContext, performingOnMainActor body: SyncMainCall.Callback) throws { try body() }
}
private struct ScopePassThroughAsyncMain: AsyncMainScopeTrait {
  @MainActor
  func provideScope(for context: TraitContext, performingOnMainActor body: AsyncMainCall.Callback) async throws { try await body() }
}

private enum ScopeFlavor: CaseIterable {
  case sync, async, syncMain, asyncMain

  var scope: any ScopeTrait {
    switch self {
      case .sync: ScopePassThroughSync()
      case .async: ScopePassThroughAsync()
      case .syncMain: ScopePassThroughSyncMain()
      case .asyncMain: ScopePassThroughAsyncMain()
    }
  }
}

private enum ScopeTarget: String, CaseIterable {
  case root, group, example
  case beforeAll = "before all", aroundEach = "around each", aroundEachPeer = "around each peer"
  case beforeEach = "before each", beforeEachPeer = "before each peer"
  case afterEach = "after each", afterEachPeer = "after each peer", afterAll = "after all"

  var path: [String] {
    switch self {
      case .root: ["root"]
      case .group: ["root", "group"]
      case .example: ["root", "group", "requires a compatible scope"]
      default: ["root", "group", rawValue + ": gate"]
    }
  }
}

private func scopeTree<Call: NodeCallType>(_ call: Call.Type, target: ScopeTarget, scope: any ScopeTrait,
                                           trace: OSAllocatedUnfairLock<[String]>, disableRoot: Bool = true,
                                           outer: (any ScopeTrait)? = nil, action: Call.Callback, around: Call.AroundCallback) -> ExampleGroup<Call> {
  let location = DeclarationLocation(fileID: #fileID, filePath: #filePath, line: #line, column: #column)
  let predicate = SyncCondition.enabled(if: { trace.withLock { $0.append("predicate") }; return false }())

  func traits(_ candidate: ScopeTarget) -> [any Trait] { candidate == target ? [scope] : [] }
  func hook<Phase: HookPhase>(_ phase: Phase.Type, _ target: ScopeTarget) -> TestHook<Phase, Call> {
    .init(name: "gate", traits: traits(target), declarationLocation: location, block: action)
  }

  let nested = ExampleGroup<Call>("group", traits(.group)) {
    hook(BeforeAllPhase.self, .beforeAll)
    AroundEach<Call>(name: "gate", traits: traits(.aroundEach), declarationLocation: location, block: around)
    AroundEachPeer<Call>(name: "gate", traits: traits(.aroundEachPeer), declarationLocation: location, block: around)
    hook(BeforeEachPhase.self, .beforeEach)
    hook(BeforeEachPeerPhase.self, .beforeEachPeer)
    It<Call>("requires a compatible scope", traits(.example), execute: action)
    hook(AfterEachPhase.self, .afterEach)
    hook(AfterEachPeerPhase.self, .afterEachPeer)
    hook(AfterAllPhase.self, .afterAll)
  }

  var rootTraits = traits(.root)

  if disableRoot { rootTraits.insert(predicate, at: 0) }
  if let outer { rootTraits.insert(outer, at: 0) }
  return ExampleGroup<Call>("root", rootTraits) {
    TestHook<BeforeAllPhase, Call>(name: "setup", traits: [], declarationLocation: location, block: action)
    nested
    TestHook<AfterAllPhase, Call>(name: "cleanup", traits: [], declarationLocation: location, block: action)
  }
}

private func runSyncScopeTree<Call: NodeCallType>(_ tree: ExampleGroup<Call>, reporter: RecordingReporter) throws {
  try tree.node.run(with: reporter)
}

@MainActor
final class ScopeCompositionTests: Rundown.TestCase {
  private func runTree(_ execution: ScopeFlavor, target: ScopeTarget, scope: any ScopeTrait,
                       trace: OSAllocatedUnfairLock<[String]>, reporter: RecordingReporter,
                       disableRoot: Bool = true, outer: (any ScopeTrait)? = nil) async throws {
    let action: @Sendable () -> Void = { trace.withLock { $0.append(ExampleRunner.current?.description ?? "missing path") } }

    switch execution {
      case .sync:
        let tree = scopeTree(SyncCall.self, target: target, scope: scope, trace: trace, disableRoot: disableRoot,
                             outer: outer, action: { action() }, around: { try $0() })
        try runSyncScopeTree(tree, reporter: reporter)
      case .async:
        let tree = scopeTree(AsyncCall.self, target: target, scope: scope, trace: trace, disableRoot: disableRoot,
                             outer: outer, action: { action() }, around: { try await $0() })
        try await tree.node.run(with: reporter)
      case .syncMain:
        let tree = scopeTree(SyncMainCall.self, target: target, scope: scope, trace: trace, disableRoot: disableRoot,
                             outer: outer, action: { action() }, around: { try $0() })
        try runSyncScopeTree(tree, reporter: reporter)
      case .asyncMain:
        let tree = scopeTree(AsyncMainCall.self, target: target, scope: scope, trace: trace, disableRoot: disableRoot,
                             outer: outer, action: { action() }, around: { try await $0() })
        try await tree.node.run(with: reporter)
    }
  }

  func testScopeEntryAndExitFailuresPreserveCleanupAndReportOnceInEveryFlavor() async throws {
    for execution in ScopeFlavor.allCases {
      for stage in ScopeFailureStage.allCases {
        for target in ScopeTarget.allCases {
          for decision in [ErrorHandlingDecision.handled, .propagate] {
            let trace = OSAllocatedUnfairLock(initialState: [String]())
            let outerLog = Box([String]())
            let reporter = RecordingReporter(decision: decision)
            let label = "\(execution), \(stage), \(target), \(decision)"

            do {
              try await runTree(execution, target: target, scope: ScopeStageFailureTrait(stage: stage), trace: trace,
                                reporter: reporter, disableRoot: false, outer: RecordingScope("outer", log: outerLog))
              XCTAssertEqual(decision, .handled, label)
            }
            catch let error as ScopeStageFailure {
              XCTAssertEqual(error.stage, stage, label)
              XCTAssertEqual(error.path, target.path, label)
              XCTAssertEqual(decision, .propagate, label)
            }
            XCTAssertEqual(outerLog.wrappedValue, ["outer>", "<outer"], label)
            XCTAssertEqual(reporter.events.filter { $0.hasPrefix("failure") },
                           ["failure " + target.path.joined(separator: "/")], label)
            if stage == .entry && target == .root {
              XCTAssertTrue(trace.withLock { $0.isEmpty }, label)
            }
            else {
              XCTAssertEqual(trace.withLock { $0.last }, "root, after all: cleanup", label)
            }
            XCTAssertNil(ExampleRunner.current, label)
          }
        }
      }
    }
  }

  func testEveryIncompatibleFlavorAndTargetIsRejectedBeforeUserCode() async throws {
    for execution in ScopeFlavor.allCases {
      for capability in ScopeFlavor.allCases where capability != execution {
        for target in ScopeTarget.allCases {
          for decision in [ErrorHandlingDecision.handled, .propagate] {
            let trace = OSAllocatedUnfairLock(initialState: [String]())
            let reporter = RecordingReporter(decision: decision)
            let label = "\(execution), \(capability), \(target), \(decision)"

            do {
              try await runTree(execution, target: target, scope: capability.scope, trace: trace, reporter: reporter)
              XCTAssertEqual(decision, .handled, label)
            }
            catch let error as IncompatibleScopeError {
              XCTAssertEqual(error.path, target.path, label)
              XCTAssertEqual(decision, .propagate, label)
            }
            XCTAssertTrue(trace.withLock { $0.isEmpty }, label)
            XCTAssertEqual(reporter.events.filter { $0.hasPrefix("failure") }.count, 1, label)
          }
        }
      }
    }
  }

  func testPreflightIgnoresUnselectedScopesAndHooksWithoutSelectedChildren() throws {
    for focused in [false, true] {
      let log = Box([String]())
      let incompatible = ScopePassThroughAsync()
      let group: ExampleGroup<SyncCall> = Rundown.describe("root") {
        Rundown.beforeAll("excluded", .excluded, incompatible) { XCTFail("Excluded hook") }
        Rundown.aroundEachPeer("excluded", .excluded, incompatible) { _ in XCTFail("Excluded wrapper") }
        Rundown.xContext("excluded", incompatible) {
          Rundown.fIt("remains excluded despite focus") { XCTFail("Excluded focus") }
        }
        Rundown.context("empty") {
          Rundown.beforeAll("unused", incompatible) { XCTFail("Unused setup") }
          Rundown.xIt("keeps the group empty") { XCTFail("Excluded example") }
          Rundown.afterAll("unused", incompatible) { XCTFail("Unused cleanup") }
        }
        if focused {
          Rundown.context("unfocused", incompatible) {
            Rundown.it("stays outside the focused branch") { XCTFail("Unfocused example") }
          }
          Rundown.fIt("runs when focused") { log.note("body") }
        }
        else {
          Rundown.it("runs without focus") { log.note("body") }
        }
      }

      try group.run()
      XCTAssertEqual(log.wrappedValue, ["body"])
    }
  }

  func testAroundPeerScopeCannotCrossNestedGCDConcurrencyButXCTestCanSerializeIt() throws {
    let log = Box([String]())
    let group: ExampleGroup<SyncCall> = Rundown.describe("root") {
      Rundown.beforeAll { log.note("setup") }
      Rundown.aroundEachPeer("scope", RecordingScope("peer", log: log)) { run in try run() }
      Rundown.context("parallel", .concurrent) {
        Rundown.it("runs within its peer scope") {
          XCTAssertEqual(ScopeValues.names, ["peer"])
          log.note("body")
        }
      }
      Rundown.afterAll { log.note("cleanup") }
    }

    XCTAssertThrowsError(try group.run()) {
      XCTAssertEqual(($0 as? IncompatibleScopeError)?.path, ["root", "parallel"])
    }
    XCTAssertTrue(log.wrappedValue.isEmpty)
    try ExampleGroup<SyncMainCall>(fromSync: group).runActivity(under: self)
    XCTAssertEqual(log.wrappedValue, ["setup", "peer>", "body", "<peer", "cleanup"])
  }
}

private enum ScopeFailureStage: CaseIterable { case entry, exit }

private struct ScopeStageFailure: Error {
  let stage: ScopeFailureStage
  let path: [String]
}

private struct ScopeStageFailureTrait: SyncScopeTrait, AsyncScopeTrait, SyncMainScopeTrait, AsyncMainScopeTrait {
  let stage: ScopeFailureStage

  private func enter(_ context: TraitContext) throws {
    if stage == .entry { throw ScopeStageFailure(stage: stage, path: context.path) }
  }

  private func exit(_ context: TraitContext) throws {
    if stage == .exit { throw ScopeStageFailure(stage: stage, path: context.path) }
  }

  @DeAsyncRD
  func provideScope(for context: TraitContext, performing body: @Sendable () async throws -> Void) async throws {
    try enter(context)
    try await body()
    try exit(context)
  }

  @DeAsyncRD @MainActor
  func provideScope(for context: TraitContext, performingOnMainActor body: @Sendable @MainActor () async throws -> Void) async throws {
    MainActor.preconditionIsolated()
    try enter(context)
    try await body()
    MainActor.preconditionIsolated()
    try exit(context)
  }
}
