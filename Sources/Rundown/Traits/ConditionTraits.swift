/// A condition whose evaluation may suspend.
///
/// The condition's result is expected to remain constant throughout a testing
/// run. Rundown may evaluate a condition multiple times or concurrently;
/// evaluation count and timing are unspecified.
///
/// Synchronous runs reject selected conditions that do not also conform to
/// `SyncConditionTrait` before evaluating predicates or starting setup.
///
/// Evaluation should not perform setup or mutate test state.
public protocol AsyncConditionTrait: Trait {
  /// Returns whether the attached element can run. A false result disables only
  /// that target; a thrown error is a failure rather than a disabled result.
  /// A group decision gates its subtree; disabling a hook omits only that hook.
  /// Available reasons and locations are logged when an element is disabled.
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
