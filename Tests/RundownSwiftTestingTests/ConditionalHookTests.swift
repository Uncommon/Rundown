import os
import RundownSwiftTesting
import Testing

private final class ConditionalFixtureValue {
  let branch: Int
  var uses = 0

  init(branch: Int) { self.branch = branch }
}

struct ConditionalHookTests: SwiftTestingSuite {
  @Test func syncDisabledHooksLeaveTheHostAndExamplesRunning() throws {
    let events = OSAllocatedUnfairLock(initialState: [String]())

    try spec("root") {
      beforeAll("disabled", .disabled()) { Issue.record("Disabled group setup") }
      aroundEach("disabled", .disabled()) { _ in Issue.record("Disabled wrapper") }
      aroundEachPeer("disabled", .disabled()) { _ in Issue.record("Disabled peer wrapper") }
      beforeEach("disabled", .disabled()) { Issue.record("Disabled setup") }
      it("runs despite disabled hooks") { events.withLock { $0.append("one") } }
      it("runs its sibling") { events.withLock { $0.append("two") } }
      afterEach("disabled", .disabled()) { Issue.record("Disabled cleanup") }
      afterAll("enabled", .enabled(if: true)) { events.withLock { $0.append("cleanup") } }
    }

    #expect(!Task.isCancelled)
    #expect(events.withLock { $0 } == ["one", "two", "cleanup"])
  }

  @Test func asyncDisabledHooksLeaveConcurrentExamplesRunning() async throws {
    let events = OSAllocatedUnfairLock(initialState: [String]())

    try await spec("root") {
      context("workers", .concurrent) {
        aroundEach("disabled", .enabled { false }) { _ in
          await Task.yield()
          Issue.record("Disabled wrapper")
        }
        aroundEachPeer("disabled", .enabled { false }) { _ in
          await Task.yield()
          Issue.record("Disabled peer wrapper")
        }
        beforeEach("disabled", .enabled { false }) { Issue.record("Disabled setup") }
        it("runs despite disabled hooks") { events.withLock { $0.append("one") } }
        it("runs its sibling") { events.withLock { $0.append("two") } }
        afterEach("disabled", .enabled { false }) { Issue.record("Disabled cleanup") }
        afterAll("enabled", .enabled { true }) { events.withLock { $0.append("cleanup") } }
      }
    }

    #expect(!Task.isCancelled)
    #expect(events.withLock { $0.sorted() } == ["cleanup", "one", "two"])
  }

  @Test func repeatedConcurrentRunsKeepConditionsFixturesAndCleanupWithinTheirBranches() async throws {
    let events = OSAllocatedUnfairLock(initialState: [String]())
    let group: ExampleGroup<AsyncCall> = describe("workers", .concurrent) {
      for branch in 0..<8 {
        let fixture = AsyncFixture {
          await Task.yield()
          events.withLock { $0.append("\(branch):fixture setup") }
          return ConditionalFixtureValue(branch: branch)
        } cleanup: { value in
          await Task.yield()
          #expect(value.branch == branch)
          #expect(value.uses == 1)
          events.withLock { $0.append("\(branch):fixture cleanup") }
        }

        context("branch \(branch)", .enabled { await Task.yield(); return branch.isMultiple(of: 2) }) {
          beforeAll { events.withLock { $0.append("\(branch):group setup") } }
          aroundEach("optional", .enabled { branch.isMultiple(of: 4) }) { run in
            events.withLock { $0.append("\(branch):wrapper enter") }
            defer { events.withLock { $0.append("\(branch):wrapper exit") } }
            try await run()
          }
          beforeEach("optional", .enabled { branch.isMultiple(of: 4) }) {
            events.withLock { $0.append("\(branch):before") }
          }
          it("uses only its own fixture when its branch is enabled", using: fixture) { value in
            await Task.yield()
            #expect(value.branch == branch)
            #expect(value.uses == 0)
            value.uses += 1
            events.withLock { $0.append("\(branch):body") }
          }
          afterEach("disabled", .enabled { false }) { Issue.record("Disabled cleanup") }
          afterEach("enabled", .enabled { true }) { events.withLock { $0.append("\(branch):after") } }
          afterAll { events.withLock { $0.append("\(branch):group cleanup") } }
        }
      }
    }

    for _ in 0..<2 {
      events.withLock { $0 = [] }
      try await spec("root") { group }

      let recorded = events.withLock { $0 }

      for branch in 0..<8 {
        let prefix = "\(branch):"
        let branchEvents = recorded.filter { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) }
        let expected = !branch.isMultiple(of: 2) ? []
          : ["group setup"] + (branch.isMultiple(of: 4) ? ["wrapper enter", "before"] : [])
            + ["fixture setup", "body", "fixture cleanup", "after"]
            + (branch.isMultiple(of: 4) ? ["wrapper exit"] : []) + ["group cleanup"]

        #expect(branchEvents == expected)
      }
      #expect(!Task.isCancelled)
    }
  }
}
