// An external client of Rundown alone, with no integration or fixture imports.
import Rundown

struct CoreOnlyCondition: SyncConditionTrait, MetadataTrait {
  var traitMetadata: TraitMetadata {
    .init(comments: ["Service available"],
          sourceLocation: .init(fileID: #fileID, filePath: #filePath, line: #line, column: #column))
  }

  func evaluateSynchronously() -> Bool { true }
}

func coreOnlySynchronousGroup() -> ExampleGroup<SyncCall> {
  describe("core sync", .enabled(if: true)) {
    beforeEach("service", CoreOnlyCondition()) {}
    it("accepts native condition shorthand", .enabled(if: true)) {}
    afterEach("cleanup", .disabled(if: false)) {}
  }
}

func coreOnlyAsynchronousGroup() -> ExampleGroup<AsyncCall> {
  describe("core async", .enabled { true }) {
    beforeEach("service", CoreOnlyCondition()) { await Task.yield() }
    it("accepts asynchronous native conditions", .enabled { true }) { await Task.yield() }
    afterEach("cleanup", .disabled { false }) { await Task.yield() }
  }
}

func runCoreOnlyGroups() async throws {
  let condition: any AsyncConditionTrait = CoreOnlyCondition()

  _ = try await condition.evaluate()
  try coreOnlySynchronousGroup().run()
  try await coreOnlyAsynchronousGroup().run()
}
