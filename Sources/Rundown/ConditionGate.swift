/// One condition occurrence in a selected element's original trait list.
/// Entries retain the original values, including duplicates.
struct ConditionDeclaration: Sendable {
  let condition: any AsyncConditionTrait

  var metadata: TraitMetadata? { (condition as? any MetadataTrait)?.traitMetadata }

  func evaluate() async throws -> Bool {
    try await condition.evaluate()
  }

  func evaluate() throws -> Bool {
    guard let condition = condition as? any SyncConditionTrait
    else { throw UnexpectedAsyncError() }
    return try condition.evaluateSynchronously()
  }
}

/// Retains the responsible declaration for later disabled/failure attribution.
enum ConditionGate: Sendable {
  case enabled
  case disabled(ConditionDeclaration)
  case failed(ConditionDeclaration, any Error)
}

extension ExampleNode {
  /// Selection is already resolved. Ancestor gates are checked at their own
  /// boundaries, and hook conditions are integrated separately.
  var conditionDeclarations: [ConditionDeclaration] {
    guard isSelected, isGroup || isExample
    else { return [] }
    return traits.compactMap { trait in
      (trait as? any AsyncConditionTrait).map { .init(condition: $0) }
    }
  }

  @DeAsyncRD
  func conditionGate() async -> ConditionGate {
    for declaration in conditionDeclarations {
      do {
        if try await !declaration.evaluate() { return .disabled(declaration) }
      }
      catch { return .failed(declaration, error) }
    }
    return .enabled
  }
}
