#if canImport(Darwin) && compiler(>=6.4)
import os
@testable import Rundown
@testable import RundownSwiftTesting
import Testing

private enum DiscoveryScopeInput {
  @TaskLocal static var run = 0
  @TaskLocal static var enabled = true
}

private enum DiscoveryScopeContext {
  @TaskLocal static var layers: [String] = []
}

private struct DiscoveryScopeMarker: Rundown.Trait {}

private struct DiscoveryScopeEvent: Sendable {
  let name: String
  let run = DiscoveryScopeInput.run
}

private struct DiscoveryScopeFailure: Error {
  let onExit: Bool
}

private actor DiscoveryRootOverlap {
  struct Timeout: Error {}
  private var arrivals = 0

  func arrive() async throws {
    arrivals += 1
    let clock = ContinuousClock()
    let deadline = clock.now + .seconds(5)

    while arrivals < 2 {
      guard clock.now < deadline
      else { throw Timeout() }
      try await clock.sleep(for: .milliseconds(1))
    }
  }
}

private final class DiscoveryScopeFixture: Sendable {
  enum Mode: Sendable { case normal, disabled, empty, entryFailure, exitFailure, cancelEntry, cancelExit }
  let unit: SpecDiscoveryUnit
  let mode: Mode
  let registered: Bool
  let overlap: DiscoveryRootOverlap?
  private let trace = OSAllocatedUnfairLock(initialState: [DiscoveryScopeEvent]())

  init(unit: SpecDiscoveryUnit = .topLevel, mode: Mode = .normal, registered: Bool = false,
       overlap: DiscoveryRootOverlap? = nil) {
    self.unit = unit
    self.mode = mode
    self.registered = registered
    self.overlap = overlap
  }

  func events(run: Int = DiscoveryScopeInput.run) -> [String] {
    trace.withLock { $0.filter { $0.run == run }.map(\.name) }
  }

  func record(_ name: String) { trace.withLock { $0.append(.init(name: name)) } }

  private func scope(_ name: String) -> DiscoveryNativeScope { .init(name: name, fixture: self) }

  private func rootPhase(_ name: String) {
    #expect(DiscoveryScopeContext.layers == ["outer", "root"])
    if registered { #expect(Test.Case.current == nil) }
    record(name)
  }

  private func lifecycle(_ name: String) {
    #expect(mode == .normal || mode == .exitFailure || mode == .cancelExit)
    #expect(DiscoveryScopeContext.layers.contains("root"))
    if registered { #expect(Test.Case.current?.isParameterized == true) }
    #expect(events().filter { $0 == "root>" }.count == 1)
    #expect(events().filter { $0 == "setup" }.count == 1)
    #expect(!events().contains("<root"))
    record(name)
  }

  func finish() {
    let log = events()

    #expect(log.first == "gate")
    #expect(log.last == "<outer")
    #expect(log.filter { $0 == "root>" }.count == 1)
    #expect(log.filter { $0 == "<root" }.count == 1)
    if mode == .entryFailure || mode == .cancelEntry {
      #expect(!log.contains("setup") && !log.contains("cleanup"))
      #expect(!log.contains("first") && !log.contains("second") && !log.contains("other") && !log.contains("tail"))
    }
    else {
      #expect(log.filter { $0 == "setup" }.count == 1)
      #expect(log.filter { $0 == "cleanup" }.count == 1)
      if registered {
        let chosen = log.filter { $0 == "first" || $0 == "second" }
        let bodies = log.filter { ["first", "second", "other", "tail"].contains($0) }

        #expect(!bodies.isEmpty)
        #expect(log.filter { $0 == "group>" }.count == (unit == .leaves ? chosen.count : (chosen.isEmpty ? 0 : 1)))
        for label in ["each", "before", "after"] {
          #expect(log.filter { $0 == label + ">" }.count == bodies.count)
          #expect(log.filter { $0 == "<" + label }.count == bodies.count)
        }
      }
    }
    if registered {
      #expect(Test.Case.current == nil)
      #expect(Task.isCancelled == (mode == .cancelEntry || mode == .cancelExit))
    }
  }

  func build(concurrent: Bool = false) -> SpecBody {
    let gate = AsyncCondition.enabled {
      #expect(DiscoveryScopeContext.layers.isEmpty)
      if self.registered { #expect(Test.Case.current == nil) }
      self.record("gate")
      return self.mode != .disabled && DiscoveryScopeInput.enabled
    }
    let traits: [any Rundown.Trait] = [DiscoveryScopeMarker(), gate, scope("outer"), scope("root")]
      + (concurrent ? [.concurrent] : [])
    let fixture = AsyncFixture {
      await Task.yield()
      #expect(DiscoveryScopeContext.layers.contains("each"))
      #expect(!DiscoveryScopeContext.layers.contains("before"))
      return DiscoveryScopeValue()
    } cleanup: { value in
      #expect(value.run == DiscoveryScopeInput.run)
      #expect(value.uses == 1)
      #expect(DiscoveryScopeContext.layers.contains("each"))
      self.lifecycle("fixture cleanup")
    }

    return ExampleGroup<AsyncCall>("root", traits) {
      beforeAll { self.rootPhase("setup") }
      aroundEach("scoped", scope("each")) { run in try await run() }
      aroundEachPeer("scoped", scope("peer")) { run in try await run() }
      beforeEach("scoped", scope("before")) {
        #expect(DiscoveryScopeContext.layers.last == "before")
        self.lifecycle("before")
      }
      if mode == .empty {
        xIt("keeps the spec empty", scope("excluded")) { Issue.record("Ran an empty spec") }
      }
      else {
        context("Chosen", scope("group")) {
          beforeAll { self.lifecycle("group setup") }
          it("runs first", scope("example"), using: fixture) { value in
            #expect(value.run == DiscoveryScopeInput.run && value.uses == 0)
            value.uses += 1
            self.lifecycle("first")
          }
          it("runs second", scope("example"), using: fixture) { value in
            #expect(value.run == DiscoveryScopeInput.run && value.uses == 0)
            value.uses += 1
            self.lifecycle("second")
          }
          afterAll { self.lifecycle("group cleanup") }
        }
        context("Other", scope("other-group")) {
          it("runs only when its case is retained", scope("other-example"), using: fixture) { value in
            #expect(value.run == DiscoveryScopeInput.run && value.uses == 0)
            value.uses += 1
            self.lifecycle("other")
          }
        }
        it("runs outside the groups", scope("tail-example"), using: fixture) { value in
          #expect(value.run == DiscoveryScopeInput.run && value.uses == 0)
          value.uses += 1
          self.lifecycle("tail")
        }
        xIt("stays excluded", scope("excluded")) { Issue.record("Ran an excluded scope") }
      }
      afterEach("scoped", scope("after")) {
        #expect(DiscoveryScopeContext.layers.last == "after")
        self.lifecycle("after")
      }
      afterAll { self.rootPhase("cleanup") }
    }
  }
}

private final class DiscoveryScopeValue {
  let run = DiscoveryScopeInput.run
  var uses = 0
}

private struct DiscoveryNativeScope: AsyncScopeTrait {
  let name: String
  let fixture: DiscoveryScopeFixture

  func provideScope(for context: TraitContext, performing body: AsyncCall.Callback) async throws {
    #expect(ExampleRunner.current?.path == context.path)
    #expect(name != "excluded")
    if name == "outer" { #expect(DiscoveryScopeContext.layers.isEmpty) }
    if fixture.registered {
      #expect((Test.Case.current == nil) == (name == "root" || name == "outer"))
    }
    try await DiscoveryScopeContext.$layers.withValue(DiscoveryScopeContext.layers + [name]) {
      fixture.record(name + ">")
      defer {
        fixture.record("<" + name)
        if name == "outer" { fixture.finish() }
      }
      if name == "root" {
        if fixture.mode == .entryFailure { throw DiscoveryScopeFailure(onExit: false) }
        if fixture.mode == .cancelEntry { try Test.cancel("Cancel root scope entry") }
        try await fixture.overlap?.arrive()
      }
      try await body()
      if name == "root" {
        if fixture.mode == .exitFailure { throw DiscoveryScopeFailure(onExit: true) }
        if fixture.mode == .cancelExit { try Test.cancel("Cancel root scope exit") }
      }
    }
  }
}

@Spec
struct DiscoveryTopLevelScopeSpec {
  var spec: SpecBody { return DiscoveryScopeFixture(registered: true).build() }
}

@Spec(.leaves)
struct DiscoveryConcurrentScopeSpec {
  var spec: SpecBody { return DiscoveryScopeFixture(unit: .leaves, registered: true).build(concurrent: true) }
}

@Spec
struct DiscoveryDisabledScopeSpec {
  var spec: SpecBody { return DiscoveryScopeFixture(mode: .disabled, registered: true).build() }
}

@Spec
struct DiscoveryEmptyScopeSpec {
  var spec: SpecBody { return DiscoveryScopeFixture(mode: .empty, registered: true).build() }
}

@Spec
struct DiscoveryScopeEntryCancellationSpec {
  var spec: SpecBody { return DiscoveryScopeFixture(mode: .cancelEntry, registered: true).build() }
}

@Spec
struct DiscoveryScopeExitCancellationSpec {
  var spec: SpecBody { return DiscoveryScopeFixture(mode: .cancelExit, registered: true).build() }
}

private struct ExpectDiscoveryScopeIssue: SuiteTrait, TestScoping {
  let onExit: Bool
  let path: String

  func provideScope(for test: Test, testCase: Test.Case?, performing body: @Sendable () async throws -> Void) async throws {
    try await withKnownIssue { try await body() } matching: { issue in
      (issue.error as? DiscoveryScopeFailure)?.onExit == onExit && issue.comments.map(\.rawValue) == [path]
    }
  }
}

@Suite(ExpectDiscoveryScopeIssue(onExit: false, path: "DiscoveryScopeEntryFailureSpec"))
@Spec
struct DiscoveryScopeEntryFailureSpec {
  var spec: SpecBody { return DiscoveryScopeFixture(mode: .entryFailure, registered: true).build() }
}

@Suite(ExpectDiscoveryScopeIssue(onExit: true, path: "DiscoveryScopeExitFailureSpec"))
@Spec
struct DiscoveryScopeExitFailureSpec {
  var spec: SpecBody { return DiscoveryScopeFixture(mode: .exitFailure, registered: true).build() }
}

private struct DiscoveryDispatcherFailure: Error {}

struct DiscoveryScopeTests {
  @Test(arguments: [SpecDiscoveryUnit.topLevel, .leaves])
  func planningIsObservationalAndFilteredCasesKeepScopesAtTheirOwners(_ unit: SpecDiscoveryUnit) async throws {
    let fixture = DiscoveryScopeFixture(unit: unit)
    let root = fixture.build().node
    let cases = DiscoveryCase.makeCases(in: root, unit: unit, path: ["root"], indices: [])
    let selected = cases.filter { $0.path.last == (unit == .topLevel ? "Chosen" : "runs first") }

    #expect(fixture.events().isEmpty)
    #expect(cases.count == (unit == .topLevel ? 3 : 4))
    #expect(selected.count == 1)

    let first = try #require(selected.first)
    let caseRoot = try #require(first.selecting(from: root))

    #expect(caseRoot.scopeTraits.isEmpty && caseRoot.traits.contains { $0 is DiscoveryScopeMarker })
    try await root.withDiscoveryRootLifecycle(with: PlainReporter()) { selection in
      for testCase in selected { try await testCase.runSelected(from: selection) }
    }
    let log = fixture.events()
    let expectedBodies = unit == .topLevel ? ["first", "second"] : ["first"]

    #expect(log.first == "gate" && log.last == "<outer")
    for label in ["outer", "root", "group", "peer"] {
      #expect(log.filter { $0 == label + ">" }.count == 1)
      #expect(log.filter { $0 == "<" + label }.count == 1)
    }
    for label in ["example", "each", "before", "after"] {
      #expect(log.filter { $0 == label + ">" }.count == expectedBodies.count)
      #expect(log.filter { $0 == "<" + label }.count == expectedBodies.count)
    }
    #expect(log.filter { ["first", "second", "other", "tail"].contains($0) } == expectedBodies)
    #expect(!log.contains("other-group>") && !log.contains("tail-example>"))
    #expect(DiscoveryScopeContext.layers.isEmpty)
  }

  @Test(arguments: [SpecDiscoveryUnit.topLevel, .leaves])
  func concurrentCasesAndOverlappingRunsKeepRootBindingsIndependent(_ unit: SpecDiscoveryUnit) async throws {
    let fixture = DiscoveryScopeFixture(unit: unit, overlap: DiscoveryRootOverlap())
    let root = fixture.build(concurrent: true).node
    let cases = DiscoveryCase.makeCases(in: root, unit: unit, path: ["root"], indices: [])

    @Sendable func run(_ id: Int) async throws {
      try await DiscoveryScopeInput.$run.withValue(id) {
        try await root.withDiscoveryRootLifecycle(with: PlainReporter()) { selection in
          try await withThrowingTaskGroup(of: Void.self) { tasks in
            for testCase in cases { tasks.addTask { try await testCase.runSelected(from: selection) } }
            try await tasks.waitForAll()
          }
        }
      }
    }

    try await withThrowingTaskGroup(of: Void.self) { tasks in
      tasks.addTask { try await run(1) }
      tasks.addTask { try await run(2) }
      try await tasks.waitForAll()
    }
    try await run(3)
    for id in 1...3 {
      let log = fixture.events(run: id)

      #expect(log.first == "gate" && log.last == "<outer")
      #expect(log.filter { $0 == "root>" }.count == 1)
      #expect(log.filter { $0 == "group>" }.count == (unit == .leaves ? 2 : 1))
      for body in ["first", "second", "other", "tail"] { #expect(log.filter { $0 == body }.count == 1) }
    }
    #expect(DiscoveryScopeInput.run == 0 && DiscoveryScopeContext.layers.isEmpty)
  }

  @Test(arguments: [SpecDiscoveryUnit.topLevel, .leaves])
  func disabledRootsEnterNeitherScopesNorCases(_ unit: SpecDiscoveryUnit) async throws {
    let fixture = DiscoveryScopeFixture(unit: unit)
    let root = fixture.build().node
    let cases = DiscoveryCase.makeCases(in: root, unit: unit, path: ["root"], indices: [])

    try await DiscoveryScopeInput.$enabled.withValue(false) {
      try await root.withDiscoveryRootLifecycle(with: PlainReporter()) { selection in
        for testCase in cases { try await testCase.runSelected(from: selection) }
      }
    }
    let log = fixture.events()

    #expect(!log.isEmpty && log.allSatisfy { $0 == "gate" })
  }

  @Test(arguments: [false, true])
  func rootScopeFailuresPreserveEntryAndExitOwnership(_ onExit: Bool) async throws {
    let fixture = DiscoveryScopeFixture(mode: onExit ? .exitFailure : .entryFailure)
    let root = fixture.build().node
    let cases = DiscoveryCase.makeCases(in: root, unit: .topLevel, path: ["root"], indices: [])

    do {
      try await root.withDiscoveryRootLifecycle(with: PlainReporter()) { selection in
        for testCase in cases { try await testCase.runSelected(from: selection) }
      }
      Issue.record("Expected a root scope failure")
    }
    catch { #expect((error as? DiscoveryScopeFailure)?.onExit == onExit) }
    let log = fixture.events()

    #expect(log.last == "<outer")
    #expect(log.contains("setup") == onExit && log.contains("cleanup") == onExit)
    #expect(log.contains("first") == onExit)
  }

  @Test func rootCleanupAndScopesUnwindWhenTheCaseDispatcherThrows() async throws {
    let fixture = DiscoveryScopeFixture()
    let root = fixture.build().node

    do {
      try await root.withDiscoveryRootLifecycle(with: PlainReporter()) { _ in throw DiscoveryDispatcherFailure() }
      Issue.record("Expected a dispatcher failure")
    }
    catch { #expect(error is DiscoveryDispatcherFailure) }
    let log = fixture.events()

    #expect(log.first == "gate")
    #expect(log.filter { $0 != "gate" } == ["outer>", "root>", "setup", "cleanup", "<root", "<outer"])
  }
}
#endif
