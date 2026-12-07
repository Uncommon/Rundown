import XCTest
@testable import Rundown

private final class EvaluationCounts: @unchecked Sendable {
  private let lock = NSLock()
  private var values: [String: Int] = [:]

  @discardableResult
  func record(_ name: String) -> Int {
    lock.withLock {
      values[name, default: 0] += 1
      return values[name, default: 0]
    }
  }

  func count(_ name: String) -> Int { lock.withLock { values[name, default: 0] } }
}

private enum EvaluationContext {
  @TaskLocal static var value = "none"
}

private struct DualEvaluationCondition: SyncConditionTrait {
  let counts: EvaluationCounts

  func evaluateSynchronously() throws -> Bool {
    counts.record("sync")
    return true
  }

  func evaluate() async throws -> Bool {
    counts.record("async")
    return true
  }
}

private func runConditionTreeSynchronously(_ node: ExampleNode) throws {
  try node.run(with: PlainReporter())
}

private func hookNode(_ condition: any Trait) -> ExampleNode {
  let group: ExampleGroup<SyncCall> = describe("root") {
    beforeEach("shared", condition) {}
    it("provides a selected example") {}
  }

  return group.node.selectedHooks(.beforeEach)[0]
}

private func matches(_ gate: ConditionGate, _ enabled: Bool) -> Bool {
  switch gate {
    case .enabled: enabled
    case .disabled: !enabled
    case .failed: false
  }
}

final class ConditionEvaluationTests: XCTestCase {
  func testReusedTreeObservesInputsThatChangeBetweenRuns() throws {
    let counts = EvaluationCounts()
    let enabled = Box(false)
    let condition = SyncCondition.enabled(if: enabled.wrappedValue)
    let group: ExampleGroup<SyncCall> = describe("root", condition) {
      it("runs when enabled for this run") { counts.record("body") }
    }
    let declaration = group.node

    try declaration.run(with: PlainReporter())
    XCTAssertEqual(counts.count("body"), 0)
    enabled.wrappedValue = true
    try declaration.run(with: PlainReporter())
    XCTAssertEqual(counts.count("body"), 1)
  }

  func testConcurrentRunsOfOneTreeEvaluateInTheirOwnContexts() async throws {
    let counts = EvaluationCounts()
    let group: ExampleGroup<AsyncCall> = describe("root", .enabled {
      counts.record("predicate:" + EvaluationContext.value)
      counts.record("path:" + (ExampleRunner.current?.description ?? "none"))
      await Task.yield()
      return EvaluationContext.value == "first"
    }) {
      it("runs when its own context enables it") {
        counts.record("body:" + EvaluationContext.value)
      }
    }
    let declaration = group.node

    async let first: Void = EvaluationContext.$value.withValue("first") {
      try await declaration.run(with: PlainReporter())
    }
    async let second: Void = EvaluationContext.$value.withValue("second") {
      try await declaration.run(with: PlainReporter())
    }
    _ = try await (first, second)
    XCTAssertGreaterThan(counts.count("predicate:first"), 0)
    XCTAssertGreaterThan(counts.count("predicate:second"), 0)
    XCTAssertEqual(counts.count("body:first"), 1)
    XCTAssertEqual(counts.count("body:second"), 0)
    XCTAssertGreaterThan(counts.count("path:root"), 0)
  }

  func testSyncHookCopiesReturnStableResultsAcrossThreads() {
    for value in [true, false] {
      let counts = EvaluationCounts()
      let condition = SyncCondition.enabled(if: {
        counts.record("predicate")
        return value
      }())
      let hook = hookNode(condition)
      let inheritedCopy = hook

      DispatchQueue.concurrentPerform(iterations: 16) { index in
        let copy = index.isMultiple(of: 2) ? hook : inheritedCopy

        if !matches(copy.conditionGate(), value) { counts.record("wrong") }
      }
      XCTAssertGreaterThan(counts.count("predicate"), 0)
      XCTAssertEqual(counts.count("wrong"), 0)
    }
  }

  func testAsyncHookCopiesReturnStableResultsAcrossTasks() async {
    for value in [true, false] {
      let counts = EvaluationCounts()
      let hook = hookNode(AsyncCondition.enabled {
        counts.record("predicate")
        for _ in 0..<4 { await Task.yield() }
        return value
      })
      let inheritedCopy = hook

      await withTaskGroup(of: Bool.self) { group in
        for index in 0..<16 {
          group.addTask {
            let copy = index.isMultiple(of: 2) ? hook : inheritedCopy
            return matches(await copy.conditionGate(), value)
          }
        }
        for await correct in group { XCTAssertTrue(correct) }
      }
      XCTAssertGreaterThan(counts.count("predicate"), 0)
    }
  }

  func testInheritedHookCopiesCanEvaluateConditionsDuringConcurrentTraversal() async throws {
    let counts = EvaluationCounts()
    let group: ExampleGroup<AsyncCall> = describe("root", .concurrent) {
      beforeEach("shared", .enabled {
        counts.record("predicate")
        await Task.yield()
        return true
      }) {
        // Hook omission is a later checkpoint. Explicitly request the current
        // hook's gate here to exercise inherited value copies during traversal.
        let hook = try XCTUnwrap(ExampleRunner.elementStack.last as? ExampleNode)
        let gate = await hook.conditionGate()

        XCTAssertTrue(matches(gate, true))
        counts.record("hook")
      }
      for branch in 0..<2 {
        context("branch \(branch)", .concurrent) {
          for example in 0..<4 {
            it("runs example \(example)") { counts.record("body") }
          }
        }
      }
    }
    let declaration = group.node

    try await declaration.run(with: PlainReporter())
    try await declaration.run(with: PlainReporter())
    XCTAssertGreaterThan(counts.count("predicate"), 0)
    XCTAssertEqual(counts.count("hook"), 16)
    XCTAssertEqual(counts.count("body"), 16)
  }

  func testRepeatedGateFailuresPreserveOriginalErrors() async {
    let syncCounts = EvaluationCounts()
    let asyncCounts = EvaluationCounts()
    let syncHook = hookNode(SyncCondition.enabled(if: try {
      syncCounts.record("predicate")
      throw TestError(id: 7)
    }()))
    let asyncHook = hookNode(AsyncCondition.enabled {
      asyncCounts.record("predicate")
      await Task.yield()
      throw TestError(id: 9)
    })

    // Force the sync overload from a non-async helper.
    func checkSync(_ hook: ExampleNode) {
      for _ in 0..<3 {
        guard case .failed(let error) = hook.conditionGate()
        else { return XCTFail("Expected the original sync error") }
        XCTAssertEqual(error as? TestError, .init(id: 7))
      }
    }
    checkSync(syncHook)
    await withTaskGroup(of: ConditionGate.self) { group in
      for _ in 0..<8 { group.addTask { await asyncHook.conditionGate() } }
      for await gate in group {
        guard case .failed(let error) = gate
        else { XCTFail("Expected the original async error"); continue }
        XCTAssertEqual(error as? TestError, .init(id: 9))
      }
    }
    XCTAssertGreaterThan(syncCounts.count("predicate"), 0)
    XCTAssertGreaterThan(asyncCounts.count("predicate"), 0)
  }

  func testEachRunUsesItsActualEvaluationFlavor() async throws {
    let counts = EvaluationCounts()
    let group: ExampleGroup<SyncCall> = describe("root", DualEvaluationCondition(counts: counts)) {
      it("runs in either traversal") {}
    }
    let declaration = group.node

    try runConditionTreeSynchronously(declaration)
    try await declaration.run(with: PlainReporter())
    XCTAssertGreaterThan(counts.count("sync"), 0)
    XCTAssertGreaterThan(counts.count("async"), 0)
  }

  func testCancellationReachesEvaluationAndDoesNotPoisonTheNextRun() async throws {
    let counts = EvaluationCounts()
    let shouldSuspend = Box(true)
    let group: ExampleGroup<AsyncCall> = describe("root", .enabled {
      counts.record("predicate")

      if shouldSuspend.wrappedValue { try await Task.sleep(for: .seconds(5)) }
      return true
    }) {
      it("runs in the uncancelled attempt") { counts.record("body") }
    }
    let declaration = group.node
    let caller = Task { try await declaration.run(with: PlainReporter()) }

    for _ in 0..<10_000 {
      if counts.count("predicate") > 0 { break }
      await Task.yield()
    }
    XCTAssertGreaterThan(counts.count("predicate"), 0, "Evaluation did not start")
    caller.cancel()
    do {
      try await caller.value
      XCTFail("Expected cancellation from the condition")
    }
    catch {
      XCTAssertTrue(error is CancellationError)
    }
    XCTAssertEqual(counts.count("body"), 0)
    shouldSuspend.wrappedValue = false
    try await declaration.run(with: PlainReporter())
    XCTAssertEqual(counts.count("body"), 1)
  }
}
