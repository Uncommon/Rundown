import RundownSwiftTesting
import Testing

private final class ImportedConditionFailure: Error {}

private extension Testing.Trait where Self == Testing.ConditionTrait {
  static func requiresAvailableService(_ available: Bool) -> Self {
    .enabled(if: available, "Service required")
  }
}

private struct SharedServiceCondition: Rundown.SyncConditionTrait, Rundown.MetadataTrait,
                                       Testing.TestTrait, Testing.SuiteTrait {
  let available: Bool

  var traitMetadata: Rundown.TraitMetadata { .init(comments: ["Shared service condition"]) }

  func evaluateSynchronously() -> Bool { available }

  func prepare(for test: Testing.Test) async throws {
    try await Testing.ConditionTrait.enabled(if: evaluateSynchronously()).prepare(for: test)
  }
}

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

  @Test(arguments: [false, true])
  func prebuiltSynchronousFactoriesKeepTheirResultsThroughNativeExistentials(_ available: Bool) async throws {
    let enabled = Testing.ConditionTrait.enabled(if: available, "Service available")
    let disabled = Testing.ConditionTrait.disabled(if: available, "Service unavailable")
    let conditions: [any Rundown.AsyncConditionTrait] = [enabled, disabled]
    let enabledResult = try await conditions[0].evaluate()
    let disabledResult = try await conditions[1].evaluate()

    #expect(enabledResult == available)
    #expect(disabledResult == !available)
    for condition in conditions {
      #expect(!(condition is any Rundown.SyncConditionTrait))
    }
  }

  @Test(arguments: [false, true])
  func asynchronousFactoriesKeepTheirResultsThroughNativeExistentials(_ available: Bool) async throws {
    let enabled = Testing.ConditionTrait.enabled {
      await Task.yield()
      return available
    }
    let disabled = Testing.ConditionTrait.disabled {
      await Task.yield()
      return available
    }
    let conditions: [any Rundown.AsyncConditionTrait] = [enabled, disabled]
    let enabledResult = try await conditions[0].evaluate()
    let disabledResult = try await conditions[1].evaluate()

    #expect(enabledResult == available)
    #expect(disabledResult == !available)
    for condition in conditions {
      #expect(!(condition is any Rundown.SyncConditionTrait))
    }
  }

  @Test func unconditionalDisablingRemainsFalseAndAsyncOnly() async throws {
    let conditions: [any Rundown.AsyncConditionTrait] = [Testing.ConditionTrait.disabled(),
                                                       Testing.ConditionTrait.disabled("Maintenance")]

    for condition in conditions {
      let enabled = try await condition.evaluate()

      #expect(!enabled)
      #expect(!(condition is any Rundown.SyncConditionTrait))
    }
  }

  @Test func synchronousAndAsynchronousFactoriesPreserveTheOriginalThrownError() async {
    let failure = ImportedConditionFailure()
    let fail: @Sendable () throws -> Bool = { throw failure }
    let enabled = Testing.ConditionTrait.enabled(if: try fail())
    let disabled = Testing.ConditionTrait.disabled(if: try fail())
    let asynchronousEnabled = Testing.ConditionTrait.enabled {
      await Task.yield()
      throw failure
    }
    let asynchronousDisabled = Testing.ConditionTrait.disabled {
      await Task.yield()
      throw failure
    }
    let conditions: [any Rundown.AsyncConditionTrait] = [enabled, disabled, asynchronousEnabled, asynchronousDisabled]

    for condition in conditions {
      do {
        _ = try await condition.evaluate()
        Issue.record("Expected the original predicate error")
      }
      catch {
        #expect((error as? ImportedConditionFailure) === failure)
      }
    }
  }

  @Test(Testing.ConditionTrait.requiresAvailableService(true), arguments: [false, true])
  func customFactoriesReuseConcreteValuesAndMetadata(_ available: Bool) async throws {
    let value = Testing.ConditionTrait.requiresAvailableService(available)
    let native: any Rundown.AsyncConditionTrait = value
    let metadata: any Rundown.MetadataTrait = value
    let testing: any Testing.TestTrait = value
    let enabled = try await native.evaluate()

    #expect(enabled == available)
    #expect(metadata.traitMetadata.comments == ["Service required"])
    #expect(metadata.traitMetadata.comments == testing.comments.map(\.rawValue))
    #expect(!(native is any Rundown.SyncConditionTrait))
  }

  @Test(SharedServiceCondition(available: true), arguments: [false, true])
  func dualConformersShareEvaluationAndKeepFrameworkMetadataIndependent(_ available: Bool) async throws {
    let value = SharedServiceCondition(available: available)
    let native: any Rundown.SyncConditionTrait = value
    let asynchronous: any Rundown.AsyncConditionTrait = value
    let testing: any Testing.TestTrait = value
    let testingSuite: any Testing.SuiteTrait = value
    let synchronousResult = try native.evaluateSynchronously()
    let asynchronousResult = try await asynchronous.evaluate()

    #expect(synchronousResult == available)
    #expect(asynchronousResult == available)
    #expect(value.traitMetadata.comments == ["Shared service condition"])
    #expect(testing.comments.isEmpty)
    #expect(testingSuite.comments.isEmpty)
  }
}
