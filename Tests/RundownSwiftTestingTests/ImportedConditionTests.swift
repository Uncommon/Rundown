import os
import RundownSwiftTesting
import Testing

private struct ImportedConditionHost: SwiftTestingSuite {}

enum ImportedConditionRunner: CaseIterable, Sendable {
  case plain, hosted

  var prefix: [String] { self == .hosted ? ["host"] : [] }

  func run(_ group: ExampleGroup<AsyncCall>) async throws {
    switch self {
    case .plain: try await group.run()
    case .hosted: try await ImportedConditionHost().spec("host") { group }
    }
  }

  func runSynchronously(_ group: ExampleGroup<SyncCall>) throws {
    switch self {
    case .plain: try group.run()
    case .hosted: try ImportedConditionHost().spec("host") { group }
    }
  }
}

enum ImportedConditionTarget: CaseIterable, Sendable {
  case root, group, example, cleanup

  var path: [String] {
    switch self {
    case .root: ["root"]
    case .group: ["root", "nested"]
    case .example: ["root", "nested", "uses its fixture"]
    case .cleanup: ["root", "nested", "after all: gate"]
    }
  }
}

private final class ImportedPredicateFailure: Error {}

private enum ImportedIssueProbe {
  @TaskLocal static var issues: OSAllocatedUnfairLock<[Issue]>?

  static let capture = IssueHandlingTrait.compactMapIssues { issue in
    guard let issues, issue.error is ImportedPredicateFailure || issue.error is AsynchronousConditionError
    else { return issue }
    issues.withLock { $0.append(issue) }
    return nil
  }
}

private enum ImportedRunContext {
  @TaskLocal static var id = -1
}

private final class ImportedFixture {
  let run: Int
  var uses = 0

  init(run: Int) { self.run = run }
}

struct ImportedConditionTests {
  @Test(arguments: ImportedConditionRunner.allCases, [ImportedConditionTarget.root, .group, .example])
  func falseGatesPrecedeTargetHooksAndFixtures(_ runner: ImportedConditionRunner,
                                             _ target: ImportedConditionTarget) async throws {
    let events = OSAllocatedUnfairLock(initialState: [String]())
    let allow = Testing.ConditionTrait.enabled(if: true)
    let deny = Testing.ConditionTrait.enabled { await Task.yield(); return false }
    let fixture = AsyncFixture {
      events.withLock { $0.append("fixture") }
      return 42
    } cleanup: { _ in events.withLock { $0.append("fixture cleanup") } }
    
    let group: ExampleGroup<AsyncCall> = describe("root", target == .root ? deny : allow) {
      beforeAll { events.withLock { $0.append("root setup") } }
      aroundEachPeer { run in
        events.withLock { $0.append("peer enter") }
        defer { events.withLock { $0.append("peer exit") } }
        try await run()
      }
      context("nested", target == .group ? deny : allow) {
        beforeAll { events.withLock { $0.append("nested setup") } }
        beforeEach { events.withLock { $0.append("before") } }
        it("uses its fixture", target == .example ? deny : allow, using: fixture) { _ in
          events.withLock { $0.append("body") }
        }
        afterEach { events.withLock { $0.append("after") } }
        afterAll { events.withLock { $0.append("nested cleanup") } }
      }
      it("runs the enabled sibling", allow) { events.withLock { $0.append("sibling") } }
      afterAll { events.withLock { $0.append("root cleanup") } }
    }
    let expected: [String]

    switch target {
      case .root: expected = []
      case .group: expected = ["root setup", "peer enter", "sibling", "peer exit", "root cleanup"]
      case .example:
        expected = ["root setup", "peer enter", "nested setup", "nested cleanup", "peer exit",
                    "peer enter", "sibling", "peer exit", "root cleanup"]
      case .cleanup: preconditionFailure("Not a gate target")
    }

    for _ in 0..<2 {
      events.withLock { $0 = [] }
      try await runner.run(group)
      #expect(events.withLock { $0 } == expected)
      #expect(!Task.isCancelled)
      #expect(ExampleRunner.current == nil)
    }
  }

  @Test(ImportedIssueProbe.capture, arguments: ImportedConditionRunner.allCases, ImportedConditionTarget.allCases)
  func synchronousPreflightRejectsImportedConditionsBeforeAnyUserCode(_ runner: ImportedConditionRunner,
                                                                    _ target: ImportedConditionTarget) throws {
    let events = OSAllocatedUnfairLock(initialState: [String]())
    let issues = OSAllocatedUnfairLock(initialState: [Issue]())
    let unexpected: @Sendable () -> Bool = { Issue.record("Evaluated a predicate during preflight"); return true }
    let conditions = [Testing.ConditionTrait.enabled(if: unexpected()),
                      Testing.ConditionTrait.enabled { await Task.yield(); return unexpected() },
                      Testing.ConditionTrait.disabled("Maintenance")]
    let native = SyncCondition.enabled(if: { events.withLock { $0.append("native predicate") }; return true }())
    let fixture = Fixture { events.withLock { $0.append("fixture") }; return 42 }

    for condition in conditions {
      let cleanupCondition: any Rundown.Trait = target == .cleanup ? condition : SyncCondition.enabled(if: true)
      let group = ExampleGroup<SyncCall>("root", target == .root ? [native, condition] : [native]) {
        beforeAll { events.withLock { $0.append("setup") } }
        it("would run before the incompatible descendant") { events.withLock { $0.append("sibling") } }
        ExampleGroup<SyncCall>("nested", target == .group ? [condition] : []) {
          it("uses its fixture", target == .example ? [condition] : [], using: fixture) { _ in
            events.withLock { $0.append("body") }
          }
          afterAll("gate", cleanupCondition) { events.withLock { $0.append("cleanup") } }
        }
        afterAll { events.withLock { $0.append("root cleanup") } }
      }

      issues.withLock { $0 = [] }
      try ImportedIssueProbe.$issues.withValue(issues) {
        do {
          try runner.runSynchronously(group)
          #expect(runner == .hosted)
        }
        catch {
          #expect(runner == .plain)
          #expect((error as? AsynchronousConditionError)?.path == runner.prefix + target.path)
        }
      }
      let recorded = issues.withLock { $0 }

      #expect(events.withLock { $0.isEmpty })
      #expect(recorded.count == (runner == .hosted ? 1 : 0))
      if runner == .hosted {
        #expect((recorded.first?.error as? AsynchronousConditionError)?.path == runner.prefix + target.path)
        #expect(recorded.first?.sourceLocation?.fileID == #fileID)
      }
      #expect(!Task.isCancelled)
      #expect(ExampleRunner.current == nil)
    }
  }

  @Test(arguments: ImportedConditionRunner.allCases)
  func convertedSynchronousDeclarationsExecuteImportedConditionsAsynchronously(_ runner: ImportedConditionRunner) async throws {
    let events = OSAllocatedUnfairLock(initialState: [String]())
    let condition = Testing.ConditionTrait.enabled { await Task.yield(); return true }
    let group: ExampleGroup<SyncCall> = describe("root", condition) {
      beforeAll("gate", condition) { events.withLock { $0.append("setup") } }
      it("runs with an imported async condition", condition) { events.withLock { $0.append("body") } }
      afterAll("gate", condition) { events.withLock { $0.append("cleanup") } }
    }
    let converted = try ExampleGroup<AsyncCall>(fromSync: group)

    try await runner.run(converted)
    #expect(events.withLock { $0 } == ["setup", "body", "cleanup"])
    #expect(!Task.isCancelled)
  }

  @Test(ImportedIssueProbe.capture, arguments: ImportedConditionRunner.allCases)
  func failedHookPredicatesPreserveErrorsLocationsAndEnteredCleanup(_ runner: ImportedConditionRunner) async throws {
    let events = OSAllocatedUnfairLock(initialState: [String]())
    let issues = OSAllocatedUnfairLock(initialState: [Issue]())
    let failure = ImportedPredicateFailure()
    let condition = Testing.ConditionTrait.disabled("Service check failed",
                                                   sourceLocation: .init(fileID: #fileID, filePath: #filePath,
                                                                         line: 41, column: 7)) {
      await Task.yield()
      throw failure
    }
    let group: ExampleGroup<AsyncCall> = describe("root") {
      beforeAll { events.withLock { $0.append("setup") } }
      context("failed branch") {
        beforeEach("gate", condition) { Issue.record("Entered a failed hook") }
        it("does not run after setup fails") { Issue.record("Entered a failed example") }
        afterEach { events.withLock { $0.append("entered cleanup") } }
      }
      it("continues with its sibling") { events.withLock { $0.append("sibling") } }
      afterAll { events.withLock { $0.append("root cleanup") } }
    }

    await ImportedIssueProbe.$issues.withValue(issues) {
      do {
        try await runner.run(group)
        #expect(runner == .hosted)
      }
      catch {
        #expect(runner == .plain)
        #expect((error as? ImportedPredicateFailure) === failure)
      }
    }
    let recorded = issues.withLock { $0 }

    #expect(events.withLock { $0 } == ["setup", "entered cleanup", "sibling", "root cleanup"])
    #expect(recorded.count == (runner == .hosted ? 1 : 0))
    if runner == .hosted {
      let issue = try #require(recorded.first)

      #expect((issue.error as? ImportedPredicateFailure) === failure)
      #expect(issue.comments.map(\.rawValue) == ["host, root, failed branch, before each: gate"])
      #expect(issue.sourceLocation?.fileID == #fileID)
#if compiler(>=6.3)
      #expect(issue.sourceLocation?.filePath == #filePath)
#endif
      #expect(issue.sourceLocation?.line == 41)
      #expect(issue.sourceLocation?.column == 7)
    }
    #expect(!Task.isCancelled)
  }

  @Test(arguments: ImportedConditionRunner.allCases)
  func sharedHookConditionsStayWithinRepeatedConcurrentRuns(_ runner: ImportedConditionRunner) async throws {
    let events = OSAllocatedUnfairLock(initialState: [String]())
    let evaluations = OSAllocatedUnfairLock(initialState: Set<Int>())
    let note: @Sendable (Int, String) -> Void = { branch, event in
      events.withLock { $0.append("\(ImportedRunContext.id):\(branch):\(event)") }
    }
    let condition = Testing.ConditionTrait.enabled {
      await Task.yield()
      evaluations.withLock { _ = $0.insert(ImportedRunContext.id) }
      return ImportedRunContext.id.isMultiple(of: 2)
    }
    let group: ExampleGroup<AsyncCall> = describe("workers", .concurrent) {
      for branch in 0..<4 {
        let fixture = AsyncFixture {
          note(branch, "fixture")
          return ImportedFixture(run: ImportedRunContext.id)
        } cleanup: { value in
          #expect(value.run == ImportedRunContext.id)
          #expect(value.uses == 1)
          note(branch, "fixture cleanup")
        }

        context("branch \(branch)") {
          aroundEach("gate", condition) { run in
            note(branch, "wrapper enter")
            defer { note(branch, "wrapper exit") }
            try await run()
          }
          beforeEach("gate", condition) { note(branch, "before") }
          it("uses a fixture belonging to its run", using: fixture) { value in
            await Task.yield()
            #expect(value.run == ImportedRunContext.id)
            #expect(value.uses == 0)
            value.uses += 1
            note(branch, "body")
          }
          afterEach("gate", condition) { note(branch, "after") }
          afterEach { note(branch, "always cleanup") }
        }
      }
    }

    for iteration in 0..<2 {
      try await withThrowingTaskGroup(of: Void.self) { tasks in
        for offset in 0..<2 {
          let id = iteration * 2 + offset

          tasks.addTask {
            try await ImportedRunContext.$id.withValue(id) { try await runner.run(group) }
          }
        }
        try await tasks.waitForAll()
      }
    }
    let recorded = events.withLock { $0 }

    for id in 0..<4 {
      for branch in 0..<4 {
        let prefix = "\(id):\(branch):"
        let branchEvents = recorded.filter { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) }
        let expected = (id.isMultiple(of: 2) ? ["wrapper enter", "before"] : [])
          + ["fixture", "body", "fixture cleanup"]
          + (id.isMultiple(of: 2) ? ["after"] : []) + ["always cleanup"]
          + (id.isMultiple(of: 2) ? ["wrapper exit"] : [])

        #expect(branchEvents == expected)
      }
    }
    #expect(evaluations.withLock { $0 } == Set(0..<4))
    #expect(!Task.isCancelled)
    #expect(ExampleRunner.current == nil)
  }
}
