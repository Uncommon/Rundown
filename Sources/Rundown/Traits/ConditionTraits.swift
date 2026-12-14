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
  /// Returns whether the attached element can run. A false group result also
  /// omits its descendants; a false hook result omits only that hook.
  /// A thrown error is a failure rather than a disabled result.
  /// Available reasons and locations are logged when an element is disabled.
  func evaluate() async throws -> Bool
}

/// A condition that also supports synchronous execution.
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
