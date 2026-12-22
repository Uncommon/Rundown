// A separate client of Rundown's public Swift Testing integration.
import Rundown
import RundownSwiftTesting
import Testing

private extension SpecTag {
  @SpecTag static var externalScope: Self
}

private extension Tag {
  @Tag static var externalHost: Self
}

extension Testing.Trait where Self == Testing.ConditionTrait {
  static var requiresExternalService: Self {
    .enabled(if: true, "External service available")
  }
}

struct SharedCondition: Rundown.SyncConditionTrait, Rundown.MetadataTrait,
                              Testing.TestTrait, Testing.SuiteTrait {
  var traitMetadata: Rundown.TraitMetadata {
    .init(comments: ["public metadata"],
          sourceLocation: .init(fileID: #fileID, filePath: #filePath, line: #line, column: #column))
  }

  func evaluateSynchronously() throws -> Bool { true }
}

private enum ScopeContext {
  @TaskLocal static var active = false

  static func withBinding(performing body: @Sendable () async throws -> Void) async throws {
    try await $active.withValue(true) { try await body() }
  }
}

struct SharedScope: Rundown.AsyncScopeTrait, Testing.TestTrait, Testing.SuiteTrait, Testing.TestScoping {
  func provideScope(for context: Rundown.TraitContext, performing body: Rundown.AsyncCall.Callback) async throws {
    try await ScopeContext.withBinding(performing: body)
  }

  func provideScope(for test: Testing.Test, testCase: Testing.Test.Case?,
                    performing body: @Sendable () async throws -> Void) async throws {
    try await ScopeContext.withBinding(performing: body)
  }
}

@Test(.tags(.externalHost), SharedScope())
func sharesScopeHelperWithRundownTraits() async throws {
  let scope: any Rundown.ScopeTrait = SharedScope()
  let testingTags: Testing.Tag.List = .tags(.externalHost, .externalHost)
  let metadata: any Rundown.MetadataTrait = testingTags
  let _: SpecTag = .init(Tag.externalHost)
  let group: ExampleGroup<AsyncCall> = describe("external scope", scope, metadata) {
    aroundEach { run in try await ScopeContext.withBinding(performing: run) }
    it("uses the common binding", .tags(SpecTag.externalScope, Tag.externalHost)) { #expect(ScopeContext.active) }
  }

  try await group.withTagFilter([SpecTag.externalScope, Tag.externalHost]).run()
}

func conditionCapabilities() async throws {
  let rundownCondition: any Rundown.AsyncConditionTrait = SharedCondition()
  _ = try await rundownCondition.evaluate()
  let testing: any Testing.TestTrait = SharedCondition()
  _ = testing.comments
}

func swiftTestingCondition() async throws {
  let value = Testing.ConditionTrait.enabled(if: true)
  let condition: any Rundown.AsyncConditionTrait = value

  _ = try await condition.evaluate()
  _ = value.traitMetadata.sourceLocation
}

func rundownConditionFactories() async throws {
  let traits: [any Rundown.Trait] = [.enabled(if: true, "service available"),
                                    .disabled(if: false, "service unavailable"),
                                    .disabled("maintenance"),
                                    .enabled("async service check") { true },
                                    .disabled("async maintenance check") { false }]

  for trait in traits {
    let condition = trait as! any Rundown.AsyncConditionTrait
    let metadata = trait as! any Rundown.MetadataTrait

    _ = try await condition.evaluate()
    _ = metadata.traitMetadata.sourceLocation
  }
}

@Test(.enabled(if: true))
func preservesHostFactoryLookup() {}

@Test(.disabled("Maintenance"))
func preservesDisabledHostFactoryLookup() {}

func mixedConditionGroup() -> ExampleGroup<AsyncCall> {
  describe("external client", .enabled(if: true), Testing.ConditionTrait.requiresExternalService) {
    beforeAll("service", .enabled { true }) { await Task.yield() }
    aroundEach("wrapper", Testing.ConditionTrait.disabled(if: false)) { run in try await run() }
    it("accepts Rundown, Swift Testing, and shared conditions", .enabled(if: true),
       Testing.ConditionTrait.enabled(if: true), SharedCondition()) { await Task.yield() }
    it("accepts prebuilt disabled conditions", Testing.ConditionTrait.disabled("Maintenance")) {}
    afterAll("cleanup", .disabled { false }) { await Task.yield() }
  }
}

func synchronousMixedConditionGroup() -> ExampleGroup<SyncCall> {
  describe("global sync", .enabled(if: true), Testing.ConditionTrait.requiresExternalService) {
    aroundEach(.enabled(if: true)) { run in try run() }
    beforeEach("setup", .disabled(if: false)) {}
    it("accepts Swift Testing and shared conditions", Testing.ConditionTrait.requiresExternalService,
       SharedCondition()) {}
    afterEach("cleanup", .enabled(if: true)) {}
  }
}

private final class MutableControl {
  var count = 0
}

struct MainActorClient: MainActorDSL {
  func synchronousGroup() -> ExampleGroup<SyncMainCall> {
    let control = MutableControl()

    return describe("main sync", .enabled(if: true), Testing.ConditionTrait.requiresExternalService) {
      aroundEach(.enabled(if: true)) { run in try run() }
      beforeEach("setup", .enabled(if: true)) { control.count += 1 }
      it("keeps actor-local captures", .enabled(if: true)) { control.count += 1 }
      afterEach("cleanup", .enabled(if: true)) { control.count += 1 }
    }
  }

  func asynchronousGroup() -> ExampleGroup<AsyncMainCall> {
    let control = MutableControl()

    return describe("main async", .enabled { true }, Testing.ConditionTrait.requiresExternalService) {
      aroundEach(.enabled { true }) { run in try await run() }
      beforeEach("setup", .enabled { true }) { control.count += 1 }
      it("keeps actor-local captures", .enabled { true }) {
        await Task.yield()
        control.count += 1
      }
      afterEach("cleanup", .enabled { true }) { control.count += 1 }
    }
  }
}

@Suite(.rundownPaths)
struct HostedClient: Rundown.Suite {
  func synchronousSpec() throws {
    try spec {
      it("accepts Rundown and Swift Testing conditions", .enabled(if: true), Testing.ConditionTrait.requiresExternalService) {}
    }
  }

  @Test(.enabled(if: true))
  func runsMixedConditionsInsideAnUnchangedHostTest() async throws {
    try await spec("host") { mixedConditionGroup() }
  }
}

struct MainActorHostedClient: Rundown.MainActorSuite {
  func synchronousSpec() throws {
    try spec {
      it("accepts main-actor traits", .enabled(if: true), Testing.ConditionTrait.requiresExternalService) {}
    }
  }

  func asynchronousSpec() async throws {
    try await spec {
      it("accepts main-actor traits", .enabled { true }, SharedCondition()) { await Task.yield() }
    }
  }
}
