/// Wraps an element's complete synchronous lifecycle.
///
/// Conditions are checked before entry. Locally attached scopes enter in
/// declaration order and exit in reverse order. A group scope surrounds its
/// descendants; a hook scope surrounds that hook invocation, including the
/// inner continuation of an around hook.
///
/// Invoke `body` exactly once, or throw without invoking it if entry fails.
/// The required capability matches the run's sync/async mode and the element's
/// actor isolation. Conform to multiple scope protocols to support multiple
/// execution flavors; there is no implicit conversion between them.
public protocol SyncScopeTrait: Trait {
  func provideScope(for context: TraitContext, performing body: SyncCall.Callback) throws
}

/// Wraps an element's complete asynchronous lifecycle.
/// Uses the same boundaries, ordering, and continuation contract as `SyncScopeTrait`.
public protocol AsyncScopeTrait: Trait {
  func provideScope(for context: TraitContext, performing body: AsyncCall.Callback) async throws
}

/// Wraps a main-actor element's complete synchronous lifecycle.
/// Uses the same boundaries, ordering, and continuation contract as `SyncScopeTrait`.
public protocol SyncMainScopeTrait: Trait {
  @MainActor
  func provideScope(for context: TraitContext, performingOnMainActor body: SyncMainCall.Callback) throws
}

/// Wraps a main-actor element's complete asynchronous lifecycle.
/// Uses the same boundaries, ordering, and continuation contract as `SyncScopeTrait`.
public protocol AsyncMainScopeTrait: Trait {
  @MainActor
  func provideScope(for context: TraitContext, performingOnMainActor body: AsyncMainCall.Callback) async throws
}
