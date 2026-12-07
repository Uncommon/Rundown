import os
import RundownSwiftTesting
import Testing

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
}
