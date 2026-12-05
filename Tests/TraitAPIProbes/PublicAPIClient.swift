// An external client of the implemented T1 surface. No @testable import or
// fixture-core types: these conformances use the actual Rundown declarations.
import Rundown
import Testing

struct PublicSharedCondition: Rundown.SyncConditionTrait, Rundown.MetadataTrait,
                              Testing.TestTrait, Testing.SuiteTrait {
  var traitMetadata: Rundown.TraitMetadata {
    .init(comments: ["public metadata"],
          sourceLocation: .init(fileID: #fileID, filePath: #filePath, line: #line, column: #column))
  }

  func evaluateSynchronously() throws -> Bool { true }
}

func publicConditionValues() async throws {
  let native: any Rundown.AsyncConditionTrait = PublicSharedCondition()
  _ = try await native.evaluate()
  let testing: any Testing.TestTrait = PublicSharedCondition()
  _ = testing.comments
}
