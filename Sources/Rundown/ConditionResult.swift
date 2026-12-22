/// The result of checking an element's condition traits.
enum ConditionResult: Sendable {
  case enabled
  /// Metadata for the first condition that returned false.
  case disabled(TraitMetadata)
  /// The first thrown error and its condition's source location, if provided.
  case failed(any Error, sourceLocation: DeclarationLocation?)
}

extension ExampleNode {
  /// Condition traits attached directly to this node, in declaration order,
  /// including duplicates. Empty when selection leaves the node omitted.
  var conditions: [any AsyncConditionTrait] {
    guard isSelected
    else { return [] }
    return traits.compactMap { $0 as? any AsyncConditionTrait }
  }

  /// Evaluates this node's conditions in order, stopping at the first false
  /// result or thrown error. Returns `.enabled` if all pass or there are none.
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

  /// Finds the first node with an async-only condition in the structurally selected subtree.
  /// Searches this node, its hooks, and its descendants without evaluating predicates.
  /// Ignores hooks of groups with no selected children.
  ///
  /// - returns: the element as `node`, its enclosing groups in outermost-first order
  ///            as `ancestors`, and the condition's optional `sourceLocation`, or `nil` if
  ///            no async-only condition is found.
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
        if let condition = hook.firstAsyncOnlyCondition(under: ancestors) { return condition }
      }
    }
    for child in selectedChildren {
      if let condition = child.firstAsyncOnlyCondition(under: ancestors) { return condition }
    }
    return nil
  }
}

/// Overloaded evaluate() used in evaluateConditions() - async version
private func evaluate(condition: any AsyncConditionTrait) async throws -> Bool {
  try await condition.evaluate()
}

/// Overloaded evaluate() used in evaluateConditions() - sync version
private func evaluate(condition: any AsyncConditionTrait) throws -> Bool {
  guard let condition = condition as? any SyncConditionTrait
  else { throw UnexpectedAsyncError() }
  return try condition.evaluateSynchronously()
}
