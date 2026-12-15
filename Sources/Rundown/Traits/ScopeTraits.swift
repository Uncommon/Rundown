/// Wraps an element's complete synchronous lifecycle.
///
/// Conditions are checked before scope entry. Scopes enter in the order their
/// traits are listed on the element and exit in reverse order. Listing the
/// same trait value twice creates two nested scopes.
/// A group scope enters once around its lifecycle and descendants. A hook
/// scope enters for each invocation, including the inner callback of an
/// around hook.
public protocol SyncScopeTrait: Trait {
  /// Runs the element's lifecycle inside this trait's scope.
  ///
  /// Rundown uses this method for synchronous execution of nonisolated elements.
  /// Implement other scope protocols to support additional execution flavors.
  ///
  /// Rundown reports a `ScopeBodyCallError` for a missing or repeated call.
  /// A repeated call throws before running the lifecycle again, even if the
  /// scope subsequently catches that error.
  ///
  /// - Parameters:
  ///   - context: The element being wrapped and its execution path.
  ///   - body: The element's lifecycle. Invoke exactly once, or throw without
  ///     invoking it if scope entry fails.
  /// - Throws: Errors from scope entry or exit, or errors propagated from `body`.
  func provideScope(for context: TraitContext, performing body: SyncCall.Callback) throws
}

/// Wraps an element's complete asynchronous lifecycle.
/// Uses the same boundaries, ordering, and callback contract as `SyncScopeTrait`.
public protocol AsyncScopeTrait: Trait {
  func provideScope(for context: TraitContext, performing body: AsyncCall.Callback) async throws
}

/// Wraps a main-actor element's complete synchronous lifecycle.
/// Uses the same boundaries, ordering, and callback contract as `SyncScopeTrait`.
public protocol SyncMainScopeTrait: Trait {
  @MainActor
  func provideScope(for context: TraitContext, performingOnMainActor body: SyncMainCall.Callback) throws
}

/// Wraps a main-actor element's complete asynchronous lifecycle.
/// Uses the same boundaries, ordering, and callback contract as `SyncScopeTrait`.
public protocol AsyncMainScopeTrait: Trait {
  @MainActor
  func provideScope(for context: TraitContext, performingOnMainActor body: AsyncMainCall.Callback) async throws
}
