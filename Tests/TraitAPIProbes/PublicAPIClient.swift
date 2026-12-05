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
