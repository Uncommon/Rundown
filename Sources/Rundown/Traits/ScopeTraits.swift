/// A trait that wraps an element's complete lifecycle.
///
/// Conditions are checked before scope entry. Scopes enter in the order their
/// traits are listed on the element and exit in reverse order. Listing the
/// same trait value twice creates two nested scopes.
/// When attached to a group, a scope trait wraps its lifecycle and descendants
/// once. When attached to a hook, it wraps each invocation of that hook,
/// including the inner callback of an around hook.
///
/// A scope invokes its body exactly once, or throws without invoking it if
/// entry fails. Rundown reports a `ScopeBodyCallError` for a missing or repeated
/// call. A repeated call throws before running the lifecycle again, even if
/// the scope subsequently catches that error.
///
/// Implement one or more of the execution-specific scope protocols to support
/// the run's sync/async mode and the element's actor isolation. Rundown rejects
/// scopes without a matching conformance before setup.
public protocol ScopeTrait: Trait {}

/// Wraps a nonisolated element's complete synchronous lifecycle.
public protocol SyncScopeTrait: ScopeTrait {
  /// Runs the element's lifecycle inside this trait's synchronous scope.
  ///
  /// - Parameters:
  ///   - context: The element being wrapped and its execution path.
  ///   - body: The element's complete lifecycle.
  /// - Throws: Errors from scope entry or exit, or errors propagated from `body`.
  func provideScope(for context: TraitContext, performing body: SyncCall.Callback) throws
}

/// Wraps a nonisolated element's complete asynchronous lifecycle.
public protocol AsyncScopeTrait: ScopeTrait {
  /// Runs the element's lifecycle inside this trait's asynchronous scope.
  ///
  /// - Parameters:
  ///   - context: The element being wrapped and its execution path.
  ///   - body: The element's complete lifecycle.
  /// - Throws: Errors from scope entry or exit, or errors propagated from `body`.
  func provideScope(for context: TraitContext, performing body: AsyncCall.Callback) async throws
}

/// Wraps a main-actor element's complete synchronous lifecycle.
public protocol SyncMainScopeTrait: ScopeTrait {
  /// Runs the element's lifecycle inside this trait's synchronous main-actor scope.
  ///
  /// - Parameters:
  ///   - context: The element being wrapped and its execution path.
  ///   - body: The element's complete lifecycle.
  /// - Throws: Errors from scope entry or exit, or errors propagated from `body`.
  @MainActor
  func provideScope(for context: TraitContext, performingOnMainActor body: SyncMainCall.Callback) throws
}

/// Wraps a main-actor element's complete asynchronous lifecycle.
public protocol AsyncMainScopeTrait: ScopeTrait {
  /// Runs the element's lifecycle inside this trait's asynchronous main-actor scope.
  ///
  /// - Parameters:
  ///   - context: The element being wrapped and its execution path.
  ///   - body: The element's complete lifecycle.
  /// - Throws: Errors from scope entry or exit, or errors propagated from `body`.
  @MainActor
  func provideScope(for context: TraitContext, performingOnMainActor body: AsyncMainCall.Callback) async throws
}
