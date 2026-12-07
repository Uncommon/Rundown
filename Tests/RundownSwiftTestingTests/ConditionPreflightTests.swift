import os
import RundownSwiftTesting
import Testing

private enum PreflightIssueProbe {
  @TaskLocal static var issues: OSAllocatedUnfairLock<[Issue]>?

  static let capture = IssueHandlingTrait.compactMapIssues { issue in
    guard let issues, issue.error is AsynchronousConditionError
    else { return issue }
    issues.withLock { $0.append(issue) }
    return nil
  }
}

struct ConditionPreflightTests: SwiftTestingSuite {
  @Test(PreflightIssueProbe.capture)
  func syncSpecRejectsAsyncCleanupBeforeAnyPredicateOrSetup() throws {
    let issues = OSAllocatedUnfairLock(initialState: [Issue]())
    let trace = OSAllocatedUnfairLock(initialState: [String]())
    let sync = SyncCondition.enabled(if: { trace.withLock { $0.append("sync predicate") }; return true }())
    let async = AsyncCondition.disabled(fileID: "Client/Conditions.swift", filePath: "/client/Conditions.swift", line: 41, column: 7) {
      trace.withLock { $0.append("async predicate") }
      return true
    }

    try PreflightIssueProbe.$issues.withValue(issues) {
      try spec("root") {
        beforeAll("setup", sync) { trace.withLock { $0.append("setup") } }
        it("would otherwise run before the conflict") { trace.withLock { $0.append("sibling") } }
        context("target", .disabled()) {
          it("does not start after preflight fails") { trace.withLock { $0.append("body") } }
          afterAll("gate", async) { trace.withLock { $0.append("cleanup") } }
        }
        afterAll { trace.withLock { $0.append("root cleanup") } }
      }
    }

    let recorded = issues.withLock { $0 }

    #expect(recorded.count == 1)
    #expect((recorded.first?.error as? AsynchronousConditionError)?.path == ["root", "target", "after all: gate"])
    #expect(recorded.first?.comments.map(\.rawValue) == ["root, target, after all: gate"])
    #expect(recorded.first?.sourceLocation?.fileID == "Client/Conditions.swift")
#if compiler(>=6.3)
    #expect(recorded.first?.sourceLocation?.filePath == "/client/Conditions.swift")
#endif
    #expect(recorded.first?.sourceLocation?.line == 41)
    #expect(recorded.first?.sourceLocation?.column == 7)
    #expect(trace.withLock { $0.isEmpty })
    #expect(!Task.isCancelled)
  }

  @Test(PreflightIssueProbe.capture)
  func syncSpecIgnoresUnselectedAsyncConditions() throws {
    let issues = OSAllocatedUnfairLock(initialState: [Issue]())
    let trace = OSAllocatedUnfairLock(initialState: [String]())
    let condition = AsyncCondition.enabled { Issue.record("Evaluated an unselected condition"); return true }

    try PreflightIssueProbe.$issues.withValue(issues) {
      try spec("root") {
        beforeEach("excluded", .excluded, condition) { Issue.record("Excluded setup") }
        context("unfocused", condition) {
          it("does not run when another example is focused") { Issue.record("Unfocused example") }
          afterAll("gate", condition) { Issue.record("Unfocused cleanup") }
        }
        fIt("runs when selected") { trace.withLock { $0.append("body") } }
      }
    }

    #expect(issues.withLock { $0.isEmpty })
    #expect(trace.withLock { $0 } == ["body"])
  }
}
