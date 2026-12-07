/// The result of evaluating a selected target's conditions.
enum ConditionGate: Sendable {
  case enabled
  case disabled(TraitMetadata)
  case failed(any Error, sourceLocation: DeclarationLocation?)
}

extension ExampleNode {
  /// Selection is already resolved. Keep original values, order, and duplicates;
  /// ancestor gates and hook conditions are handled at their own boundaries.
  var conditions: [any AsyncConditionTrait] {
    guard isSelected
    else { return [] }
    return traits.compactMap { $0 as? any AsyncConditionTrait }
  }

  @DeAsyncRD
  func conditionGate() async -> ConditionGate {
    for condition in conditions {
      do {
        if try await !evaluate(condition: condition) {
          return .disabled((condition as? any MetadataTrait)?.traitMetadata ?? .init())
        }
      }
      catch { return .failed(error, sourceLocation: (condition as? any MetadataTrait)?.traitMetadata.sourceLocation) }
    }
    return .enabled
  }
}

private func evaluate(condition: any AsyncConditionTrait) async throws -> Bool {
  try await condition.evaluate()
}

private func evaluate(condition: any AsyncConditionTrait) throws -> Bool {
  guard let condition = condition as? any SyncConditionTrait
  else { throw UnexpectedAsyncError() }
  return try condition.evaluateSynchronously()
}
