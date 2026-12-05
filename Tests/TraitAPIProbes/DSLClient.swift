import Rundown
import RundownSwiftTesting
import Testing
import TraitProbeCore
import TraitProbeIntegration
import TraitProbeDSLIntegration

func globalSyncGroup() -> ExampleGroup<SyncCall> {
  describe("global sync", .enabled(if: true, "service available"), Testing.ConditionTrait.requiresService) {
    aroundEach(.enabled(if: true)) { inner in try inner() }
    beforeEach("setup", .disabled(if: false, "setup unavailable")) {}
    it("accepts existing condition values", Testing.ConditionTrait.requiresService, SharedCondition()) {}
    afterEach("cleanup", .enabled(if: true)) {}
  }
}

func globalAsyncGroup() -> ExampleGroup<AsyncCall> {
  describe("global async", .enabled { true }, Testing.ConditionTrait.requiresService) {
    aroundEach(.enabled { true }) { inner in
      try await SharedScope().provideScope(performing: inner)
    }
    beforeEach("setup", .enabled { true }) { await Task.yield() }
    it("accepts native shorthand", .enabled(if: true), SharedCondition()) { await Task.yield() }
    afterEach("cleanup", .disabled("cleanup unavailable") { false }) { await Task.yield() }
  }
}

private final class LocalControl {
  var count = 0
}

struct MainClient: MainActorSuite {
  func syncGroup() -> ExampleGroup<SyncMainCall> {
    let control = LocalControl()
    return describe("main sync", .enabled(if: true), Testing.ConditionTrait.requiresService) {
      aroundEach(.enabled(if: true)) { inner in try inner() }
      beforeEach("setup", .enabled(if: true)) { control.count += 1 }
      it("keeps actor-local captures", .enabled(if: true)) { control.count += 1 }
      afterEach("cleanup", .enabled(if: true)) { control.count += 1 }
    }
  }

  func asyncGroup() -> ExampleGroup<AsyncMainCall> {
    let control = LocalControl()
    return describe("main async", .enabled { true }, Testing.ConditionTrait.requiresService) {
      aroundEach(.enabled { true }) { inner in try await inner() }
      beforeEach("setup", .enabled { true }) { control.count += 1 }
      it("keeps actor-local captures", .enabled { true }) {
        await Task.yield()
        control.count += 1
      }
      afterEach("cleanup", .enabled { true }) { control.count += 1 }
    }
  }
}

struct HostedClient: SwiftTestingSuite {
  func syncSpec() throws {
    try spec {
      it("accepts native and imported values", .enabled(if: true), Testing.ConditionTrait.requiresService) {}
    }
  }

  func asyncSpec() async throws {
    try await spec {
      it("accepts shared traits", .enabled { true }, SharedCondition()) { await Task.yield() }
    }
  }
}

struct MainHostedClient: MainActorSwiftTestingSuite {
  func syncSpec() throws {
    try spec {
      it("accepts main-actor traits", .enabled(if: true), Testing.ConditionTrait.requiresService) {}
    }
  }

  func asyncSpec() async throws {
    try await spec {
      it("accepts main-actor traits", .enabled { true }, SharedCondition()) { await Task.yield() }
    }
  }
}
