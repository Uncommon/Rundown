// An external client of the implemented public API. No @testable import or
// fixture-core types: these conformances use the actual Rundown declarations.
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

struct PublicSharedCondition: Rundown.SyncConditionTrait, Rundown.MetadataTrait,
                              Testing.TestTrait, Testing.SuiteTrait {
  var traitMetadata: Rundown.TraitMetadata {
    .init(comments: ["public metadata"],
          sourceLocation: .init(fileID: #fileID, filePath: #filePath, line: #line, column: #column))
  }

  func evaluateSynchronously() throws -> Bool { true }
}

private enum PublicScopeContext {
  @TaskLocal static var active = false

  static func withBinding(performing body: @Sendable () async throws -> Void) async throws {
    try await $active.withValue(true) { try await body() }
  }
}

struct PublicSharedScope: Rundown.AsyncScopeTrait, Testing.TestTrait, Testing.SuiteTrait, Testing.TestScoping {
  func provideScope(for context: Rundown.TraitContext, performing body: Rundown.AsyncCall.Callback) async throws {
    try await PublicScopeContext.withBinding(performing: body)
  }

  func provideScope(for test: Testing.Test, testCase: Testing.Test.Case?,
                    performing body: @Sendable () async throws -> Void) async throws {
    try await PublicScopeContext.withBinding(performing: body)
  }
}

@Test(.tags(.externalHost), PublicSharedScope())
func sharesScopeHelperWithNativeRundownTraits() async throws {
  let scope: any Rundown.ScopeTrait = PublicSharedScope()
  let imported: Testing.Tag.List = .tags(.externalHost, .externalHost)
  let metadata: any Rundown.MetadataTrait = imported
  let _: SpecTag = .init(Tag.externalHost)
  let group: ExampleGroup<AsyncCall> = describe("external scope", scope, metadata) {
    aroundEach { run in try await PublicScopeContext.withBinding(performing: run) }
    it("uses the common binding", .tags(SpecTag.externalScope, Tag.externalHost)) { #expect(PublicScopeContext.active) }
  }

  try await group.includingTags([SpecTag.externalScope, Tag.externalHost]).run()
}

func publicConditionValues() async throws {
  let native: any Rundown.AsyncConditionTrait = PublicSharedCondition()
  _ = try await native.evaluate()
  let testing: any Testing.TestTrait = PublicSharedCondition()
  _ = testing.comments
}

func publicImportedCondition() async throws {
  let value = Testing.ConditionTrait.enabled(if: true)
  let condition: any Rundown.AsyncConditionTrait = value

  _ = try await condition.evaluate()
  _ = value.traitMetadata.sourceLocation
}

func publicNativeFactories() async throws {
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

func publicMixedConditionGroup() -> ExampleGroup<AsyncCall> {
  describe("external client", .enabled(if: true), Testing.ConditionTrait.requiresExternalService) {
    beforeAll("service", .enabled { true }) { await Task.yield() }
    aroundEach("wrapper", Testing.ConditionTrait.disabled(if: false)) { run in try await run() }
    it("accepts native and concrete imported conditions", .enabled(if: true),
       Testing.ConditionTrait.enabled(if: true), PublicSharedCondition()) { await Task.yield() }
    it("accepts prebuilt disabled conditions", Testing.ConditionTrait.disabled("Maintenance")) {}
    afterAll("cleanup", .disabled { false }) { await Task.yield() }
  }
}

@Suite(.rundownPaths)
struct PublicHostedClient: Rundown.Suite {
  @Test(.enabled(if: true))
  func runsMixedConditionsInsideAnUnchangedHostTest() async throws {
    try await spec("host") { publicMixedConditionGroup() }
  }
}
