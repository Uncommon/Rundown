import os
import XCTest
@testable import Rundown

private actor ScopeOverlapGate {
  private var arrivals = 0

  func arrive() async throws {
    arrivals += 1
    let clock = ContinuousClock()
    let deadline = clock.now + .seconds(5)

    while arrivals < 2 {
      guard clock.now < deadline
      else { throw TestError(id: -1) }
      try await clock.sleep(for: .milliseconds(1))
    }
  }
}

private enum ScopeRunContext {
  @TaskLocal static var id = -1
  @TaskLocal static var labels: [String] = []
  @TaskLocal static var gate: ScopeOverlapGate?
}

private struct ScopeTraceEvent: Sendable {
  let run = ScopeRunContext.id
  let labels = ScopeRunContext.labels
  let path = ExampleRunner.current?.path ?? []
  let name: String
}

private struct BindingScope: SyncScopeTrait, AsyncScopeTrait {
  let name: String
  let trace: OSAllocatedUnfairLock<[ScopeTraceEvent]>

  @DeAsyncRD
  func provideScope(for context: TraitContext, performing body: @Sendable () async throws -> Void) async throws {
    XCTAssertEqual(ExampleRunner.current?.path, context.path)
    try await ScopeRunContext.$labels.withValue(ScopeRunContext.labels + [name]) {
      trace.withLock { $0.append(.init(name: name + ">")) }
      defer { trace.withLock { $0.append(.init(name: "<" + name)) } }
      try await body()
    }
  }
}

private final class ScopedFixture {
  let run = ScopeRunContext.id
  let serial: Int
  var uses = 0

  init(serial: Int) { self.serial = serial }
}

final class ScopeConcurrencyTests: XCTestCase {
  func testScopesStartedInsideGCDWorkersBindTheirOwnTaskLocalValues() throws {
    let trace = OSAllocatedUnfairLock(initialState: [ScopeTraceEvent]())
    let group: ExampleGroup<SyncCall> = describe("root", .concurrent) {
      for branch in 0..<8 {
        it("binds context for branch \(branch)", BindingScope(name: "branch \(branch)", trace: trace)) {
          XCTAssertEqual(ScopeRunContext.labels, ["branch \(branch)"])
          XCTAssertEqual(ExampleRunner.current?.path, ["root", "binds context for branch \(branch)"])
          trace.withLock { $0.append(.init(name: "body")) }
        }
      }
    }

    try group.run()
    let events = trace.withLock { $0 }

    XCTAssertEqual(events.count, 24)
    for branch in 0..<8 {
      let path = ["root", "binds context for branch \(branch)"]
      let own = events.filter { $0.path == path }

      XCTAssertEqual(own.map(\.name), ["branch \(branch)>", "body", "<branch \(branch)"])
      XCTAssertTrue(own.allSatisfy { $0.labels == ["branch \(branch)"] })
    }
    XCTAssertTrue(ScopeRunContext.labels.isEmpty)
    XCTAssertNil(ExampleRunner.current)
  }

  func testTaskLocalBindingsStayIsolatedAcrossConcurrentBranchesAndReusedRuns() async throws {
    let trace = OSAllocatedUnfairLock(initialState: [ScopeTraceEvent]())
    let serial = OSAllocatedUnfairLock(initialState: 0)
    let cleaned = OSAllocatedUnfairLock(initialState: Set<Int>())
    let rootScope = BindingScope(name: "root", trace: trace)
    let branchScope = BindingScope(name: "branch", trace: trace)
    let fixture = AsyncFixture {
      await Task.yield()
      XCTAssertEqual(ScopeRunContext.labels, ["root", "branch"])
      trace.withLock { $0.append(.init(name: "fixture")) }
      return ScopedFixture(serial: serial.withLock { $0 += 1; return $0 })
    } cleanup: { fixture in
      await Task.yield()
      XCTAssertEqual(fixture.run, ScopeRunContext.id)
      XCTAssertEqual(fixture.uses, 1)
      XCTAssertEqual(ScopeRunContext.labels, ["root", "branch"])

      let fixtureSerial = fixture.serial

      XCTAssertTrue(cleaned.withLock { $0.insert(fixtureSerial).inserted })
      trace.withLock { $0.append(.init(name: "fixture cleanup")) }
    }
    let group: ExampleGroup<AsyncCall> = describe("root", .concurrent, rootScope) {
      beforeAll { trace.withLock { $0.append(.init(name: "root setup")) } }
      for branch in 0..<4 {
        it("runs branch \(branch)", branchScope, using: fixture) { fixture in
          try await ScopeRunContext.gate?.arrive()
          XCTAssertEqual(fixture.run, ScopeRunContext.id)
          XCTAssertEqual(fixture.uses, 0)
          fixture.uses += 1
          XCTAssertEqual(ScopeRunContext.labels, ["root", "branch"])
          XCTAssertEqual(ExampleRunner.current?.path, ["root", "runs branch \(branch)"])
          trace.withLock { $0.append(.init(name: "body")) }
        }
      }
      afterEach {
        XCTAssertEqual(ScopeRunContext.labels, ["root", "branch"])
        trace.withLock { $0.append(.init(name: "after")) }
      }
      afterAll { trace.withLock { $0.append(.init(name: "root cleanup")) } }
    }
    let tree = group.node

    @Sendable func run(_ id: Int) async throws {
      try await ScopeRunContext.$id.withValue(id) {
        try await ScopeRunContext.$gate.withValue(ScopeOverlapGate()) {
          try await tree.run(with: PlainReporter())
        }
      }
    }

    try await withThrowingTaskGroup(of: Void.self) { tasks in
      tasks.addTask { try await run(1) }
      tasks.addTask { try await run(2) }
      try await tasks.waitForAll()
    }
    try await run(3)
    let events = trace.withLock { $0 }

    for id in 1...3 {
      let own = events.filter { $0.run == id }

      XCTAssertEqual(own.first?.name, "root>")
      XCTAssertEqual(own.last?.name, "<root")
      for phase in ["root>", "root setup", "root cleanup", "<root"] {
        XCTAssertEqual(own.filter { $0.name == phase }.count, 1)
        XCTAssertTrue(own.filter { $0.name == phase }.allSatisfy { $0.labels == ["root"] })
      }
      for phase in ["branch>", "fixture", "body", "fixture cleanup", "after", "<branch"] {
        XCTAssertEqual(own.filter { $0.name == phase }.count, 4)
        XCTAssertTrue(own.filter { $0.name == phase }.allSatisfy { $0.labels == ["root", "branch"] })
      }
    }
    XCTAssertEqual(cleaned.withLock { $0.count }, 12)
    XCTAssertEqual(ScopeRunContext.id, -1)
    XCTAssertTrue(ScopeRunContext.labels.isEmpty)
    XCTAssertNil(ExampleRunner.current)
  }
}
