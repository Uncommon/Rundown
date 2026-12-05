/// A condition whose evaluation may suspend. Return false to disable the
/// attached test element. Thrown exceptions will be treated as failures.
public protocol AsyncConditionTrait: Trait {
  func evaluate() async throws -> Bool
}

/// A condition that also supports synchronous execution.
///
/// The separate witness keeps async-only conditions from acquiring synchronous
/// support accidentally. The async default calls the synchronous evaluator.
public protocol SyncConditionTrait: AsyncConditionTrait {
  func evaluateSynchronously() throws -> Bool
}

public extension SyncConditionTrait {
  func evaluate() async throws -> Bool {
    try evaluateSynchronously()
  }
}
