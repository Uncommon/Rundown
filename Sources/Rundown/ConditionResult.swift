/// The result of evaluating a selected target's conditions.
enum ConditionResult: Sendable {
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
  func evaluateConditions() async -> ConditionResult {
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

  /// Inspect capabilities, not predicate results. Disabled gates cannot conceal
  /// an incompatible selected descendant or cleanup hook.
  func firstAsyncOnlyCondition(under ancestors: [ExampleNode] = [])
    -> (node: ExampleNode, ancestors: [ExampleNode], sourceLocation: DeclarationLocation?)? {
    guard isSelected
    else { return nil }
    for condition in conditions where !(condition is any SyncConditionTrait) {
      return (self, ancestors, (condition as? any MetadataTrait)?.traitMetadata.sourceLocation)
    }
    guard isGroup, !selectedChildren.isEmpty
    else { return nil }

    let ancestors = ancestors + [self]

    for kind in HookKind.allCases {
      for hook in selectedHooks(kind) {
        if let conflict = hook.firstAsyncOnlyCondition(under: ancestors) { return conflict }
      }
    }
    for child in selectedChildren {
      if let conflict = child.firstAsyncOnlyCondition(under: ancestors) { return conflict }
    }
    return nil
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
