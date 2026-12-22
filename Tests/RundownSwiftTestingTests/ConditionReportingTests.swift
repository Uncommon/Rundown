import os
import RundownSwiftTesting
import Testing

private struct ConditionFailure: Error {
  let line: Int
}

private func failingCondition(at line: Int) throws -> Bool { throw ConditionFailure(line: line) }

enum SuspendedConditionHookPhase: CaseIterable, Sendable {
  case beforeAll, beforeEachPeer, beforeEach, aroundEachPeer, aroundEach
}

private actor ConditionSuspension {
  private var evaluation: CheckedContinuation<Bool, Never>?
  private var observer: CheckedContinuation<Void, Never>?

  func evaluate() async -> Bool {
    await withCheckedContinuation {
      evaluation = $0
      observer?.resume()
      observer = nil
    }
  }

  func waitUntilEvaluating() async {
    guard evaluation == nil
    else { return }
    await withCheckedContinuation { observer = $0 }
  }

  func complete() { evaluation?.resume(returning: true) }
}

private enum ConditionIssueProbe {
  @TaskLocal static var issues: OSAllocatedUnfairLock<[Issue]>?

  static let capture = IssueHandlingTrait.compactMapIssues { issue in
    guard let issues
    else { return issue }
    issues.withLock { $0.append(issue) }
    return nil
  }

  static func check(_ issues: OSAllocatedUnfairLock<[Issue]>, paths: [String], line: Int) {
    let recorded = issues.withLock { $0 }

    #expect(recorded.map { $0.comments.map(\.rawValue) } == paths.map { [$0] })
    for issue in recorded {
      #expect((issue.error as? ConditionFailure)?.line == line)
      #expect(issue.sourceLocation?.fileID == #fileID)
#if compiler(>=6.3)
      #expect(issue.sourceLocation?.filePath == #filePath)
#endif
      #expect(issue.sourceLocation?.line == line)
      #expect((issue.sourceLocation?.column ?? 0) > 0)
    }
  }
}

struct ConditionReportingTests: Rundown.Suite {
  @Test
  func cancellationDuringExampleSelectionEntersNoAncestorLifecycle() async throws {
    let trace = OSAllocatedUnfairLock(initialState: [String]())
    let caller = Task {
      try await spec("root") {
        beforeAll { trace.withLock { $0.append("setup") } }
        context("nested") {
          it("does not enter after selection is cancelled", .enabled {
            withUnsafeCurrentTask { $0?.cancel() }
            try Task.checkCancellation()
            return true
          }) { trace.withLock { $0.append("body") } }
        }
        afterAll { trace.withLock { $0.append("cleanup") } }
      }
    }

    try await caller.value
    #expect(trace.withLock { $0.isEmpty })
    #expect(!Task.isCancelled)
  }

  @Test(arguments: SuspendedConditionHookPhase.allCases)
  func cancellationWhileAConditionIsSuspendedPreventsSetupAndPreservesCleanup(_ phase: SuspendedConditionHookPhase) async throws {
    let suspension = ConditionSuspension()
    let trace = OSAllocatedUnfairLock(initialState: [String]())
    let suspended = AsyncCondition.enabled { await suspension.evaluate() }

    func condition(_ candidate: SuspendedConditionHookPhase) -> AsyncCondition {
      candidate == phase ? suspended : .enabled { true }
    }

    let group: ExampleGroup<AsyncCall> = describe("root") {
      beforeAll("gate", condition(.beforeAll)) { trace.withLock { $0.append("before all") } }
      aroundEachPeer("gate", condition(.aroundEachPeer)) { run in
        trace.withLock { $0.append("peer enter") }
        defer { trace.withLock { $0.append("peer cleanup") } }
        try await run()
      }
      aroundEach("gate", condition(.aroundEach)) { run in
        trace.withLock { $0.append("each enter") }
        defer { trace.withLock { $0.append("each cleanup") } }
        try await run()
      }
      beforeEachPeer("gate", condition(.beforeEachPeer)) { trace.withLock { $0.append("peer before") } }
      beforeEach("gate", condition(.beforeEach)) { trace.withLock { $0.append("before") } }
      it("does not start after cancellation") { Issue.record("Started an example after cancellation") }
      afterEach("enabled", .enabled { true }) { trace.withLock { $0.append("after") } }
      afterEachPeer("enabled", .enabled { true }) { trace.withLock { $0.append("peer after") } }
      afterAll("enabled", .enabled { true }) { trace.withLock { $0.append("group cleanup") } }
    }
    let caller = Task { try await spec("host") { group } }

    await suspension.waitUntilEvaluating()
    caller.cancel()
    await suspension.complete()
    try await caller.value

    let expected: [String]

    switch phase {
      case .beforeAll: expected = ["group cleanup"]
      case .aroundEachPeer: expected = ["before all", "group cleanup"]
      case .beforeEachPeer: expected = ["before all", "peer enter", "peer after", "peer cleanup", "group cleanup"]
      case .aroundEach: expected = ["before all", "peer enter", "peer before", "peer after", "peer cleanup", "group cleanup"]
      case .beforeEach:
        expected = ["before all", "peer enter", "peer before", "each enter", "after",
                    "each cleanup", "peer after", "peer cleanup", "group cleanup"]
    }

    #expect(trace.withLock { $0 } == expected)
    #expect(!Task.isCancelled)
  }

  @Test(ConditionIssueProbe.capture)
  func cancellationStillReportsCleanupConditionFailures() async throws {
    let issues = OSAllocatedUnfairLock(initialState: [Issue]())
    let trace = OSAllocatedUnfairLock(initialState: [String]())
    let line = #line + 1
    let condition = AsyncCondition.enabled { throw ConditionFailure(line: line) }
    let caller = Task {
      try await ConditionIssueProbe.$issues.withValue(issues) {
        try await spec("root") {
          beforeEach { withUnsafeCurrentTask { $0?.cancel() } }
          it("does not start after cancellation") { Issue.record("Started a cancelled example") }
          afterEach("failing", condition) { Issue.record("Entered a failed cleanup hook") }
          afterEach("remaining", .enabled { true }) { trace.withLock { $0.append("after") } }
          afterEachPeer("failing", condition) { Issue.record("Entered a failed cleanup hook") }
          afterEachPeer("remaining", .enabled { true }) { trace.withLock { $0.append("peer after") } }
          afterAll("failing", condition) { Issue.record("Entered a failed cleanup hook") }
          afterAll("remaining", .enabled { true }) { trace.withLock { $0.append("group cleanup") } }
        }
      }
    }

    try await caller.value
    ConditionIssueProbe.check(issues, paths: ["root, after each: failing", "root, after each peer: failing",
                                            "root, after all: failing"], line: line)
    #expect(trace.withLock { $0 } == ["after", "peer after", "group cleanup"])
    #expect(!Task.isCancelled)
  }

  @Test(ConditionIssueProbe.capture)
  func syncConditionFailuresKeepPathsAndFactoryLocations() throws {
    let issues = OSAllocatedUnfairLock(initialState: [Issue]())
    let trace = OSAllocatedUnfairLock(initialState: [String]())
    let line = #line + 1
    let condition = SyncCondition.enabled(if: try failingCondition(at: line))

    try ConditionIssueProbe.$issues.withValue(issues) {
      try spec("root") {
        context("group", condition) { it("does not run after its group gate fails") { Issue.record("Failed gate") } }
        context("hook") {
          beforeEach("gate", condition) { Issue.record("Failed hook gate") }
          it("does not run after its setup gate fails") { Issue.record("Failed gate") }
          afterEach { trace.withLock { $0.append("cleanup") } }
        }
        context("wrapper") {
          aroundEachPeer("gate", condition) { _ in Issue.record("Failed wrapper gate") }
          it("does not run after its wrapper gate fails") { Issue.record("Failed gate") }
        }
        it("does not run after its example gate fails", condition) { Issue.record("Failed gate") }
        it("continues after failed gates") { trace.withLock { $0.append("sibling") } }
      }
    }

    ConditionIssueProbe.check(issues, paths: ["root, group", "root, does not run after its example gate fails",
                                            "root, hook, before each: gate", "root, wrapper, around each peer: gate"], line: line)
    #expect(trace.withLock { $0 } == ["cleanup", "sibling"])
    #expect(!Task.isCancelled)
  }

  @Test(ConditionIssueProbe.capture)
  func asyncConditionFailuresKeepOriginalErrorsAndUnwindWrappers() async throws {
    let issues = OSAllocatedUnfairLock(initialState: [Issue]())
    let trace = OSAllocatedUnfairLock(initialState: [String]())
    let line = #line + 1
    let condition = AsyncCondition.enabled { await Task.yield(); throw ConditionFailure(line: line) }

    try await ConditionIssueProbe.$issues.withValue(issues) {
      try await spec("root") {
        aroundEachPeer("outer") { run in
          defer { trace.withLock { $0.append("wrapper cleanup") } }
          try await run()
        }
        context("hook") {
          beforeEach("gate", condition) { Issue.record("Failed hook gate") }
          it("does not run after its setup gate fails") { Issue.record("Failed gate") }
          afterEach { trace.withLock { $0.append("hook cleanup") } }
        }
        context("wrapper") {
          aroundEach("gate", condition) { run in try await run() }
          it("does not run after its wrapper gate fails") { Issue.record("Failed gate") }
        }
        it("continues after failed gates") { trace.withLock { $0.append("sibling") } }
      }
    }

    ConditionIssueProbe.check(issues, paths: ["root, hook, before each: gate", "root, wrapper, around each: gate"], line: line)
    #expect(trace.withLock { $0 } == ["hook cleanup", "wrapper cleanup", "wrapper cleanup", "sibling", "wrapper cleanup"])
    #expect(!Task.isCancelled)
  }

  @Test(ConditionIssueProbe.capture)
  func alreadyReportedConditionExpectationsAreNotDuplicated() async throws {
    let issues = OSAllocatedUnfairLock(initialState: [Issue]())
    let trace = OSAllocatedUnfairLock(initialState: [String]())
    let condition = AsyncCondition.enabled {
      try #require(Bool(false))
      return true
    }

    try await ConditionIssueProbe.$issues.withValue(issues) {
      try await spec("root") {
        context("hook") {
          beforeEach("gate", condition) { Issue.record("Failed hook gate") }
          it("does not run after an expectation fails") { Issue.record("Failed gate") }
          afterEach { trace.withLock { $0.append("cleanup") } }
        }
        it("continues after the recorded failure") { trace.withLock { $0.append("sibling") } }
      }
    }

    #expect(issues.withLock { $0.count } == 1)
    #expect(trace.withLock { $0 } == ["cleanup", "sibling"])
    #expect(!Task.isCancelled)
  }

  @Test(ConditionIssueProbe.capture)
  func cancellationDuringConcurrentPredicateEvaluationStopsLaterSiblingsAndUnwinds() async throws {
    let issues = OSAllocatedUnfairLock(initialState: [Issue]())
    let trace = OSAllocatedUnfairLock(initialState: [String]())
    let condition = AsyncCondition.enabled {
      withUnsafeCurrentTask { $0?.cancel() }
      try Task.checkCancellation()
      return true
    }

    try await ConditionIssueProbe.$issues.withValue(issues) {
      try await spec("root") {
        context("workers", .concurrent) {
          aroundEach("outer") { run in
            defer { trace.withLock { $0.append("wrapper cleanup") } }
            try await run()
          }
          beforeEach("gate", condition) { Issue.record("Cancelled hook body") }
          it("does not start after predicate cancellation") { Issue.record("Cancelled example") }
          afterEach { trace.withLock { $0.append("hook cleanup") } }
          afterAll { trace.withLock { $0.append("group cleanup") } }
        }
        it("does not start after a child cancels") { Issue.record("Sibling after cancellation") }
        afterAll { trace.withLock { $0.append("root cleanup") } }
      }
    }

    #expect(issues.withLock { $0.isEmpty })
    #expect(trace.withLock { $0 } == ["hook cleanup", "wrapper cleanup", "group cleanup", "root cleanup"])
    #expect(!Task.isCancelled)
  }
}
