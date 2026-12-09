import RundownSwiftTesting
import Testing

struct ConditionTraitTests {
  @Test func existingEvaluatorSuppliesTheRundownWitnessWithoutSynchronousSupport() async throws {
    let value = Testing.ConditionTrait.enabled(if: true)
    let condition: any Rundown.AsyncConditionTrait = value
    let enabled = try await condition.evaluate()
    let trait: any Rundown.Trait = value

    #expect(enabled)
    #expect(!(trait is any Rundown.SyncConditionTrait))
  }

  @Test func metadataPreservesCommentsAndAllSourceLocationComponents() {
    let value = Testing.ConditionTrait.enabled(if: true, "Service available",
                                               sourceLocation: .init(fileID: #fileID, filePath: #filePath,
                                                                     line: 41, column: 7))
    let trait: any Rundown.MetadataTrait = value
    let metadata = trait.traitMetadata

    #expect(value.comments.map(\.rawValue) == ["Service available"])
    #expect(metadata.comments == ["Service available"])
    #expect(metadata.sourceLocation?.fileID == #fileID)
    #expect(metadata.sourceLocation?.filePath == #filePath)
    #expect(metadata.sourceLocation?.line == 41)
    #expect(metadata.sourceLocation?.column == 7)
  }
}
