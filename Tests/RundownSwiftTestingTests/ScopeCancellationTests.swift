import os
@testable import Rundown
import RundownSwiftTesting
import Testing

private actor ScopeEntryPause {
  private var waiting: CheckedContinuation<Void, Never>?
  private var observer: CheckedContinuation<Void, Never>?

  func suspend() async {
    await withCheckedContinuation {
      waiting = $0
      observer?.resume()
      observer = nil
    }
  }

  func waitUntilSuspended() async {
    guard waiting == nil
    else { return }
    await withCheckedContinuation { observer = $0 }
  }

  func resume() {
    waiting?.resume()
    waiting = nil
  }
}

private struct TraceAsyncScope: AsyncScopeTrait {
  let name: String
  let trace: OSAllocatedUnfairLock<[String]>

  func provideScope(for context: TraitContext, performing body: AsyncCall.Callback) async throws {
    trace.withLock { $0.append(name + ">") }
    defer { trace.withLock { $0.append("<" + name) } }
    try await body()
  }
}

private struct PausedEntryScope: AsyncScopeTrait {
  let pause: ScopeEntryPause
  let trace: OSAllocatedUnfairLock<[String]>
  var afterBody = false

  func provideScope(for context: TraitContext, performing body: AsyncCall.Callback) async throws {
    trace.withLock { $0.append("scope>") }
    defer { trace.withLock { $0.append("<scope") } }
    if !afterBody { await pause.suspend() }
    try await body()
    if afterBody { await pause.suspend() }
  }
}

enum SuspendedScopeTarget: CaseIterable, Sendable {
  case root, example, beforeAll, aroundEachPeer, beforeEachPeer, aroundEach, beforeEach
  case afterEach, afterEachPeer, afterAll
}

struct ScopeCancellationTests: Rundown.Suite {
  @Test(arguments: SuspendedScopeTarget.allCases)
  func cancellationDuringScopeEntryStopsSetupAndStillEntersCleanupScopes(_ target: SuspendedScopeTarget) async throws {
    let trace = OSAllocatedUnfairLock(initialState: [String]())
    let pause = ScopeEntryPause()
    let paused = PausedEntryScope(pause: pause, trace: trace)
    let inner = TraceAsyncScope(name: "inner", trace: trace)
    let outer = TraceAsyncScope(name: "outer", trace: trace)
    let fixture = Fixture({ trace.withLock { $0.append("fixture>") }; return 42 }, cleanup: { _ in trace.withLock { $0.append("<fixture") } })

    func scopes(_ candidate: SuspendedScopeTarget) -> [any Rundown.Trait] {
      target == candidate ? [paused, inner] : []
    }

    let group = ExampleGroup<AsyncCall>("root", [outer] + scopes(.root)) {
      TestHook<BeforeAllPhase, AsyncCall>("setup", scopes(.beforeAll)) { trace.withLock { $0.append("before all") } }
      AroundEach<AsyncCall>(name: "wrapper", traits: scopes(.aroundEach), declarationLocation: .init(fileID: #fileID, filePath: #filePath, line: #line, column: #column)) { run in
        trace.withLock { $0.append("each>") }
        defer { trace.withLock { $0.append("<each") } }
        try await run()
      }
      AroundEachPeer<AsyncCall>(name: "wrapper", traits: scopes(.aroundEachPeer), declarationLocation: .init(fileID: #fileID, filePath: #filePath, line: #line, column: #column)) { run in
        trace.withLock { $0.append("peer>") }
        defer { trace.withLock { $0.append("<peer") } }
        try await run()
      }
      TestHook<BeforeEachPhase, AsyncCall>("setup", scopes(.beforeEach)) { trace.withLock { $0.append("before") } }
      TestHook<BeforeEachPeerPhase, AsyncCall>("setup", scopes(.beforeEachPeer)) { trace.withLock { $0.append("peer before") } }
      it("runs only after scope entry completes", scopes(.example), using: fixture) { _ in trace.withLock { $0.append("body") } }
      TestHook<AfterEachPhase, AsyncCall>("cleanup", scopes(.afterEach)) { trace.withLock { $0.append("after") } }
      TestHook<AfterEachPeerPhase, AsyncCall>("cleanup", scopes(.afterEachPeer)) { trace.withLock { $0.append("peer after") } }
      TestHook<AfterAllPhase, AsyncCall>("cleanup", scopes(.afterAll)) { trace.withLock { $0.append("group cleanup") } }
    }
    let caller = Task { try await spec("host") { group } }

    await pause.waitUntilSuspended()
    caller.cancel()
    await pause.resume()
    try await caller.value

    let before = ["outer>", "before all", "peer>", "peer before", "each>", "before", "fixture>", "body", "<fixture"]
    let cleanup = ["after", "<each", "peer after", "<peer", "group cleanup", "<outer"]
    let pauseTrace = ["scope>", "<scope"]
    let expected: [String]

    switch target {
      case .root: expected = ["outer>"] + pauseTrace + ["<outer"]
      case .example, .aroundEachPeer: expected = ["outer>", "before all"] + pauseTrace + ["group cleanup", "<outer"]
      case .beforeAll: expected = ["outer>"] + pauseTrace + ["group cleanup", "<outer"]
      case .beforeEachPeer: expected = Array(before.prefix(3)) + pauseTrace + Array(cleanup.suffix(4))
      case .aroundEach: expected = Array(before.prefix(4)) + pauseTrace + Array(cleanup.suffix(4))
      case .beforeEach: expected = Array(before.prefix(5)) + pauseTrace + cleanup
      case .afterEach: expected = before + ["scope>", "inner>", "after", "<inner", "<scope"] + Array(cleanup.dropFirst())
      case .afterEachPeer: expected = before + Array(cleanup.prefix(2)) + ["scope>", "inner>", "peer after", "<inner", "<scope"] + Array(cleanup.suffix(3))
      case .afterAll: expected = before + Array(cleanup.prefix(4)) + ["scope>", "inner>", "group cleanup", "<inner", "<scope", "<outer"]
    }
    #expect(trace.withLock { $0 } == expected)
    #expect(!Task.isCancelled)
  }

  @Test func cancellationDuringScopeExitStopsLaterSiblingsAfterEnteredCleanup() async throws {
    let trace = OSAllocatedUnfairLock(initialState: [String]())
    let pause = ScopeEntryPause()
    let scope = PausedEntryScope(pause: pause, trace: trace, afterBody: true)
    let caller = Task {
      try await spec("root") {
        beforeEach { trace.withLock { $0.append("before") } }
        it("completes its lifecycle before its scope exits", scope) { trace.withLock { $0.append("body") } }
        it("does not start after cancellation") { Issue.record("Started a sibling after cancellation") }
        afterEach { trace.withLock { $0.append("after") } }
        afterAll { trace.withLock { $0.append("group cleanup") } }
      }
    }

    await pause.waitUntilSuspended()
    caller.cancel()
    await pause.resume()
    try await caller.value
    #expect(trace.withLock { $0 } == ["scope>", "before", "body", "after", "<scope", "group cleanup"])
    #expect(!Task.isCancelled)
  }
}

private struct CancellingChildScope: AsyncScopeTrait {
  let trace: OSAllocatedUnfairLock<[String]>

  func provideScope(for context: TraitContext, performing body: AsyncCall.Callback) async throws {
    defer { trace.withLock { $0.append("scope cleanup") } }
    let clock = ContinuousClock()
    let deadline = clock.now + .seconds(5)

    while !trace.withLock({ $0.contains("sibling started") }) && clock.now < deadline {
      try await clock.sleep(for: .milliseconds(1))
    }
    try #require(trace.withLock { $0.contains("sibling started") })
    withUnsafeCurrentTask { $0?.cancel() }
    try Task.checkCancellation()
  }
}

extension ScopeCancellationTests {
  @Test func cancellationInAChildScopeStopsLaterWorkAndUnwindsEnteredAncestors() async throws {
    let trace = OSAllocatedUnfairLock(initialState: [String]())

    try await spec("root") {
      context("workers", .concurrent) {
        it("cancels before entering its lifecycle", CancellingChildScope(trace: trace)) {
          Issue.record("Entered a cancelled scope's body")
        }
        it("finishes its already entered lifecycle") {
          trace.withLock { $0.append("sibling started") }
          let clock = ContinuousClock()
          let deadline = clock.now + .seconds(5)

          while !trace.withLock({ $0.contains("scope cleanup") }) && clock.now < deadline {
            try await clock.sleep(for: .milliseconds(1))
          }
          #expect(trace.withLock { $0.contains("scope cleanup") })
          #expect(!Task.isCancelled)
          trace.withLock { $0.append("sibling finished") }
        }
        afterAll { trace.withLock { $0.append("workers cleanup") } }
      }
      it("does not start after a child cancels") { Issue.record("Started a sibling after cancellation") }
      afterAll { trace.withLock { $0.append("root cleanup") } }
    }

    #expect(trace.withLock { $0 } == ["sibling started", "scope cleanup", "sibling finished", "workers cleanup", "root cleanup"])
    #expect(!Task.isCancelled)
  }
}

private struct CancelOnScopeEntry: SyncScopeTrait, AsyncScopeTrait, SyncMainScopeTrait, AsyncMainScopeTrait {
  let name: String
  let trace: OSAllocatedUnfairLock<[String]>

  private func cancel() { withUnsafeCurrentTask { $0?.cancel() } }
  private func finish() { trace.withLock { $0.append(name) } }

  @DeAsyncRD
  func provideScope(for context: TraitContext, performing body: @Sendable () async throws -> Void) async throws {
    cancel()
    defer { finish() }
    try await body()
  }

  @DeAsyncRD @MainActor
  func provideScope(for context: TraitContext, performingOnMainActor body: @Sendable @MainActor () async throws -> Void) async throws {
    cancel()
    defer { finish() }
    try await body()
  }
}

private struct ScopeCancellationHost: Rundown.Suite {
  func runSync(_ trace: OSAllocatedUnfairLock<[String]>) throws {
    try spec("root") {
      beforeAll { trace.withLock { $0.append("setup") } }
      it("does not enter after scope cancellation", CancelOnScopeEntry(name: "example scope cleanup", trace: trace)) {
        Issue.record("Entered a cancelled body")
      }
      afterAll("scoped", CancelOnScopeEntry(name: "cleanup scope exit", trace: trace)) {
        trace.withLock { $0.append("cleanup") }
      }
    }
  }

  func runAsync(_ trace: OSAllocatedUnfairLock<[String]>) async throws {
    try await spec("root") {
      beforeAll { trace.withLock { $0.append("setup") } }
      it("does not enter after scope cancellation", CancelOnScopeEntry(name: "example scope cleanup", trace: trace)) {
        await Task.yield()
        Issue.record("Entered a cancelled body")
      }
      afterAll("scoped", CancelOnScopeEntry(name: "cleanup scope exit", trace: trace)) {
        trace.withLock { $0.append("cleanup") }
      }
    }
  }
}

private struct MainScopeCancellationHost: Rundown.MainActorSuite {
  @MainActor
  func runSync(_ trace: OSAllocatedUnfairLock<[String]>) throws {
    try spec("root") {
      beforeAll { trace.withLock { $0.append("setup") } }
      it("does not enter after scope cancellation", CancelOnScopeEntry(name: "example scope cleanup", trace: trace)) {
        Issue.record("Entered a cancelled body")
      }
      afterAll("scoped", CancelOnScopeEntry(name: "cleanup scope exit", trace: trace)) {
        trace.withLock { $0.append("cleanup") }
      }
    }
  }

  @MainActor
  func runAsync(_ trace: OSAllocatedUnfairLock<[String]>) async throws {
    try await spec("root") {
      beforeAll { trace.withLock { $0.append("setup") } }
      it("does not enter after scope cancellation", CancelOnScopeEntry(name: "example scope cleanup", trace: trace)) {
        await Task.yield()
        Issue.record("Entered a cancelled body")
      }
      afterAll("scoped", CancelOnScopeEntry(name: "cleanup scope exit", trace: trace)) {
        trace.withLock { $0.append("cleanup") }
      }
    }
  }
}

extension ScopeCancellationTests {
  @Test(arguments: [false, true], [false, true])
  func cancellationBetweenEntryAndBodyIsHandledInEveryFlavor(_ asynchronous: Bool, _ mainActor: Bool) async throws {
    let trace = OSAllocatedUnfairLock(initialState: [String]())
    let caller = Task {
      switch (mainActor, asynchronous) {
        case (true, true): try await MainScopeCancellationHost().runAsync(trace)
        case (true, false): try await MainScopeCancellationHost().runSync(trace)
        case (false, true): try await ScopeCancellationHost().runAsync(trace)
        case (false, false): try ScopeCancellationHost().runSync(trace)
      }
    }

    try await caller.value
    #expect(trace.withLock { $0 } == ["setup", "example scope cleanup", "cleanup", "cleanup scope exit"])
    #expect(!Task.isCancelled)
  }
}
