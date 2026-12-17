// An external client of Rundown alone, with no integration or fixture imports.
import Rundown

extension SpecTag {
  @SpecTag static var fast: Self
}

struct CoreOnlyCondition: SyncConditionTrait, MetadataTrait {
  var traitMetadata: TraitMetadata {
    .init(comments: ["Service available"],
          sourceLocation: .init(fileID: #fileID, filePath: #filePath, line: #line, column: #column))
  }

  func evaluateSynchronously() -> Bool { true }
}

struct CoreOnlyScope: SyncScopeTrait, AsyncScopeTrait, SyncMainScopeTrait, AsyncMainScopeTrait {
  private func inspect(_ context: TraitContext) {
    let _: [String] = context.path
    let _: String = context.name
    let _: DeclarationLocation? = context.declarationLocation

    switch context.kind {
      case .group, .example, .hook: break
    }
  }

  func provideScope(for context: TraitContext, performing body: SyncCall.Callback) throws {
    inspect(context)
    try body()
  }

  func provideScope(for context: TraitContext, performing body: AsyncCall.Callback) async throws {
    inspect(context)
    try await body()
  }

  @MainActor
  func provideScope(for context: TraitContext, performingOnMainActor body: SyncMainCall.Callback) throws {
    inspect(context)
    try body()
  }

  @MainActor
  func provideScope(for context: TraitContext, performingOnMainActor body: AsyncMainCall.Callback) async throws {
    inspect(context)
    try await body()
  }
}

func coreOnlySynchronousGroup() -> ExampleGroup<SyncCall> {
  let scope: any ScopeTrait = CoreOnlyScope()

  return describe("core sync", scope, .enabled(if: true)) {
    beforeEach("service", CoreOnlyCondition()) {}
    it("accepts native condition shorthand", .enabled(if: true), .tags(.fast)) {}
    afterEach("cleanup", .disabled(if: false)) {}
  }
}

func coreOnlyAsynchronousGroup() -> ExampleGroup<AsyncCall> {
  describe("core async", CoreOnlyScope(), .enabled { true }) {
    beforeEach("service", CoreOnlyCondition()) { await Task.yield() }
    it("accepts asynchronous native conditions", .enabled { true }) { await Task.yield() }
    afterEach("cleanup", .disabled { false }) { await Task.yield() }
  }
}

func runCoreOnlyGroups() async throws {
  let condition: any AsyncConditionTrait = CoreOnlyCondition()
  let tags: [any SpecTagConvertible] = [SpecTag.fast]

  _ = try await condition.evaluate()
  try coreOnlySynchronousGroup().includingTags([.fast]).run()
  try coreOnlySynchronousGroup().includingTags(tags).run()
  try await coreOnlyAsynchronousGroup().run()
}
