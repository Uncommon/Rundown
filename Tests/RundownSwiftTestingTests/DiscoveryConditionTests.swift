#if canImport(Darwin) && compiler(>=6.4)
import os
@testable import Rundown
@testable import RundownSwiftTesting
import Testing

private struct DiscoveryConditionFailure: Error {}

private final class DiscoveryConditionFixture: Sendable {
  enum Mode { case enabled, disabled, failure, cancellation, setupCancellation, excluded }
  let mode: Mode
  let omitHooks: Bool
  private let trace = OSAllocatedUnfairLock(initialState: [String]())

  init(_ mode: Mode = .enabled, omitHooks: Bool = false) {
    self.mode = mode
    self.omitHooks = omitHooks
  }

  private var events: [String] { trace.withLock { $0 } }
  private func record(_ event: String) { trace.withLock { $0.append(event) } }

  private func rootCondition() -> AsyncCondition {
    .enabled(fileID: "Client/DiscoveryConditions.swift", filePath: "/client/DiscoveryConditions.swift", line: 81, column: 7) {
      #expect(Test.Case.current == nil)
      #expect(!self.events.contains("root setup"), "Root gate evaluated after root setup")
      self.record("gate root")
      switch self.mode {
        case .disabled: return false
        case .failure: throw DiscoveryConditionFailure()
        case .cancellation: try Test.cancel("Root condition cancelled")
        case .excluded: Issue.record("Evaluated an excluded root condition"); return false
        default: return true
      }
    }
  }

  private func hookCondition(_ name: String, root: Bool = false) -> AsyncCondition {
    .enabled {
      #expect((Test.Case.current == nil) == root)
      #expect(self.mode == .enabled || self.mode == .setupCancellation, "Entered hooks after the root gate stopped execution")
      self.record("gate " + name)
      if root && name == "setup" && self.mode == .setupCancellation {
        try Test.cancel("Root setup condition cancelled")
      }
      return !self.omitHooks
    }
  }

  func build(concurrent: Bool = false) -> SpecBody {
    let traits: [any Rundown.Trait] = [rootCondition()]
      + (concurrent ? [.concurrent] : []) + (mode == .excluded ? [.excluded] : [])

    return ExampleGroup<AsyncCall>("root", traits) {
      beforeAll("shared", hookCondition("setup", root: true)) {
        #expect(self.mode == .enabled)
        self.record("root setup")
      }
      aroundEach("shared", hookCondition("each")) { run in
        self.record("each enter")
        defer { self.record("each exit") }
        try await run()
      }
      aroundEachPeer("shared", hookCondition("peer")) { run in
        self.record("peer enter")
        defer { self.record("peer exit") }
        try await run()
      }
      beforeEach("shared", hookCondition("before")) { self.record("before") }
      context("Chosen", .enabled { self.record("gate chosen"); return true }) {
        it("runs first") { self.recordBody("first") }
        it("runs second") { self.recordBody("second") }
      }
      it("runs outside the chosen branch") { self.recordBody("other") }
      afterEach("shared", hookCondition("after")) {
        #expect(!self.omitHooks)
        self.record("after")
      }
      afterAll("shared", hookCondition("cleanup", root: true)) {
        #expect(Task.isCancelled == (self.mode == .setupCancellation))
        if self.mode == .setupCancellation {
          #expect(!self.events.contains("root setup"))
          #expect(!self.events.contains("first"))
        }
        else {
          let bodies = self.events.filter { ["first", "second", "other"].contains($0) }

          #expect(self.events.filter { $0 == "root setup" }.count == 1)
          #expect(self.events.filter { $0 == "before" }.count == bodies.count)
          #expect(self.events.filter { $0 == "after" }.count == bodies.count)
          #expect(self.events.filter { $0 == "each enter" }.count == bodies.count)
          #expect(self.events.filter { $0 == "each exit" }.count == bodies.count)
        }
        self.record("root cleanup")
      }
    }
  }

  private func recordBody(_ name: String) {
    #expect(mode == .enabled)
    #expect(Test.Case.current?.isParameterized == true)
    #expect(events.filter { $0 == "root setup" }.count == (omitHooks ? 0 : 1))
    if omitHooks {
      #expect(!events.contains("each enter"))
      #expect(!events.contains("peer enter"))
      #expect(!events.contains("before"))
    }
    record(name)
  }
}

@Spec
struct DiscoveryConditionalRootSpec {
  var spec: SpecBody { return DiscoveryConditionFixture().build() }
}

@Spec(.leaves)
struct DiscoveryConcurrentConditionSpec {
  var spec: SpecBody { return DiscoveryConditionFixture().build(concurrent: true) }
}

@Spec
struct DiscoveryDisabledConditionSpec {
  var spec: SpecBody { return DiscoveryConditionFixture(.disabled).build() }
}

@Spec
struct DiscoveryDisabledHookConditionSpec {
  var spec: SpecBody { return DiscoveryConditionFixture(omitHooks: true).build(concurrent: true) }
}

@Spec
struct DiscoveryCancelledConditionSpec {
  var spec: SpecBody { return DiscoveryConditionFixture(.cancellation).build() }
}

@Spec
struct DiscoveryCancelledSetupConditionSpec {
  var spec: SpecBody { return DiscoveryConditionFixture(.setupCancellation).build() }
}

@Spec
struct DiscoveryExcludedConditionSpec {
  var spec: SpecBody { return DiscoveryConditionFixture(.excluded).build() }
}

private struct ExpectRootConditionFailure: SuiteTrait, TestScoping {
  func provideScope(for test: Test, testCase: Test.Case?, performing function: @Sendable () async throws -> Void) async throws {
    try await withKnownIssue {
      try await function()
    } matching: { issue in
      issue.error is DiscoveryConditionFailure
        && issue.comments.map(\.rawValue) == ["DiscoveryFailingRootConditionSpec"]
        && issue.sourceLocation?.fileID == "Client/DiscoveryConditions.swift"
        && issue.sourceLocation?.line == 81
    }
  }
}

@Suite(ExpectRootConditionFailure())
@Spec
struct DiscoveryFailingRootConditionSpec {
  var spec: SpecBody { return DiscoveryConditionFixture(.failure).build() }
}

private struct UnexpectedOmittedScope: AsyncScopeTrait {
  func provideScope(for context: TraitContext, performing body: AsyncCall.Callback) async throws {
    Issue.record("Entered a scope without included examples")
    try await body()
  }
}

private func conditionallyEmptySpec() -> SpecBody {
  describe("root", UnexpectedOmittedScope()) {
    beforeAll { Issue.record("Entered shared setup without included examples") }
    context("nested", UnexpectedOmittedScope()) {
      beforeAll { Issue.record("Entered nested setup without included examples") }
      fIt("remains omitted despite focus", .enabled {
        #expect(Test.current != nil && Test.Case.current == nil)
        return false
      }) {
        Issue.record("Ran a focused example with a false condition")
      }
      afterAll {
        Issue.record("Entered nested cleanup without included examples")
      }
    }
    it("remains unfocused", .enabled {
      Issue.record("Evaluated an unfocused predicate")
      return true
    }) { Issue.record("Restored an unfocused example") }
    afterAll { Issue.record("Entered shared cleanup without included examples") }
  }
}

@Spec
struct DiscoveryConditionallyEmptySpec {
  var spec: SpecBody { return conditionallyEmptySpec() }
}

@Spec(.leaves)
struct DiscoveryConditionallyEmptyLeafSpec {
  var spec: SpecBody { return conditionallyEmptySpec() }
}

struct DiscoveryConditionTests {
  @Test(arguments: [SpecDiscoveryUnit.topLevel, .leaves])
  func casePlanningIsObservationalAndFilteredCasesKeepRootOwnership(unit: SpecDiscoveryUnit) async throws {
    let log = Box([String]())
    let root: ExampleGroup<AsyncCall> = describe("root", .enabled { log.wrappedValue.append("gate root"); return true }) {
      beforeAll { log.wrappedValue.append("setup") }
      context("Chosen", .enabled { log.wrappedValue.append("gate chosen"); return true }) {
        it("runs first") { log.wrappedValue.append("first") }
        it("runs second") { log.wrappedValue.append("second") }
      }
      context("Other", .enabled { log.wrappedValue.append("gate other"); return true }) {
        it("does not run when its case is filtered out") { Issue.record("Ran an unrelated case") }
      }
      afterAll { log.wrappedValue.append("cleanup") }
    }
    let cases = DiscoveryCase.makeCases(in: root.node,
                                        unit: unit, path: ["root"], indices: [])
    let selected = cases.filter { $0.path.contains(unit == .topLevel ? "Chosen" : "runs first") }

    #expect(log.wrappedValue.isEmpty)
    #expect(cases.count == (unit == .topLevel ? 2 : 3))
    #expect(selected.count == 1)
    try await root.node.withDiscoveryRootLifecycle(with: PlainReporter()) { selection in
      for testCase in selected { try await testCase.runSelected(from: selection) }
    }
    let events = log.wrappedValue
    let rootGate = try #require(events.firstIndex(of: "gate root"))
    let setup = try #require(events.firstIndex(of: "setup"))
    let groupGate = try #require(events.firstIndex(of: "gate chosen"))
    let body = try #require(events.firstIndex(of: "first"))

    #expect(rootGate < setup)
    #expect(groupGate < setup && setup < body)
    #expect(events.contains("gate other"))
    #expect(events.filter { !$0.hasPrefix("gate ") } == ["setup", "first"]
      + (unit == .topLevel ? ["second"] : []) + ["cleanup"])
  }

  @Test func repeatedRunsDoNotReuseRootResultsOrMoveItsGateAfterSetup() async throws {
    let log = Box([String]())
    let enabled = Box(false)
    let root: ExampleGroup<AsyncCall> = describe("root") {
      beforeAll { log.wrappedValue.append("setup") }
      it("runs when the new run enables it", .enabled { enabled.wrappedValue }) { log.wrappedValue.append("body") }
      afterAll { log.wrappedValue.append("cleanup") }
    }
    let cases = DiscoveryCase.makeCases(in: root.node,
                                        unit: .topLevel, path: ["root"], indices: [])

    for value in [false, true] {
      enabled.wrappedValue = value
      try await root.node.withDiscoveryRootLifecycle(with: PlainReporter()) { selection in
        for testCase in cases { try await testCase.runSelected(from: selection) }
      }
    }
    #expect(log.wrappedValue == ["setup", "body", "cleanup"])
  }
}
#endif
