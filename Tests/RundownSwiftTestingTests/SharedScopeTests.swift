import os
import RundownSwiftTesting
import Testing

private enum SharedScopeContext {
  @TaskLocal static var layers: [String] = []
  @TaskLocal static var events: OSAllocatedUnfairLock<[String]>?
}

private func withSharedContext(_ name: String, events: OSAllocatedUnfairLock<[String]>,
                               performing body: @Sendable () async throws -> Void) async rethrows {
  try await SharedScopeContext.$events.withValue(events) {
    try await SharedScopeContext.$layers.withValue(SharedScopeContext.layers + [name]) {
      events.withLock { $0.append(name + ">") }
      defer { events.withLock { $0.append("<" + name) } }
      try await body()
    }
  }
}

private struct SharedContextScope: Rundown.AsyncScopeTrait, Testing.TestTrait, Testing.SuiteTrait, Testing.TestScoping {
  let name: String

  func provideScope(for context: Rundown.TraitContext, performing body: AsyncCall.Callback) async throws {
    let events = SharedScopeContext.events ?? OSAllocatedUnfairLock(initialState: [])

    #expect(ExampleRunner.current?.path == context.path)
    try await withSharedContext("rundown:" + name, events: events, performing: body)
  }

  func provideScope(for test: Testing.Test, testCase: Testing.Test.Case?,
                    performing body: @Sendable () async throws -> Void) async throws {
    let events = OSAllocatedUnfairLock(initialState: [String]())
    let previous = SharedScopeContext.layers

    try await withSharedContext("testing:" + name, events: events, performing: body)
    #expect(SharedScopeContext.layers == previous)
    #expect(events.withLock { $0.first } == "testing:" + name + ">")
    #expect(events.withLock { $0.last } == "<testing:" + name)
  }
}

private struct SharedScopeFailure: Error {}

struct SharedScopeTests: Rundown.Suite {
  @Test(SharedContextScope(name: "host"))
  func oneTraitUsesTheSameHelperForTestingAndRundownLifecycles() async throws {
    let events = try #require(SharedScopeContext.events)
    let fixture = AsyncFixture {
      await Task.yield()
      #expect(SharedScopeContext.layers == ["testing:host", "rundown:group", "rundown:example"])
      events.withLock { $0.append("fixture") }
      return 42
    } cleanup: { _ in
      #expect(SharedScopeContext.layers == ["testing:host", "rundown:group", "rundown:example"])
      events.withLock { $0.append("fixture cleanup") }
    }

    try await spec("root") {
      context("group", SharedContextScope(name: "group")) {
        beforeAll {
          #expect(SharedScopeContext.layers == ["testing:host", "rundown:group"])
          events.withLock { $0.append("setup") }
        }
        it("sees both frameworks' scopes", SharedContextScope(name: "example"), using: fixture) { value in
          #expect(value == 42)
          #expect(SharedScopeContext.layers == ["testing:host", "rundown:group", "rundown:example"])
          events.withLock { $0.append("body") }
        }
        afterAll {
          #expect(SharedScopeContext.layers == ["testing:host", "rundown:group"])
          events.withLock { $0.append("cleanup") }
        }
      }
    }
    #expect(SharedScopeContext.layers == ["testing:host"])
    #expect(events.withLock { $0 } == ["testing:host>", "rundown:group>", "setup", "rundown:example>",
                                      "fixture", "body", "fixture cleanup", "<rundown:example", "cleanup", "<rundown:group"])
  }

  @Test(SharedContextScope(name: "host"))
  func sharedHelperAlsoWorksInAroundHooksAndUnwindsOriginalFailures() async throws {
    let events = try #require(SharedScopeContext.events)
    let group: ExampleGroup<AsyncCall> = describe("root", SharedContextScope(name: "native")) {
      aroundEach { run in
        try await withSharedContext("helper:around", events: events, performing: run)
      }
      it("throws within all shared wrappers") {
        #expect(SharedScopeContext.layers == ["testing:host", "rundown:native", "helper:around"])
        events.withLock { $0.append("body") }
        throw SharedScopeFailure()
      }
      afterEach {
        #expect(SharedScopeContext.layers == ["testing:host", "rundown:native", "helper:around"])
        events.withLock { $0.append("cleanup") }
      }
    }

    do {
      try await group.run()
      Issue.record("Expected the original body error")
    }
    catch { #expect(error is SharedScopeFailure) }
    #expect(SharedScopeContext.layers == ["testing:host"])
    #expect(events.withLock { $0 } == ["testing:host>", "rundown:native>", "helper:around>", "body", "cleanup",
                                      "<helper:around", "<rundown:native"])
  }
}
