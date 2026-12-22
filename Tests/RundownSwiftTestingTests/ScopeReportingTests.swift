import os
import RundownSwiftTesting
import Testing

private struct ScopeIssueFailure: Error {
  let onExit: Bool
}

private struct ReportedFailureScope: AsyncScopeTrait {
  let onExit: Bool

  func provideScope(for context: TraitContext, performing body: AsyncCall.Callback) async throws {
    if !onExit { throw ScopeIssueFailure(onExit: onExit) }
    try await body()
    throw ScopeIssueFailure(onExit: onExit)
  }
}

private enum ScopeIssueProbe {
  @TaskLocal static var issues: OSAllocatedUnfairLock<[Issue]>?

  static let capture = IssueHandlingTrait.compactMapIssues { issue in
    guard let issues, issue.error is ScopeIssueFailure || issue.error is IncompatibleScopeError
    else { return issue }
    issues.withLock { $0.append(issue) }
    return nil
  }
}

enum ScopeIssueTarget: CaseIterable, Sendable {
  case example, setup, around, cleanup

  var name: String {
    switch self {
      case .example: "runs inside the scope"
      case .setup: "before each: scoped"
      case .around: "around each: scoped"
      case .cleanup: "after each: scoped"
    }
  }
}

struct ScopeReportingTests: Rundown.Suite {
  @Test(ScopeIssueProbe.capture, arguments: ScopeIssueTarget.allCases, [false, true])
  func scopeEntryAndExitErrorsKeepTheTargetPathAndDeclaration(_ target: ScopeIssueTarget, _ onExit: Bool) async throws {
    let issues = OSAllocatedUnfairLock(initialState: [Issue]())
    let trace = OSAllocatedUnfairLock(initialState: [String]())
    let failure = ReportedFailureScope(onExit: onExit)

    @Sendable func trait(_ candidate: ScopeIssueTarget) -> any Rundown.Trait {
      candidate == target ? failure : SyncCondition.enabled(if: true)
    }

    try await ScopeIssueProbe.$issues.withValue(issues) {
      try await spec("root") {
        context("nested") {
          aroundEach("scoped", trait(.around), fileID: "Client/Scopes.swift", filePath: "/client/Scopes.swift", line: 73, column: 9) { run in
            try await run()
          }
          beforeEach("scoped", trait(.setup), fileID: "Client/Scopes.swift", filePath: "/client/Scopes.swift", line: 73, column: 9) {}
          it("runs inside the scope", trait(.example), fileID: "Client/Scopes.swift", filePath: "/client/Scopes.swift", line: 73, column: 9) {
            await Task.yield()
          }
          afterEach("scoped", trait(.cleanup), fileID: "Client/Scopes.swift", filePath: "/client/Scopes.swift", line: 73, column: 9) {}
          afterEach { trace.withLock { $0.append("remaining cleanup") } }
        }
        afterAll { trace.withLock { $0.append("root cleanup") } }
      }
    }
    let recorded = issues.withLock { $0 }

    #expect(recorded.count == 1)
    #expect((recorded.first?.error as? ScopeIssueFailure)?.onExit == onExit)
    #expect(recorded.first?.comments.map(\.rawValue) == ["root, nested, " + target.name])
    #expect(recorded.first?.sourceLocation?.fileID == "Client/Scopes.swift")
    #expect(recorded.first?.sourceLocation?.line == 73)
    #expect(recorded.first?.sourceLocation?.column == 9)
    #expect(trace.withLock { $0.last } == "root cleanup")
  }

  @Test(ScopeIssueProbe.capture)
  func scopePreflightPreservesTheHiddenCleanupDeclarationPathAndLocation() throws {
    let issues = OSAllocatedUnfairLock(initialState: [Issue]())
    let trace = OSAllocatedUnfairLock(initialState: [String]())
    let condition = SyncCondition.enabled(if: { trace.withLock { $0.append("predicate") }; return false }())

    try ScopeIssueProbe.$issues.withValue(issues) {
      try spec("root") {
        context("disabled", condition) {
          beforeAll { trace.withLock { $0.append("setup") } }
          it("does not hide an incompatible cleanup scope") { trace.withLock { $0.append("body") } }
          afterAll("scoped", ReportedFailureScope(onExit: false), fileID: "Client/Scopes.swift", filePath: "/client/Scopes.swift", line: 73, column: 9) {
            trace.withLock { $0.append("cleanup") }
          }
        }
      }
    }
    let recorded = issues.withLock { $0 }

    #expect(recorded.count == 1)
    #expect((recorded.first?.error as? IncompatibleScopeError)?.path == ["root", "disabled", "after all: scoped"])
    #expect(recorded.first?.comments.map(\.rawValue) == ["root, disabled, after all: scoped"])
    #expect(recorded.first?.sourceLocation?.fileID == "Client/Scopes.swift")
    #expect(recorded.first?.sourceLocation?.line == 73)
    #expect(recorded.first?.sourceLocation?.column == 9)
    #expect(trace.withLock { $0.isEmpty })
  }
}
