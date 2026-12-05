/// A condition whose evaluation may suspend.
///
/// It is expected that the condition's result will be constant for the duration
/// of a testing run, and the result may be cached.
public protocol AsyncConditionTrait: Trait {
  /// Returns whether the attached element can run. A false result disables only
  /// that target; a thrown error is a failure rather than a disabled result.
  /// A group decision gates its subtree; disabling a hook omits only that hook.
  func evaluate() async throws -> Bool
}

/// A condition that also supports synchronous execution.
///
/// The separate witness keeps async-only conditions from acquiring synchronous
/// support accidentally. The async default calls the synchronous evaluator.
/// Custom implementations of both methods must agree on the result within a run.
public protocol SyncConditionTrait: AsyncConditionTrait {
  /// Evaluates the condition without suspending, with the same result and error
  /// semantics as `evaluate()`.
  func evaluateSynchronously() throws -> Bool
}

public extension SyncConditionTrait {
  func evaluate() async throws -> Bool {
    try evaluateSynchronously()
  }
}
